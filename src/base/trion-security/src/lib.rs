//! Testable, fail-closed capability policy primitives for TRION services.
//!
//! This crate models authorization decisions. It does not itself enforce access
//! control in Redox schemes; callers must invoke the policy at each privileged
//! operation and bind principals to trusted kernel/service identity.

use std::collections::VecDeque;

use serde::{Deserialize, Serialize};

/// Stable identity category for a caller.
#[derive(Clone, Debug, Eq, PartialEq, Hash, Serialize, Deserialize)]
pub enum PrincipalKind {
    /// An authenticated interactive user.
    User,
    /// A system service identity.
    Service,
    /// A kernel or trusted driver identity.
    System,
}

/// Identity of the actor requesting an operation.
#[derive(Clone, Debug, Eq, PartialEq, Hash, Serialize, Deserialize)]
pub struct Principal {
    /// Identity category.
    pub kind: PrincipalKind,
    /// Stable, externally authenticated identifier.
    pub id: String,
}

/// Class of protected object.
#[derive(Clone, Debug, Eq, PartialEq, Hash, Serialize, Deserialize)]
pub enum ResourceKind {
    /// Filesystem object or namespace.
    File,
    /// IPC endpoint or scheme.
    Ipc,
    /// Network destination or socket class.
    Network,
    /// Hardware device or device class.
    Device,
    /// System configuration or privileged operation.
    System,
}

/// Exact resource identity. Wildcards are intentionally not supported here.
#[derive(Clone, Debug, Eq, PartialEq, Hash, Serialize, Deserialize)]
pub struct Resource {
    /// Resource class.
    pub kind: ResourceKind,
    /// Canonical identifier supplied by the enforcing service.
    pub id: String,
}

/// Operation that may be granted.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Hash, Serialize, Deserialize)]
pub enum Action {
    /// Read data or metadata.
    Read,
    /// Create or modify data.
    Write,
    /// Execute or invoke an object.
    Execute,
    /// Enumerate or discover objects.
    Discover,
    /// Change configuration or lifecycle state.
    Administer,
}

/// A single explicit capability grant.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct Grant {
    /// Unique grant identifier.
    pub id: String,
    /// Exact principal receiving the grant.
    pub subject: Principal,
    /// Exact protected resource.
    pub resource: Resource,
    /// Allowed operations.
    pub actions: Vec<Action>,
    /// Optional exclusive expiry time in Unix seconds.
    pub expires_at_unix_secs: Option<u64>,
    /// Revocation state.
    pub revoked: bool,
}

/// Result of evaluating one access request.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub enum Decision {
    /// A matching, active grant authorizes the request.
    Allow,
    /// No matching active grant authorizes the request.
    Deny,
}

/// A request evaluated by the policy engine.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct AccessRequest {
    /// Requesting principal.
    pub principal: Principal,
    /// Target resource.
    pub resource: Resource,
    /// Requested operation.
    pub action: Action,
    /// Current trusted Unix time in seconds, supplied by the caller.
    pub now_unix_secs: u64,
}

/// In-memory policy evaluator. Empty policies deny every request.
#[derive(Clone, Debug, Default)]
pub struct AuthorizationPolicy {
    grants: Vec<Grant>,
}

impl AuthorizationPolicy {
    /// Create an empty, deny-by-default policy.
    pub fn new() -> Self {
        Self::default()
    }

    /// Add an explicit grant. Duplicate identifiers are rejected.
    pub fn add_grant(&mut self, grant: Grant) -> Result<(), PolicyError> {
        if grant.id.is_empty() {
            return Err(PolicyError::EmptyGrantId);
        }
        if self.grants.iter().any(|existing| existing.id == grant.id) {
            return Err(PolicyError::DuplicateGrantId);
        }
        self.grants.push(grant);
        Ok(())
    }

    /// Revoke a grant by its stable identifier.
    pub fn revoke(&mut self, grant_id: &str) -> Result<(), PolicyError> {
        let grant = self
            .grants
            .iter_mut()
            .find(|grant| grant.id == grant_id)
            .ok_or(PolicyError::UnknownGrant)?;
        grant.revoked = true;
        Ok(())
    }

    /// Evaluate an exact-match request. Unknown, expired, or revoked grants deny.
    pub fn authorize(&self, request: &AccessRequest) -> Decision {
        let allowed = self.grants.iter().any(|grant| {
            !grant.revoked
                && grant.subject == request.principal
                && grant.resource == request.resource
                && grant.actions.contains(&request.action)
                && grant
                    .expires_at_unix_secs
                    .is_none_or(|expiry| request.now_unix_secs < expiry)
        });
        if allowed {
            Decision::Allow
        } else {
            Decision::Deny
        }
    }

    /// Read-only view of configured grants.
    pub fn grants(&self) -> &[Grant] {
        &self.grants
    }
}

/// Policy mutation errors.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum PolicyError {
    /// Grant identifiers cannot be empty.
    EmptyGrantId,
    /// Grant identifiers must be unique.
    DuplicateGrantId,
    /// The requested grant does not exist.
    UnknownGrant,
}

/// Structured, versioned security audit record.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct AuditEvent {
    /// Schema version; currently 1.
    pub schema_version: u16,
    /// Trusted event time in Unix seconds.
    pub timestamp_unix_secs: u64,
    /// Actor identity.
    pub actor: Principal,
    /// Operation attempted.
    pub action: Action,
    /// Target resource.
    pub resource: Resource,
    /// Authorization result.
    pub decision: Decision,
    /// Stable reason code, not free-form sensitive data.
    pub reason: String,
}

impl AuditEvent {
    /// Validate stable, privacy-conscious fields before retaining an event.
    pub fn validate(&self) -> Result<(), AuditError> {
        if self.schema_version != 1 {
            return Err(AuditError::UnsupportedSchema);
        }
        if self.actor.id.is_empty() || self.actor.id.len() > 128 {
            return Err(AuditError::InvalidActor);
        }
        if self.resource.id.is_empty() || self.resource.id.len() > 256 {
            return Err(AuditError::InvalidResource);
        }
        if self.reason.is_empty()
            || self.reason.len() > 64
            || !self
                .reason
                .bytes()
                .all(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit() || byte == b'_')
        {
            return Err(AuditError::InvalidReasonCode);
        }
        Ok(())
    }

    /// Construct a schema-v1 event from an evaluated request.
    pub fn from_request(request: &AccessRequest, decision: Decision, reason: &str) -> Self {
        Self {
            schema_version: 1,
            timestamp_unix_secs: request.now_unix_secs,
            actor: request.principal.clone(),
            action: request.action,
            resource: request.resource.clone(),
            decision,
            reason: reason.to_owned(),
        }
    }
}

/// Validation failures for retained audit events.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum AuditError {
    /// Only the current schema version is accepted by this sink.
    UnsupportedSchema,
    /// Actor identity is missing or exceeds the bounded identifier size.
    InvalidActor,
    /// Resource identity is missing or exceeds the bounded identifier size.
    InvalidResource,
    /// Reason must be a short lowercase stable code, not free-form user data.
    InvalidReasonCode,
}

/// Bounded in-memory audit buffer.
///
/// This is a retention primitive, not a durable or access-controlled audit
/// service. Production services must export records to a protected sink before
/// relying on them for forensic or compliance purposes.
#[derive(Clone, Debug)]
pub struct AuditLog {
    capacity: usize,
    events: VecDeque<AuditEvent>,
    dropped_events: u64,
}

impl AuditLog {
    /// Create a bounded log. A zero-capacity log retains no records.
    pub fn new(capacity: usize) -> Self {
        Self {
            capacity,
            events: VecDeque::with_capacity(capacity),
            dropped_events: 0,
        }
    }

    /// Validate and append an event, evicting the oldest record when full.
    pub fn record(&mut self, event: AuditEvent) -> Result<(), AuditError> {
        event.validate()?;
        if self.capacity == 0 {
            self.dropped_events = self.dropped_events.saturating_add(1);
            return Ok(());
        }
        if self.events.len() == self.capacity {
            self.events.pop_front();
            self.dropped_events = self.dropped_events.saturating_add(1);
        }
        self.events.push_back(event);
        Ok(())
    }

    /// Retained events in chronological insertion order.
    pub fn events(&self) -> &VecDeque<AuditEvent> {
        &self.events
    }

    /// Number of records evicted or intentionally discarded.
    pub fn dropped_events(&self) -> u64 {
        self.dropped_events
    }

    /// Maximum number of records retained.
    pub fn capacity(&self) -> usize {
        self.capacity
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn request(now: u64, action: Action) -> AccessRequest {
        AccessRequest {
            principal: Principal {
                kind: PrincipalKind::Service,
                id: "netd".into(),
            },
            resource: Resource {
                kind: ResourceKind::Network,
                id: "socket:tcp".into(),
            },
            action,
            now_unix_secs: now,
        }
    }

    fn grant() -> Grant {
        Grant {
            id: "grant-1".into(),
            subject: request(0, Action::Read).principal,
            resource: request(0, Action::Read).resource,
            actions: vec![Action::Read, Action::Write],
            expires_at_unix_secs: Some(100),
            revoked: false,
        }
    }

    #[test]
    fn empty_policy_denies_by_default() {
        assert_eq!(
            AuthorizationPolicy::new().authorize(&request(1, Action::Read)),
            Decision::Deny
        );
    }

    #[test]
    fn exact_active_grant_allows_only_declared_action() {
        let mut policy = AuthorizationPolicy::new();
        policy.add_grant(grant()).unwrap();
        assert_eq!(
            policy.authorize(&request(99, Action::Read)),
            Decision::Allow
        );
        assert_eq!(
            policy.authorize(&request(99, Action::Execute)),
            Decision::Deny
        );
    }

    #[test]
    fn expired_and_revoked_grants_deny() {
        let mut policy = AuthorizationPolicy::new();
        policy.add_grant(grant()).unwrap();
        assert_eq!(
            policy.authorize(&request(100, Action::Read)),
            Decision::Deny
        );
        policy.revoke("grant-1").unwrap();
        assert_eq!(policy.authorize(&request(1, Action::Read)), Decision::Deny);
    }

    #[test]
    fn duplicate_and_unknown_grant_operations_are_rejected() {
        let mut policy = AuthorizationPolicy::new();
        policy.add_grant(grant()).unwrap();
        assert_eq!(
            policy.add_grant(grant()),
            Err(PolicyError::DuplicateGrantId)
        );
        assert_eq!(policy.revoke("missing"), Err(PolicyError::UnknownGrant));
    }

    #[test]
    fn audit_event_is_versioned_and_serializable() {
        let req = request(42, Action::Read);
        let event = AuditEvent::from_request(&req, Decision::Deny, "no_matching_grant");
        let encoded = serde_json::to_string(&event).unwrap();
        let decoded: AuditEvent = serde_json::from_str(&encoded).unwrap();
        assert_eq!(decoded, event);
        assert_eq!(decoded.schema_version, 1);
        assert_eq!(decoded.validate(), Ok(()));
    }

    #[test]
    fn audit_log_is_bounded_and_counts_evictions() {
        let mut log = AuditLog::new(2);
        for timestamp in 1..=3 {
            let mut req = request(timestamp, Action::Read);
            req.now_unix_secs = timestamp;
            log.record(AuditEvent::from_request(
                &req,
                Decision::Deny,
                "no_matching_grant",
            ))
            .unwrap();
        }
        assert_eq!(log.events().len(), 2);
        assert_eq!(log.events().front().unwrap().timestamp_unix_secs, 2);
        assert_eq!(log.dropped_events(), 1);
    }

    #[test]
    fn audit_log_rejects_free_form_reason_strings() {
        let req = request(1, Action::Read);
        let mut event = AuditEvent::from_request(&req, Decision::Deny, "no_matching_grant");
        event.reason = "user secret: abc".into();
        let mut log = AuditLog::new(4);
        assert_eq!(log.record(event), Err(AuditError::InvalidReasonCode));
        assert!(log.events().is_empty());
    }

    #[test]
    fn zero_capacity_audit_log_drops_without_retaining() {
        let req = request(1, Action::Read);
        let mut log = AuditLog::new(0);
        log.record(AuditEvent::from_request(
            &req,
            Decision::Deny,
            "no_matching_grant",
        ))
        .unwrap();
        assert!(log.events().is_empty());
        assert_eq!(log.dropped_events(), 1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn request(now: u64, action: Action) -> AccessRequest {
        AccessRequest {
            principal: Principal {
                kind: PrincipalKind::Service,
                id: "netd".into(),
            },
            resource: Resource {
                kind: ResourceKind::Network,
                id: "socket:tcp".into(),
            },
            action,
            now_unix_secs: now,
        }
    }

    fn grant() -> Grant {
        Grant {
            id: "grant-1".into(),
            subject: request(0, Action::Read).principal,
            resource: request(0, Action::Read).resource,
            actions: vec![Action::Read, Action::Write],
            expires_at_unix_secs: Some(100),
            revoked: false,
        }
    }

    #[test]
    fn empty_policy_denies_by_default() {
        assert_eq!(
            AuthorizationPolicy::new().authorize(&request(1, Action::Read)),
            Decision::Deny
        );
    }

    #[test]
    fn exact_active_grant_allows_only_declared_action() {
        let mut policy = AuthorizationPolicy::new();
        policy.add_grant(grant()).unwrap();
        assert_eq!(
            policy.authorize(&request(99, Action::Read)),
            Decision::Allow
        );
        assert_eq!(
            policy.authorize(&request(99, Action::Execute)),
            Decision::Deny
        );
    }

    #[test]
    fn expired_and_revoked_grants_deny() {
        let mut policy = AuthorizationPolicy::new();
        policy.add_grant(grant()).unwrap();
        assert_eq!(
            policy.authorize(&request(100, Action::Read)),
            Decision::Deny
        );
        policy.revoke("grant-1").unwrap();
        assert_eq!(policy.authorize(&request(1, Action::Read)), Decision::Deny);
    }

    #[test]
    fn duplicate_and_unknown_grant_operations_are_rejected() {
        let mut policy = AuthorizationPolicy::new();
        policy.add_grant(grant()).unwrap();
        assert_eq!(
            policy.add_grant(grant()),
            Err(PolicyError::DuplicateGrantId)
        );
        assert_eq!(policy.revoke("missing"), Err(PolicyError::UnknownGrant));
    }

    #[test]
    fn audit_event_is_versioned_and_serializable() {
        let req = request(42, Action::Read);
        let event = AuditEvent::from_request(&req, Decision::Deny, "no_matching_grant");
        let encoded = serde_json::to_string(&event).unwrap();
        let decoded: AuditEvent = serde_json::from_str(&encoded).unwrap();
        assert_eq!(decoded, event);
        assert_eq!(decoded.schema_version, 1);
        assert_eq!(decoded.validate(), Ok(()));
    }

    #[test]
    fn audit_log_is_bounded_and_counts_evictions() {
        let mut log = AuditLog::new(2);
        for timestamp in 1..=3 {
            let mut req = request(timestamp, Action::Read);
            req.now_unix_secs = timestamp;
            log.record(AuditEvent::from_request(
                &req,
                Decision::Deny,
                "no_matching_grant",
            ))
            .unwrap();
        }
        assert_eq!(log.events().len(), 2);
        assert_eq!(log.events().front().unwrap().timestamp_unix_secs, 2);
        assert_eq!(log.dropped_events(), 1);
    }

    #[test]
    fn audit_log_rejects_free_form_reason_strings() {
        let req = request(1, Action::Read);
        let mut event = AuditEvent::from_request(&req, Decision::Deny, "no_matching_grant");
        event.reason = "user secret: abc".into();
        let mut log = AuditLog::new(4);
        assert_eq!(log.record(event), Err(AuditError::InvalidReasonCode));
        assert!(log.events().is_empty());
    }

    #[test]
    fn zero_capacity_audit_log_drops_without_retaining() {
        let req = request(1, Action::Read);
        let mut log = AuditLog::new(0);
        log.record(AuditEvent::from_request(
            &req,
            Decision::Deny,
            "no_matching_grant",
        ))
        .unwrap();
        assert!(log.events().is_empty());
        assert_eq!(log.dropped_events(), 1);
    }
}

/// Validation failures for retained audit events.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum AuditError {
    /// Only the current schema version is accepted by this sink.
    UnsupportedSchema,
    /// Actor identity is missing or exceeds the bounded identifier size.
    InvalidActor,
    /// Resource identity is missing or exceeds the bounded identifier size.
    InvalidResource,
    /// Reason must be a short lowercase stable code, not free-form user data.
    InvalidReasonCode,
}

/// Bounded in-memory audit buffer.
///
/// This is a retention primitive, not a durable or access-controlled audit
/// service. Production services must export records to a protected sink before
/// relying on them for forensic or compliance purposes.
#[derive(Clone, Debug)]
pub struct AuditLog {
    capacity: usize,
    events: VecDeque<AuditEvent>,
    dropped_events: u64,
}

impl AuditLog {
    /// Create a bounded log. A zero-capacity log retains no records.
    pub fn new(capacity: usize) -> Self {
        Self {
            capacity,
            events: VecDeque::with_capacity(capacity),
            dropped_events: 0,
        }
    }

    /// Validate and append an event, evicting the oldest record when full.
    pub fn record(&mut self, event: AuditEvent) -> Result<(), AuditError> {
        event.validate()?;
        if self.capacity == 0 {
            self.dropped_events = self.dropped_events.saturating_add(1);
            return Ok(());
        }
        if self.events.len() == self.capacity {
            self.events.pop_front();
            self.dropped_events = self.dropped_events.saturating_add(1);
        }
        self.events.push_back(event);
        Ok(())
    }

    /// Retained events in chronological insertion order.
    pub fn events(&self) -> &VecDeque<AuditEvent> {
        &self.events
    }

    /// Number of records evicted or intentionally discarded.
    pub fn dropped_events(&self) -> u64 {
        self.dropped_events
    }

    /// Maximum number of records retained.
    pub fn capacity(&self) -> usize {
        self.capacity
    }
}
