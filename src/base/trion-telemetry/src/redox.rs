//! Read-only collectors for metrics exposed by the running Redox kernel.

use std::time::Instant;

use crate::ResourceSnapshot;

/// Aggregate CPU time counters exposed by `/scheme/sys/stat`.
///
/// Redox currently reports these counters in nanoseconds. The parser keeps the
/// five fields explicit so a schema change fails closed instead of silently
/// producing misleading utilization.
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub struct CpuTimes {
    pub user_ns: u64,
    pub nice_ns: u64,
    pub kernel_ns: u64,
    pub idle_ns: u64,
    /// Interrupt count (an event counter, not elapsed CPU time).
    pub irq_count: u64,
}

impl CpuTimes {
    pub fn total_ns(self) -> Option<u64> {
        self.user_ns
            .checked_add(self.nice_ns)?
            .checked_add(self.kernel_ns)?
            .checked_add(self.idle_ns)
    }

    pub fn busy_ns(self) -> Option<u64> {
        self.user_ns
            .checked_add(self.nice_ns)?
            .checked_add(self.kernel_ns)
    }

    /// Calculate utilization from two cumulative samples.
    /// Returns None for a zero interval or a counter reset.
    pub fn utilization_since(self, previous: Self) -> Option<u16> {
        let current_total = self.total_ns()?;
        let previous_total = previous.total_ns()?;
        let elapsed = current_total.checked_sub(previous_total)?;
        if elapsed == 0 {
            return None;
        }

        let current_busy = self.busy_ns()?;
        let previous_busy = previous.busy_ns()?;
        let busy = current_busy.checked_sub(previous_busy)?;
        if busy > elapsed {
            return None;
        }

        Some(((u128::from(busy) * 10_000) / u128::from(elapsed)) as u16)
    }
}

/// Parse the aggregate `cpu ` row from Redox `sys:stat`.
///
/// Expected format: `cpu user nice kernel idle irq ...`. Additional fields
/// are ignored for forward compatibility; fewer than five counters are rejected.
pub fn parse_cpu_times(stat: &str) -> Option<CpuTimes> {
    let line = stat
        .lines()
        .find(|line| line.starts_with("cpu ") || line.starts_with("cpu\t"))?;
    let mut fields = line.split_whitespace();
    if fields.next()? != "cpu" {
        return None;
    }
    let mut next = || fields.next()?.parse::<u64>().ok();
    Some(CpuTimes {
        user_ns: next()?,
        nice_ns: next()?,
        kernel_ns: next()?,
        idle_ns: next()?,
        irq_count: next()?,
    })
}

/// Collects only metrics that Redox currently exposes through stable interfaces.
///
/// CPU utilization becomes available after the second successful sample.
/// Memory totals, storage/network byte counters, temperature and power remain
/// unavailable until the OS exposes authoritative counters for them.
pub struct RedoxSysStatCollector {
    started: Instant,
    previous_cpu: Option<CpuTimes>,
}

impl Default for RedoxSysStatCollector {
    fn default() -> Self {
        Self::new()
    }
}

impl RedoxSysStatCollector {
    pub fn new() -> Self {
        Self {
            started: Instant::now(),
            previous_cpu: None,
        }
    }

    /// Read `/scheme/sys/stat` and return a snapshot.
    pub fn collect(&mut self) -> std::io::Result<ResourceSnapshot> {
        let stat = std::fs::read_to_string("/scheme/sys/stat")?;
        self.collect_from_str(&stat).ok_or_else(|| {
            std::io::Error::new(
                std::io::ErrorKind::InvalidData,
                "missing or invalid aggregate CPU counters",
            )
        })
    }

    /// Convert a sys:stat sample. Exposed separately for deterministic tests.
    pub fn collect_from_str(&mut self, stat: &str) -> Option<ResourceSnapshot> {
        let cpu = parse_cpu_times(stat)?;
        let cpu_utilization_bps = self
            .previous_cpu
            .and_then(|previous| cpu.utilization_since(previous));
        self.previous_cpu = Some(cpu);

        let elapsed_ns = self.started.elapsed().as_nanos();
        let timestamp_ns = u64::try_from(elapsed_ns).ok()?;
        let snapshot = ResourceSnapshot {
            timestamp_ns,
            cpu_utilization_bps,
            memory_used_bytes: None,
            memory_total_bytes: None,
            storage_read_bytes: None,
            storage_written_bytes: None,
            network_rx_bytes: None,
            network_tx_bytes: None,
            temperature_millicelsius: None,
            power_milliwatts: None,
        };
        snapshot.validate().ok()?;
        Some(snapshot)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_aggregate_redox_cpu_row_and_ignores_per_cpu_rows() {
        let stat = "cpu 100 20 30 50 10\ncpu0 60 10 15 25 5\n";
        assert_eq!(
            parse_cpu_times(stat),
            Some(CpuTimes {
                user_ns: 100,
                nice_ns: 20,
                kernel_ns: 30,
                idle_ns: 50,
                irq_count: 10,
            })
        );
    }

    #[test]
    fn rejects_missing_malformed_and_overflowing_counters() {
        assert_eq!(parse_cpu_times("cpu0 1 2 3 4 5"), None);
        assert_eq!(parse_cpu_times("cpu 1 2 3 4"), None);
        assert_eq!(parse_cpu_times("cpu 1 2 bad 4 5"), None);
        assert_eq!(
            CpuTimes {
                user_ns: u64::MAX,
                nice_ns: 1,
                ..CpuTimes::default()
            }
            .total_ns(),
            None
        );
    }

    #[test]
    fn utilization_uses_deltas_and_returns_basis_points() {
        let previous = CpuTimes {
            user_ns: 10,
            idle_ns: 90,
            ..CpuTimes::default()
        };
        let current = CpuTimes {
            user_ns: 50,
            idle_ns: 150,
            ..CpuTimes::default()
        };
        assert_eq!(current.utilization_since(previous), Some(4_000));
    }

    #[test]
    fn utilization_rejects_counter_resets_and_zero_intervals() {
        let baseline = CpuTimes {
            user_ns: 10,
            idle_ns: 10,
            ..CpuTimes::default()
        };
        assert_eq!(baseline.utilization_since(baseline), None);
        assert_eq!(
            CpuTimes {
                user_ns: 5,
                idle_ns: 10,
                ..CpuTimes::default()
            }
            .utilization_since(baseline),
            None
        );
    }

    #[test]
    fn first_collected_sample_does_not_fabricate_utilization() {
        let mut collector = RedoxSysStatCollector::new();
        let sample = collector.collect_from_str("cpu 10 0 10 80 0\n").unwrap();
        assert_eq!(sample.cpu_utilization_bps, None);
        assert_eq!(sample.memory_total_bytes, None);

        let sample = collector.collect_from_str("cpu 20 0 20 160 0\n").unwrap();
        assert_eq!(sample.cpu_utilization_bps, Some(2_000));
    }
}
