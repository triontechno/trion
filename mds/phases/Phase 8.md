# LEX — Phase 8: Core Rewrite, Security and Compatibility Expansion

**Status:** Planned; long-term staged engineering phase  
**Purpose:** Make the LEX codebase more secure, more broadly compatible with applications, and increasingly composed of original LEX-developed code rather than inherited Redox-derived implementation.

## 1. Governing intent

Phase 8 is a deliberate, evidence-driven rewrite and replacement program—not a one-shot rewrite of the entire OS. Prioritize security-critical and compatibility-limiting components, preserve working behavior, and migrate subsystem by subsystem.

The goal is not to remove attribution or evade upstream licenses. LEX must retain all required copyright notices, license texts, source disclosures and provenance records for upstream or adapted code. Reimplementation must be independently designed and reviewed; copying upstream implementation while relabeling it “original” is prohibited.

## 2. Code provenance model

Every significant component must be classified and tracked as one of:

1. **Original LEX:** authored for LEX without copying protectable upstream implementation; may use documented standards and public interfaces.
2. **Upstream Redox:** imported or retained Redox-origin code, with exact upstream repository, revision, license, notices and local patch set.
3. **Adapted/forked upstream:** Redox-origin code modified for LEX; retain attribution, license obligations and a traceable diff against upstream.
4. **Other third-party:** any other dependency, with origin, version, license, security status and patch record.

Maintain a machine-readable software bill of materials (SBOM) and human-readable provenance inventory. Do not infer code origin from filenames or style alone; inspect Git history, upstream sources, license headers and dependency metadata.

## 3. Rewrite priorities

Prioritize components using a risk/impact score that considers:
- privilege level and attack surface;
- memory safety and parser complexity;
- external input exposure;
- security findings and exploitability;
- compatibility coverage blocked by the current design;
- upstream maintenance status and patch burden;
- rewrite cost, regression risk and testability.

Candidate workstreams:

### 3.1 Security-critical foundation
- Executable and package loaders, parsers and signature verification.
- IPC, capability enforcement, identity and privilege transitions.
- Filesystem, storage metadata, network-facing parsers and device boundaries.
- Update, rollback, boot and recovery paths.
- Memory management, process lifecycle and unsafe FFI boundaries.

### 3.2 Application compatibility
- Stable native LEX ABI and documented syscall/service contracts.
- Linux ELF/POSIX compatibility services.
- Windows PE/Win32/NT user-mode compatibility APIs.
- Android package/framework/runtime integration.
- Experimental macOS Mach-O/Darwin interfaces.
- Graphics, audio, input, fonts, locale and common system-library coverage.

### 3.3 Original LEX implementation
- Replace Redox-derived components where a clear technical benefit, security case or compatibility requirement justifies the work.
- Prefer small, reviewable subsystem replacements behind stable interfaces.
- Develop original LEX implementations for differentiating platform services.
- Keep upstream components when they are safer, more mature or more maintainable than a proposed replacement; “original code” is not a reason to regress quality.

## 4. Migration process

For each component:

1. **Inventory:** identify exact source origin, license, current revision, local modifications, callers and security boundary.
2. **Threat model:** document assets, trust boundaries, attacker inputs, privileges and failure consequences.
3. **Specification:** define observable behavior, ABI/API, invariants, compatibility requirements and error semantics.
4. **Baseline:** capture tests, fuzz corpus, performance, memory use, boot/runtime behavior and known defects.
5. **Design:** evaluate retain, upstream, isolate, wrap, replace or independently reimplement. Record why.
6. **Implementation:** build behind a stable interface; avoid broad unrelated refactors.
7. **Differential validation:** compare old and new behavior using unit, integration, conformance, fuzz, property and regression tests.
8. **Security review:** audit unsafe code, memory ownership, parsing, permissions, cryptography and supply-chain provenance.
9. **Staged rollout:** enable on test profiles first; preserve rollback to the known-good implementation until acceptance.
10. **Retirement:** remove old code only after compatibility, recovery and license/provenance records are verified.

## 5. Security requirements

- Memory-safe implementation is preferred for new components where practical; unsafe code requires explicit justification and review.
- All parsers and externally reachable boundaries require bounds checks, checked arithmetic, fuzzing and malformed-input tests.
- Enforce least privilege, capability isolation, explicit trust transitions and secure defaults.
- Use reviewed cryptographic libraries and algorithms; no home-grown cryptography without independent review.
- Require signed/provenance-verified packages and reproducible build evidence where feasible.
- Maintain vulnerability intake, severity triage, patch SLAs and regression tests.
- Run static analysis, dependency audits, sanitizers where supported, fuzzing and targeted penetration/security testing.
- Do not weaken sandboxing or kernel policy to improve app compatibility.

## 6. Compatibility requirements

- Expand application coverage through documented native LEX interfaces and compatibility services, not virtualization.
- Preserve original application files; do not introduce the retired application-to-TIR translator, TRIONEX packaging or generated intermediate executable path.
- Publish app-specific compatibility levels and tested API/architecture coverage.
- Test representative applications across Linux, Windows, Android and experimental macOS cohorts.
- Treat graphics, audio, input, fonts, locale, networking, filesystem semantics, synchronization and process behavior as part of compatibility—not merely successful executable loading.
- Maintain clear unsupported states for kernel drivers, anti-cheat, DRM, proprietary frameworks and architecture-specific behavior.

## 7. Milestones

- **P8-A — Provenance baseline:** inventory original, Redox-derived, adapted and other third-party code; publish SBOM and license obligations.
- **P8-B — Security audit baseline:** threat models, vulnerability triage, fuzz coverage and risk-ranked rewrite backlog.
- **P8-C — Critical boundary hardening:** loaders, parsers, IPC/capabilities, package/update and other highest-risk boundaries.
- **P8-D — Native LEX service replacements:** migrate selected Redox-derived services to original implementations behind stable contracts.
- **P8-E — Compatibility expansion:** improve Linux, Windows and Android support; keep macOS experimental until evidence justifies promotion.
- **P8-F — Kernel/platform modernization:** selectively replace deeper Redox-derived components only after subsystem contracts and regression evidence are mature.
- **P8-G — Consolidation and upstream reduction:** retire replaced code, refresh provenance/SBOM, verify license compliance and publish security/compatibility results.

Milestone order may be adjusted based on the audit. A milestone is not complete because its document exists; it requires source changes and passing acceptance evidence.

## 8. Acceptance gates

A component replacement is accepted only when:
- provenance and license obligations are documented;
- behavior and ABI/API contracts are specified;
- tests demonstrate parity or an explicitly approved behavior change;
- fuzzing and security review meet the component's risk profile;
- no privilege or isolation regression is introduced;
- performance and memory use remain within documented budgets;
- rollback and recovery are verified;
- compatibility tests pass for affected application cohorts;
- the old implementation is removed only when safe and justified.

Phase 8 is complete only when the agreed high-risk components have been migrated, the code provenance inventory is current, security metrics show measurable improvement, application compatibility coverage is expanded and verified, and all retained upstream obligations are satisfied.
