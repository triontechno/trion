//! Disk scheme replacement when making live disk

#![feature(int_roundings)]

use std::collections::{BTreeMap, HashMap};
use std::fs::File;
use std::os::fd::AsRawFd;

use anyhow::{anyhow, Context};
use driver_block::{Disk, DiskScheme, ExecutorTrait, TrivialExecutor};
use libredox::call::MmapArgs;
use libredox::flag;
use syscall::error::*;
use syscall::PAGE_SIZE;

struct LiveDisk {
    original: &'static [u8],
    //TODO: drop overlay blocks if they match the original
    overlay: HashMap<u64, Box<[u8]>>,
}

impl LiveDisk {
    fn checked_byte_range(
        block: u64,
        length: usize,
        capacity: usize,
    ) -> Option<(usize, usize)> {
        let start = usize::try_from(block).ok()?.checked_mul(PAGE_SIZE)?;
        let end = start.checked_add(length)?;
        (end <= capacity).then_some((start, end))
    }

    fn new(phys: usize, size: usize) -> anyhow::Result<LiveDisk> {
        let start = phys.div_floor(PAGE_SIZE) * PAGE_SIZE;
        let requested_end = phys
            .checked_add(size)
            .context("phys + size overflow")?;
        let remainder = requested_end % PAGE_SIZE;
        let end = if remainder == 0 {
            requested_end
        } else {
            requested_end
                .checked_add(PAGE_SIZE - remainder)
                .context("page-aligned live-disk end overflow")?
        };
        let size = end - start;

        let original = unsafe {
            let file = File::open("/scheme/memory/physical")?;
            let base = libredox::call::mmap(MmapArgs {
                fd: file.as_raw_fd() as usize,
                addr: core::ptr::null_mut(),
                offset: start as u64,
                length: size,
                prot: flag::PROT_READ,
                flags: flag::MAP_SHARED,
            })
            .map_err(|err| anyhow!("failed to mmap livedisk: {}", err))?;

            // The mapping is read-only. Construct an immutable slice directly;
            // creating a mutable slice would violate Rust's aliasing rules.
            std::slice::from_raw_parts(base as *const u8, size)
        };

        Ok(LiveDisk {
            original,
            overlay: HashMap::new(),
        })
    }
}

impl Disk for LiveDisk {
    fn block_size(&self) -> u32 {
        PAGE_SIZE as u32
    }

    fn size(&self) -> u64 {
        self.original.len() as u64
    }

    async fn read(&mut self, mut block: u64, buffer: &mut [u8]) -> syscall::Result<usize> {
        Self::checked_byte_range(block, buffer.len(), self.original.len())
            .ok_or_else(|| syscall::Error::new(EINVAL))?;

        for chunk in buffer.chunks_mut(PAGE_SIZE) {
            let offset = usize::try_from(block)
                .ok()
                .and_then(|block| block.checked_mul(PAGE_SIZE))
                .ok_or_else(|| syscall::Error::new(EINVAL))?;
            match self.overlay.get(&block) {
                Some(overlay) => chunk.copy_from_slice(&overlay[..chunk.len()]),
                None => chunk.copy_from_slice(&self.original[offset..offset + chunk.len()]),
            }
            block = block
                .checked_add(1)
                .ok_or_else(|| syscall::Error::new(EINVAL))?;
        }
        Ok(buffer.len())
    }

    async fn write(&mut self, mut block: u64, buffer: &[u8]) -> syscall::Result<usize> {
        Self::checked_byte_range(block, buffer.len(), self.original.len())
            .ok_or_else(|| syscall::Error::new(EINVAL))?;

        for chunk in buffer.chunks(PAGE_SIZE) {
            let offset = usize::try_from(block)
                .ok()
                .and_then(|block| block.checked_mul(PAGE_SIZE))
                .ok_or_else(|| syscall::Error::new(EINVAL))?;
            self.overlay
                .entry(block)
                .or_insert_with(|| {
                    self.original[offset..offset + PAGE_SIZE]
                        .to_vec()
                        .into_boxed_slice()
                })[..chunk.len()]
                .copy_from_slice(chunk);
            block = block.checked_add(1).ok_or_else(|| syscall::Error::new(EINVAL))?;
        }
        Ok(buffer.len())
    }
}

fn main() {
    daemon::Daemon::new(daemon);
}

fn daemon(daemon: daemon::Daemon) -> ! {
    let mut phys = 0;
    let mut size = 0;

    // TODO: handle error
    for line in std::fs::read_to_string("/scheme/sys/env")
        .context("failed to read env")
        .unwrap()
        .lines()
    {
        let mut parts = line.splitn(2, '=');
        let name = parts.next().unwrap_or("");
        let value = parts.next().unwrap_or("");

        if name == "DISK_LIVE_ADDR" {
            phys = usize::from_str_radix(value, 16).unwrap_or(0);
        }

        if name == "DISK_LIVE_SIZE" {
            size = usize::from_str_radix(value, 16).unwrap_or(0);
        }
    }

    if phys == 0 || size == 0 {
        // No live disk data, no need to say anything or exit with
        daemon.ready();
        std::process::exit(0);
    }

    let event_queue = event::EventQueue::new().unwrap();

    event::user_data! {
        enum Event {
            Scheme,
        }
    };

    let mut scheme = DiskScheme::new(
        Some(daemon),
        "disk.live".to_owned(),
        BTreeMap::from([(
            0,
            LiveDisk::new(phys, size).unwrap_or_else(|err| {
                eprintln!("failed to initialize livedisk scheme: {}", err);
                std::process::exit(1)
            }),
        )]),
        &TrivialExecutor,
    );

    libredox::call::setrens(0, 0).expect("lived: failed to enter null namespace");

    event_queue
        .subscribe(
            scheme.event_handle().raw(),
            Event::Scheme,
            event::EventFlags::READ,
        )
        .unwrap();

    for event in event_queue {
        match event.unwrap().user_data {
            Event::Scheme => TrivialExecutor.block_on(scheme.tick()).unwrap(),
        }
    }

    std::process::exit(0);
}

#[cfg(test)]
mod tests {
    use super::{LiveDisk, PAGE_SIZE};

    #[test]
    fn checked_byte_range_accepts_exact_end_of_disk() {
        assert_eq!(
            LiveDisk::checked_byte_range(2, PAGE_SIZE, PAGE_SIZE * 3),
            Some((PAGE_SIZE * 2, PAGE_SIZE * 3))
        );
    }

    #[test]
    fn checked_byte_range_rejects_out_of_bounds_and_overflow() {
        assert_eq!(
            LiveDisk::checked_byte_range(3, 1, PAGE_SIZE * 3),
            None
        );
        assert_eq!(
            LiveDisk::checked_byte_range(u64::MAX, 1, usize::MAX),
            None
        );
        assert_eq!(
            LiveDisk::checked_byte_range(0, usize::MAX, PAGE_SIZE * 3),
            None
        );
    }

    #[test]
    fn checked_byte_range_accepts_empty_read_at_end() {
        assert_eq!(
            LiveDisk::checked_byte_range(3, 0, PAGE_SIZE * 3),
            Some((PAGE_SIZE * 3, PAGE_SIZE * 3))
        );
    }
}
