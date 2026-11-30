# P3-G — Resource Management and Performance Foundation

**Status:** Y — comparative benchmark infrastructure, telemetry contracts and a live CPU collector exist; other collectors, target baselines and regression gates remain open.

## Existing implementation reused

The Phase 2 benchmark harness at `ternary/benchmarks` already compares equivalent deterministic workloads across:
- conventional binary accumulation;
- balanced-ternary accumulation;
- hybrid ternary-internal processing with explicit binary-boundary conversion;
- packed-trit round-trip processing.

It checks semantic result equality and records seven raw timing samples, medians, host architecture/OS/CPU, pointer width, Rust compiler metadata and storage-size comparisons. It reports diagnostic results only and does not claim a universal ternary advantage.

## New telemetry contract

The `trion-telemetry` crate adds:
- optional CPU, memory, storage-I/O, network-I/O, temperature and power measurements;
- validation for utilization ranges and memory accounting;
- resource-budget evaluation that only evaluates metrics actually supplied;
- bounded rolling sample windows;
- JSON schema round-trip tests.

The Redox collector reads aggregate CPU counters from `/scheme/sys/stat` and is exposed at `/scheme/trion/telemetry` (PR #37). CPU utilization is unavailable until two valid samples exist. Missing memory, storage, network, thermal and power metrics remain unavailable (`null`); they are never fabricated as zero or inferred from a different device.

## Not yet implemented or verified

1. CPU counters are collected from the running kernel; memory, storage, network, thermal and power collectors are not yet implemented.
2. No service manager currently enforces per-service resource budgets.
3. No complete memory-pressure signal/reclaim policy is integrated.
4. No reference-device baseline set or stable regression thresholds exist.
5. Existing benchmark measurements have not been produced and retained for declared reference hardware in this increment.
6. The benchmark suite does not replace boot, idle, app-launch, filesystem, network, battery or gaming-latency measurements.

## Next gates

1. Add capability-aware collectors using existing Redox interfaces and report unsupported metrics explicitly.
2. Integrate memory-pressure observation with the actual memory manager/reclaim path; do not simulate reclaim in userspace.
3. Define service budgets and enforce them through supported process/resource controls.
4. Extend benchmarks to boot, idle, launch, filesystem and network workloads.
5. Capture reproducible baselines on each declared reference profile with raw samples and toolchain metadata.
6. Establish regression thresholds only after repeated measurements establish noise bounds.
7. Feed measured target capability/cost evidence into the adaptive binary/ternary selector, including conversion and memory costs.

## Acceptance criteria

- Every metric identifies its source, unit, timestamp domain and availability.
- Unsupported sensors remain explicitly unavailable.
- Budget enforcement is observable and cannot silently terminate critical system services.
- Binary, ternary and hybrid paths return identical semantic results for equivalent workloads.
- Ternary selection is enabled only when correctness and total-cost evidence justify it.
- Reference baselines are reproducible and regression thresholds account for measurement noise.
