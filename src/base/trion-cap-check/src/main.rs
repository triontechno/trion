//! Boot-time integration check for the LEX capability service.
//!
//! Reads the three reports `trion-capd` publishes under `/scheme/trion` and validates
//! their schema headers and invariants. The check never panics: a failure is reported as
//! readable lines (every violation found, not just the first) and a failure exit status.
//! initfs binaries are built with `panic = abort`, so a panic would instead appear as an
//! invalid-opcode exception and register dump that hides the reason.

use std::io;
use std::process::ExitCode;
use std::str::FromStr;
use std::thread;
use std::time::{Duration, Instant};

const CAPABILITIES_PATH: &str = "/scheme/trion/capabilities";
const RUNTIME_POLICY_PATH: &str = "/scheme/trion/runtime-policy";
const HARDWARE_EVIDENCE_PATH: &str = "/scheme/trion/hardware-evidence";

/// How long a report may stay unreadable before the check gives up. init runs this
/// service to completion before continuing, so the bound only costs boot time on failure.
const READ_DEADLINE: Duration = Duration::from_secs(20);
const READ_POLL: Duration = Duration::from_millis(200);

/// Validates one report's text and returns the violations found (empty means valid).
type Validator = fn(&str) -> Vec<String>;

fn main() -> ExitCode {
    common::setup_logging(
        "misc",
        "trion",
        "trion-cap-check",
        common::output_level(),
        common::file_level(),
    );

    let reports: [(&str, Validator); 3] = [
        (CAPABILITIES_PATH, check_capabilities),
        (RUNTIME_POLICY_PATH, check_runtime_policy),
        (HARDWARE_EVIDENCE_PATH, check_hardware_evidence),
    ];

    let mut problems = Vec::new();
    for (path, check) in reports {
        match read_until_available(|| std::fs::read_to_string(path), READ_DEADLINE, READ_POLL) {
            Ok(text) => problems.extend(check(&text)),
            Err(err) => problems.push(format!(
                "{path}: not readable after {}s: {err}",
                READ_DEADLINE.as_secs()
            )),
        }
    }

    if problems.is_empty() {
        log::info!("capability reports validated from /scheme/trion");
        return ExitCode::SUCCESS;
    }

    for problem in &problems {
        log::error!("trion-cap-check: {problem}");
        eprintln!("trion-cap-check: FAIL: {problem}");
    }
    eprintln!(
        "trion-cap-check: {} problem(s); capability reports rejected",
        problems.len()
    );
    ExitCode::FAILURE
}

/// Keep reading until it succeeds or `deadline` passes, then return the last error.
///
/// The scheme may be a moment late (for example while init restarts `trion-capd`), so
/// transient open/read failures are retried rather than treated as a verdict.
fn read_until_available(
    mut read: impl FnMut() -> io::Result<String>,
    deadline: Duration,
    poll: Duration,
) -> io::Result<String> {
    let start = Instant::now();
    loop {
        match read() {
            Ok(text) => return Ok(text),
            Err(err) if start.elapsed() >= deadline => return Err(err),
            Err(_) => thread::sleep(poll),
        }
    }
}

/// `key=value` lines of one report. Keys match exactly, never by prefix.
struct Fields<'a>(&'a str);

impl<'a> Fields<'a> {
    fn get(&self, key: &str) -> Option<&'a str> {
        self.0
            .lines()
            .filter_map(|line| line.split_once('='))
            .find_map(|(name, value)| (name == key).then_some(value))
    }
}

/// Collects violations for one report, each prefixed with the report name.
struct Problems {
    scope: &'static str,
    found: Vec<String>,
}

impl Problems {
    fn new(scope: &'static str) -> Self {
        Self {
            scope,
            found: Vec::new(),
        }
    }

    fn add(&mut self, message: impl std::fmt::Display) {
        self.found.push(format!("{}: {message}", self.scope));
    }

    fn bad_header(&mut self, text: &str, expected: &str) {
        let first = text.lines().next().unwrap_or("");
        self.add(format!(
            "expected schema header {expected:?}, found {first:?}"
        ));
    }

    fn field<'a>(&mut self, fields: &Fields<'a>, key: &str) -> Option<&'a str> {
        let value = fields.get(key);
        if value.is_none() {
            self.add(format!("missing field {key}"));
        }
        value
    }

    fn parsed<T: FromStr>(&mut self, fields: &Fields<'_>, key: &str) -> Option<T> {
        let raw = self.field(fields, key)?;
        match raw.parse::<T>() {
            Ok(value) => Some(value),
            Err(_) => {
                self.add(format!("field {key} has an invalid value {raw:?}"));
                None
            }
        }
    }

    fn equals(&mut self, fields: &Fields<'_>, key: &str, expected: &str) {
        if let Some(value) = self.field(fields, key) {
            if value != expected {
                self.add(format!("field {key} is {value:?}, expected {expected:?}"));
            }
        }
    }

    fn non_empty(&mut self, fields: &Fields<'_>, key: &str) {
        if let Some(value) = self.field(fields, key) {
            if value.is_empty() {
                self.add(format!("field {key} is empty"));
            }
        }
    }

    fn require(&mut self, condition: bool, message: impl std::fmt::Display) {
        if !condition {
            self.add(message);
        }
    }
}

fn check_capabilities(text: &str) -> Vec<String> {
    let mut problems = Problems::new("capabilities");
    if !text.starts_with("TRION-CAPABILITIES 3\n") {
        problems.bad_header(text, "TRION-CAPABILITIES 3");
        return problems.found;
    }
    let fields = Fields(text);
    problems.non_empty(&fields, "architecture");
    problems.non_empty(&fields, "os");
    problems.equals(&fields, "native_ternary_hardware", "false");
    problems.equals(&fields, "binary_external_boundaries", "true");
    problems.found
}

fn check_runtime_policy(text: &str) -> Vec<String> {
    let mut problems = Problems::new("runtime-policy");
    if !text.starts_with("TRION-ADAPTIVE-POLICY 1\n") {
        problems.bad_header(text, "TRION-ADAPTIVE-POLICY 1");
        return problems.found;
    }
    let fields = Fields(text);
    problems.equals(&fields, "samples", "5");
    if let Some(iterations) = problems.parsed::<usize>(&fields, "iterations") {
        problems.require(
            (1..=100_000).contains(&iterations),
            format!("iterations {iterations} is outside 1..=100000"),
        );
    }
    for key in ["binary_cost_ns", "ternary_cost_ns"] {
        if let Some(cost) = problems.parsed::<u128>(&fields, key) {
            problems.require(cost > 0, format!("measured cost {key} must be positive"));
        }
    }
    let _checksum = problems.parsed::<i128>(&fields, "checksum");
    if let Some(selected) = problems.field(&fields, "selected") {
        problems.require(
            matches!(selected, "Binary" | "BalancedTernary"),
            format!("selected representation {selected:?} is not Binary or BalancedTernary"),
        );
    }
    problems.found
}

fn check_hardware_evidence(text: &str) -> Vec<String> {
    let mut problems = Problems::new("hardware-evidence");
    if !text.starts_with("TRION-HARDWARE-EVIDENCE 3\n") {
        problems.bad_header(text, "TRION-HARDWARE-EVIDENCE 3");
        return problems.found;
    }
    let fields = Fields(text);
    for (label, available_key, complete_key, count_key, attempts_key) in [
        (
            "pci",
            "pci_scheme_available",
            "pci_inventory_complete",
            "pci_function_entries",
            "pci_inventory_attempts",
        ),
        (
            "acpi",
            "acpi_symbols_available",
            "acpi_inventory_complete",
            "acpi_symbol_entries",
            "acpi_inventory_attempts",
        ),
    ] {
        let available = problems.parsed::<bool>(&fields, available_key);
        let complete = problems.parsed::<bool>(&fields, complete_key);
        let count = problems.parsed::<usize>(&fields, count_key);
        let attempts = problems.parsed::<usize>(&fields, attempts_key);
        if let Some(attempts) = attempts {
            problems.require(
                (1..=50).contains(&attempts),
                format!("{label} inventory attempts {attempts} is outside 1..=50"),
            );
        }
        if available == Some(false) {
            problems.require(
                complete != Some(true),
                format!("{label} inventory marked complete while its scheme is unavailable"),
            );
            problems.require(
                count.unwrap_or(0) == 0,
                format!("{label} inventory has entries while its scheme is unavailable"),
            );
        }
    }
    problems.equals(&fields, "optional_device_capabilities", "not_probed");
    problems.equals(&fields, "native_ternary_hardware", "unverified");
    problems.found
}

#[cfg(test)]
mod tests {
    use std::cell::Cell;

    use super::*;

    const CAPABILITIES: &str = "TRION-CAPABILITIES 3\narchitecture=x86_64\nos=redox\npointer_width=64\nlittle_endian=true\nbinary_execution=true\nnative_ternary_hardware=false\nbinary_external_boundaries=true\natomic_8=true\natomic_16=true\natomic_32=true\natomic_64=true\n";
    const RUNTIME_POLICY: &str = "TRION-ADAPTIVE-POLICY 1\nworkload=integer-roundtrip\niterations=16384\nsamples=5\nbinary_cost_ns=41000\nternary_cost_ns=9800000\nchecksum=-8192\nselected=Binary\nselection_reason=LowestMeasuredCost\n";
    const HARDWARE: &str = "TRION-HARDWARE-EVIDENCE 3\npci_scheme_available=true\npci_inventory_complete=true\npci_function_entries=6\npci_inventory_attempts=1\nacpi_symbols_available=false\nacpi_inventory_complete=false\nacpi_symbol_entries=0\nacpi_inventory_attempts=50\nacpi_device_tree_discovery=delegated_to_hwd\noptional_device_capabilities=not_probed\nnative_ternary_hardware=unverified\n";

    fn replaced(report: &str, from: &str, to: &str) -> String {
        assert!(report.contains(from), "fixture lacks {from:?}");
        report.replacen(from, to, 1)
    }

    fn mentions(problems: &[String], needle: &str) -> bool {
        problems.iter().any(|p| p.contains(needle))
    }

    #[test]
    fn well_formed_reports_pass() {
        assert!(check_capabilities(CAPABILITIES).is_empty());
        assert!(check_runtime_policy(RUNTIME_POLICY).is_empty());
        assert!(check_hardware_evidence(HARDWARE).is_empty());
    }

    #[test]
    fn registered_empty_and_partial_inventories_pass() {
        let empty = replaced(HARDWARE, "pci_function_entries=6", "pci_function_entries=0");
        assert!(check_hardware_evidence(&empty).is_empty());
        let partial = replaced(
            HARDWARE,
            "pci_inventory_complete=true",
            "pci_inventory_complete=false",
        );
        assert!(check_hardware_evidence(&partial).is_empty());
    }

    #[test]
    fn schema_header_mismatches_are_reported_with_what_was_found() {
        let old = replaced(HARDWARE, "EVIDENCE 3", "EVIDENCE 2");
        let problems = check_hardware_evidence(&old);
        assert_eq!(problems.len(), 1);
        assert!(mentions(&problems, "TRION-HARDWARE-EVIDENCE 2"));
        assert!(mentions(&check_capabilities(""), "expected schema header"));
        assert!(mentions(&check_runtime_policy("garbage\n"), "garbage"));
    }

    #[test]
    fn every_violation_is_listed_not_just_the_first() {
        let broken = replaced(
            &replaced(
                CAPABILITIES,
                "native_ternary_hardware=false",
                "native_ternary_hardware=true",
            ),
            "binary_external_boundaries=true",
            "binary_external_boundaries=false",
        );
        let problems = check_capabilities(&broken);
        assert_eq!(problems.len(), 2, "{problems:?}");
        assert!(mentions(&problems, "native_ternary_hardware"));
        assert!(mentions(&problems, "binary_external_boundaries"));
    }

    #[test]
    fn missing_and_empty_fields_are_reported() {
        let no_os = replaced(CAPABILITIES, "os=redox\n", "");
        assert!(mentions(&check_capabilities(&no_os), "missing field os"));
        let empty_arch = replaced(CAPABILITIES, "architecture=x86_64", "architecture=");
        assert!(mentions(
            &check_capabilities(&empty_arch),
            "architecture is empty"
        ));
    }

    #[test]
    fn keys_match_exactly_and_not_by_prefix() {
        // A key that merely starts with the wanted name must not satisfy it.
        let fields = Fields("selection_reason=x\nselected_later=y\n");
        assert_eq!(fields.get("selected"), None);
        assert_eq!(Fields("selected=Binary\n").get("selected"), Some("Binary"));
    }

    #[test]
    fn runtime_policy_rejects_bad_measurements() {
        let zero = replaced(RUNTIME_POLICY, "binary_cost_ns=41000", "binary_cost_ns=0");
        assert!(mentions(
            &check_runtime_policy(&zero),
            "binary_cost_ns must be positive"
        ));
        let samples = replaced(RUNTIME_POLICY, "samples=5", "samples=4");
        assert!(mentions(&check_runtime_policy(&samples), "samples"));
        let iterations = replaced(RUNTIME_POLICY, "iterations=16384", "iterations=0");
        assert!(mentions(&check_runtime_policy(&iterations), "iterations 0"));
        let unknown = replaced(RUNTIME_POLICY, "selected=Binary", "selected=Hybrid");
        assert!(mentions(&check_runtime_policy(&unknown), "Hybrid"));
        let checksum = replaced(RUNTIME_POLICY, "checksum=-8192", "checksum=abc");
        assert!(mentions(&check_runtime_policy(&checksum), "checksum"));
    }

    #[test]
    fn runtime_policy_accepts_balanced_ternary_selection() {
        let ternary = replaced(
            RUNTIME_POLICY,
            "selected=Binary",
            "selected=BalancedTernary",
        );
        assert!(check_runtime_policy(&ternary).is_empty());
    }

    #[test]
    fn hardware_evidence_rejects_inconsistent_inventories() {
        let complete = replaced(
            HARDWARE,
            "acpi_inventory_complete=false",
            "acpi_inventory_complete=true",
        );
        assert!(mentions(
            &check_hardware_evidence(&complete),
            "marked complete"
        ));
        let entries = replaced(HARDWARE, "acpi_symbol_entries=0", "acpi_symbol_entries=3");
        assert!(mentions(&check_hardware_evidence(&entries), "has entries"));
        let attempts = replaced(
            HARDWARE,
            "pci_inventory_attempts=1",
            "pci_inventory_attempts=51",
        );
        assert!(mentions(
            &check_hardware_evidence(&attempts),
            "outside 1..=50"
        ));
        let probed = replaced(
            HARDWARE,
            "optional_device_capabilities=not_probed",
            "optional_device_capabilities=probed",
        );
        assert!(mentions(
            &check_hardware_evidence(&probed),
            "optional_device_capabilities"
        ));
        let ternary = replaced(
            HARDWARE,
            "native_ternary_hardware=unverified",
            "native_ternary_hardware=true",
        );
        assert!(mentions(
            &check_hardware_evidence(&ternary),
            "native_ternary_hardware"
        ));
    }

    #[test]
    fn unparsable_hardware_values_are_reported_without_panicking() {
        let bad = replaced(
            HARDWARE,
            "pci_scheme_available=true",
            "pci_scheme_available=maybe",
        );
        assert!(mentions(
            &check_hardware_evidence(&bad),
            "pci_scheme_available"
        ));
    }

    #[test]
    fn read_succeeds_immediately_when_the_report_is_there() {
        let calls = Cell::new(0);
        let text = read_until_available(
            || {
                calls.set(calls.get() + 1);
                Ok("ok".to_string())
            },
            Duration::from_secs(5),
            Duration::ZERO,
        );
        assert_eq!(text.unwrap(), "ok");
        assert_eq!(calls.get(), 1);
    }

    #[test]
    fn read_rides_out_a_scheme_that_appears_late() {
        let calls = Cell::new(0);
        let text = read_until_available(
            || {
                calls.set(calls.get() + 1);
                if calls.get() < 4 {
                    Err(io::Error::new(io::ErrorKind::NotFound, "not yet"))
                } else {
                    Ok("late".to_string())
                }
            },
            Duration::from_secs(5),
            Duration::from_millis(1),
        );
        assert_eq!(text.unwrap(), "late");
        assert_eq!(calls.get(), 4);
    }

    #[test]
    fn read_gives_up_with_the_last_error_after_the_deadline() {
        let err = read_until_available(
            || Err(io::Error::new(io::ErrorKind::NotFound, "no such scheme")),
            Duration::from_millis(20),
            Duration::from_millis(2),
        )
        .unwrap_err();
        assert!(err.to_string().contains("no such scheme"));
    }
}
