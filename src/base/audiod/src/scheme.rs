//! The `audio:` scheme. Opening the root gives a playback stream, `volume` the volume.

use std::collections::VecDeque;
use std::str;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use redox_scheme::scheme::SchemeSync;
use redox_scheme::{CallerCtx, OpenResult};
use scheme_utils::HandleMap;
use syscall::error::{Error, Result, EACCES, EBADF, EINVAL, ENOENT, EWOULDBLOCK};
use syscall::schemev2::NewFdFlags;

use crate::mixer::{self, AudioChunk, Frame, FRAME_BYTES, PERIOD_FRAMES};

enum Handle {
    Audio(VecDeque<Frame>),
    // TODO: move volume to audiohw:?
    Volume,
    SchemeRoot,
}

/// State shared between the scheme thread and the output thread.
pub struct Streams {
    handles: HandleMap<Handle>,
    volume: u8,
}

impl Streams {
    /// Takes the next period from every stream and mixes them.
    pub fn next_chunk(&mut self) -> AudioChunk {
        let mut mix = [(0, 0); PERIOD_FRAMES];
        let gain = mixer::gain(self.volume);
        for handle in self.handles.values_mut() {
            if let Handle::Audio(queue) = handle {
                mixer::mix_into(&mut mix, queue, gain);
            }
        }
        mix
    }
}

pub type SharedStreams = Arc<Mutex<Streams>>;

pub fn lock(streams: &SharedStreams) -> MutexGuard<'_, Streams> {
    streams.lock().unwrap_or_else(PoisonError::into_inner)
}

pub struct AudioScheme {
    pub streams: SharedStreams,
}

impl AudioScheme {
    pub fn new() -> Self {
        Self {
            streams: Arc::new(Mutex::new(Streams {
                handles: HandleMap::new(),
                volume: 50,
            })),
        }
    }
}

impl SchemeSync for AudioScheme {
    fn scheme_root(&mut self) -> Result<usize> {
        Ok(lock(&self.streams).handles.insert(Handle::SchemeRoot))
    }

    fn openat(
        &mut self,
        dirfd: usize,
        path: &str,
        _flags: usize,
        _fcntl_flags: u32,
        _ctx: &CallerCtx,
    ) -> Result<OpenResult> {
        let mut streams = lock(&self.streams);

        if !matches!(streams.handles.get(dirfd)?, Handle::SchemeRoot) {
            return Err(Error::new(EACCES));
        }

        let (handle, flags) = match path.trim_matches('/') {
            "" => (Handle::Audio(VecDeque::new()), NewFdFlags::empty()),
            "volume" => (Handle::Volume, NewFdFlags::POSITIONED),
            _ => return Err(Error::new(ENOENT)),
        };

        let number = streams.handles.insert(handle);

        Ok(OpenResult::ThisScheme { number, flags })
    }

    fn read(
        &mut self,
        id: usize,
        buf: &mut [u8],
        off: u64,
        _flags: u32,
        _ctx: &CallerCtx,
    ) -> Result<usize> {
        let streams = lock(&self.streams);

        match streams.handles.get(id)? {
            Handle::Volume => {
                let text = streams.volume.to_string();
                let off = usize::try_from(off).unwrap_or(usize::MAX);
                let src = text.as_bytes().get(off..).unwrap_or(&[]);
                let len = src.len().min(buf.len());
                buf[..len].copy_from_slice(&src[..len]);
                Ok(len)
            }
            // TODO: audio input
            Handle::Audio(_) | Handle::SchemeRoot => Err(Error::new(EBADF)),
        }
    }

    fn write(
        &mut self,
        id: usize,
        buf: &[u8],
        offset: u64,
        _flags: u32,
        _ctx: &CallerCtx,
    ) -> Result<usize> {
        let mut streams = lock(&self.streams);

        match streams.handles.get_mut(id)? {
            Handle::Audio(queue) => {
                if buf.is_empty() {
                    return Ok(0);
                }
                if buf.len() < FRAME_BYTES {
                    return Err(Error::new(EINVAL));
                }
                match mixer::enqueue(queue, buf) {
                    // Full: the request is retried after the next period is taken.
                    0 => Err(Error::new(EWOULDBLOCK)),
                    written => Ok(written),
                }
            }
            Handle::Volume => {
                if offset != 0 {
                    return Ok(0);
                }
                let volume = str::from_utf8(buf)
                    .ok()
                    .and_then(|text| text.trim().parse::<u8>().ok())
                    .filter(|volume| *volume <= 100)
                    .ok_or(Error::new(EINVAL))?;
                streams.volume = volume;
                Ok(buf.len())
            }
            Handle::SchemeRoot => Err(Error::new(EBADF)),
        }
    }

    fn on_close(&mut self, id: usize) {
        lock(&self.streams).handles.remove(id);
    }
}
