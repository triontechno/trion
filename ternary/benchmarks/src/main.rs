//! Comparative binary, balanced-ternary, and hybrid microbenchmarks.
//!
//! This harness only produces measurements when explicitly run. It reports
//! raw samples and workload metadata; it never asserts a performance winner.
//!
//! Benchmark version 3 (spec `TRION-ARCHITECTURE.md` section 11.1) fixes four gaps of
//! version 2:
//!
//! * a tight binary baseline (`i16` data, `i64` accumulator, compiler-optimized sum) is
//!   reported beside the checked `i128` accumulator;
//! * every ternary path includes its boundary conversions, and the packed path now
//!   round-trips the actual values (fixed width per value) so its result is validated
//!   against the binary result instead of a digit checksum;
//! * storage is compared against `i16` and against an exactly bit-packed binary baseline,
//!   not only against `i128`;
//! * a large streaming workload (millions of values, far beyond cache size) is measured
//!   next to the cache-resident one.
//!
//! Any semantic mismatch between candidates is an error, so this binary doubles as a
//! correctness gate in CI.

use std::error::Error;
use std::hint::black_box;
use std::process::Command;
use std::time::Instant;
use trion_ternary::Ternary;
use trion_ternary_memory::PackedTritBuffer;

type BenchError = Box<dyn Error>;

/// Values in the cache-resident workload.
const VALUES: usize = 20_000;
const SAMPLES: usize = 7;
/// Values in the large streaming workload (8 MB as `i16`, well beyond typical L2 caches).
const LARGE_VALUES: usize = 4_000_000;
const LARGE_SAMPLES: usize = 3;
/// Input values lie in -1000..=1000. Seven balanced trits cover (3^7 - 1) / 2 = 1093.
const TRITS_PER_VALUE: usize = 7;
const POWERS_OF_THREE: [i128; TRITS_PER_VALUE] = [1, 3, 9, 27, 81, 243, 729];
/// 2001 distinct values need 11 bits when bit-packed exactly in binary.
const BITPACKED_BITS_PER_VALUE: usize = 11;

fn measure(
    samples: usize,
    mut workload: impl FnMut() -> Result<i128, BenchError>,
) -> Result<(Vec<u128>, i128), BenchError> {
    let mut timings = Vec::with_capacity(samples);
    let mut expected_result = None;
    for _ in 0..samples {
        let start = Instant::now();
        let result = black_box(workload()?);
        timings.push(start.elapsed().as_nanos());
        if let Some(expected) = expected_result {
            if result != expected {
                return Err(
                    "benchmark candidate produced different results between samples".into(),
                );
            }
        } else {
            expected_result = Some(result);
        }
    }
    Ok((timings, expected_result.unwrap_or(0)))
}

fn median(samples: &[u128]) -> u128 {
    let mut sorted = samples.to_vec();
    sorted.sort_unstable();
    sorted[sorted.len() / 2]
}

fn host_cpu() -> String {
    if let Ok(identifier) = std::env::var("PROCESSOR_IDENTIFIER") {
        return identifier;
    }
    if let Ok(cpuinfo) = std::fs::read_to_string("/proc/cpuinfo")
        && let Some(model) = cpuinfo.lines().find_map(|line| {
            line.strip_prefix("model name")
                .and_then(|value| value.split_once(':').map(|(_, value)| value.trim()))
        })
    {
        return model.to_owned();
    }
    if let Ok(output) = Command::new("sysctl")
        .args(["-n", "machdep.cpu.brand_string"])
        .output()
        && output.status.success()
    {
        return String::from_utf8_lossy(&output.stdout).trim().to_owned();
    }
    "unavailable; record host CPU manually".to_owned()
}

fn rustc_version() -> String {
    Command::new("rustc")
        .arg("-Vv")
        .output()
        .ok()
        .filter(|output| output.status.success())
        .map(|output| String::from_utf8_lossy(&output.stdout).replace('\n', ";"))
        .unwrap_or_else(|| "unavailable; record rustc -Vv manually".to_owned())
}

/// Deterministic input: a repeating ramp over -1000..=1000.
fn generate_values(count: usize) -> Vec<i16> {
    (0..count)
        // The remainder is below 2001, so the narrowing is lossless.
        .map(|index| (index % 2_001) as i16 - 1_000)
        .collect()
}

/// Encode every value as exactly `TRITS_PER_VALUE` balanced trits, least significant first.
fn fixed_width_trits(values: &[i16]) -> Result<Vec<i8>, BenchError> {
    let mut trits = Vec::with_capacity(values.len() * TRITS_PER_VALUE);
    for &value in values {
        let encoded = Ternary::from_i128(i128::from(value));
        let digits = encoded.trits_lsf();
        if digits.len() > TRITS_PER_VALUE {
            return Err("value needs more balanced trits than the fixed width".into());
        }
        trits.extend_from_slice(digits);
        trits.extend(std::iter::repeat_n(0i8, TRITS_PER_VALUE - digits.len()));
    }
    Ok(trits)
}

/// Decode fixed-width trits back to values and sum them (the binary boundary conversion).
fn decode_fixed_width_sum(trits: &[i8]) -> Result<i128, BenchError> {
    if !trits.len().is_multiple_of(TRITS_PER_VALUE) {
        return Err("trit stream is not a whole number of fixed-width values".into());
    }
    let mut total = 0i128;
    // FIX: Replaced chunks_exact with as_chunks to satisfy clippy::chunks_exact_to_as_chunks
    for chunk in trits.as_chunks::<TRITS_PER_VALUE>().0 {
        let value: i128 = chunk
            .iter()
            .zip(POWERS_OF_THREE)
            .map(|(&digit, power)| i128::from(digit) * power)
            .sum();
        total = total
            .checked_add(value)
            .ok_or("decoded accumulator overflow")?;
    }
    Ok(total)
}

fn ensure_same(name: &str, actual: i128, expected: i128) -> Result<(), BenchError> {
    if actual == expected {
        Ok(())
    } else {
        Err(format!("{name} result {actual} differs from the binary result {expected}").into())
    }
}

fn join_samples(samples: &[u128]) -> String {
    samples
        .iter()
        .map(u128::to_string)
        .collect::<Vec<_>>()
        .join(",")
}

fn report(label: &str, samples: &[u128]) {
    println!("{label}_samples_ns={}", join_samples(samples));
    println!("{label}_median_ns={}", median(samples));
}

fn ratio(numerator: u128, denominator: u128) -> f64 {
    numerator as f64 / denominator.max(1) as f64
}

fn main() -> Result<(), BenchError> {
    // ---- Cache-resident workload -------------------------------------------------------
    let values = generate_values(VALUES);
    let inputs: Vec<i128> = values.iter().map(|&value| i128::from(value)).collect();
    let fixed_trits = fixed_width_trits(&values)?;

    let (binary_i128_samples, binary_result) = measure(SAMPLES, || {
        let mut total = 0i128;
        for value in &inputs {
            total = total
                .checked_add(black_box(*value))
                .ok_or("binary accumulator overflow")?;
        }
        Ok(total)
    })?;

    // Tight baseline: narrow data, wide accumulator, compiler-optimized (auto-vectorizable).
    let (binary_tight_samples, binary_tight_result) = measure(SAMPLES, || {
        let total: i64 = black_box(values.as_slice())
            .iter()
            .map(|&value| i64::from(value))
            .sum();
        Ok(i128::from(total))
    })?;

    let (ternary_samples, ternary_result) = measure(SAMPLES, || {
        let mut total = Ternary::zero();
        for value in &inputs {
            let encoded = Ternary::from_i128(black_box(*value));
            total = total.try_add(&encoded)?;
        }
        Ok(total.to_i128()?)
    })?;

    // Hybrid path: use ternary as an internal value representation and convert explicitly
    // at the conventional binary accumulation boundary.
    let (hybrid_samples, hybrid_result) = measure(SAMPLES, || {
        let mut total = 0i128;
        for value in &inputs {
            let internal = Ternary::from_i128(black_box(*value));
            let boundary_value = internal.to_i128()?;
            total = total
                .checked_add(black_box(boundary_value))
                .ok_or("hybrid accumulator overflow")?;
        }
        Ok(total)
    })?;

    // Packed path: values at rest as packed fixed-width trits, converted to binary and
    // summed. The result is the real value sum, validated against the binary result.
    let (packed_samples, packed_result) = measure(SAMPLES, || {
        let packed = PackedTritBuffer::from_balanced_trits(black_box(&fixed_trits))?;
        let decoded = packed.to_balanced_trits()?;
        decode_fixed_width_sum(&decoded)
    })?;

    ensure_same("binary i64 tight", binary_tight_result, binary_result)?;
    ensure_same("ternary", ternary_result, binary_result)?;
    ensure_same("hybrid", hybrid_result, binary_result)?;
    ensure_same("packed round trip", packed_result, binary_result)?;

    let packed = PackedTritBuffer::from_balanced_trits(&fixed_trits)?;
    let i128_storage_bytes = values.len() * std::mem::size_of::<i128>();
    let i16_storage_bytes = values.len() * std::mem::size_of::<i16>();
    let bitpacked_storage_bytes = (values.len() * BITPACKED_BITS_PER_VALUE).div_ceil(8);
    let packed_storage_bytes = packed.packed_byte_len();

    // ---- Large streaming workload ------------------------------------------------------
    let large_values = generate_values(LARGE_VALUES);
    let large_trits = fixed_width_trits(&large_values)?;
    let large_packed = PackedTritBuffer::from_balanced_trits(&large_trits)?;

    let (large_binary_samples, large_binary_result) = measure(LARGE_SAMPLES, || {
        let total: i64 = black_box(large_values.as_slice())
            .iter()
            .map(|&value| i64::from(value))
            .sum();
        Ok(i128::from(total))
    })?;

    // Data already stored as packed trits, converted to binary and summed on every pass.
    let (large_packed_decode_samples, large_packed_decode_result) = measure(LARGE_SAMPLES, || {
        let decoded = black_box(&large_packed).to_balanced_trits()?;
        decode_fixed_width_sum(&decoded)
    })?;

    // Full conversion in both directions on every pass.
    let (large_packed_roundtrip_samples, large_packed_roundtrip_result) =
        measure(LARGE_SAMPLES, || {
            let packed = PackedTritBuffer::from_balanced_trits(black_box(&large_trits))?;
            let decoded = packed.to_balanced_trits()?;
            decode_fixed_width_sum(&decoded)
        })?;

    ensure_same(
        "large packed decode",
        large_packed_decode_result,
        large_binary_result,
    )?;
    ensure_same(
        "large packed round trip",
        large_packed_roundtrip_result,
        large_binary_result,
    )?;

    let large_i16_storage_bytes = large_values.len() * std::mem::size_of::<i16>();
    let large_bitpacked_storage_bytes = (large_values.len() * BITPACKED_BITS_PER_VALUE).div_ceil(8);
    let large_packed_storage_bytes = large_packed.packed_byte_len();

    // ---- Report ------------------------------------------------------------------------
    println!("TRION_PHASE2_BENCHMARK 3");
    println!("host_arch={}", std::env::consts::ARCH);
    println!("host_os={}", std::env::consts::OS);
    println!("host_cpu={}", host_cpu());
    println!("pointer_width_bits={}", usize::BITS);
    println!("rustc_version={}", rustc_version());
    println!("workload=deterministic_integer_sum_and_fixed_width_balanced_trit_roundtrip");
    println!("input_count={VALUES}");
    println!("samples={SAMPLES}");
    println!("trits_per_value={TRITS_PER_VALUE}");
    println!("binary_i128_storage_bytes={i128_storage_bytes}");
    println!("binary_i16_storage_bytes={i16_storage_bytes}");
    println!("binary_bitpacked_11bit_storage_bytes={bitpacked_storage_bytes}");
    println!("packed_balanced_storage_bytes={packed_storage_bytes}");
    println!(
        "packed_vs_i16_ratio={:.6}",
        ratio(packed_storage_bytes as u128, i16_storage_bytes as u128)
    );
    println!(
        "packed_vs_bitpacked_binary_ratio={:.6}",
        ratio(
            packed_storage_bytes as u128,
            bitpacked_storage_bytes as u128
        )
    );
    report("binary_i128", &binary_i128_samples);
    report("binary_i64_tight", &binary_tight_samples);
    report("ternary", &ternary_samples);
    report("hybrid", &hybrid_samples);
    report("packed_roundtrip", &packed_samples);
    // Kept for continuity with benchmark version 2 consumers.
    println!("binary_median_ns={}", median(&binary_i128_samples));
    println!("result_binary={binary_result}");
    println!("result_binary_tight={binary_tight_result}");
    println!("result_ternary={ternary_result}");
    println!("result_hybrid={hybrid_result}");
    println!("packed_roundtrip_checksum={packed_result}");
    let tight_median = median(&binary_tight_samples);
    println!(
        "ternary_vs_binary_tight_median_ratio={:.2}",
        ratio(median(&ternary_samples), tight_median)
    );
    println!(
        "hybrid_vs_binary_tight_median_ratio={:.2}",
        ratio(median(&hybrid_samples), tight_median)
    );
    println!(
        "packed_roundtrip_vs_binary_tight_median_ratio={:.2}",
        ratio(median(&packed_samples), tight_median)
    );

    println!("large_input_count={LARGE_VALUES}");
    println!("large_samples={LARGE_SAMPLES}");
    println!("large_binary_i16_storage_bytes={large_i16_storage_bytes}");
    println!("large_binary_bitpacked_11bit_storage_bytes={large_bitpacked_storage_bytes}");
    println!("large_packed_balanced_storage_bytes={large_packed_storage_bytes}");
    report("large_binary_i64_tight", &large_binary_samples);
    report("large_packed_decode", &large_packed_decode_samples);
    report("large_packed_roundtrip", &large_packed_roundtrip_samples);
    println!("large_result_binary={large_binary_result}");
    println!("large_result_packed_decode={large_packed_decode_result}");
    println!("large_result_packed_roundtrip={large_packed_roundtrip_result}");
    let large_binary_median = median(&large_binary_samples);
    println!(
        "large_packed_decode_vs_binary_median_ratio={:.2}",
        ratio(median(&large_packed_decode_samples), large_binary_median)
    );
    println!(
        "large_packed_roundtrip_vs_binary_median_ratio={:.2}",
        ratio(median(&large_packed_roundtrip_samples), large_binary_median)
    );
    println!(
        "note=single-host diagnostic only; ratios are informational, not acceptance thresholds; compare identical toolchains and quiet hosts"
    );
    Ok(())
}
