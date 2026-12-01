//! Resource telemetry contracts for TRION services and benchmark runners.
//!
//! This crate validates and evaluates supplied measurements. It does not read
//! hardware counters or claim that a sensor exists; collectors must report
//! unavailable values as `None`.

use std::collections::VecDeque;

use serde::{Deserialize, Serialize};

pub mod redox;

/// One point-in-time resource observation.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct ResourceSnapshot {
    /// Monotonic timestamp in nanoseconds from the collector's clock domain.
    pub timestamp_ns: u64,
    /// CPU utilization in basis points (0..=10,000).
    pub cpu_utilization_bps: Option<u16>,
    /// Memory currently used, in bytes.
    pub memory_used_bytes: Option<u64>,
    /// Total memory visible to this collector, in bytes.
    pub memory_total_bytes: Option<u64>,
    /// Bytes read since the previous sample.
    pub storage_read_bytes: Option<u64>,
    /// Bytes written since the previous sample.
    pub storage_written_bytes: Option<u64>,
    /// Bytes received since the previous sample.
    pub network_rx_bytes: Option<u64>,
    /// Bytes transmitted since the previous sample.
    pub network_tx_bytes: Option<u64>,
    /// Temperature in milli-degrees Celsius, when exposed by hardware.
    pub temperature_millicelsius: Option<i32>,
    /// Power draw in milliwatts, when exposed by hardware.
    pub power_milliwatts: Option<u32>,
}

impl ResourceSnapshot {
    /// Validate internal consistency without inventing missing sensor data.
    pub fn validate(&self) -> Result<(), SnapshotError> {
        if self.cpu_utilization_bps.is_some_and(|value| value > 10_000) {
            return Err(SnapshotError::CpuUtilizationOutOfRange);
        }
        if let (Some(used), Some(total)) = (self.memory_used_bytes, self.memory_total_bytes) {
            if used > total {
                return Err(SnapshotError::MemoryUsageExceedsTotal);
            }
        }
        if self.memory_used_bytes.is_some() != self.memory_total_bytes.is_some() {
            return Err(SnapshotError::IncompleteMemoryPair);
        }
        Ok(())
    }
}

/// Snapshot validation failure.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum SnapshotError {
    /// CPU utilization must be between 0 and 100 percent.
    CpuUtilizationOutOfRange,
    /// Used memory cannot exceed total memory.
    MemoryUsageExceedsTotal,
    /// Used and total memory must be reported together.
    IncompleteMemoryPair,
}

/// Configurable resource ceilings for one service or workload.
#[derive(Clone, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
pub struct ResourceBudget {
    /// Maximum memory in bytes.
    pub max_memory_bytes: Option<u64>,
    /// Maximum CPU utilization in basis points.
    pub max_cpu_utilization_bps: Option<u16>,
    /// Maximum power draw in milliwatts.
    pub max_power_milliwatts: Option<u32>,
}

/// A budget limit exceeded by an observed snapshot.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub enum BudgetViolation {
    /// Memory usage exceeded the configured ceiling.
    MemoryExceeded,
    /// CPU utilization exceeded the configured ceiling.
    CpuExceeded,
    /// Power draw exceeded the configured ceiling.
    PowerExceeded,
}

impl ResourceBudget {
    /// Return all measurable budget violations. Missing metrics are not treated
    /// as zero and do not trigger a false pass/fail.
    pub fn evaluate(&self, snapshot: &ResourceSnapshot) -> Vec<BudgetViolation> {
        let mut violations = Vec::new();
        if self
            .max_memory_bytes
            .zip(snapshot.memory_used_bytes)
            .is_some_and(|(limit, used)| used > limit)
        {
            violations.push(BudgetViolation::MemoryExceeded);
        }
        if self
            .max_cpu_utilization_bps
            .zip(snapshot.cpu_utilization_bps)
            .is_some_and(|(limit, used)| used > limit)
        {
            violations.push(BudgetViolation::CpuExceeded);
        }
        if self
            .max_power_milliwatts
            .zip(snapshot.power_milliwatts)
            .is_some_and(|(limit, used)| used > limit)
        {
            violations.push(BudgetViolation::PowerExceeded);
        }
        violations
    }
}

/// Fixed-capacity rolling window. Oldest samples are discarded first.
#[derive(Clone, Debug)]
pub struct SampleWindow<T> {
    capacity: usize,
    samples: VecDeque<T>,
}

impl<T> SampleWindow<T> {
    /// Create a bounded window. Capacity zero intentionally retains no samples.
    pub fn new(capacity: usize) -> Self {
        Self {
            capacity,
            samples: VecDeque::with_capacity(capacity),
        }
    }

    /// Append one sample, discarding the oldest if the window is full.
    pub fn push(&mut self, sample: T) {
        if self.capacity == 0 {
            return;
        }
        if self.samples.len() == self.capacity {
            self.samples.pop_front();
        }
        self.samples.push_back(sample);
    }

    /// Current retained samples, oldest first.
    pub fn samples(&self) -> &VecDeque<T> {
        &self.samples
    }

    /// Configured maximum number of retained samples.
    pub fn capacity(&self) -> usize {
        self.capacity
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn snapshot() -> ResourceSnapshot {
        ResourceSnapshot {
            timestamp_ns: 10,
            cpu_utilization_bps: Some(7_500),
            memory_used_bytes: Some(900),
            memory_total_bytes: Some(1_000),
            storage_read_bytes: Some(10),
            storage_written_bytes: Some(20),
            network_rx_bytes: None,
            network_tx_bytes: None,
            temperature_millicelsius: None,
            power_milliwatts: Some(5_000),
        }
    }

    #[test]
    fn validates_measurement_ranges_and_memory_pairing() {
        assert_eq!(snapshot().validate(), Ok(()));
        let mut invalid = snapshot();
        invalid.cpu_utilization_bps = Some(10_001);
        assert_eq!(
            invalid.validate(),
            Err(SnapshotError::CpuUtilizationOutOfRange)
        );
        let mut invalid = snapshot();
        invalid.memory_used_bytes = Some(1_001);
        assert_eq!(
            invalid.validate(),
            Err(SnapshotError::MemoryUsageExceedsTotal)
        );
        let mut invalid = snapshot();
        invalid.memory_total_bytes = None;
        assert_eq!(invalid.validate(), Err(SnapshotError::IncompleteMemoryPair));
    }

    #[test]
    fn reports_only_observable_budget_violations() {
        let budget = ResourceBudget {
            max_memory_bytes: Some(800),
            max_cpu_utilization_bps: Some(8_000),
            max_power_milliwatts: Some(4_000),
        };
        assert_eq!(
            budget.evaluate(&snapshot()),
            vec![
                BudgetViolation::MemoryExceeded,
                BudgetViolation::PowerExceeded
            ]
        );
    }

    #[test]
    fn sample_window_is_bounded_and_discards_oldest() {
        let mut window = SampleWindow::new(2);
        window.push(1);
        window.push(2);
        window.push(3);
        assert_eq!(
            window.samples().iter().copied().collect::<Vec<_>>(),
            vec![2, 3]
        );
    }

    #[test]
    fn zero_capacity_window_retains_nothing() {
        let mut window = SampleWindow::new(0);
        window.push(1);
        assert!(window.samples().is_empty());
    }

    #[test]
    fn snapshot_schema_round_trips() {
        let sample = snapshot();
        let json = serde_json::to_string(&sample).unwrap();
        assert_eq!(
            serde_json::from_str::<ResourceSnapshot>(&json).unwrap(),
            sample
        );
    }
}
