use std::io::{self, Read, Seek, SeekFrom};

pub use gpt::disk::LogicalBlockSize;
use uuid::Uuid;

/// A union of the MBR and GPT partition entry.
#[derive(Clone, Debug, Eq, Hash, PartialEq)]
pub struct Partition {
    /// The starting logical block number.
    pub start_lba: u64,
    /// The size of the partition in sectors.
    pub size: u64,
    pub flags: Option<u64>,
    pub name: Option<String>,
    pub uuid: Option<Uuid>,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum PartitionTableKind {
    Mbr,
    Gpt,
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct PartitionTable {
    pub partitions: Vec<Partition>,
    pub kind: PartitionTableKind,
}

fn invalid_data(message: &'static str) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, message)
}

fn device_size_blocks<D: Seek>(
    device: &mut D,
    sector_size: LogicalBlockSize,
) -> io::Result<u64> {
    let block_size = u64::from(sector_size);
    if block_size == 0 {
        return Err(invalid_data("logical block size is zero"));
    }
    let position = device.stream_position()?;
    let bytes = device.seek(SeekFrom::End(0))?;
    device.seek(SeekFrom::Start(position))?;
    if bytes % block_size != 0 {
        return Err(invalid_data("device size is not a whole number of logical blocks"));
    }
    Ok(bytes / block_size)
}

/// Validate every partition against the device and reject overlapping ranges.
fn validate_partitions(partitions: &[Partition], device_blocks: u64) -> io::Result<()> {
    let mut ranges = Vec::with_capacity(partitions.len());
    for partition in partitions {
        if partition.size == 0 {
            return Err(invalid_data("partition has zero length"));
        }
        let end = partition
            .start_lba
            .checked_add(partition.size)
            .ok_or_else(|| invalid_data("partition LBA range overflows"))?;
        if end > device_blocks {
            return Err(invalid_data("partition extends beyond the device"));
        }
        ranges.push((partition.start_lba, end));
    }

    ranges.sort_unstable();
    for pair in ranges.windows(2) {
        if pair[1].0 < pair[0].1 {
            return Err(invalid_data("partition ranges overlap"));
        }
    }
    Ok(())
}

fn get_gpt_partitions<D: Read + Seek>(
    device: &mut D,
    sector_size: LogicalBlockSize,
) -> io::Result<PartitionTable> {
    let device_blocks = device_size_blocks(device, sector_size)?;
    let header = gpt::header::read_header_from_arbitrary_device(device, sector_size)?;
    let raw_partitions = gpt::partition::file_read_partitions(device, &header, sector_size)?;

    let partitions = raw_partitions
        .into_iter()
        .map(|(_, part)| {
            let size = part
                .last_lba
                .checked_sub(part.first_lba)
                .and_then(|blocks_before_last| blocks_before_last.checked_add(1))
                .ok_or_else(|| invalid_data("GPT partition has an invalid LBA range"))?;
            Ok(Partition {
                flags: Some(part.flags),
                size,
                name: Some(part.name.clone()),
                uuid: Some(part.part_guid),
                start_lba: part.first_lba,
            })
        })
        .collect::<io::Result<Vec<_>>>()?;

    validate_partitions(&partitions, device_blocks)?;
    Ok(PartitionTable {
        partitions,
        kind: PartitionTableKind::Gpt,
    })
}

fn get_mbr_partitions<D: Read + Seek>(
    device: &mut D,
    sector_size: LogicalBlockSize,
) -> io::Result<Option<PartitionTable>> {
    let device_blocks = device_size_blocks(device, sector_size)?;
    let Some(header) = crate::mbr::read_header(device)? else {
        return Ok(None);
    };

    let entries: Vec<_> = header.partitions().collect();
    // A protective MBR means this disk expects GPT. Never expose its 0xEE
    // compatibility entry as an ordinary MBR partition when GPT parsing fails.
    if entries.iter().any(|entry| entry.sys_id == 0xEE) {
        return Err(invalid_data("protective MBR present but GPT is invalid"));
    }

    let partitions: Vec<_> = entries
        .into_iter()
        .map(|partition| Partition {
            name: None,
            uuid: None,
            flags: None,
            size: u64::from(partition.len),
            start_lba: u64::from(partition.rel_sector),
        })
        .collect();

    validate_partitions(&partitions, device_blocks)?;
    Ok(Some(PartitionTable {
        kind: PartitionTableKind::Mbr,
        partitions,
    }))
}

pub fn get_partitions<D: Read + Seek>(
    device: &mut D,
    sector_size: LogicalBlockSize,
) -> io::Result<Option<PartitionTable>> {
    match get_gpt_partitions(device, sector_size) {
        Ok(table) => Ok(Some(table)),
        Err(gpt_error) => match get_mbr_partitions(device, sector_size) {
            Ok(table) => Ok(table),
            Err(mbr_error) => {
                if mbr_error.kind() == io::ErrorKind::InvalidData {
                    Err(mbr_error)
                } else {
                    Err(gpt_error)
                }
            }
        },
    }
}

impl Partition {
    /// Return the byte offset if the LBA-to-byte conversion does not overflow.
    pub fn to_offset(&self, sector_size: LogicalBlockSize) -> Option<u64> {
        self.start_lba.checked_mul(u64::from(sector_size))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_zero_length_partitions() {
        assert_eq!(
            validate_partitions(
                &[Partition {
                    start_lba: 0,
                    size: 0,
                    flags: None,
                    name: None,
                    uuid: None,
                }],
                10,
            )
            .unwrap_err()
            .kind(),
            io::ErrorKind::InvalidData
        );
    }

    #[test]
    fn rejects_partition_ranges_that_overflow_or_exceed_device() {
        let partition = |start_lba, size| Partition {
            start_lba,
            size,
            flags: None,
            name: None,
            uuid: None,
        };
        assert!(validate_partitions(&[partition(u64::MAX, 2)], u64::MAX).is_err());
        assert!(validate_partitions(&[partition(9, 2)], 10).is_err());
    }

    #[test]
    fn rejects_overlapping_partition_ranges() {
        let partition = |start_lba, size| Partition {
            start_lba,
            size,
            flags: None,
            name: None,
            uuid: None,
        };
        assert!(validate_partitions(&[partition(1, 4), partition(4, 3)], 10).is_err());
    }

    #[test]
    fn accepts_adjacent_non_overlapping_partitions() {
        let partition = |start_lba, size| Partition {
            start_lba,
            size,
            flags: None,
            name: None,
            uuid: None,
        };
        assert!(validate_partitions(&[partition(1, 3), partition(4, 6)], 10).is_ok());
    }

    #[test]
    fn partition_byte_offset_is_checked() {
        let partition = Partition {
            start_lba: u64::MAX,
            size: 1,
            flags: None,
            name: None,
            uuid: None,
        };
        assert_eq!(partition.to_offset(LogicalBlockSize::Lb4096), None);
    }
}
