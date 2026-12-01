# P3-E — Security, Identity and Privacy Foundation

**Status:** Y — policy primitives and bounded audit retention implemented; trusted identity binding, durable protected storage and OS-wide enforcement remain open.

## Scope delivered in this increment

The `trion-security` workspace crate provides:
- explicit user, service and system principal identities;
- exact resource classes for files, IPC, network, devices and system operations;
- explicit action grants with optional expiry and revocation;
- deny-by-default authorization evaluation;
- versioned structured audit events with stable reason codes;
- validated bounded in-memory audit retention with eviction accounting and rejection of free-form reason strings (PR #37).
- unit tests for default-deny, exact-match authorization, expiry, revocation, duplicate IDs and audit serialization.

## Security boundary

This crate is a policy evaluator, not an identity provider or a kernel security boundary. It does not authenticate caller-supplied principal strings, persist grants, protect its own memory, provide a durable/access-controlled audit sink, or automatically intercept Redox scheme operations. A service must bind a principal to a trusted process/service identity and call the evaluator on every protected operation. Until that integration exists, no OS-wide permission enforcement is claimed.

## Remaining P3-E gates

1. Bind principals to trusted Redox process credentials and service identities.
2. Integrate authorization checks into file, IPC, network and device services.
3. Define grant provisioning, persistence, revocation propagation and recovery.
4. Add a structured audit sink with bounded storage, access control and privacy review.
5. Inspect privilege transitions and privileged service entry points.
6. Integrate secure-boot, driver and package trust evidence only where the boot chain enforces it.
7. Add cross-service adversarial and conformance tests.
8. Document secrets storage and disk-encryption provider limitations.

## Acceptance tests

- Missing identity, missing grant, malformed identity, expired grant and revoked grant all deny.
- No wildcard resource matching or implicit privilege inheritance.
- Privileged service tests prove checks occur before side effects.
- Audit records include schema version, trusted timestamp, actor, action, resource, decision and stable reason code; secrets and file contents are never logged.
- Offline operation remains available and no cloud identity dependency is introduced.

## Architecture constraints

Conventional Redox process credentials, IPC, filesystem and hardware interfaces remain binary at their existing boundaries. The policy model is representation-neutral; it does not introduce a ternary hardware claim.
