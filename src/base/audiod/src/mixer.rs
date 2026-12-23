//! Sample queueing and mixing. No OS dependencies, so it can be tested on any host
//! with `rustc --test mixer.rs`.

use std::collections::VecDeque;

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

/// Gain for a volume of 0 to 100. Cubic, to follow perceived loudness.
pub fn gain(volume: u8) -> f32 {
    (f32::from(volume.min(100)) / 100.0).powi(3)
}

/// Removes up to one period from `queue` and adds it to `mix`.
pub fn mix_into(mix: &mut AudioChunk, queue: &mut VecDeque<Frame>, gain: f32) {
    let frames = queue.len().min(PERIOD_FRAMES);
    for (out, (left, right)) in mix.iter_mut().zip(queue.drain(..frames)) {
        out.0 = out.0.saturating_add((f32::from(left) * gain) as i16);
        out.1 = out.1.saturating_add((f32::from(right) * gain) as i16);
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
        let mut mix = [(i16::MAX, i16::MIN); PERIOD_FRAMES];
        let mut q: VecDeque<Frame> = std::iter::repeat((100, -100))
            .take(PERIOD_FRAMES + 3)
            .collect();
        mix_into(&mut mix, &mut q, gain(100));
        assert_eq!(mix[0], (i16::MAX, i16::MIN));
        assert_eq!(q.len(), 3);
    }

    #[test]
    fn volume_is_cubic_and_clamped() {
        assert_eq!(gain(0), 0.0);
        assert_eq!(gain(50), 0.125);
        assert_eq!(gain(200), 1.0);
    }

    #[test]
    fn bytes_round_trip() {
        let mut chunk = [(0, 0); PERIOD_FRAMES];
        chunk[0] = (-2, 300);
        let mut q = VecDeque::new();
        enqueue(&mut q, &to_bytes(&chunk));
        assert_eq!(q[0], (-2, 300));
    }
}
