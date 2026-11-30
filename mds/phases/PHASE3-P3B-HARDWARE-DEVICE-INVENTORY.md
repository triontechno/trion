# Phase 3 P3-B — Hardware and device interface inventory

**Status:** Initial inventory-report hardening implemented; no new driver implementation or hardware validation is claimed.  
**Repository baseline:** `main` at `617e544e637b8e6dc125674370c19fd30ab5b466` (2026-11-26)

## 1. Existing integration points found

| Component | Repository path | Verified responsibility | Boundary / limitation |
|---|---|---|---|
| Redox hardware manager service | `src/base/init.initfs.d/40_hwd.service` | Starts the existing `hwd` service; passes RSDP address/size environment values | The service unit alone does not prove discovery succeeded on a booted target |
| PCI initfs spawner | Referenced by `40_drivers.target` and Phase 2 Stage E/J docs | Starts the existing PCI discovery/spawn path | Inventory counts are not a driver-compatibility report |
| TRION capability daemon | `src/base/trion-capd/src/main.rs` | Publishes target capabilities, adaptive runtime policy and read-only hardware evidence through `/scheme/trion` | It is an observer/reporting service, not a hardware manager or driver authority |
| Hardware evidence endpoints | `/scheme/trion/hardware-evidence` | Reports whether `/scheme/pci` and `/scheme/acpi/symbols` are available and how many entries they expose | Does not probe optional device capabilities or prove that a device driver is functional |
| Initfs driver target | `40_drivers.target` | Orders hardware manager, PCI spawner and TRION capability services | Uses weak dependencies so optional discovery does not prevent rootfs startup |
| Root filesystem service | `50_rootfs.service` | Follows the drivers target and mounts the system root | A successful dependency transition is not equivalent to full hardware readiness |

## 2. Source-backed behavior

The current `trion-capd` implementation:

- Reads `/scheme/pci` and `/scheme/acpi/symbols` using read-only directory enumeration.
- Waits for those schemes using a bounded retry helper (50 attempts, 100 ms delay).
- Distinguishes an unavailable scheme from an available but empty scheme.
- Reports scheme availability separately from inventory completeness; a directory that opens but produces an entry-enumeration error is not reported as missing or as a complete count.
- Publishes these explicit fields under `TRION-HARDWARE-EVIDENCE 3`.
- Reports ACPI/DeviceTree backend discovery as delegated to `hwd`.
- Explicitly reports optional device capabilities as not probed and native ternary hardware as unverified.
- Registers the capability report through the existing synchronous Redox scheme interface; no new kernel syscall is introduced by this service.

The existing architecture documents state that MMIO register layouts, DMA descriptors, driver ABIs and device-facing structures remain binary. Applications do not receive direct MMIO or DMA authority through the TRION capability-report service.

## 3. P3-B design constraints

The first device-contract revision should be an additive user-space schema over existing Redox device/scheme interfaces. It must not replace `hwd`, the PCI spawner, Redox driver ABIs or kernel device authority.

A proposed inventory record should contain:

- Stable inventory identifier (derived from the upstream device identity; never a guessed name).
- Device class and bus/source, each explicitly marked known or unknown.
- Vendor/device/subsystem identifiers where the upstream interface exposes them.
- Current lifecycle observation: discovered, driver-bound, ready, unavailable, failed or unknown.
- Capability set with provenance and verification state; absent evidence means unknown, not unsupported.
- Driver identity/version/trust metadata only when supplied by an enforceable source.
- Parent/child relationship and resource references only when the source interface exposes them.
- Observation timestamp and schema version.

No record may imply that a device is usable merely because a PCI/ACPI directory entry exists.

## 4. Lifecycle model to validate against upstream behavior

The following states are a proposed reporting vocabulary, not a claim that the current Redox manager implements every transition:

`unknown → discovered → driver-bound → ready`

Failure/removal paths:

- `discovered → unavailable` when the backing scheme or resource cannot be accessed.
- `driver-bound → failed` when initialization reports a failure.
- `ready → failed` on a reported runtime failure.
- `discovered|driver-bound|ready|failed → removed` only when an authoritative removal event exists.

Do not synthesize hot-plug, reset, suspend/resume or driver-signature guarantees before confirming the corresponding upstream interfaces and events.

## 5. Proposed API and security boundary

- Read-only inventory first; management actions are out of scope for the initial schema.
- Device operations remain mediated by existing trusted drivers and Redox schemes.
- MMIO/DMA mappings remain privileged and must not be granted to ordinary applications through inventory metadata.
- Capability grants must be explicit, least-privilege, revocable where supported, and auditable.
- Unknown device features remain unavailable to adaptive policy until independently verified.
- Native ternary hardware is an optional future capability only; ordinary PCI/ACPI/MMIO/DMA structures remain binary.

## 6. Required next source audit

Before implementing a manager or driver contract, inspect the actual upstream interfaces and source for:

1. `hwd` ACPI/DeviceTree discovery and publication semantics.
2. PCI scheme entry format and PCI spawner binding/error reporting.
3. Device scheme conventions for block, network, graphics, input and USB.
4. Driver process lifecycle and permission/resource handoff.
5. Hot-plug and power-management event support on each reference architecture.

Record exact source paths, structs, scheme names, and testable behaviors. If upstream does not expose an event or guarantee, mark it unsupported/unknown rather than emulating it.

## 7. Validation plan

- Unit-test inventory parsing with missing, empty, malformed and partially populated schemes.
- Test that an empty-but-registered scheme differs from an unavailable scheme.
- Test that unknown capabilities never become positive capability claims.
- Test lifecycle transitions only from authoritative source events.
- Preserve the existing TRION capability schema compatibility or version it explicitly.
- After the canonical image build is restored, boot reference targets and compare reported inventory with actual device/driver behavior.

**Not claimed:** new device drivers, hot-plug implementation, signed-driver enforcement, MMIO/DMA implementation, QEMU boot success, physical ternary hardware, or validated device compatibility.
