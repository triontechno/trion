use redox_scheme::scheme::register_sync_scheme;
use redox_scheme::Socket;
use scheme_utils::Blocking;

mod scheme;

fn main() {
    daemon::Daemon::new(daemon);
}

fn pci_inventory_with_retry(
    mut probe: impl FnMut() -> (bool, Option<usize>),
    max_attempts: usize,
    retry_delay: std::time::Duration,
) -> (bool, bool, usize, usize) {
    let mut scheme_available = false;
    for attempt in 1..=max_attempts {
        let (available, entries) = probe();
        scheme_available |= available;
        if let Some(entries) = entries {
            return (true, true, entries, attempt);
        }
        if attempt < max_attempts {
            std::thread::sleep(retry_delay);
        }
    }
    (scheme_available, false, 0, max_attempts)
}

fn daemon(daemon: daemon::Daemon) -> ! {
    common::setup_logging(
        "misc",
        "trion",
        "trion-capd",
        common::output_level(),
        common::file_level(),
    );

    let capability_report = trion_platform::CapabilityReport::for_build_target().to_report_text();
    let adaptive_probe = trion_platform::run_adaptive_integer_probe(16_384)
        .expect("trion-capd: adaptive workload failed semantic validation");
    let runtime_policy = format!(
        "TRION-ADAPTIVE-POLICY 1\nworkload=integer-roundtrip\niterations={}\nsamples={}\nbinary_cost_ns={}\nternary_cost_ns={}\nchecksum={}\nselected={:?}\nselection_reason={:?}\n",
        adaptive_probe.iterations,
        adaptive_probe.samples,
        adaptive_probe.binary_cost_ns,
        adaptive_probe.ternary_cost_ns,
        adaptive_probe.checksum,
        adaptive_probe.selection.representation,
        adaptive_probe.selection.reason,
    );

    // hwd owns ACPI/DeviceTree backend discovery. These read-only directory
    // inventories record what its published schemes expose; they do not claim
    // that optional device capabilities have been probed.
    // Give the hardware manager and PCI spawner a bounded settling window.
    // A registered but empty scheme is distinct from an unavailable scheme.
    let (
        pci_scheme_available,
        pci_inventory_complete,
        pci_function_entries,
        pci_inventory_attempts,
    ) =
        pci_inventory_with_retry(
            || inventory("/scheme/pci"),
            50,
            std::time::Duration::from_millis(100),
        );
    let (
        acpi_symbols_available,
        acpi_inventory_complete,
        acpi_symbol_entries,
        acpi_inventory_attempts,
    ) =
        pci_inventory_with_retry(
            || inventory("/scheme/acpi/symbols"),
            50,
            std::time::Duration::from_millis(100),
        );
    let hardware_evidence = format!(
        "TRION-HARDWARE-EVIDENCE 3\npci_scheme_available={}\npci_inventory_complete={}\npci_function_entries={}\npci_inventory_attempts={}\nacpi_symbols_available={}\nacpi_inventory_complete={}\nacpi_symbol_entries={}\nacpi_inventory_attempts={}\nacpi_device_tree_discovery=delegated_to_hwd\noptional_device_capabilities=not_probed\nnative_ternary_hardware=unverified\n",
        pci_scheme_available,
        pci_inventory_complete,
        pci_function_entries,
        pci_inventory_attempts,
        acpi_symbols_available,
        acpi_inventory_complete,
        acpi_symbol_entries,
        acpi_inventory_attempts,
    );

    let mut capability_scheme =
        scheme::CapabilityScheme::new(capability_report, runtime_policy, hardware_evidence);
    let socket = Socket::nonblock().expect("trion-capd: failed to create scheme socket");
    let handler = Blocking::new(Box::new(socket), 16);

    register_sync_scheme(handler.socket(), "trion", &mut capability_scheme)
        .expect("trion-capd: failed to register trion scheme");
    log::info!("capability scheme registered at /scheme/trion");
    daemon.ready();

    libredox::call::setrens(0, 0).expect("trion-capd: failed to enter null namespace");

    handler
        .process_requests_blocking(capability_scheme)
        .expect("trion-capd: failed to process scheme requests");
}

/// Count a fully enumerated Redox scheme directory. A missing scheme and a
/// partially enumerated directory are represented separately by inventory().
fn count_inventory_entries<T>(
    mut entries: impl Iterator<Item = std::io::Result<T>>,
) -> Option<usize> {
    // A partial count is misleading: any per-entry I/O error makes this
    // inventory incomplete rather than silently under-reporting devices.
    entries
        .try_fold(0usize, |count, entry| entry.map(|_| count + 1))
        .ok()
}

fn inventory(path: &str) -> (bool, Option<usize>) {
    match std::fs::read_dir(path) {
        Ok(entries) => (true, count_inventory_entries(entries)),
        Err(_) => (false, None),
    }
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use super::pci_inventory_with_retry;

    #[test]
    fn pci_inventory_waits_for_registration_and_returns_enumerated_count() {
        let mut attempts = 0;
        let result = pci_inventory_with_retry(
            || {
                attempts += 1;
                (attempts >= 3, (attempts >= 3).then_some(7))
            },
            5,
            Duration::ZERO,
        );
        assert_eq!(result, (true, true, 7, 3));
        assert_eq!(attempts, 3);
    }

    #[test]
    fn pci_inventory_reports_unavailable_after_bounded_retries() {
        let mut attempts = 0;
        let result = pci_inventory_with_retry(
            || {
                attempts += 1;
                (false, None)
            },
            4,
            Duration::ZERO,
        );
        assert_eq!(result, (false, false, 0, 4));
        assert_eq!(attempts, 4);
    }

    #[test]
    fn pci_inventory_accepts_an_empty_but_registered_scheme() {
        let result = pci_inventory_with_retry(|| (true, Some(0)), 3, Duration::ZERO);
        assert_eq!(result, (true, true, 0, 1));
    }

    #[test]
    fn pci_inventory_distinguishes_partial_enumeration_from_missing_scheme() {
        let result = pci_inventory_with_retry(|| (true, None), 2, Duration::ZERO);
        assert_eq!(result, (true, false, 0, 2));
    }

    #[test]
    fn inventory_rejects_partial_directory_enumeration() {
        use std::io::{Error, ErrorKind};

        let entries = vec![
            Ok(()),
            Err(Error::new(ErrorKind::PermissionDenied, "injected failure")),
            Ok(()),
        ];
        assert_eq!(super::count_inventory_entries(entries.into_iter()), None);
    }

    #[test]
    fn inventory_counts_all_successful_entries() {
        let entries = vec![Ok(1), Ok(2), Ok(3)];
        assert_eq!(super::count_inventory_entries(entries.into_iter()), Some(3));
    }
}
