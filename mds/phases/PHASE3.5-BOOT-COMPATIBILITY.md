# Lex OS — Phase 3.5: Universal Boot and Installation Compatibility

**Status:** Planned / verification in progress. No firmware or platform combination is complete until it has been manually booted and its evidence recorded.  
**Parent milestone:** Phase 3 — Core Platform and Hardware Excellence  
**Related work:** PR #38 (UEFI/QEMU validation), PR #39 (Live and Installer ISO generation)

## 1. Mission

Make the two x86_64 Lex installation media usable across the firmware and storage-controller configurations Lex intends to support:

- Lex Live ISO.
- Lex Installer ISO.
- The system installed by the Installer ISO.

Phase 3.5 is a boot-compatibility and installation-validation milestone. Producing an ISO, passing a host-side test, or reaching one QEMU login prompt does not by itself complete this phase.

The target is reliable boot through both modern UEFI and legacy BIOS, including IDE-attached media and common virtual-machine storage paths. Compatibility must be demonstrated, not inferred from a successful build.

## 2. Verification policy: humans own the final compatibility decision

**CI is not the source of truth for Phase 3.5 compatibility. We will perform and record the required tests ourselves.**

The current automated workflow is useful evidence, but its coverage is narrower than the Phase 3.5 target:

- The existing QEMU harness boots with OVMF (UEFI); it does not establish legacy BIOS compatibility.
- The current QEMU boot path primarily attaches the boot image through NVMe, with a CD-ROM option. It does not prove IDE-controller compatibility.
- A serial-console parser can miss a successful or partially successful boot when output differs, stalls, or is not exposed on the expected console.
- A CI timeout is a failed automated observation, not conclusive proof that the ISO cannot boot.
- Conversely, an artifact existing or a QEMU process starting is not proof that the OS booted successfully.

Therefore:

1. Do not mark Phase 3.5 complete solely because CI is green.
2. Do not declare an image broken solely because the current CI parser times out. Reproduce it manually and inspect the complete logs and VM state.
3. Keep CI results, manual results, and unresolved disagreements separate.
4. Never convert a timeout, missing log marker, or skipped test into a pass.
5. A manual pass must identify the exact artifact by SHA-256 and record the environment and observed result.
6. CI improvements may be made where reliable, but Phase 3.5 must not be blocked on CI learning to recognize every supported environment.

## 3. Required compatibility matrix

Test both generated ISOs independently. Do not assume that a Live ISO result proves the Installer ISO behaves identically.

| Firmware / boot mode | Media / controller path | Live ISO | Installer ISO |
|---|---|---:|---:|
| UEFI | IDE | Required | Required |
| UEFI | SATA/AHCI | Required | Required |
| UEFI | NVMe | Required | Required |
| Legacy BIOS | IDE | Required | Required |
| Legacy BIOS | SATA, where supported by the VM/firmware | Required | Required |
| Legacy BIOS | USB/removable-media path | Required where supported | Required where supported |

At minimum, execute the matrix in a reproducible virtual-machine environment. Also test on physical x86_64 hardware where available. Record unsupported combinations explicitly; do not mark them passed by assumption.

### Suggested test environments

Use available environments rather than making any single hypervisor a hard dependency:

- VMware, including the user's UEFI VM configuration.
- QEMU/OVMF for UEFI and QEMU SeaBIOS for legacy BIOS.
- VirtualBox or another independent VM implementation where available.
- Physical UEFI hardware and legacy-BIOS-capable hardware where available.

The environment list is a test plan, not a claim that all listed environments are already validated.

## 4. Boot-stage acceptance criteria

For each test, observe the actual guest rather than relying only on process exit status.

1. **Firmware handoff:** firmware detects and launches the Lex bootloader; no fallback to a firmware shell or “no bootable device” screen.
2. **Bootloader:** the Lex/Redox bootloader loads and its mode selector can be operated or safely defaulted.
3. **Kernel:** the kernel starts without panic, exception loop, reset, or unexplained hang.
4. **Userspace:** bootstrap/initfs starts and proceeds into the userspace environment.
5. **Operational state:** the expected console/login or graphical desktop becomes usable. A boot banner alone is insufficient.
6. **Stability:** leave the system running long enough to catch delayed crashes, repeated resets, or stalled initialization; record the observation period.
7. **Reboot:** perform a controlled reboot and confirm that the same boot path remains usable.

For graphical profiles, verify the display and input path as well as serial/debug output. If serial login works but the graphical session is unavailable, record a partial result, not a full desktop pass.

## 5. Installer and installed-system validation

Booting the Installer ISO is only the first half of installer validation.

- Confirm that the installer UI launches and accepts keyboard/mouse input.
- Attach a disposable blank target disk; never use a user's real disk for destructive testing.
- Confirm that the target disk is detected with the selected controller type.
- Complete an installation to the disposable disk.
- Confirm that the installer reports success and that the expected boot files/system layout exist.
- Detach the ISO and boot the installed disk independently.
- Test the installed system under UEFI and legacy BIOS where the installation layout claims support.
- Verify that the installed system reaches an operational state.
- Record partitioning, boot-entry, filesystem, and recovery failures separately.

The current CI test that attaches a blank target disk is not an end-to-end installation test. It does not replace these manual installation steps.

## 6. Memory, filesystem and bootloader robustness

The boot path must not depend on a fragile large contiguous allocation when loading the Live filesystem or other large boot payloads.

Investigate and validate:

- Loading the approximately 381 MiB Live filesystem without assuming a single large physically contiguous allocation.
- Page-backed or chunked loading where appropriate to the existing boot architecture.
- Correct memory-map handling, including E820 data on legacy x86 boot paths.
- Heap and allocator initialization before large filesystem loads.
- Checked arithmetic for sizes, offsets, alignment and address ranges.
- Clear, recoverable diagnostics when memory is insufficient; no null-pointer assertion, unexplained triple fault, or silent hang.
- Behavior under constrained guest memory as well as the normal 4 GiB test configuration.

A proposed allocator or loader change is not complete until it is tested through an actual boot of the resulting image. Do not introduce a new memory-management design merely to satisfy a speculative test; first isolate the failure and document the existing bootloader/kernel constraints.

## 7. Known issues and investigation leads

These are leads to reproduce and resolve, not statements that every current build still exhibits the issue:

- A legacy-BIOS boot attempt previously reached an allocation assertion (assertion failed: !ptr.is_null()) while loading the large Live filesystem.
- The bootloader/QEMU interaction has required explicit Enter-key delivery through the QEMU monitor; input timing and monitor framing have been sources of false timeouts.
- A UEFI QEMU run has timed out in CI even though the user reported that the generated PR #39 ISO boots successfully in a manual environment. The exact manual environment, artifact digest and boot-stage evidence must be captured in the test record.
- IDE and SATA attachment have been problematic in prior VMware experiments. Retest the exact current artifacts and record the controller model and firmware mode rather than carrying forward an assumption.
- Distinguish firmware failure, bootloader menu/input failure, kernel failure, userspace failure, graphics failure and CI log-recognition failure. They require different fixes.

## 8. Manual test procedure and evidence

For every matrix row:

1. Download the exact Live or Installer ISO artifact from the build run.
2. Verify its SHA-256 against the run's checksum file.
3. Create a clean VM or prepare a disposable physical test device.
4. Set firmware mode explicitly (UEFI or legacy BIOS).
5. Set the storage controller explicitly (IDE, SATA/AHCI, NVMe, or removable media as applicable).
6. Attach only the intended boot image; for installer tests, add a separate disposable target disk.
7. Boot and observe firmware, bootloader, kernel, userspace and operational state.
8. For a failure, preserve screenshots, complete serial/debug logs, VM configuration and the last visible stage.
9. For a pass, record the exact artifact digest, environment and evidence. Repeat once from a cold start where practical.

Use this record for each test:

| Field | Required evidence |
|---|---|
| Date / tester | Date and person performing the test |
| Artifact | Live ISO, Installer ISO, or installed disk image |
| Source | Git commit and workflow run URL/ID |
| SHA-256 | Exact artifact digest |
| Host | Host OS and hardware, if relevant |
| VM / device | VMware, QEMU, VirtualBox, or physical model |
| Firmware | UEFI or legacy BIOS; firmware version if known |
| Controller | IDE, SATA/AHCI, NVMe, USB/removable |
| Resources | Guest RAM and CPU allocation |
| Boot stages | Firmware, bootloader, kernel, userspace, operational |
| Result | PASS, PARTIAL, FAIL, or NOT TESTED |
| Evidence | Screenshot/log path or artifact link |
| Notes | Error, workaround, duration, reboot result |

A PASS applies only to the exact artifact and configuration recorded. A changed ISO must be retested.

## 9. Failure triage

Classify each failure before changing code:

- **Media/build:** ISO missing, malformed, unreadable or checksum mismatch.
- **Firmware discovery:** no boot entry, wrong boot mode, firmware shell, or unsupported boot format.
- **Bootloader:** loader not found, menu/input issue, wrong mode selected, or payload load failure.
- **Memory map / allocator:** invalid map, insufficient heap, allocation assertion, address overflow or fragmentation.
- **Kernel:** panic, exception, triple fault, reset or early hang.
- **Userspace:** bootstrap/initfs failure, service crash or no operational prompt.
- **Graphics/input:** kernel and userspace run, but display or input is unusable.
- **Installer:** target disk discovery, partitioning, filesystem creation, installation, or installed-disk boot failure.
- **CI observability:** guest appears operational but automated log detection fails or times out.

Fix the root cause when the OS or image is at fault. Fix the harness when it is mis-observing a valid boot. If both are faulty, track both independently.

## 10. Phase 3.5 exit criteria

Phase 3.5 may be marked complete only when all of the following are true:

- [ ] Both Live and Installer ISOs are identified by immutable build run and SHA-256.
- [ ] Both ISOs pass UEFI boot through the required supported controller paths.
- [ ] Both ISOs pass legacy BIOS boot through the required supported controller paths.
- [ ] IDE boot compatibility is demonstrated, not inferred from NVMe or CD-ROM tests.
- [ ] SATA/AHCI and NVMe paths are tested and their support status is documented.
- [ ] Both ISOs reach an operational environment, not merely a bootloader or kernel banner.
- [ ] Installer UI and input work.
- [ ] Installation to a disposable target disk completes.
- [ ] The installed disk boots independently in each firmware mode claimed as supported.
- [ ] Large filesystem loading and memory-map handling are validated, including constrained-memory tests.
- [ ] No unexplained panic, allocation assertion, reset, boot loop or hang remains in a claimed-supported configuration.
- [ ] Cold boot and controlled reboot results are recorded.
- [ ] Manual evidence is complete and reviewed.
- [ ] CI disagreements are classified as a real boot failure or a CI observability issue; neither is silently ignored.
- [ ] Unsupported configurations and known limitations are explicitly listed.

## 11. Scope boundaries

Phase 3.5 does not claim:

- Support for every x86_64 motherboard, firmware implementation, controller or physical device.
- ARM or RISC-V boot support.
- A new kernel or replacement bootloader.
- Full driver coverage or hardware certification.
- Successful end-to-end installation merely because the Installer ISO boots.
- Universal compatibility based only on QEMU or a single VMware configuration.

The supported hardware/VM matrix must be evidence-based and versioned as compatibility expands.

## 12. Final status reporting

Report the milestone using three distinct states:

- **Implemented:** relevant boot, loader, memory, installer or diagnostic changes are present.
- **Manually verified:** the exact artifact passed the recorded test configuration.
- **CI observed:** automation recognized the expected result.

These states must never be conflated. Phase 3.5 completion is based on the documented manual compatibility matrix and its acceptance criteria; CI is supporting evidence and a regression aid, not the final authority.
