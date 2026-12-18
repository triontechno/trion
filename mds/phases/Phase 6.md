# LEX — Phase 6: Desktop Shell and Complete User Experience

**Status:** Planned; not implemented  
**Subphase:** Phase 6A — FlowOS-Inspired Integrated Desktop and Built-In App Compatibility  
**Dependencies:** Phases 3–5 platform services; Phase 4 native application and compatibility foundations

## 1. Purpose

Deliver LEX's complete desktop shell, interaction model and user experience. Phase 6A is the full integration of the researched FlowOS feature set into LEX—not a visual reskin, separate distro, optional compatibility frontend or virtualization layer.

## 2. Phase 6 core scope

- Desktop shell, compositor/window manager, taskbar/dock, launcher and window management.
- Snap layouts, tiling, virtual desktops, multi-monitor restore and keyboard-first workflows.
- File manager, settings, control center, dialogs, notifications, volume/audio controls and recovery UX.
- System-wide visual language, themes, dark/light modes, live wallpapers and reduced-motion controls.
- Accessibility: screen reader, magnification, contrast, captions, keyboard, voice and alternative input.
- Application discovery, file associations, launching and clear compatibility diagnostics.
- Setup, migration, help, authentication and recovery flows.

## 3. Phase 6A relationship

Phase 6A is specified in [Phase 6A — FlowOS Integration](Phase%206A.md). It owns the FlowOS-inspired integrated product experience: Liquid Glass over real nature imagery, a familiar Windows 11-alternative workflow, unified application discovery/store experience, double-click launching, and built-in compatibility for Linux, Windows, Android and experimental macOS apps.

**Non-negotiable architecture decision:** application compatibility is implemented inside LEX. LEX MUST NOT use a hypervisor, virtual machine, guest operating system, or virtualization layer as the application-support mechanism. Compatibility is delivered through native loaders, ABI/API implementations, system-call compatibility, runtime components and shared execution services. An app-specific language runtime (for example, an Android framework runtime) is not a guest OS and must remain integrated with LEX's process, security and resource model.

## 4. Memory and hardware profiles

- LEX supports scalable memory profiles and must use available RAM without an arbitrary upper cap.
- **512 MB RAM:** minimum target for the featured desktop profile. Features may be selectively reduced under pressure, but the desktop remains a usable featured profile.
- **2 GB RAM:** target for the full-featured desktop experience.
- Below 512 MB: provide the smallest bootable/recovery/minimal profile that the actual kernel, drivers and hardware can sustain; do not claim the featured desktop target at this tier.
- Above 2 GB: use additional memory for application workloads, caches and concurrency when beneficial.
- Compatibility runtimes and individual apps have their own measured minimums; the desktop memory target does not imply every Windows/macOS/Android app runs within 512 MB.
- Publish real idle, peak and per-app memory measurements on reference hardware. Use graceful degradation, memory budgets, reclaim and user-visible diagnostics rather than silently disabling essential security.

## 5. Completion criteria

Phase 6 is complete only when:
- Desktop and core system flows are integrated and tested.
- Accessibility, usability, localization, responsiveness and performance tests pass on declared hardware.
- User-facing compatibility claims match the tested compatibility matrix.
- Recovery and update flows are validated.
- No system surface breaks the shared theme, accessibility or permission contracts.

Phase 6A completion additionally requires the Phase 6A acceptance criteria in its dedicated specification.
