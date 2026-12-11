# LEX — FlowOS Integration and Phase 8 Decisions

**Decision status:** Confirmed product direction  
**Recorded:** 2026-12-11  
**Applies to:** Phase 6, Phase 6A, Phase 8, cross-platform requirements and the master roadmap

## 1. Phase 6A — integrated FlowOS feature set

Phase 6A is the integration of the researched FlowOS feature set into LEX itself. It is not a theme-only exercise, separate distribution, compatibility frontend or guest operating system.

The target includes:
- Liquid Glass-inspired translucent desktop surfaces over real nature imagery, with accessible and low-resource fallbacks.
- A familiar Windows 11 alternative desktop workflow: taskbar, launcher, search, snap layouts, file manager, settings, control center, notifications and resource monitor.
- Unified app discovery and management across supported ecosystems.
- Double-click launching into normal LEX-managed windows.
- Built-in Linux, Windows and Android application compatibility, with macOS support explicitly experimental.

LEX must use original LEX design assets and respect third-party intellectual property.

## 2. Application compatibility is built into LEX — no virtualization

**Confirmed decision:** LEX will not use a virtualization layer to provide application support.

Do not use a hypervisor, VM, guest OS or virtualized installation of Windows, macOS, Android or Linux as the compatibility mechanism. Implement compatibility as native LEX system capabilities: executable loaders, ABI/API and system-call compatibility services, framework/runtime components, package integration and shared process, security and resource management.

An application runtime integrated with LEX (including an Android framework/runtime implementation) is not a guest operating system. It must remain under LEX's identity, permission, process and resource controls.

Compatibility remains app- and API-specific. Successful loading is not proof of functional compatibility. Preserve the retired no-TIR/no-TRIONEX application execution decision.

## 3. Memory targets

- **512 MB RAM:** minimum target for the featured desktop profile.
- **2 GB RAM:** target for the full-featured desktop profile.
- **Any amount of RAM:** LEX must scale to available memory, with a minimal/boot/recovery profile below 512 MB where the actual hardware and kernel can support it, and no arbitrary upper memory ceiling.
- These targets do not imply every application or compatibility runtime can run at every memory size. Publish measured per-profile and per-app memory requirements.

Use adaptive service activation, bounded caches, memory reclamation and graceful reduction of optional effects. Do not compromise security to meet a memory target.

## 4. Phase 8 — original LEX code, security and app support

Phase 8 is a distinct staged engineering phase to improve security, broaden application compatibility and progressively replace Redox-derived implementation with original LEX code where technically justified.

Every component must have accurate provenance classification: original LEX, upstream Redox, adapted/forked upstream, or other third-party. Preserve required copyright, license, attribution and source-disclosure obligations. Do not relabel copied upstream code as original.

Rewrite subsystem by subsystem behind stable contracts. Keep mature upstream code when it is safer or more reliable than an immature replacement. Require threat models, regression/differential tests, fuzzing, security review, performance measurement and rollback before retiring an existing implementation.

## 5. Research interpretation

FlowOS is a product/feature reference, not an implementation dependency. Its published low-memory figures and compatibility claims are not LEX performance guarantees. LEX's 512 MB and 2 GB targets are independent product requirements that must be validated on documented reference hardware. The no-virtualization architecture is a deliberate LEX distinction and must not be weakened to match FlowOS's implementation choices.
