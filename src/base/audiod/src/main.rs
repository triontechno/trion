//! The audio daemon: mixes client streams and sends them to the audiohw: driver.
//!
//! Without a usable driver (for example in QEMU with no sound card) the daemon still
//! starts and discards audio at playback speed, so boot and clients are not blocked.

use std::time::Duration;
use std::{process, thread};

use anyhow::{anyhow, Context};
use daemon::SchemeDaemon;
use ioslice::IoSlice;
use libredox::{flag, Fd};
use redox_scheme::Socket;
use scheme_utils::ReadinessBased;

use self::mixer::PERIOD_FRAMES;
use self::scheme::{lock, AudioScheme, SharedStreams};

mod mixer;
mod scheme;

/// Sample rate used to pace output when there is no hardware.
const SAMPLE_RATE: u64 = 44_100;

/// Only needed so that SIGUSR1 interrupts the blocking scheme read.
extern "C" fn wake_handler(_signal: usize) {}

fn install_wake_handler() -> anyhow::Result<()> {
    // SAFETY: an all-zero sigaction is valid, and the handler does nothing.
    let mut action: libc::sigaction = unsafe { core::mem::zeroed() };
    unsafe { libc::sigemptyset(&mut action.sa_mask) };
    action.sa_sigaction = wake_handler as *const () as usize;
    libredox::call::sigaction(flag::SIGUSR1, Some(&action), None)
        .context("failed to install the SIGUSR1 handler")?;
    Ok(())
}

/// Wakes the scheme thread so that writers blocked on a full queue are retried.
fn wake(pid: usize) {
    if let Err(err) = libredox::call::kill(pid, flag::SIGUSR1 as u32) {
        eprintln!("audiod: failed to wake the scheme thread: {err}");
    }
}

/// Consumes audio at playback speed without playing it.
fn discard_output(streams: &SharedStreams, pid: usize) -> ! {
    let period = Duration::from_micros(PERIOD_FRAMES as u64 * 1_000_000 / SAMPLE_RATE);
    loop {
        lock(streams).next_chunk();
        wake(pid);
        thread::sleep(period);
    }
}

fn ring_output(streams: &SharedStreams, pid: usize, shm_fd: Fd) -> anyhow::Result<()> {
    let mut ring = redox_rings::user::Producer::<mixer::AudioChunk>::from_fd(shm_fd, false, None)
        .map_err(|err| anyhow!("failed to map the audio ring: {err}"))?;
    loop {
        let chunk = lock(streams).next_chunk();
        wake(pid);
        while ring.push(chunk).is_err() {
            thread::sleep(Duration::from_millis(1));
        }
    }
}

fn write_output(streams: &SharedStreams, pid: usize, hw_file: &Fd) -> anyhow::Result<()> {
    loop {
        let chunk = lock(streams).next_chunk();
        wake(pid);

        let bytes = mixer::to_bytes(&chunk);
        let mut rest = &bytes[..];
        while !rest.is_empty() {
            match hw_file.write(rest) {
                Ok(0) => return Err(anyhow!("audio driver accepted no data")),
                Ok(written) => rest = &rest[written.min(rest.len())..],
                Err(err) if err.errno() == libredox::errno::EINTR => {}
                Err(err) => return Err(err).context("failed to write to the audio driver"),
            }
        }
    }
}

/// Runs on its own thread. If the hardware fails, keeps consuming audio.
fn output(streams: SharedStreams, pid: usize, hw_file: Option<Fd>) {
    if let Some(hw_file) = hw_file {
        let result = match hw_file.openat("audio_shm", 0, 0) {
            Ok(shm_fd) => ring_output(&streams, pid, shm_fd),
            Err(_) => write_output(&streams, pid, &hw_file),
        };
        if let Err(err) = result {
            eprintln!("audiod: {err:#}; discarding audio");
        }
    }
    discard_output(&streams, pid)
}

fn run(daemon: SchemeDaemon) -> anyhow::Result<()> {
    install_wake_handler()?;
    let pid = libredox::call::getpid()?;

    let hw_file = match Fd::open("/scheme/audiohw", flag::O_WRONLY | flag::O_CLOEXEC, 0) {
        Ok(file) => Some(file),
        Err(err) => {
            eprintln!("audiod: no audio hardware ({err}); discarding audio");
            None
        }
    };

    let socket = Socket::create().context("failed to create scheme")?;
    let mut scheme = AudioScheme::new();
    daemon
        .ready_sync_scheme(&socket, &mut scheme)
        .map_err(|err| anyhow!("failed to report readiness: {err}"))?;

    // Enter a constrained namespace
    let ns = libredox::call::mkns(&[
        IoSlice::new(b"memory"),
        IoSlice::new(b"rand"), // for HashMap
    ])
    .context("failed to make namespace")?;
    libredox::call::setns(ns).context("failed to set namespace")?;

    let streams = scheme.streams.clone();
    thread::spawn(move || output(streams, pid, hw_file));

    let mut readiness = ReadinessBased::new(Box::new(socket), 16);

    loop {
        readiness.read_and_process_requests(&mut scheme)?;
        readiness.poll_all_requests(&mut scheme)?;
        readiness.write_responses()?;
    }
}

fn inner(daemon: SchemeDaemon) -> ! {
    match run(daemon) {
        Ok(()) => process::exit(0),
        Err(err) => {
            eprintln!("audiod: {err:#}");
            process::exit(1);
        }
    }
}

fn main() {
    SchemeDaemon::new(inner);
}
