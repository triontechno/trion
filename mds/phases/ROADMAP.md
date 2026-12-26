# LEX OS — Master Roadmap: Phases 1–9

**Status:** Consolidated proposed roadmap for execution  
**Architecture:** ../architecture/TRION-ARCHITECTURE.md  
**Decision record:** ../decisions/TRION-DECISION-LOG.md  
**FlowOS / Phase 8 decisions:** ../decisions/PHASE6A-PHASE8-DECISIONS.md
**Cross-platform requirements:** ../architecture/CROSS-PLATFORM-REQUIREMENTS.md

## 1. End-state vision

LEX is a genuinely installable, adaptive computing platform and hardware/software/AI ecosystem—not an app catalogue, virtualization host, or superficial reskin.

By the end of the roadmap, LEX should:
- run on supported binary hardware and adopt future native ternary hardware through verified capability interfaces;
- select binary, balanced ternary, unbalanced ternary or hybrid representations by correctness and measured total cost;
- provide a secure, reliable, increasingly LEX-native kernel and platform services;
- support native LEX apps and built-in compatibility for Linux, Windows, Android and experimental macOS applications;
- implement compatibility as part of the OS: **no hypervisor, guest operating system, virtual machine, or virtualization layer is used to provide application compatibility**;
- deliver a polished FlowOS-inspired desktop, without copying protected branding, code or assets;
- scale across memory configurations, with a featured desktop target at 512 MB RAM and the full-featured desktop target at 2 GB RAM;
- provide optional, local-first, permissioned AI and automation;
- avoid ads, forced cloud accounts, unnecessary bloat, opaque telemetry and unsafe updates.

**Memory policy:** LEX must support the lowest-memory configurations its kernel and hardware profile can reliably boot. 512 MB is the minimum target for the featured desktop profile; 2 GB is the target for the full-featured desktop. Higher memory is used when available. “Any amount of RAM” means scalable profiles rather than a fixed upper limit; it does not mean every application or feature can run within arbitrarily little memory.

**Hybrid system meaning:** adaptive across the architecture, not merely a binary OS with a ternary demo. Commodity hardware remains binary unless detected and verified otherwise.

## 2. Governing rules

1. Phase 2 remains the foundation; do not bypass its adaptive representation and native execution architecture.
2. Implementation and validation status are separate; never mark a phase complete without evidence.
3. The native LEX ABI is not automatically general Windows, macOS or Linux compatibility.
4. Do not revive the retired application-to-TIR translator, TRIONEX container, generated intermediate executable or translation cache.
5. App compatibility is built into LEX through native loaders, ABI/API compatibility services, runtime components and documented system interfaces—not a guest OS or virtualization product.
6. Preserve upstream licenses, notices, attribution and provenance. Rewriting upstream-derived code does not remove these obligations.
7. Build new components behind stable APIs; avoid invasive kernel changes unless justified by a reviewed design.
8. Security, correctness, recoverability, accessibility and measured performance are release gates.
9. No advertisements or forced cloud account in the OS.
10. Never claim an implementation, test, benchmark, boot or compatibility result that is not verified.

## 3. Phase sequence

| Phase | Name | Main outcome |
|---|---|---|
| 1 | Ternary Core | Correct B3/U3 arithmetic, packing and serialization |
| 2 | Adaptive Computing and Native System Foundation | Adaptive policy, logical memory, native process/runtime/security integration |
| 3 | Core Platform and Hardware Excellence | Reliable device, storage, network, security, update, package and resource platform |
| 4 | Application, Gaming and Developer Ecosystem | Native SDK/apps, graphics, compatibility foundations, tools, peripherals and distribution |
| 5 | Intelligent, Automated and Connected OS | Local-first AI, system search/actions, automation and cross-device continuity |
| 6 | Desktop Shell and Complete User Experience | Complete desktop UI/UX, accessibility and workflows |
| 6A | FlowOS-Inspired Integrated Desktop and Built-In App Compatibility | Full FlowOS-feature integration in LEX, including glass UI, familiar desktop workflows and built-in multi-platform app support without virtualization |
| 7 | LEX Native AI | LEX-owned OS-level assistant with local inference |
| 8 | LEX Core Rewrite, Security and Compatibility Expansion | Staged replacement of Redox-derived code with original LEX implementations, stronger security and broader app support |\n| 9 | Rival other OSs | Version-aware competitive research, BashPlus strategy, measurable resource/performance leadership and adaptive Liquid Glass desktop |

## 4. Phase 1 — Ternary Core

Existing foundation: balanced/unbalanced ternary primitives, checked arithmetic/conversions, versioned serialization and packing. This phase does not establish ternary hardware or OS-wide ternary execution.

## 5. Phase 2 — Adaptive Computing and Native System Foundation

Repository phase documents report Stages A–C and E–J implemented to their declared scopes; Stage D is retired. Consolidated tests, builds, fuzzing, benchmarks and QEMU validation were deferred. Reconcile claims with source and CI before declaring Phase 2 verified.

- A: adaptive representation policy.
- B: packed balanced-ternary logical memory.
- C: bounded standalone TIR research/test runtime.
- D: retired—no application translator.
- E: runtime, kernel, capability and initfs integration.
- F: measurement and validation infrastructure.
- G: restricted direct executable engine.
- H: restricted guest isolation and capability enforcement.
- I: native application runtime.
- J: native system integration and dispatch.

**Closeout gate:** compile/test relevant crates; formatting and Clippy; fuzz external parsers and conversion boundaries; comparative benchmarks; supported image builds; QEMU boot; process lifecycle, capability enforcement, service supervision and recovery. Record exact results.

## 6. Phase 3 — Core Platform and Hardware Excellence

**Objective:** Turn the Phase 2 native foundation into a dependable general-purpose OS platform.

### 3.1 Hardware and drivers
- Stable device classes, versioned driver interfaces, hardware inventory and capability discovery.
- Device lifecycle, hot-plug, power-state and failure reporting.
- Driver signing/trust metadata, compatibility data, staged activation and rollback.
- Kernel-mediated MMIO/DMA; apps receive scoped device capabilities.

### 3.2 Storage and integrity
- Reliable block-device and filesystem services, partition discovery, mounts/namespaces and removable media.
- Atomic writes, crash consistency, integrity checking, safe eject, snapshots and recovery.
- Encryption integration through reviewed providers.

### 3.3 Networking
- Stable network-device and network-stack integration.
- IPv4/IPv6, TCP/UDP, DNS, DHCP and TLS using reviewed implementations.
- Firewall policy, per-app network permissions and diagnostics.

### 3.4 Security, identity and privacy
- Unified user/session and service identity.
- Least-privilege capability grants for files, IPC, network and devices.
- Secure boot where supported; signed updates and drivers.
- Secrets/key storage, disk encryption and inspectable audit events.
- Local account and offline setup; cloud identity optional.

### 3.5 Package, update and recovery
- Signed package metadata/repositories and dependency resolution.
- Transactional install/remove/upgrade.
- Atomic or snapshot-backed updates, recovery environment and known-good boot selection.

### 3.6 Resource/performance management
- CPU, memory, storage, network, thermal and power observability.
- Resource budgets for system services.
- Boot, idle RAM/CPU, launch, filesystem, network and power benchmarks.
- Memory-pressure reporting and predictable reclaim.

**Exit criteria:** reference systems boot and discover devices; storage and updates recover from interruption; network/security suites pass; package operations are signed and transactional; permission tests pass; offline setup works; performance budgets are published.

## 7. Phase 4 — Application, Gaming and Developer Ecosystem

**Objective:** Establish native LEX applications and the low-level compatibility foundations later integrated by Phase 6A.

- Versioned native SDK, ABI/API, app lifecycle, notifications, accessibility and native packaging.
- Linux ELF/POSIX compatibility where specified.
- Windows PE/Win32 API compatibility cohorts, using built-in loaders and API/system-call compatibility services.
- macOS Mach-O/Darwin compatibility research with an explicitly experimental status and legal/API limits.
- Android package and framework compatibility through a built-in Android application runtime; no guest Android OS.
- GPU, Vulkan/OpenGL-class interfaces where supported, audio, input, game runtime and measured performance.
- Native developer tools, compiler/toolchain management, debugger, tracing, profiling, reproducible builds and package publishing.
- Peripheral/device support and a tested compatibility database.

Compatibility must be reported per application as native, compatible, partial, unsupported or untested. Do not claim universal compatibility or revive the retired application translator.

**Exit criteria:** versioned native SDK; reproducible app build/install/debug workflow; app-specific compatibility tests; graphics/peripheral matrices; contained failures; offline workflows.

## 8. Phase 5 — Intelligent, Automated and Connected OS

- Model-neutral local-first AI API; optional providers only through explicit user choice.
- Fast local search for files, apps, settings and authorized content.
- Typed, scoped and auditable system actions; confirmation for consequential actions.
- Bounded automation with preview, dry-run, logs, cancellation and recovery.
- Encrypted, revocable cross-device continuity.

**Exit criteria:** useful offline search; permission-checked actions; AI fully disableable; encrypted/revocable transfer; explainable automation failures.

## 9. Phase 6 — Desktop Shell and Complete User Experience

**Objective:** Deliver the complete LEX desktop shell and consistent user-facing experience.

- Desktop shell, compositor/window manager, taskbar/dock, launcher and window workflows.
- File manager, settings, control center, dialogs, notifications and recovery UX.
- Themes, accessibility, localization, multi-monitor support and responsive layouts.
- Application discovery, file associations, launching and compatibility diagnostics.
- Integrate Phase 6A as the complete FlowOS-inspired desktop and built-in compatibility experience.

**Exit criteria:** coherent end-to-end workflows; accessibility and usability tests pass; compatibility claims are evidence-backed; supported hardware profiles meet published performance targets.

## 10. Phase 6A — FlowOS-Inspired Integrated Desktop and Built-In App Compatibility

Phase 6A is a full product integration workstream, not a theme pack, optional add-on, separate distribution or virtualization frontend. It brings the researched FlowOS feature set into LEX's own architecture and implementation.

See [Phase 6A — FlowOS Integration](Phase%206A.md) for the full specification.

## 11. Phase 7 — LEX Native AI

- LEX-owned assistant experience, orchestration, local inference runtime, model lifecycle, system integrations and permission model.
- On-device inference and offline core functions after model installation; no mandatory LEX AI server.
- Natural-language conversation, local search, system/app actions and bounded automation.
- Typed, permission-scoped APIs; confirmation for consequential actions; audit, cancellation and undo where possible.
- CPU baseline; GPU/NPU acceleration only when detected and tested.
- Model provenance/licensing, security evaluations, memory/latency/energy/thermal measurements and device profiles.
- Independently licensed local model weights may be used initially; a frontier model trained from scratch is not a prerequisite.

**Exit criteria:** local offline assistant; permission-respecting retrieval; safe audited actions; bounded automation; model integrity/lifecycle; published resource budgets; full disable switch; security/privacy/accessibility tests pass.

## 12. Phase 8 — LEX Core Rewrite, Security and Compatibility Expansion

Phase 8 is a distinct long-term engineering phase. It progressively makes the codebase more secure and more LEX-native while expanding application support. It does not authorize a risky all-at-once kernel rewrite.

See [Phase 8 — Core Rewrite](Phase%208.md) for provenance rules, migration stages and acceptance gates.

## 13. Phase 9 — Rival other OSs\n\nPhase 9 turns market-wide OS research into measurable LEX improvements. Its strict priorities are (1) idle and loaded RAM/CPU efficiency, (2) real-world performance and application/game/media compatibility, and (3) exceptional Liquid Glass UI with adaptive rendering and accessibility. BashPlus is treated as a foundational LEX differentiator and receives its own language/security specification; the existing Ion shell is not silently relabelled as BashPlus.\n\nSee [Phase 9 — Rival other OSs](Phase%209%20-%20Rival%20other%20OSs.md) for the competitive catalogue, evidence protocol, resource budgets, benchmark programme, architecture strategy, milestones and exit criteria.\n\n## 14. Cross-phase quality gates

Every phase includes architecture review/threat model, unit/integration/regression/fuzz tests where applicable, performance/resource budgets, accessibility/localization review, recovery/rollback tests, documentation/examples/migration notes and an explicit unsupported-feature list. Attach CI evidence to completion records.

## 15. Release definitions

- **Prototype:** demonstrable component, incomplete integration.
- **Alpha:** integrated feature set with known limitations; not daily-driver safe.
- **Beta:** feature-complete for declared scope; broad regression/recovery testing.
- **Release candidate:** no known release-blocking defects; reproducible build and recovery verified.
- **Stable:** phase acceptance gates pass on declared hardware with active security/update support.

## 16. Change control

A roadmap entry is a plan, not proof of implementation. Phase status changes only with source changes and verifiable CI/hardware evidence. Scope changes update this roadmap, the decision log and affected specifications.
