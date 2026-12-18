# LEX — Phase 6A: FlowOS-Inspired Integrated Desktop and Built-In App Compatibility

**Status:** Planned; research-informed specification, not implemented  
**Parent:** Phase 6 — Desktop Shell and Complete User Experience  
**Architecture rule:** Native LEX integration; no virtualization layer for application support

## 1. Product objective

Integrate the researched FlowOS feature set into LEX as one cohesive desktop operating system. FlowOS is a reference for product capabilities and interaction ideas—not a codebase, brand, implementation dependency or separate environment to embed.

Phase 6A is not merely Liquid Glass styling. It includes the desktop experience, application discovery and launch UX, and built-in multi-platform application compatibility.

## 2. Desktop experience

### 2.1 Liquid Glass over real nature

- Translucent, layered panels with restrained blur, depth, lighting and motion.
- Real nature photography and user-selected wallpapers as the visual foundation; optional subtle animated/3D glass treatment where hardware supports it.
- Consistent taskbar, Start/launcher, control center, settings, notifications and window surfaces.
- Respect reduced-motion, high-contrast, transparency and accessibility settings.
- Provide a low-memory/low-GPU fallback that reduces blur, animation and compositing cost without breaking usability.
- Create original LEX design assets and interaction patterns; do not copy FlowOS assets, proprietary code, exact branding or protected artwork.

### 2.2 Windows 11 alternative

- Familiar taskbar with centered or left-aligned layout options.
- Searchable Start/launcher with pinned apps, categories, recent files and settings.
- Snap layouts, virtual desktops, window grouping and multi-monitor workflows.
- File manager with tabs, previews, archives, metadata, batch operations and recoverable actions.
- Unified settings/control center, task manager/resource monitor, notifications and quick settings.
- Keyboard shortcuts and discoverable context menus; consistent behavior across system apps.
- The goal is a comfortable Windows 11 alternative, not a byte-for-byte Windows clone.

### 2.3 Unified application experience

- One app catalogue/store and installed-app library spanning supported app ecosystems.
- Show source, publisher, signature/provenance, permissions, architecture, compatibility status and resource requirements before installation.
- Install, update, launch, repair and uninstall through a common UX while preserving each ecosystem's licensing and package semantics.
- Double-click supported app files or shortcuts to launch them directly into normal LEX windows; no guest desktop or emulator screen.
- Fast launch is a measured goal. Do not promise instant startup where runtime initialization or cold I/O makes it impossible.
- File associations are explicit, user-configurable and protected against unsafe handler hijacking.

## 3. Built-in application compatibility — no virtualization

**Binding decision:** LEX will not use a virtualization layer to provide application compatibility. Compatibility is built into the operating system itself. Do not use a hypervisor, VM, guest OS, or virtualized copy of Windows/macOS/Android/Linux as the execution strategy.

Implement compatibility through LEX-owned native system components: executable loaders, ABI/API compatibility, syscall/service implementations, runtime libraries, graphics/audio/input bridges, package integration and shared process/security/resource management. Reuse of external open-source components is subject to Phase 8 provenance, security and license review; the user-facing architecture must remain an integrated LEX capability.

### 3.1 Linux applications

- Native ELF loading and Linux ABI/POSIX compatibility services for a declared API/architecture subset.
- Map supported Linux system interfaces onto LEX kernel and platform services; do not boot a Linux guest.
- Preserve package provenance and dependencies; isolate apps using LEX's native capability and sandbox model.
- Publish glibc/musl, kernel syscall, graphics, audio and architecture coverage separately.

### 3.2 Windows applications

- Built-in PE/COFF loader and Windows user-mode API compatibility implementation for prioritized Win32/NT API cohorts.
- Implement documented API behavior over LEX process, filesystem, registry/configuration, synchronization, networking, graphics, audio and device services.
- Use a shared direct executable engine where architecture permits; do not translate applications to TIR, create TRIONEX packages, or generate intermediate executables.
- Do not run a Windows guest or require Windows installation to provide the compatibility feature.
- Report per-app behavior; disclose unsupported APIs, drivers, kernel components, anti-cheat and DRM limitations. Do not promise universal Windows compatibility.

### 3.3 Android applications

- Built-in Android package handling and an integrated Android framework/runtime compatibility service.
- Integrate app lifecycle, permissions, notifications, input, graphics, audio, storage and networking with LEX services.
- No Android guest OS, VM or separate virtualized Android desktop.
- Clearly distinguish framework/runtime support from compatibility with Google Mobile Services or proprietary APIs; do not bundle proprietary services without authorization.
- Measure runtime baseline and per-app incremental RAM; permit the runtime to remain stopped when unused.

### 3.4 macOS applications — experimental

- Experimental Mach-O/Darwin compatibility research only; no promise of broad commercial macOS app support.
- Prioritize legally redistributable interfaces and independently implementable APIs; respect Apple licensing, trademarks and platform restrictions.
- Do not distribute Apple's proprietary frameworks, firmware or macOS system image.
- Maintain an explicit experimental/partial/unsupported app matrix and isolate unsupported capabilities safely.

## 4. Memory and performance targets

- **512 MB RAM:** minimum target for a featured desktop profile, with carefully budgeted services and reduced visual effects when necessary.
- **2 GB RAM:** target for the full-featured desktop profile.
- **Any amount of RAM:** LEX must scale to the memory actually available, with the lowest viable boot/minimal profile below 512 MB and no arbitrary maximum-memory ceiling. This does not mean every app or compatibility runtime can operate at every memory size.
- Profile boot, idle desktop, compositor, launcher, file manager, compatibility runtime and app working sets separately.
- Publish cold/warm launch latency, peak memory, CPU/GPU cost, energy and stability on reference hardware.
- Use adaptive quality, lazy service activation, bounded caches, memory pressure handling and graceful feature degradation.
- Blur, live effects and background indexing must be controllable and must not starve foreground applications.

## 5. Security model

- Every app runs under LEX identity, capability, filesystem, network, device and IPC policy.
- Compatibility APIs cannot grant privileges that the source platform would not legitimately provide; guest API requests are mapped to least-privilege LEX capabilities.
- Validate executable/package metadata and signatures/provenance; reject malformed inputs.
- Separate app data and runtime state; prevent one ecosystem's app from bypassing another app's permissions.
- Treat installers, scripts, documents, plugins and downloaded packages as untrusted.
- Require explicit confirmation for privileged operations; audit sensitive grants and provide revocation.
- Fuzz loaders, parsers, API boundary structures and package handlers.

## 6. Delivery sequence

1. Desktop shell and design-system prototype; measure the 512 MB profile early.
2. Unified launcher, file associations, app catalogue and double-click workflow using native LEX apps.
3. Linux ELF/ABI compatibility cohort.
4. Windows PE/Win32 compatibility cohort using built-in native services.
5. Android package/framework runtime integration.
6. Experimental macOS Mach-O/Darwin research behind an explicit feature flag.
7. Cross-ecosystem security, performance, usability and recovery validation.
8. Expand app coverage based on compatibility telemetry that is opt-in, privacy-preserving, or locally generated test evidence—not silent user tracking.

Dependencies: Phase 3 security, process, memory, graphics, audio and package services; Phase 4 native ABI/SDK and compatibility foundations; Phase 8 security/provenance work as it becomes available.

## 7. Acceptance criteria

- One integrated LEX desktop provides the defined shell, glass visual language, launcher, taskbar, file manager, settings and app catalogue.
- Reduced-effects mode remains usable on the 512 MB featured-desktop target; measured full-featured profile meets the 2 GB target on documented hardware.
- LEX boots a documented minimal profile on lower-memory reference hardware where supported; all RAM claims include hardware, configuration and measured results.
- No VM, hypervisor, guest OS or virtualization layer is used to run supported Windows, Linux, Android or macOS apps.
- At least one representative, legally distributable app from each supported ecosystem is tested; macOS remains explicitly experimental.
- Double-click launch works for declared file types and installed-app shortcuts; unsupported files fail safely with a clear explanation.
- Apps run in LEX-managed windows and are governed by LEX permissions and resource controls.
- App compatibility matrix records exact app/version, architecture, API coverage, test result and known limitations.
- Security, fuzz, regression, accessibility, performance and recovery gates pass before any ecosystem is marked supported.
