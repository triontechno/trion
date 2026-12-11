# LEX OS — Cross-Platform Strengths and Corrected Trade-offs

**Status:** Product and architecture requirements  
**Purpose:** Translate cross-platform product goals into LEX requirements; this document is not a certification of third-party claims.

## 1. Product rule

LEX will not clone Windows, macOS or FlowOS. It will adopt useful user outcomes and implement them through LEX's own architecture.

**Target:** macOS-level integration and polish combined with Windows-level breadth, control, compatibility, gaming and hardware freedom—without avoidable advertising, bloat, forced cloud dependence or inconsistent UX.

LEX's FlowOS-inspired direction is a fully integrated desktop and built-in app compatibility experience. It is not a virtual-machine manager or a frontend for guest operating systems.

## 2. Strengths to adopt

| Area | LEX requirement |
|---|---|
| Hardware/software | Cohesive vendor-neutral hardware abstraction with tested reference profiles |
| Gaming/graphics | GPU drivers, graphics APIs, game runtime compatibility, controller/audio support and low-latency scheduling |
| Window productivity | Snap layouts, zones, tiling, multi-monitor workflows and configurable taskbar |
| Search | Fast local-first search, previews, filters, typo tolerance and explicit web-search controls |
| AI/automation | Permission-gated automation, local-first execution and auditable actions |
| Bundled apps | Useful offline first-party suite, no ads, open formats and install/uninstall control |
| Continuity | Cross-vendor pairing, transfer, notifications and clipboard/session handoff |
| File management | Tabs, batch operations, archives, metadata, previews, network shares and recovery |
| Security | Secure defaults, granular capability permissions and transparent audit events |
| Customization | Deep customization without breaking accessibility, consistency, security or updates |
| Desktop design | Original Liquid Glass-inspired surfaces over real nature photography, with reduced-effects fallback |
| Application access | Unified discovery/store and double-click launch for declared compatible app types |

## 3. Built-in compatibility rule

**LEX will not use virtualization to provide application support.** No hypervisor, VM, guest OS or virtualized Windows/macOS/Android/Linux installation is part of the compatibility architecture.

Compatibility is implemented inside LEX through native executable loaders, ABI/API compatibility services, system-call and framework implementations, runtime libraries, package integration and shared process/security/resource management.

- **Linux:** native ELF/POSIX compatibility services for declared interfaces; no Linux guest.
- **Windows:** built-in PE loader and Win32/NT user-mode API compatibility cohorts; no Windows guest.
- **Android:** integrated package/framework runtime and lifecycle services; no Android guest OS.
- **macOS:** experimental Mach-O/Darwin compatibility research; respect licensing and proprietary framework limits.

Successful file parsing or process creation alone does not establish application compatibility. Publish app-specific test status and API coverage. Preserve original app files and do not revive the retired TIR/TRIONEX application translator.

## 4. Memory and performance profiles

- **512 MB RAM:** minimum target for the featured desktop profile.
- **2 GB RAM:** target for the full-featured desktop profile.
- **Any RAM amount:** scale profiles to available memory with no arbitrary upper limit; provide a minimal/boot/recovery profile below 512 MB where hardware and kernel constraints permit.
- Do not imply every application or compatibility runtime runs at every memory size.
- Measure boot, idle desktop, compositor, app launch, runtime overhead, peak working set, energy and thermal behavior on named reference hardware.
- Degrade optional blur, animation, indexing and background services before compromising security or core usability.

## 5. Weaknesses to correct—not reproduce

| Weakness | LEX correction | Acceptance condition |
|---|---|---|
| Vendor-locked hardware | Hardware abstraction and documented drivers | No single-OEM dependency |
| Narrow app/game compatibility | Native ABI and built-in compatibility services | Per-app status explicit and tested |
| Fragmented UI | One design system and shared controls | System surfaces follow theme/accessibility contracts |
| Ads and preinstalled bloat | No advertising; clean installation | No sponsored placement or undeletable promotional apps |
| Forced cloud dependency | Local account and offline setup | Core operation and recovery work offline |
| Driver instability | Signed drivers, staged rollout and rollback | Failed updates recover |
| Heavy background services | Resource budgets and adaptive profiles | Idle resource use measured |
| Opaque AI actions | Documented action API with scoped permissions | AI cannot silently elevate or access private data |

## 6. Cross-cutting requirements

1. No ads in the OS.
2. Local-first setup, files, search, settings, apps, backup and recovery.
3. User ownership: install, remove and configure apps where safe.
4. Measured performance and memory budgets for each supported profile.
5. One design system, accessibility contract, keyboard model and theming engine.
6. Security by construction: least privilege, signed packages, scoped permissions and recoverable updates.
7. Hardware support based on actual capability detection and tests.
8. Open formats, documented APIs and standards-based protocols.
9. Honest app/device compatibility claims.
10. Adaptive binary/ternary representations only when supported, correct and beneficial.

## 7. Evidence policy

Treat marketing claims and feature demonstrations as discovery inputs, not proof of LEX feasibility. Reproduce performance and compatibility claims on documented hardware before adopting them. Record workload, configuration, variance, resource use, API coverage and failure modes.

Every feature proposal must identify user problem, mechanism, security/privacy/accessibility impact, dependencies, phase owner, measurable acceptance criteria and fallback behavior.
