# Phase 3 P3-C — Storage and filesystem reliability

**Status:** Initial storage-safety fixes implemented; broader storage integration and fault testing remain open.

## Implemented in this branch

### Live-disk mapping safety

- The live-disk service maps physical memory with PROT_READ; its source now constructs an immutable Rust slice instead of creating a mutable slice over read-only memory.
- Disk block-to-byte conversion uses checked integer conversion, multiplication and addition before accessing the backing mapping.
- Read and write requests that exceed the mapped disk are rejected with EINVAL.
- Page-alignment arithmetic checks overflow rather than relying on a potentially panicking next_multiple_of call.
- Focused unit tests cover exact-end access, out-of-range access, arithmetic overflow and zero-length access at the end of the device.

These changes harden the live-disk overlay path. They do not establish crash consistency for physical disks or guarantee atomic writes.

## Existing storage architecture

The repository already contains Redox block-device drivers and the shared driver-block scheme layer, plus the live-disk overlay service. These remain the authoritative device and block interfaces. This phase does not replace their ABIs or introduce a parallel storage manager.

## Remaining P3-C gates

- Audit all block-device drivers for request bounds, partial-block behavior and error propagation.
- Verify partition-table parsing and partition offset/size arithmetic against malformed media fixtures.
- Define mount ownership, namespace exposure and removable-media attach/detach policy against actual service-manager behavior.
- Add fault-injection coverage for interrupted writes and overlay allocation failures.
- Establish filesystem-specific crash-consistency guarantees; do not describe ordinary fsync as a transaction unless the filesystem provides that guarantee.
- Review encryption/key-management providers before selecting an implementation.
- Add image/QEMU tests when the canonical Redox image path is working.

## Validation commands

~~~sh
cargo test --manifest-path src/base/Cargo.toml -p lived
cargo test --manifest-path src/base/Cargo.toml -p driver-block
cargo fmt --manifest-path src/base/Cargo.toml -- --check
cargo clippy --manifest-path src/base/Cargo.toml -p lived -p driver-block --all-targets -- -D warnings
~~~

The above commands are required gates; this document does not claim they have passed in CI.
