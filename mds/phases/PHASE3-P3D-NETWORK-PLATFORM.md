# Phase 3 P3-D — Network platform

**Status:** Initial network-configuration hardening implemented; protocol and security coverage remain open.

## Existing platform

The repository already includes the Redox netstack service, a smoltcp-based TCP/IP stack, Ethernet device drivers and the netcfg scheme. TRION retains the upstream binary network interfaces and wire protocols.

The current netstack dependency enables IPv4 and the TCP, UDP, ICMP and raw socket families. The current configuration surface includes interface address and MAC configuration, route management and an IPv4 DNS nameserver setting.

## Implemented in this branch

- Route parsing now rejects any trailing tokens after the destination and via gateway.
- Regression tests cover a valid route, missing gateway, non-unicast gateway and trailing garbage.
- Existing gateway validation continues to require a unicast address and a gateway reachable through the current route table.

This is a parser correctness/security improvement. It is not a complete network manager.

## Protocol and security gaps

The current Cargo feature set enables proto-ipv4; IPv6 is not yet enabled or verified end-to-end. Do not claim IPv6 support based solely on smoltcp's potential capability.

Still required:

- IPv6 address, route, neighbor-discovery and DNS configuration with end-to-end tests.
- DHCP client integration and lease renewal/recovery behavior.
- TLS integration through a reviewed implementation and certificate validation tests.
- Per-application network permissions and an enforceable policy/firewall integration point.
- Safe credential storage for Wi-Fi and other authenticated networks.
- Wi-Fi driver coverage; current driver inventory must be treated as hardware-dependent.
- Connection diagnostics, timeout/error reporting and network-loss recovery tests.
- Fuzzing and malformed-input tests for configuration writes and protocol-facing parsers.

## Validation commands

~~~sh
cargo test --manifest-path src/base/Cargo.toml -p netstack
cargo fmt --manifest-path src/base/Cargo.toml -- --check
cargo clippy --manifest-path src/base/Cargo.toml -p netstack --all-targets -- -D warnings
~~~

The above commands are required gates; this document does not claim they have passed in CI.
