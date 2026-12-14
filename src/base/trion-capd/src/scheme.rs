use redox_scheme::scheme::SchemeSync;
use redox_scheme::{CallerCtx, OpenResult};
use scheme_utils::FpathWriter;
use syscall::data::Stat;
use syscall::dirent::{DirEntry, DirentBuf, DirentKind};
use syscall::error::{Error, Result, EACCES, EBADF, EIO, EISDIR, ENOENT, ENOTDIR};
use syscall::flag::{MODE_DIR, MODE_FILE, O_DIRECTORY, O_WRONLY};
use syscall::schemev2::NewFdFlags;
use trion_telemetry::redox::RedoxSysStatCollector;
use trion_telemetry::ResourceSnapshot;

const ROOT_ID: usize = 1;
const CAPABILITIES_ID: usize = 2;
const RUNTIME_POLICY_ID: usize = 3;
const HARDWARE_EVIDENCE_ID: usize = 4;
const TELEMETRY_ID: usize = 5;
const FILE_NAMES: &[&str] = &[
    "capabilities",
    "runtime-policy",
    "hardware-evidence",
    "telemetry",
];

/// Whether an open request asks for write access.
///
/// Redox encodes the access mode as `O_RDONLY = 0x1_0000`, `O_WRONLY = 0x2_0000` and
/// `O_RDWR = 0x3_0000`, so `O_RDWR` contains the `O_RDONLY` bit. A mask such as
/// `O_WRONLY | O_RDWR` therefore also matches a plain read-only open and denies every
/// reader. The write bit alone identifies both `O_WRONLY` and `O_RDWR`, and leaves
/// `O_RDONLY` (and a request with no access-mode bits) as read access.
fn requests_write_access(flags: usize) -> bool {
    flags & O_WRONLY != 0
}

pub struct CapabilityScheme {
    capabilities: Vec<u8>,
    runtime_policy: Vec<u8>,
    hardware_evidence: Vec<u8>,
    telemetry: RedoxSysStatCollector,
    telemetry_report: Vec<u8>,
}

impl CapabilityScheme {
    pub fn new(capabilities: String, runtime_policy: String, hardware_evidence: String) -> Self {
        let telemetry_report = serde_json::to_vec(&ResourceSnapshot {
            timestamp_ns: 0,
            cpu_utilization_bps: None,
            memory_used_bytes: None,
            memory_total_bytes: None,
            storage_read_bytes: None,
            storage_written_bytes: None,
            network_rx_bytes: None,
            network_tx_bytes: None,
            temperature_millicelsius: None,
            power_milliwatts: None,
        })
        .expect("empty telemetry snapshot must serialize");

        Self {
            capabilities: capabilities.into_bytes(),
            runtime_policy: runtime_policy.into_bytes(),
            hardware_evidence: hardware_evidence.into_bytes(),
            telemetry: RedoxSysStatCollector::new(),
            telemetry_report,
        }
    }

    fn content(&self, id: usize) -> Result<Vec<u8>> {
        match id {
            CAPABILITIES_ID => Ok(self.capabilities.clone()),
            RUNTIME_POLICY_ID => Ok(self.runtime_policy.clone()),
            HARDWARE_EVIDENCE_ID => Ok(self.hardware_evidence.clone()),
            TELEMETRY_ID => Ok(self.telemetry_report.clone()),
            _ => Err(Error::new(EBADF)),
        }
    }

    fn refresh_telemetry(&mut self) -> Result<()> {
        let snapshot = self.telemetry.collect().map_err(|_| Error::new(EIO))?;
        self.telemetry_report = serde_json::to_vec(&snapshot).map_err(|_| Error::new(EIO))?;
        Ok(())
    }
}

impl SchemeSync for CapabilityScheme {
    fn scheme_root(&mut self) -> Result<usize> {
        Ok(ROOT_ID)
    }

    fn openat(
        &mut self,
        dirfd: usize,
        path: &str,
        flags: usize,
        _fcntl_flags: u32,
        _ctx: &CallerCtx,
    ) -> Result<OpenResult> {
        if dirfd != ROOT_ID {
            return Err(Error::new(EACCES));
        }

        let path = path.trim_matches('/');
        if path.is_empty() {
            return if flags & O_DIRECTORY != 0 {
                Ok(OpenResult::ThisScheme {
                    number: ROOT_ID,
                    flags: NewFdFlags::POSITIONED,
                })
            } else {
                Err(Error::new(EISDIR))
            };
        }

        if flags & O_DIRECTORY != 0 {
            return Err(Error::new(ENOTDIR));
        }
        if requests_write_access(flags) {
            return Err(Error::new(EACCES));
        }

        let id = match path {
            "capabilities" => CAPABILITIES_ID,
            "runtime-policy" => RUNTIME_POLICY_ID,
            "hardware-evidence" => HARDWARE_EVIDENCE_ID,
            "telemetry" => TELEMETRY_ID,
            _ => return Err(Error::new(ENOENT)),
        };

        Ok(OpenResult::ThisScheme {
            number: id,
            flags: NewFdFlags::POSITIONED,
        })
    }

    fn read(
        &mut self,
        id: usize,
        buf: &mut [u8],
        offset: u64,
        _flags: u32,
        _ctx: &CallerCtx,
    ) -> Result<usize> {
        if id == ROOT_ID {
            return Err(Error::new(EISDIR));
        }
        // Refresh only at the beginning of a read. Metadata operations such as
        // fstat/fsize/fcntl must not consume CPU samples or distort utilization.
        if id == TELEMETRY_ID && offset == 0 {
            self.refresh_telemetry()?;
        }
        let content = self.content(id)?;
        let Ok(start) = usize::try_from(offset) else {
            return Ok(0);
        };
        if start >= content.len() {
            return Ok(0);
        }
        let count = buf.len().min(content.len() - start);
        buf[..count].copy_from_slice(&content[start..start + count]);
        Ok(count)
    }

    fn write(
        &mut self,
        _id: usize,
        _buf: &[u8],
        _offset: u64,
        _flags: u32,
        _ctx: &CallerCtx,
    ) -> Result<usize> {
        Err(Error::new(EACCES))
    }

    fn fcntl(&mut self, id: usize, _cmd: usize, _arg: usize, _ctx: &CallerCtx) -> Result<usize> {
        if id == ROOT_ID {
            return Ok(0);
        }
        self.content(id)?;
        Ok(0)
    }

    fn fsize(&mut self, id: usize, _ctx: &CallerCtx) -> Result<u64> {
        if id == ROOT_ID {
            return Ok(FILE_NAMES.len() as u64);
        }
        Ok(self.content(id)?.len() as u64)
    }

    fn getdents<'buf>(
        &mut self,
        id: usize,
        mut buf: DirentBuf<&'buf mut [u8]>,
        opaque_offset: u64,
    ) -> Result<DirentBuf<&'buf mut [u8]>> {
        if id != ROOT_ID {
            return Err(Error::new(ENOTDIR));
        }
        let Ok(offset) = usize::try_from(opaque_offset) else {
            return Ok(buf);
        };

        for (index, name) in FILE_NAMES.iter().enumerate().skip(offset) {
            buf.entry(DirEntry {
                inode: index as u64,
                name,
                kind: DirentKind::Unspecified,
                next_opaque_id: index as u64 + 1,
            })?;
        }
        Ok(buf)
    }

    fn fpath(&mut self, id: usize, buf: &mut [u8], _ctx: &CallerCtx) -> Result<usize> {
        let path = match id {
            ROOT_ID => "trion:",
            CAPABILITIES_ID => "trion:capabilities",
            RUNTIME_POLICY_ID => "trion:runtime-policy",
            HARDWARE_EVIDENCE_ID => "trion:hardware-evidence",
            TELEMETRY_ID => "trion:telemetry",
            _ => return Err(Error::new(EBADF)),
        };
        FpathWriter::with(buf, path, |_| Ok(()))
    }

    fn fstat(&mut self, id: usize, stat: &mut Stat, _ctx: &CallerCtx) -> Result<()> {
        if id == ROOT_ID {
            stat.st_mode = MODE_DIR | 0o555;
            stat.st_size = FILE_NAMES.len() as u64;
            stat.st_blksize = 4096;
            stat.st_blocks = 0;
            stat.st_nlink = 2;
            return Ok(());
        }

        let content = self.content(id)?;
        stat.st_mode = MODE_FILE | 0o444;
        stat.st_size = content.len() as u64;
        stat.st_blocks = content.len().div_ceil(512) as u64;
        stat.st_blksize = 4096;
        stat.st_nlink = 1;
        Ok(())
    }

    fn fsync(&mut self, id: usize, _ctx: &CallerCtx) -> Result<()> {
        if id == ROOT_ID {
            return Ok(());
        }
        self.content(id)?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use syscall::dirent::DirentIter;
    use syscall::flag::{O_RDONLY, O_RDWR};

    use super::*;

    fn caller() -> CallerCtx {
        // Id wraps a u32; every bit pattern, including zero, is a valid request id.
        let id = unsafe { std::mem::zeroed() };
        CallerCtx {
            pid: 1,
            uid: 0,
            gid: 0,
            id,
        }
    }

    #[test]
    fn report_handles_are_read_only_and_offset_aware() {
        let mut scheme = CapabilityScheme::new(
            "capability-report".into(),
            "runtime-policy".into(),
            "hardware-evidence".into(),
        );
        let mut output = [0u8; 8];
        let ctx = caller();
        let read = scheme
            .read(CAPABILITIES_ID, &mut output, 3, 0, &ctx)
            .unwrap();
        assert_eq!(&output[..read], b"ability-");
        assert_eq!(scheme.fsize(CAPABILITIES_ID, &ctx).unwrap(), 17);
        assert_eq!(
            scheme
                .write(CAPABILITIES_ID, b"overwrite", 0, 0, &ctx)
                .unwrap_err()
                .errno,
            EACCES
        );
    }

    #[test]
    fn directory_lists_all_read_only_reports() {
        let mut scheme = CapabilityScheme::new(String::new(), String::new(), String::new());
        let mut bytes = [0u8; 256];
        let header_size = std::mem::size_of::<syscall::dirent::DirentHeader>() as u16;
        let buffer = DirentBuf::new(&mut bytes[..], header_size).unwrap();
        let entries = scheme.getdents(ROOT_ID, buffer, 0).unwrap();
        let written = entries.finalize();
        let mut entry_count = 0;
        for entry in DirentIter::new(&bytes[..written]) {
            entry.unwrap();
            entry_count += 1;
        }
        assert_eq!(entry_count, 4);
        assert_eq!(FILE_NAMES.len(), 4);
    }

    #[test]
    fn telemetry_metadata_does_not_trigger_a_collection() {
        let mut scheme = CapabilityScheme::new(String::new(), String::new(), String::new());
        let ctx = caller();
        let initial = scheme.telemetry_report.clone();
        assert_eq!(
            scheme.fsize(TELEMETRY_ID, &ctx).unwrap(),
            initial.len() as u64
        );
        let mut stat = unsafe { std::mem::zeroed::<Stat>() };
        scheme.fstat(TELEMETRY_ID, &mut stat, &ctx).unwrap();
        assert_eq!(stat.st_size, initial.len() as u64);
        scheme.fcntl(TELEMETRY_ID, 0, 0, &ctx).unwrap();
        assert_eq!(scheme.telemetry_report, initial);
    }

    /// Regression for the boot blocker: `trion-cap-check` reads each report with
    /// `std::fs::read_to_string`, which opens with `O_RDONLY`. Because `O_RDWR` contains the
    /// `O_RDONLY` bit, the former `O_WRONLY | O_RDWR` mask denied every reader with EACCES.
    #[test]
    fn read_only_open_is_granted_for_every_report() {
        let mut scheme = CapabilityScheme::new(
            "capability-report".into(),
            "runtime-policy".into(),
            "hardware-evidence".into(),
        );
        let ctx = caller();
        for name in FILE_NAMES {
            for flags in [O_RDONLY, 0] {
                let opened = scheme.openat(ROOT_ID, name, flags, 0, &ctx);
                assert!(
                    matches!(opened, Ok(OpenResult::ThisScheme { .. })),
                    "read-only open of {name} with flags {flags:#x} must be granted"
                );
            }
        }
        // The same open followed by a read returns the report text.
        let Ok(OpenResult::ThisScheme { number, .. }) =
            scheme.openat(ROOT_ID, "capabilities", O_RDONLY, 0, &ctx)
        else {
            panic!("capabilities must open read-only");
        };
        let mut output = [0u8; 32];
        let read = scheme.read(number, &mut output, 0, 0, &ctx).unwrap();
        assert_eq!(&output[..read], b"capability-report");
    }

    #[test]
    fn write_access_is_denied_for_every_report() {
        let mut scheme = CapabilityScheme::new(String::new(), String::new(), String::new());
        let ctx = caller();
        for name in FILE_NAMES {
            for flags in [O_WRONLY, O_RDWR, O_RDONLY | O_WRONLY] {
                assert!(
                    matches!(
                        scheme.openat(ROOT_ID, name, flags, 0, &ctx),
                        Err(error) if error.errno == EACCES
                    ),
                    "write access to {name} with flags {flags:#x} must be denied"
                );
            }
        }
    }

    #[test]
    fn write_access_detection_follows_the_access_mode_encoding() {
        assert!(!requests_write_access(0));
        assert!(!requests_write_access(O_RDONLY));
        assert!(!requests_write_access(O_RDONLY | O_DIRECTORY));
        assert!(requests_write_access(O_WRONLY));
        assert!(requests_write_access(O_RDWR));
    }

    #[test]
    fn open_rejects_write_access_and_unknown_paths() {
        let mut scheme = CapabilityScheme::new(String::new(), String::new(), String::new());
        let ctx = caller();
        assert!(matches!(
            scheme.openat(ROOT_ID, "capabilities", O_WRONLY, 0, &ctx),
            Err(error) if error.errno == EACCES
        ));
        assert!(matches!(
            scheme.openat(ROOT_ID, "missing", 0, 0, &ctx),
            Err(error) if error.errno == ENOENT
        ));
    }

    #[test]
    fn unknown_handles_are_rejected() {
        let mut scheme = CapabilityScheme::new(String::new(), String::new(), String::new());
        assert_eq!(
            scheme
                .read(99, &mut [0; 1], 0, 0, &caller())
                .unwrap_err()
                .errno,
            EBADF
        );
    }
}
