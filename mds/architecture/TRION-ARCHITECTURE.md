# LEX OS — Adaptive Binary/Ternary Architecture Specification

**Status:** Architecture baseline approved from the 20-question design review  
**Version:** 2.0 (2026-12-13) — adds the performance architecture (section 11) and aligns the memory and vision sections with measured evidence  
**Scope:** LEX OS, its runtime/toolchain, and future LEX computing hardware  
**Normative language:** MUST, MUST NOT, SHOULD, and MAY are requirements terms.

> **v2 summary.** Lex uses ternary on any path where it measures better than binary on the real target, conversion cost included. Communication with hardware stays binary. On today's binary PCs the repository benchmark shows binary winning general-purpose code by roughly 60× to 144× (see section 11.1), so every path starts on binary and switches only on evidence. The product goal is that any PC, old or new, delivers the best performance its hardware allows, defined as measurable tiers (section 11.2).

## 1. Vision

LEX is an adaptive computing system, not a binary-only operating system with ternary decorations and not a ternary-only system that abandons practical compatibility.

LEX MUST support binary and ternary representations and select between them at subsystem and workload boundaries. Ternary is a first-class design target; binary remains first-class for compatibility, hardware interfaces, and cases where it is technically superior.

The ultimate ambition combines all four goals:
1. Make ternary a practical alternative to binary.
2. Build a fully ternary operating system.
3. Create a hybrid architecture capable of exceeding conventional binary systems.
4. Build an adaptive computing ecosystem that uses whichever number system and technology delivers the best verified result.

The long-term adoption sequence is intentionally deferred. LEX will not force a premature binary-to-ternary migration schedule.

Rule of use (v2): ternary is used wherever it is better than binary; communication with hardware is the exception and stays binary. "Better" means a reproducible benchmark on the real target, including conversion cost. Interfaces carry an explicit representation tag and a capability probe so a path can move to ternary later without rewriting the kernel.

## 2. Governing principles

1. **Correctness first.** Representation changes MUST preserve observable program semantics.
2. **Adaptive specialization.** Each subsystem MAY choose binary, balanced ternary, or a hybrid path independently.
3. **No ideological default.** Ternary is not automatically faster, smaller, safer, or more energy-efficient.
4. **Compatibility at boundaries.** Conventional hardware and established binary protocols MUST receive the exact binary layouts they require.
5. **Explicit conversion.** Representation changes MUST occur at documented interfaces; silent reinterpretation is forbidden.
6. **Measured optimization.** A ternary path SHOULD become the default only after equivalent-workload benchmarks demonstrate a total benefit.
7. **Graceful fallback.** Unsupported operations MUST fail clearly or use a verified semantics-preserving fallback.
8. **Customizability.** Policy MAY be tuned per target hardware, workload, and user/system configuration without changing program meaning.

## 3. Representation model

LEX distinguishes:
- **Binary values:** conventional bit strings, bytes, and machine integers.
- **Balanced ternary (B3):** logical digits {-1, 0, +1}, used by the Phase 1 arbitrary-precision integer implementation.
- **Unbalanced ternary (U3):** positional digits {0, 1, 2}, used by Phase 1 checked packing APIs.
- **Packed ternary:** trits encoded inside ordinary binary words or byte sequences.
- **Physical ternary:** hardware whose storage or logic elements natively distinguish three stable states. This is a future hardware capability, not implied by software packing.

A packed ternary value stored in a u32/u64 or ordinary RAM is still physically held by binary hardware. Logical ternary representation MUST NOT be described as native ternary hardware execution.

Existing Phase 1 semantics remain canonical:
- Balanced trits are least-significant first in the core API.
- U3 packed trits are least-significant first.
- B3 and U3 are distinct domains and MUST NOT be silently interchanged.
- Existing TRN3 v1 serialization remains versioned and validated.

## 4. Adaptive selection policy

Every adaptive decision MUST consider the full cost of a path, not only arithmetic instruction count. Relevant factors include:
- execution time and throughput;
- latency;
- memory footprint and peak memory;
- storage bytes including metadata and framing;
- conversion and copying costs;
- energy per completed workload, when measured reliably;
- hardware support;
- ABI, protocol, file-format, and application compatibility;
- correctness and security validation status.

The selector MUST use target-specific capability data and comparable measurements or explicit cost estimates. Missing evidence MUST NOT be treated as a ternary win. A conservative binary fallback is permitted where binary is available and compatible.

A hybrid path means that a workload can use ternary internally and convert at a required binary boundary. It does not mean that every datum must be converted on every operation. Implementations SHOULD keep values in a stable representation across a workload and batch conversions where beneficial.

## 5. Subsystem architecture decision matrix

| Subsystem | Required direction |
|---|---|
| Kernel | Hybrid kernel; each subsystem selects its suitable representation |
| CPU instructions / ISA | Adaptive instruction strategy; use supported binary or ternary operations according to target capabilities |
| Registers | Adaptive logical register representation; do not claim conventional physical CPU registers are ternary |
| Languages | Continue supporting existing binary-oriented languages (including C, C++, and Rust) and develop/support a native ternary language |
| Compiler | Adaptive compiler that analyzes target, workload, semantics, and measured costs |
| Application execution | Direct executable engine for supported binary application formats; no application translation pipeline |
| Executables | Load supported existing binary executable formats directly through the application engine |
| RAM | Ternary-oriented logical memory where beneficial, with explicit binary backing/bridges on conventional RAM |
| Storage | Explore ternary encodings and packing for efficiency; preserve ordinary binary device and file interfaces |
| Internal data structures | Adaptive representation by data type, workload, and hardware |
| Mathematics | Adaptive calculation path; use the best verified implementation per operation |
| GPU | Choose the path supported by the GPU and benchmark; do not assume current GPUs execute native ternary |
| Networking | Binary at conventional network interfaces and wire protocols; ternary internal processing only where beneficial |
| Security / cryptography | Choose the strongest validated and efficient algorithms; preserve established binary crypto compatibility |
| Overall architecture | Fully adaptive; no subsystem is forced to mirror another subsystem's representation |

### 5.1 Kernel and processor

The kernel MUST be representation-neutral at stable interfaces. Subsystems MAY use B3/U3 values internally where the data model and measurements justify it. Hardware-facing code MUST use the exact ABI and register layout required by the actual processor or device.

The CPU strategy MUST query or receive declared target capabilities. Software-emulated ternary arithmetic is not native ternary instruction execution. A future LEX processor may expose native ternary instructions and registers; the OS MUST distinguish that path from software emulation.

### 5.2 Languages, compiler, and executable engine

LEX MUST preserve support for established binary-oriented languages and provide a path for a native ternary language. The compiler MUST retain source-language semantics and select representations only where legal and beneficial.

Application compatibility uses one direct executable engine. It loads supported source executable formats, validates their native image structures, decodes source machine instructions at runtime, and executes them under a controlled guest process model. It MUST NOT require application-to-TIR translation, TRIONEX packaging, or generated intermediate executables. Windows PE and macOS Mach-O compatibility services remain separate platform layers over shared execution primitives.

The former binary/ternary application translator and TRIONEX execution path are retired. The Stage C TIR runtime may remain as an isolated research/test component, but it is not an application loader or application execution fallback.

### 5.3 Executable formats and compatibility

The OS MUST load supported existing binary executables appropriate to its supported architecture and ABI through the direct executable engine. LEX does not require a translated intermediate or TRIONEX container for application execution.

The loader MUST identify formats explicitly, validate headers/sections/lengths, and reject unsupported or malformed inputs. TIR is not an application executable format. Compatibility services MUST NOT claim success unless the program's behavior is preserved.

### 5.4 Memory and RAM

Memory is adaptive (decision Q5, answer C): binary or packed ternary according to hardware, workload and efficiency. This supersedes the earlier "ternary-oriented RAM with translation" wording. On conventional binary RAM, packed ternary is on hold for general memory: it adds conversion cost and saves no capacity (5 trits per byte reaches 99% of the theoretical density, so 40 GB of data still occupies about 40.4 GB). It MAY be enabled per data structure or workload, such as ternary-weight model storage, when a benchmark on the target shows a net benefit. The implementation MUST separate three layers:
1. logical memory values and data structures, which may use B3/U3 representations;
2. physical memory devices and controllers, which expose their actual binary or future ternary capabilities;
3. device/driver/DMA/MMIO interfaces, which retain the hardware-defined layout.

On conventional binary RAM, ternary values are software-encoded in binary storage. Translating instructions does not turn binary DRAM cells into ternary cells. A physical ternary RAM path requires real three-state memory hardware, controller support, error handling, and hardware validation.

### 5.5 Storage and the information-density goal

LEX SHOULD investigate ternary representation and packing as a storage-efficiency strategy. It MUST measure the complete on-disk result, including metadata, alignment, indexes, checksums, framing, conversion, and device behavior.

The design discussion included a 40 GB binary to 25 GB ternary aspiration. This is a research target, not an accepted compression ratio or a guaranteed physical storage saving. A trit carries log2(3) bits of representational information, but conventional binary SSDs/HDDs still store bytes and require an actual packing scheme. LEX MUST publish measured results before making capacity claims.

Existing filesystem and block-device formats MUST remain readable/writable through their required binary interfaces until a versioned ternary-aware format, migration, recovery, and interoperability strategy is separately approved.

### 5.6 GPU and accelerators

GPU representation selection MUST follow actual device capabilities and measured end-to-end performance. Conventional GPU APIs, buffers, shader formats, and command queues remain in their specified binary layouts. Ternary internal computation MAY be used through software or specialized hardware only when semantics and performance are validated.

### 5.7 Networking

Conventional Ethernet, Wi-Fi, IP, TCP, UDP, TLS, and other established interfaces remain binary-compatible. LEX MAY use ternary representations internally for selected algorithms or buffers, but conversion MUST occur at the defined wire/device boundary. A new ternary-native network protocol is not assumed by this specification.

### 5.8 Security and cryptography

Security selection is based on cryptographic strength, peer review, implementation safety, and measured efficiency—not number system. Established binary cryptographic algorithms remain available for interoperability. A ternary-native cryptographic primitive MUST NOT be considered stronger merely because it is ternary; it requires independent cryptanalysis, standardization/peer review, side-channel analysis, and implementation testing before security-critical use.

## 6. Executable loading and conversion safety contract

All executable loaders and representation bridges MUST:
- state source and destination representations and widths;
- preserve signedness, ordering, ownership, and lifetime;
- use checked length and arithmetic calculations;
- reject malformed or out-of-range values;
- never silently truncate, normalize invalid encodings, or reinterpret bytes;
- preserve memory ordering, atomicity, floating-point, exception, and ABI semantics where applicable;
- expose unsupported instructions, executable formats, dependencies, and platform services as explicit diagnostics;
- use only semantics-preserving fallback paths.

Conversion SHOULD be performed at stable boundaries, not repeatedly inside hot loops. Batch conversion MAY be used when measured to reduce overhead.

## 7. Benchmark and evidence policy

Binary, ternary, and hybrid implementations MUST be compared on equivalent workloads and the same target. Benchmarks SHOULD report:
- workload and correctness checks;
- CPU/GPU/memory/storage hardware;
- compiler, flags, and build configuration;
- runtime, throughput, latency, and variance;
- total bytes including overhead;
- conversion cost and peak memory;
- energy per completed task when reliable instrumentation exists.

A path MUST NOT be enabled by default solely because it has fewer instructions, fewer logical digits, or a theoretical density advantage. Benchmark evidence MUST include conversion and compatibility costs.

## 8. Phase 2 Stage A implementation scope

Stage A is the first adaptive execution foundation built on Phase 1. It MUST deliver:
1. a reusable adaptive representation policy library;
2. explicit representation and boundary types;
3. a capability/cost input contract for binary, ternary, and hybrid candidates;
4. conservative selection rules for conventional hardware, network, storage, and cryptographic boundaries;
5. deterministic tests proving that selection never chooses unsupported, incompatible, or unvalidated candidates;
6. integration documentation describing how kernel, compiler, direct executable engine, memory, and drivers can consume the policy.

Stage A MUST NOT claim:
- physical ternary CPU, RAM, GPU, or storage hardware;
- a full OS-wide adaptive scheduler or runtime;
- a binary-to-ternary or ternary-to-binary application translation pipeline;
- TIR as an application executable or a TRIONEX application container;
- automatic conversion of all OS memory;
- proven storage compression or energy savings;
- production cryptography based on unreviewed ternary primitives.

## 9. Decisions intentionally deferred

- Long-term adoption sequence and when/where ternary becomes the default (Q19: deferred for later review).
- Native ternary application executable format details and loader ABI.
- Native ternary language syntax and compiler frontend.
- Direct executable engine architecture, guest ISA scope, and platform compatibility milestones.
- Physical ternary CPU, RAM, GPU, and storage designs.
- New ternary network protocols or filesystem formats.
- Quantitative benchmark thresholds for enabling each ternary path by default.

## 10. Acceptance criteria

The architecture is accepted as implemented only when:
- Stage A policy code compiles and its tests pass;
- no path selects unsupported or unvalidated candidates;
- conventional hardware and wire boundaries preserve binary compatibility;
- ternary and hybrid paths require explicit capability/cost evidence;
- all current Phase 1 limitations remain accurately documented;
- no performance, storage, energy, or security advantage is claimed without reproducible evidence.

This document records the 20-question architecture decisions. It does not certify unimplemented hardware or software capabilities.

## 11. Performance architecture (v2)

### 11.1 Evidence

The Phase 2 benchmark (`ternary/benchmarks`, release build, 20,000 values, one 2-vCPU Xeon, 2026-12-12) measured median times of 13 µs for binary addition, 0.79 ms for a packed-trit round trip (about 60× slower), 1.44 ms for the hybrid path (about 110×) and 1.89 ms for balanced-ternary addition (about 144×). This is a single-host diagnostic and the ternary type is not optimized; it shows that software ternary on a CPU with no ternary instructions cannot match a one-instruction binary add. It does not show that ternary can never win: candidates such as ternary-weight model storage must be measured separately. Known benchmark gaps to fix: compare against a tight binary baseline, include boundary conversions for every path, validate the packed-path checksum against the real result, and add large streaming-memory and frame-time workloads.

At the time of writing no kernel, relibc or driver code uses ternary; only a boot-time probe in `trion-capd` exercises it and no component consumes its selection.

### 11.2 Goal and performance tiers

LEX MUST deliver the best performance each PC's hardware can physically provide and MUST NOT waste what the hardware has. LEX does not control GPU speed, game requirements or publisher anti-cheat/DRM decisions, so it MUST NOT promise that every game runs at 60 FPS on every PC. Claims are per-tier contracts, measured on named reference PCs and published as pass or fail:

| Tier | Typical PC | Proposed contract (to be confirmed by measurement) |
|---|---|---|
| T0 | 2 GB RAM, old integrated graphics | Full desktop; classic and lightweight games without stutter |
| T1 | 4 GB RAM, integrated graphics | Esports and indie titles at a steady 60 FPS with upscaling |
| T2 | 8 GB RAM, mid-range or integrated GPU | Most popular games at 1080p, 60 FPS, medium settings |
| T3 | 16 GB+ RAM, discrete GPU | Full-quality gaming; LEX overhead within a few percent of the best alternative |

Metrics: frame time including the slowest 1% of frames, input latency, free RAM while a game runs, idle RAM. Average FPS alone MUST NOT be used as the success measure. A virtual machine MAY serve as the reference for boot and memory-limit tests (for example 512 MB and 2 GB) but cannot measure GPU or frame-time performance; real hardware is required for T1 to T3 contracts.

### 11.3 Layers

From the hardware up: binary hardware; kernel and drivers (Redox-derived, binary at every hardware boundary); the performance core (hardware profiler selecting a tier profile at boot, compressed RAM, service governor with minimal background services at every tier, frame-time and memory telemetry building on `trion-telemetry`); the game platform (Game Mode scheduling class, frame pacing, built-in upscaler, shader cache, asset streaming, low-latency audio and input); built-in compatibility without virtualization (Win32 and Linux interfaces, DirectX-to-Vulkan mapping, per-game status matrix); applications. A single ISO carries all profiles; the hardware profiler selects the tier and the user selects a role (gaming, workstation, media, server or kiosk, revival).

### 11.4 Graphics gap

The repository today contains an Intel graphics driver (Kaby Lake, Comet Lake, Tiger Lake, Alder Lake-P device IDs), a VESA driver and a virtio GPU driver, and Mesa is configured for software rendering only. There is no AMD or NVIDIA driver and no hardware-accelerated 3D path. Hardware-accelerated graphics is therefore the first blocking item of the performance work. GPU order: Intel, then AMD, then NVIDIA where documentation allows. Any reuse of open driver or translation-layer code MUST pass Phase 8 provenance and license review.

### 11.5 Gates

1. Phase 3 ISO milestone reaches C.
2. Foundation: this specification and the decision log reconciled, benchmark harness corrected, hardware profiler v0, reference PCs and games named, baselines recorded.
3. Real graphics: hardware 3D on Intel, hardware Vulkan, frame-time telemetry; a native Vulkan demo meets its target on one T2 PC.
4. Performance core: compressed RAM, service governor, Game Mode, frame pacer, upscaler; idle RAM and slowest-1% targets met on T1.
5. Game compatibility: Win32 cohort and DirectX-to-Vulkan layer; the first five games meet their tier contracts.
6. Widen: AMD, then NVIDIA, T0 to T3 coverage, role profiles; published tier report on named PCs.

### 11.6 Hard limits

Games that depend on kernel-level anti-cheat are not expected to run, because Phase 4 forbids granting kernel privileges as a compatibility shortcut; each game is judged individually and published in the status matrix. Which games define success is decided as work proceeds.
