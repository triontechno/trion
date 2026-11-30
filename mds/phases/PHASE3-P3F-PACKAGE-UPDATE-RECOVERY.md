# P3-F — Package, Update and Recovery Foundation

**Status:** Y — existing signed-package/dependency/transaction foundations audited and package-state metadata replacement hardened; whole-system update and recovery integration remain open.

## Existing implementation reused

TRION will extend the existing Redox packaging stack rather than fork or replace it:
- `src/pkgutils/pkg-lib` provides package metadata, repository configuration, dependency state and package selection.
- `RepoManager` loads repository public-key files (`id_ed25519.pub.toml`) and associates repositories with public keys.
- `PkgarBackend` constructs package files with the repository public key before reading entries, stages file operations through `pkgar::Transaction`, and exposes commit/abort flows.
- Package state tracks dependencies, dependents, protected packages and installed repository keys.
- Install, uninstall and upgrade are already represented by the package backend.

## Important limits found in the audit

Package-state metadata is now written through a same-directory temporary file, flushed, and atomically renamed (PR #37). This protects the metadata file from partial writes; it does not make package payloads plus metadata a single crash-atomic transaction.\n\nThe current implementation is not yet a complete TRION update/recovery system:
1. Package-level transaction commit/abort is not the same as crash-atomic whole-system upgrade.
2. The OS boot path does not yet demonstrate A/B slots, a known-good boot marker, or automatic fallback after a failed update.
3. No complete offline recovery environment/import-and-restore workflow is demonstrated.
4. Interrupted power-loss behavior across package files, package metadata and boot configuration needs explicit fault testing.
5. Repository key rotation, revocation, rollback protection and trust-root provisioning need a documented policy.
6. Dependency conflict behavior and package removal/upgrade ordering need end-to-end tests on a generated image.

## Next gates

1. Preserve the upstream `pkgar` signature-verification path; do not add a parallel signature format.
2. Add repository trust-root, key rotation, revocation and rollback policy tests.
3. Exercise dependency resolution and package conflicts with integration fixtures.
4. Verify package transaction abort after injected failures at each commit boundary.
5. Design atomic OS update using only boot/storage mechanisms actually supported by the selected Redox target.
6. Add known-good boot selection and interrupted-update recovery.
7. Build and test an offline recovery/import path that preserves user data.
8. Verify all update and recovery flows on a generated image and QEMU/reference hardware.

## Acceptance criteria

- Invalid signatures, unknown keys, tampered payloads and revoked keys fail closed.
- Dependency conflicts are detected before destructive mutation.
- Interrupted package transactions restore a consistent package state.
- An interrupted OS update boots the previous known-good system without corrupting user data.
- Offline recovery can verify and import a trusted package/update set.
- No network account, ads, sponsored repository results or forced bundle is required.
