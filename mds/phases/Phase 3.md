# TRION OS — Phase 3: Core Platform and Hardware Excellence

**Status:** P3-A–P3-D: C for their defined increments only; broader global exit gates remain open. P3-E–P3-G: Y; PR #37 advances audit retention, package-state durability and live CPU telemetry, but does not close their full acceptance gates. Phase 2 image/boot validation remains unverified.  
**Parent roadmap:** ROADMAP.md  
**Architecture:** ../architecture/TRION-ARCHITECTURE.md  
**Requirements:** ../architecture/CROSS-PLATFORM-REQUIREMENTS.md

## 1. Mission

Build the dependable platform layer that turns Phase 2's native execution foundation into a practical general-purpose OS.

Phase 3 prioritizes reliability, device breadth, data integrity, networking, security, updates, recovery and measurable performance. It is not the final desktop-polish phase or an AI-first phase.

The C/Y labels describe each workstream's defined implementation increment, not completion of the global Phase 3 exit criteria in section 6. Those exit criteria remain authoritative.\n\n## 2. Baseline and constraints

The Phase 2 implementation claims and validation status are separate. Host Rust/fuzz/benchmark CI has passed on the recorded main baseline, but a successful desktop image, ISO and QEMU boot have not been verified.

SimpleBuild is retired permanently. Its wrapper, prerequisite scripts and dedicated workflow are removed on this branch. Preserve the canonical Redox-derived build system in `build/`; do not recreate a wrapper under another name.

Mandatory constraints:
- Preserve adaptive binary/ternary architecture and native Redox interfaces.
- Do not revive application translation, TIR application execution, TRIONEX or generated intermediate executables.
- Do not claim Windows/macOS/Linux compatibility from restricted PE/Mach-O profiles or the native Redox ELF ABI.
- Conventional MMIO, DMA, block, network and driver interfaces remain binary unless real hardware says otherwise.
- Use capability security and fail-closed behavior.
- No ads, forced cloud account, forced telemetry or undeletable promotional apps.
- Preserve upstream licenses and isolate TRION-specific changes.
- No boot/runtime behavior is considered verified until tested on a generated image and supported reference target.

## 3. Implementation workstreams

### P3-A — Repository and Phase 2 closeout audit
1. Reconcile Phase 2 stage documents against actual source and merged history.
2. Inspect PR #30 and its CI result; confirm the preflight guard is merged.
3. Record deferred Phase 2 tests/builds/fuzz/benchmark/QEMU checks.
4. Retire SimpleBuild after repeated image-build failures; preserve canonical `build/`.
5. Publish the source-based gap list and known-limitations report.

**Status: C.** Audit recorded in PHASE3-P3A-CLOSEOUT-AUDIT.md. The image/ISO and QEMU gates remain open; SimpleBuild itself is no longer a gate.

### P3-B — Hardware abstraction and device lifecycle
1. Inventory existing Redox hardware manager, PCI, ACPI/DeviceTree, device-scheme and TRION capability-report interfaces.
2. Define device classes, identifiers, capability descriptors and versioned driver contracts only where existing interfaces support them.
3. Define discovery, attach/detach, hot-plug, power state, reset and failure states; distinguish implemented behavior from proposed behavior.
4. Keep privileged MMIO/DMA in trusted kernel/driver contexts.
5. Define driver trust metadata only where the boot/security chain can enforce it.
6. Create a device compatibility report and reference-hardware matrix.
7. Provide a future native-ternary capability extension point without fabricating support.

**Status: C.** Hardware evidence now distinguishes scheme availability from complete enumeration and refuses to publish partial entry counts as complete. Regression tests cover empty, unavailable, delayed and partially enumerated schemes. See PHASE3-P3B-HARDWARE-DEVICE-INVENTORY.md. No new driver or hardware-manager implementation is claimed.

### P3-C — Storage and filesystem reliability
1. Audit Redox schemes, filesystem drivers, block interfaces and mount flow.
2. Define stable storage service and mount/namespace policy.
3. Implement safe removable-media lifecycle and error reporting.
4. Add transactional/atomic file operations where supported.
5. Define integrity checking, crash-consistency guarantees and recovery tools.
6. Integrate encryption through reviewed providers and hardware-backed key storage where available.
7. Design snapshot/rollback interfaces; do not invent unsupported filesystem features.
8. Keep conventional binary disk formats and interfaces as default.

**Status: C.** Live-disk mapping aliasing and bounds/alignment arithmetic were hardened, with focused boundary tests. See PHASE3-P3C-STORAGE-RELIABILITY.md. Full block-driver audit, removable-media lifecycle, crash-consistency, recovery and fault-injection work remain open.

### P3-D — Network platform
1. Audit existing Redox network stack and device drivers.
2. Define network manager service and configuration API.
3. Integrate Ethernet/Wi-Fi where drivers support them.
4. Establish IPv4/IPv6, TCP/UDP, DNS, DHCP and TLS via reviewed components.
5. Define per-app network permission and firewall integration.
6. Add connection diagnostics and safe credential storage.
7. Keep wire protocols binary-compatible.

**Status: C.** Route parsing now rejects trailing tokens and has focused regression tests. See PHASE3-P3D-NETWORK-PLATFORM.md. IPv6, DHCP, TLS, per-app policy/firewall, credential storage and end-to-end network tests remain open.

### P3-E — Security, identity and privacy
1. Define user/session identity and service identity boundaries.
2. Standardize capability grants for files, IPC, network and devices.
3. Audit privilege transitions and privileged service attack surfaces.
4. Integrate secure-boot evidence and driver/package trust where available.
5. Define secrets storage and disk-encryption integration.
6. Make audit events structured, inspectable and privacy-conscious.
7. Make telemetry opt-in; local setup and core operation work offline.
8. Document threat model, recovery behavior and security limitations.

**Status: Y.** Initial deny-by-default policy evaluator and structured audit-event primitives are implemented in `src/base/trion-security`; unit tests are included. PR #37 adds a bounded in-memory audit buffer with validation and eviction accounting. These primitives are not yet bound to trusted Redox identities or enforced by privileged services. See PHASE3-P3E-SECURITY-IDENTITY.md.\n\n**Deliverables:** security model, permission API, audit schema, threat model and conformance tests.

### P3-F — Package, update and recovery
1. Define signed package metadata and repository format.
2. Implement dependency resolution and conflict detection.
3. Make install/remove/upgrade transactional.
4. Integrate signature and hash verification.
5. Design atomic OS update and known-good boot selection using supported boot/storage mechanisms.
6. Provide rollback and offline recovery/import workflows.
7. Keep user data safe across interrupted updates.
8. Do not introduce ads, sponsored search or forced bundles.

**Status: Y.** Existing Redox `pkgutils`/`pkgar` provides repository-keyed package handling, dependency state and staged commit/abort transactions. PR #37 hardens package-state metadata replacement with a flushed temporary file and atomic rename; this is not a whole-package or whole-OS crash-atomic transaction. Whole-OS atomic update, known-good boot selection and offline recovery remain unimplemented. See PHASE3-P3F-PACKAGE-UPDATE-RECOVERY.md.\n\n**Deliverables:** package manager, repository tooling, updater, rollback path and recovery environment.

### P3-G — Resource management and performance
1. Add observability for CPU, memory, storage, network, thermal and power where hardware exposes it.
2. Define resource budgets for system services.
3. Measure boot, idle RAM/CPU, launch, filesystem and network latency on fixed reference hardware.
4. Add memory-pressure reporting and predictable reclaim behavior.
5. Audit background services and startup work.
6. Feed measured target capabilities into adaptive binary/ternary policy.
7. Compare ternary/hybrid paths against binary baselines including conversion cost.

**Status: Y.** The existing binary/ternary/hybrid benchmark harness is present, and `src/base/trion-telemetry` now defines validated resource snapshots, budgets and bounded sample windows. A live CPU collector now reads `/scheme/sys/stat` and is exposed at `/scheme/trion/telemetry`; other platform collectors, service-budget enforcement, reference baselines and regression thresholds remain open. See PHASE3-P3G-RESOURCE-PERFORMANCE.md.\n\n**Deliverables:** telemetry interfaces, benchmark suite, reference baselines and regression thresholds.

## 4. Dependency order

1. P3-A repository/Phase 2 audit (recorded; image/boot gap remains).
2. P3-B hardware inventory correctness and device contract validation.
3. P3-C storage bounds, crash-consistency and removable-media reliability.
4. P3-D protocol expansion and network security, coordinated with device interfaces.
4. P3-E security/identity contracts across services.
5. P3-F package/update/recovery after storage and trust foundations.
6. P3-G instrumentation throughout; final baseline after integration.

Security and test design begin alongside each workstream, not at the end.

## 5. Global implementation rules

- Prefer small, independently reviewable changes.
- Preserve existing tests and add focused regression tests.
- Do not run destructive scripts or remove unrelated workflows.
- Do not change upstream interfaces without documenting why.
- Use exact capability detection; unknown means unsupported.
- Test update/rollback with interrupted operations.
- Every privileged service requires a threat model and least-privilege policy.
- CI runs fast static/preflight checks early; expensive integration/image checks are separate.
- QEMU is a validation runner, not a prerequisite for producing an image.
- Record measured build times; do not promise targets until measured.

## 6. Phase 3 exit criteria

Phase 3 is complete only when:
- Device discovery/lifecycle work on declared reference hardware.
- Driver/device permissions are enforced and tested.
- Filesystem/storage guarantees are documented and fault-tested.
- Networking has documented protocol coverage and security tests.
- User/session and capability permissions have regression coverage.
- Package operations verify signatures and are transactional.
- OS updates recover to a known-good state after interruption.
- Performance/resource baselines exist for every declared reference profile.
- Offline setup/core operation work without cloud login.
- System UI and bundled apps contain no ads or sponsored placements.
- Release blockers are fixed or explicitly scoped out with documented reasons.

## 7. Next implementation gates

1. Run and pass the new Redox workspace tests, formatting and Clippy checks for trion-capd, lived and netstack.
2. Complete the remaining P3-B source audit and reference-device matrix; do not infer driver readiness from scheme inventory.
3. Complete P3-C block/partition bounds audit and fault-injection coverage.
4. Complete P3-D IPv6, DHCP, TLS and network-policy integration with end-to-end tests.
5. Continue Phase 2 canonical image/boot validation separately; do not claim the gate passed until an image is built and booted.
