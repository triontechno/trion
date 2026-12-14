# LEX OS — Phase 4: Application, Gaming and Developer Ecosystem

**Status:** Planning baseline; implementation has not started.
**Parent roadmap:** ROADMAP.md
**Architecture:** ../architecture/TRION-ARCHITECTURE.md
**Cross-platform requirements:** ../architecture/CROSS-PLATFORM-REQUIREMENTS.md

## 1. Mission

Make LEX useful for real work and play by establishing a dependable native application platform, a measurable graphics and gaming stack, a practical developer environment, and a carefully scoped compatibility ecosystem.

Phase 4 builds on the platform contracts from Phase 3. It must not hide missing drivers, security enforcement, storage guarantees, or update recovery behind application-level work. Planning may proceed while Phase 3's ISO/QEMU gate is closed; Phase 4 implementation should begin only after the required Phase 3 release blockers are accepted or explicitly deferred with evidence.

## 2. Non-negotiable architecture rules

- Preserve the adaptive binary/ternary architecture and the native Redox-derived execution model.
- Do not revive application-to-TIR translation, TRIONEX containers, generated intermediate executables, or translation caches.
- Keep original executable files intact. Compatibility layers must operate through documented execution and platform-service interfaces.
- Do not claim Windows, macOS, or Linux compatibility from executable-format recognition alone.
- Do not weaken kernel, capability, driver-signing, or sandbox policy to make an application or anti-cheat system run.
- Use stable, versioned APIs and explicit capability permissions.
- Prefer upstreamable changes and isolate TRION-specific code from imported upstream components.
- Every compatibility claim must be backed by a reproducible test on declared hardware and software versions.
- Native apps and the system must remain usable offline; no ads, sponsored placements, or forced cloud accounts.

## 3. Workstreams

### P4-A — Native application contract and SDK

1. Audit the current Lex native ABI, process model, schemes, IPC, package metadata, and application launch path.
2. Define a versioned native application manifest: identity, version, architecture, entry point, declared capabilities, dependencies, resources, and signing metadata.
3. Define stable SDK APIs for lifecycle, filesystem access, IPC, networking, settings, notifications, input, display, and accessibility.
4. Define ABI/API compatibility rules, deprecation policy, error handling, and feature discovery.
5. Provide minimal SDK examples and compile-time/runtime conformance tests.

**Deliverables:** native app specification, SDK crate/API map, manifest schema, compatibility policy, sample applications.

### P4-B — Application lifecycle, packaging and trust

1. Connect app install, update, launch, suspend, resume, terminate, and uninstall to Phase 3 package and permission services.
2. Enforce declared capabilities at service boundaries; manifest declarations are requests, not grants.
3. Define app identity, signing, provenance, repository metadata, and offline installation.
4. Make app updates recoverable and preserve user data.
5. Define app-data directories, backup/export, migration, and uninstall retention behavior.
6. Add hostile-manifest, privilege-escalation, interrupted-update, and rollback tests.

**Deliverables:** lifecycle service contract, signed app package profile, permission flow, app-data policy, integration tests.

### P4-C — Native UI and system API foundations

1. Inventory the existing Lex display/windowing stack and determine what can be upstreamed or reused.
2. Define toolkit-neutral UI contracts before selecting or extending a widget toolkit.
3. Establish shared primitives for windows, surfaces, text, input, accessibility, clipboard, drag-and-drop, localization, and high-DPI scaling.
4. Coordinate reusable primitives with Phase 6; do not attempt the complete desktop shell in Phase 4.
5. Build a small set of reference native apps to validate API quality and consistency.

**Deliverables:** UI platform decision record, stable system UI APIs, toolkit integration plan, reference apps.

### P4-D — Graphics, audio and gaming

1. Inventory GPU drivers, display modes, acceleration, buffer sharing, synchronization, and current graphics APIs per reference device.
2. Define a capability-driven graphics stack; expose Vulkan/OpenGL-class interfaces only where the driver and implementation support them.
3. Establish GPU process isolation, command validation, resource accounting, reset/fault handling, and permission boundaries.
4. Integrate audio, keyboard/mouse, controllers, gamepads, display hot-plug, multi-monitor, and supported HDR/VRR features.
5. Add frame pacing, input latency, shader-cache, and GPU/CPU scheduling measurements.
6. Publish repeatable native graphics and game benchmarks on integrated and discrete GPU profiles.
7. Permit anti-cheat only through an explicit trusted security model; never grant kernel privileges as a compatibility shortcut.

8. Treat hardware-accelerated 3D as the first blocking item: the repository currently has an Intel graphics driver (Kaby Lake, Comet Lake, Tiger Lake, Alder Lake-P), VESA and virtio GPU drivers, and Mesa configured for software rendering only; no AMD or NVIDIA driver exists. Driver order: Intel, then AMD, then NVIDIA where documentation allows.
9. Measure against the performance tiers (T0 to T3) in `TRION-ARCHITECTURE.md` section 11.2, using frame time including the slowest 1% of frames, input latency, free RAM during play and idle RAM.

**Deliverables:** graphics capability matrix, driver/API plan, audio/input contracts, benchmark harness, security model for games, published tier report on named reference PCs.

### P4-E — Compatibility research and application cohorts

1. Maintain separate research tracks for Windows, Linux, and macOS application compatibility.
2. Select high-value application cohorts based on user demand, technical feasibility, licensing, architecture, and required platform services.
3. Define the exact API/ABI subset and dependencies for each cohort before implementation.
4. Publish per-application status: native, compatible, partial, unsupported, or untested.
5. Preserve source executable files and use direct execution/platform compatibility services; do not add a translation pipeline.
6. Test installers, updates, graphics, audio, input, networking, files, permissions, and failure recovery.
7. Document architecture, driver, DRM, anti-cheat, licensing, and service limitations.

**Deliverables:** compatibility architecture decisions, prioritized app matrix, test corpus, truthful compatibility reports.

### P4-F — Developer environment and distribution

1. Provide a supported native terminal and shell workflow.
2. Integrate compiler/toolchain management for C, C++, and Rust, with a documented future path for Simpl and other TRION-native languages.
3. Provide debugger, symbols, tracing, profiling, crash reports, and reproducible diagnostics.
4. Define local build, package, sign, install, debug, and publish workflows.
5. Provide isolated containers/VMs only where the underlying isolation and resource controls are validated.
6. Publish SDK templates, sample projects, package metadata tooling, and CI examples.
7. Ensure developers can build and test offline after required toolchains and dependencies are available.

**Deliverables:** developer toolchain profile, debugger/profiler integration, app templates, package publishing workflow, CI templates.

### P4-G — Peripheral and device ecosystem

1. Build on Phase 3's device classes and permission model.
2. Prioritize USB, Bluetooth, printers, scanners, audio devices, cameras, input devices, and external displays using a published demand/feasibility matrix.
3. Define discovery, pairing, authorization, firmware, diagnostics, hot-plug, and failure behavior.
4. Add standards-based phone/device pairing only where privacy and security contracts are clear.
5. Publish tested device compatibility entries with exact hardware IDs, driver versions, and limitations.

**Deliverables:** peripheral support matrix, pairing/security design, device diagnostics, reference-device tests.

### P4-H — Reference applications and ecosystem validation

1. Ship a small curated set of genuinely useful native apps that exercise the SDK rather than duplicate app-store filler.
2. Cover install/update/uninstall, file access, IPC, networking, notifications, accessibility, and offline use.
3. Maintain an automated native-app conformance suite and compatibility regression corpus.
4. Measure launch time, memory use, CPU/GPU cost, reliability, and crash recovery.
5. Publish reproducible developer and user workflows.

**Deliverables:** reference app suite, conformance tests, performance reports, ecosystem readiness report.

## 4. Dependency order

1. P4-A native ABI/SDK audit and contract.
2. P4-B application identity, package, permission, and lifecycle integration.
3. P4-C UI/system APIs in coordination with the Phase 6 shell architecture.
4. P4-F developer toolchain foundations in parallel with P4-A/B.
5. P4-D graphics/audio/input capability audit, then implementation by reference-device support.
6. P4-G peripheral prioritization and implementation on the Phase 3 device model.
7. P4-E compatibility cohorts only after the underlying app, graphics, and security APIs are stable.
8. P4-H end-to-end ecosystem validation and published readiness report.

Security review, accessibility, localization, performance measurement, and documentation are continuous gates across every workstream.

## 5. Initial planning questions to resolve before implementation

- Which reference x86-64 devices and GPUs are the first supported developer and gaming targets?
- Which existing Lex app/graphics components are retained, upstreamed, replaced, or wrapped?
- What is the first stable native ABI/API version and its compatibility guarantee?
- Which three native apps best exercise the SDK without creating an unnecessary app catalogue?
- Which Windows/Linux/macOS application cohorts have the highest value and realistic service/API coverage?
- What graphics API and GPU driver capabilities are actually available on each reference device?
- Which peripherals are first-tier launch requirements?
- What are the minimum performance, accessibility, privacy, and recovery acceptance thresholds?

These decisions must be recorded in the project decision log with source evidence and measurable acceptance criteria.

## 6. Phase 4 exit criteria

- A documented, versioned native SDK and application manifest exist.
- Developers can build, sign, install, launch, debug, update, and remove a native app using reproducible instructions.
- App permissions are enforced by Phase 3 services; manifest declarations cannot self-grant access.
- Native UI APIs are accessible, localizable, and compatible with the Phase 6 shell direction.
- Graphics/audio/input capabilities and limitations are measured on declared reference hardware.
- At least one reproducible graphics/game workload runs on each declared supported GPU profile.
- Compatibility claims are app-specific, test-backed, and disclose API/driver/security limitations.
- Peripheral support is represented by a tested compatibility matrix.
- App failures and interrupted updates are contained and recoverable.
- Offline developer and application workflows work without forced cloud services.
- No prohibited translation pipeline, ads, sponsored placements, or unsafe privilege exceptions are introduced.

## 7. Phase 4 implementation entry gate

Before the first implementation PR, publish:
- the Phase 3 exit-gate evidence or explicit approved deferrals;
- the reference-hardware matrix, with one named PC per tier T0 to T3 including a real 4 GB machine (a virtual machine may cover boot and memory-limit tests only);
- the native ABI/API decision;
- the app manifest and permission threat model;
- the graphics/peripheral capability inventory;
- the prioritized native-app and compatibility cohorts.

A planning document does not count as implementation completion.
