//! LEX adaptive platform capability service.
//!
//! Publishes three read-only text reports under `/scheme/trion`:
//!
//! - `capabilities`      target facts (`TRION-CAPABILITIES 3`)
//! - `runtime-policy`    measured adaptive-runtime selection (`TRION-ADAPTIVE-POLICY 1`)
//! - `hardware-evidence` scheme inventories (`TRION-HARDWARE-EVIDENCE 3`)
//!
//! `trion-cap-check` validates them during boot, so the key names and schema
//! headers below are a contract with that crate.

use std::time::Duration;

use redox_scheme::scheme::register_sync_scheme;
use redox_scheme::Socket;
use scheme_utils::Blocking;
use trion_platform::{AdaptiveProbeReport, CapabilityReport};

mod scheme;

/// Iterations of the adaptive integer workload (the probe caps this at 100 000).
const PROBE_ITERATIONS: usize = 16_384;
/// Bounded settling window for the hardware manager and PCI spawner.
const INVENTORY_ATTEMPTS: usize = 50;
const INVENTORY_RETRY_DELAY: Duration = Duration::from_millis(100);
/// Scheme requests are queued up to this depth per read.
const REQUEST_QUEUE_DEPTH: usize = 16;

fn main() {
    daemon::Daemon::new(run);
}

/// Log the reason and exit with a failure status.
///
/// initfs binaries are built with `panic = abort`, so a panic here would surface as an
/// invalid-opcode exception and register dump instead of a readable message.
fn fail(message: &str) -> ! {
    log::error!("trion-capd: {message}");
    eprintln!("trion-capd: {message}");
    std::process::exit(1);
}

fn run(daemon: daemon::Daemon) -> ! {
    common::setup_logging(
        "misc",
        "trion",
        "trion-capd",
        common::output_level(),
        common::file_level(),
    );

    let capabilities = CapabilityReport::for_build_target().to_report_text();

    let runtime_policy = match trion_platform::run_adaptive_integer_probe(PROBE_ITERATIONS) {
        Ok(probe) => runtime_policy_text(&probe),
        Err(reason) => fail(&format!(
            "adaptive workload failed semantic validation: {reason}"
        )),
    };

    // hwd owns ACPI/DeviceTree backend discovery. These read-only directory inventories
    // record what its published schemes expose; they do not claim that optional device
    // capabilities have been probed.
    let pci = inventory_with_retry(
        || probe_directory("/scheme/pci"),
        INVENTORY_ATTEMPTS,
        INVENTORY_RETRY_DELAY,
    );
    let acpi = inventory_with_retry(
        || probe_directory("/scheme/acpi/symbols"),
        INVENTORY_ATTEMPTS,
        INVENTORY_RETRY_DELAY,
    );
    let hardware_evidence = hardware_evidence_text(&pci, &acpi);

    let mut capability_scheme =
        scheme::CapabilityScheme::new(capabilities, runtime_policy, hardware_evidence);

    // The request loop below (`process_requests_blocking`) sleeps in read_requests() and
    // treats "no request pending" as a bug, so it needs a BLOCKING socket. A socket from
    // `Socket::nonblock()` belongs to readiness-based daemons that wait on an event queue;
    // pairing it with this loop aborts the daemon on its first empty read, right after it
    // reported ready, and the scheme then vanishes. Same sequence as pcid.
    let socket = Socket::create()
        .unwrap_or_else(|err| fail(&format!("cannot create scheme socket: {err:?}")));
    let handler = Blocking::new(Box::new(socket), REQUEST_QUEUE_DEPTH);

    if let Err(err) = register_sync_scheme(handler.socket(), "trion", &mut capability_scheme) {
        fail(&format!("cannot register the trion scheme: {err:?}"));
    }
    log::info!("capability scheme registered at /scheme/trion");
    daemon.ready();

    if let Err(err) = libredox::call::setrens(0, 0) {
        fail(&format!("cannot enter the null namespace: {err:?}"));
    }

    handler
        .process_requests_blocking(capability_scheme)
        .unwrap_or_else(|err| fail(&format!("scheme request loop failed: {err:?}")))
}

fn runtime_policy_text(probe: &AdaptiveProbeReport) -> String {
    format!(
        "TRION-ADAPTIVE-POLICY 1\nworkload=integer-roundtrip\niterations={}\nsamples={}\nbinary_cost_ns={}\nternary_cost_ns={}\nchecksum={}\nselected={:?}\nselection_reason={:?}\n",
        probe.iterations,
        probe.samples,
        probe.binary_cost_ns,
        probe.ternary_cost_ns,
        probe.checksum,
        probe.selection.representation,
        probe.selection.reason,
    )
}

/// Outcome of one look at a scheme directory.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Probe {
    /// The scheme answered at all (it is registered).
    scheme_available: bool,
    /// Entry count when every entry was enumerated; `None` when missing or partial.
    entries: Option<usize>,
}

/// Result of a bounded inventory of one scheme directory.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Inventory {
    available: bool,
    complete: bool,
    entries: usize,
    attempts: usize,
}

/// Probe until the directory is fully enumerated or the attempts run out.
///
/// A registered but empty scheme is complete with zero entries, which is distinct from a
/// scheme that never appeared or that could only be enumerated partially.
fn inventory_with_retry(
    mut probe: impl FnMut() -> Probe,
    max_attempts: usize,
    retry_delay: Duration,
) -> Inventory {
    let mut available = false;
    for attempt in 1..=max_attempts {
        let seen = probe();
        available |= seen.scheme_available;
        if let Some(entries) = seen.entries {
            return Inventory {
                available: true,
                complete: true,
                entries,
                attempts: attempt,
            };
        }
        if attempt < max_attempts {
            std::thread::sleep(retry_delay);
        }
    }
    Inventory {
        available,
        complete: false,
        entries: 0,
        attempts: max_attempts,
    }
}

/// Count a fully enumerated directory. Any per-entry I/O error makes the inventory
/// incomplete (`None`) instead of silently under-reporting devices.
fn count_entries<T>(mut entries: impl Iterator<Item = std::io::Result<T>>) -> Option<usize> {
    entries
        .try_fold(0usize, |count, entry| entry.map(|_| count + 1))
        .ok()
}

fn probe_directory(path: &str) -> Probe {
    match std::fs::read_dir(path) {
        Ok(entries) => Probe {
            scheme_available: true,
            entries: count_entries(entries),
        },
        Err(_) => Probe {
            scheme_available: false,
            entries: None,
        },
    }
}

fn hardware_evidence_text(pci: &Inventory, acpi: &Inventory) -> String {
    format!(
        "TRION-HARDWARE-EVIDENCE 3\npci_scheme_available={}\npci_inventory_complete={}\npci_function_entries={}\npci_inventory_attempts={}\nacpi_symbols_available={}\nacpi_inventory_complete={}\nacpi_symbol_entries={}\nacpi_inventory_attempts={}\nacpi_device_tree_discovery=delegated_to_hwd\noptional_device_capabilities=not_probed\nnative_ternary_hardware=unverified\n",
        pci.available,
        pci.complete,
        pci.entries,
        pci.attempts,
        acpi.available,
        acpi.complete,
        acpi.entries,
        acpi.attempts,
    )
}

#[cfg(test)]
mod tests {
    use std::io::{Error, ErrorKind};

    use super::*;

    fn found(entries: usize) -> Probe {
        Probe {
            scheme_available: true,
            entries: Some(entries),
        }
    }

    const ABSENT: Probe = Probe {
        scheme_available: false,
        entries: None,
    };

    #[test]
    fn inventory_waits_for_registration_and_returns_the_enumerated_count() {
        let mut attempts = 0;
        let result = inventory_with_retry(
            || {
                attempts += 1;
                if attempts >= 3 {
                    found(7)
                } else {
                    ABSENT
                }
            },
            5,
            Duration::ZERO,
        );
        assert_eq!(
            result,
            Inventory {
                available: true,
                complete: true,
                entries: 7,
                attempts: 3
            }
        );
        assert_eq!(attempts, 3);
    }

    #[test]
    fn inventory_reports_unavailable_after_bounded_retries() {
        let mut attempts = 0;
        let result = inventory_with_retry(
            || {
                attempts += 1;
                ABSENT
            },
            4,
            Duration::ZERO,
        );
        assert_eq!(
            result,
            Inventory {
                available: false,
                complete: false,
                entries: 0,
                attempts: 4
            }
        );
        assert_eq!(attempts, 4);
    }

    #[test]
    fn inventory_accepts_an_empty_but_registered_scheme() {
        let result = inventory_with_retry(|| found(0), 3, Duration::ZERO);
        assert_eq!(
            result,
            Inventory {
                available: true,
                complete: true,
                entries: 0,
                attempts: 1
            }
        );
    }

    #[test]
    fn inventory_distinguishes_partial_enumeration_from_a_missing_scheme() {
        let partial = Probe {
            scheme_available: true,
            entries: None,
        };
        let result = inventory_with_retry(|| partial, 2, Duration::ZERO);
        assert_eq!(
            result,
            Inventory {
                available: true,
                complete: false,
                entries: 0,
                attempts: 2
            }
        );
    }

    #[test]
    fn count_entries_rejects_partial_enumeration() {
        let entries = vec![
            Ok(()),
            Err(Error::new(ErrorKind::PermissionDenied, "injected failure")),
            Ok(()),
        ];
        assert_eq!(count_entries(entries.into_iter()), None);
    }

    #[test]
    fn count_entries_counts_every_successful_entry() {
        let entries = vec![Ok(1), Ok(2), Ok(3)];
        assert_eq!(count_entries(entries.into_iter()), Some(3));
    }

    #[test]
    fn missing_directory_probes_as_unavailable() {
        assert_eq!(probe_directory("/nonexistent/trion-capd-test"), ABSENT);
    }

    #[test]
    fn hardware_evidence_carries_every_key_the_boot_check_requires() {
        let present = Inventory {
            available: true,
            complete: true,
            entries: 4,
            attempts: 1,
        };
        let missing = Inventory {
            available: false,
            complete: false,
            entries: 0,
            attempts: INVENTORY_ATTEMPTS,
        };
        let text = hardware_evidence_text(&present, &missing);
        assert!(text.starts_with("TRION-HARDWARE-EVIDENCE 3\n"));
        for line in [
            "pci_scheme_available=true",
            "pci_inventory_complete=true",
            "pci_function_entries=4",
            "pci_inventory_attempts=1",
            "acpi_symbols_available=false",
            "acpi_inventory_complete=false",
            "acpi_symbol_entries=0",
            "acpi_inventory_attempts=50",
            "optional_device_capabilities=not_probed",
            "native_ternary_hardware=unverified",
        ] {
            assert!(
                text.lines().any(|l| l == line),
                "missing {line:?} in {text}"
            );
        }
    }

    #[test]
    fn runtime_policy_carries_every_key_the_boot_check_requires() {
        let probe = trion_platform::run_adaptive_integer_probe(64).expect("probe must validate");
        let text = runtime_policy_text(&probe);
        assert!(text.starts_with("TRION-ADAPTIVE-POLICY 1\n"));
        for key in [
            "samples=5",
            "iterations=64",
            "binary_cost_ns=",
            "ternary_cost_ns=",
            "checksum=",
            "selected=",
        ] {
            assert!(
                text.lines().any(|l| l.starts_with(key)),
                "missing {key:?} in {text}"
            );
        }
    }

    #[test]
    fn capability_report_header_matches_the_boot_check() {
        let text = CapabilityReport::for_build_target().to_report_text();
        assert!(text.starts_with("TRION-CAPABILITIES 3\n"));
        assert!(text.lines().any(|l| l == "native_ternary_hardware=false"));
        assert!(text.lines().any(|l| l == "binary_external_boundaries=true"));
    }
}
