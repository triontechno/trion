//! Bounded PCM queues and mixing through nanoaudio's allocation-free DSP engine.

use std::collections::VecDeque;

use nanoaudio::{mix, Volume};

/// Frames per period, the strict buffer size of the audiohw: driver.
pub const PERIOD_FRAMES: usize = 512;
/// Most frames a single client may have queued.
pub const QUEUE_FRAMES: usize = 4096;
/// Bytes in one stereo frame of signed 16-bit little-endian PCM.
pub const FRAME_BYTES: usize = 4;

pub type Frame = (i16, i16);
pub type AudioChunk = [Frame; PERIOD_FRAMES];

/// Queues as many whole frames from `bytes` as fit and returns the bytes consumed.
pub fn enqueue(queue: &mut VecDeque<Frame>, bytes: &[u8]) -> usize {
    let room = QUEUE_FRAMES.saturating_sub(queue.len());
    let before = queue.len();
    queue.extend(bytes.chunks_exact(FRAME_BYTES).take(room).map(|f| {
        (
            i16::from_le_bytes([f[0], f[1]]),
            i16::from_le_bytes([f[2], f[3]]),
        )
    }));
    (queue.len() - before) * FRAME_BYTES
}

/// Maps the existing cubic master-volume curve to nanoaudio's Q4.12 gain.
pub fn gain(volume: u8) -> Volume {
    let volume = u32::from(volume.min(100));
    let raw = volume * volume * volume * u32::from(Volume::UNITY.raw())
        / (100 * 100 * 100);
    Volume::from_raw(raw as u16)
}

/// Removes up to one period from `queue` and mixes it into `mix` using nanoaudio.
///
/// The temporary interleaved buffers are fixed-size stack allocations. The audio
/// processing path therefore performs no heap allocation.
pub fn mix_into(mix: &mut AudioChunk, queue: &mut VecDeque<Frame>, volume: Volume) {
    let frames = queue.len().min(PERIOD_FRAMES);
    if frames == 0 {
        return;
    }

    let mut output = [0i16; PERIOD_FRAMES * 2];
    for (samples, (left, right)) in output.chunks_exact_mut(2).zip(mix.iter()) {
        samples[0] = *left;
        samples[1] = *right;
    }

    let mut input = [0i16; PERIOD_FRAMES * 2];
    for (samples, (left, right)) in input
        .chunks_exact_mut(2)
        .zip(queue.drain(..frames))
    {
        samples[0] = left;
        samples[1] = right;
    }

    mix(&mut output[..frames * 2], &input[..frames * 2], volume);

    for (frame, samples) in mix.iter_mut().zip(output.chunks_exact(2)) {
        *frame = (samples[0], samples[1]);
    }
}

/// Serialises a period as little-endian PCM.
pub fn to_bytes(chunk: &AudioChunk) -> [u8; PERIOD_FRAMES * FRAME_BYTES] {
    let mut bytes = [0; PERIOD_FRAMES * FRAME_BYTES];
    for (out, (left, right)) in bytes.chunks_exact_mut(FRAME_BYTES).zip(chunk) {
        out[..2].copy_from_slice(&left.to_le_bytes());
        out[2..].copy_from_slice(&right.to_le_bytes());
    }
    bytes
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn enqueue_takes_whole_frames_only() {
        let mut q = VecDeque::new();
        assert_eq!(enqueue(&mut q, &[1, 0, 2, 0, 9, 9]), 4);
        assert_eq!(q, [(1, 2)]);
    }

    #[test]
    fn enqueue_is_bounded() {
        let mut q = VecDeque::new();
        let big = vec![0; (QUEUE_FRAMES + 10) * FRAME_BYTES];
        assert_eq!(enqueue(&mut q, &big), QUEUE_FRAMES * FRAME_BYTES);
        assert_eq!(enqueue(&mut q, &big), 0);
    }

    #[test]
    fn mixing_saturates_and_drains_one_period() {
        let mut output = [(i16::MAX, i16::MIN); PERIOD_FRAMES];
        let mut q: VecDeque<Frame> = std::iter::repeat((100, -100))
            .take(PERIOD_FRAMES + 3)
            .collect();
        mix_into(&mut output, &mut q, gain(100));
        assert_eq!(output[0], (i16::MAX, i16::MIN));
        assert_eq!(q.len(), 3);
    }

    #[test]
    fn volume_preserves_the_cubic_curve() {
        assert_eq!(gain(0).raw(), 0);
        assert_eq!(gain(50).raw(), 512);
        assert_eq!(gain(100).raw(), 4096);
        assert_eq!(gain(200).raw(), 4096);
    }

    #[test]
    fn mixing_preserves_stereo_channels() {
        let mut output = [(0, 0); PERIOD_FRAMES];
        let mut q = VecDeque::from([(1200, -700)]);
        mix_into(&mut output, &mut q, gain(100));
        assert_eq!(output[0], (1200, -700));
    }

    #[test]
    fn bytes_round_trip() {
        let mut chunk = [(0, 0); PERIOD_FRAMES];
        chunk[0] = (-2, 300);
        let bytes = to_bytes(&chunk);
        assert_eq!(&bytes[..FRAME_BYTES], &[-2i16.to_le_bytes(), 300i16.to_le_bytes()].concat());
    }
}
