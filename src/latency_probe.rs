//! Opt-in stage timings for investigating remote interaction latency.
use hbb_common::log;
use std::{
    cell::RefCell,
    ffi::OsStr,
    sync::OnceLock,
    time::{Duration, Instant},
};

#[derive(Clone, Copy, Debug)]
pub(crate) enum Stage {
    HostMouseQueue,
    HostMouseHandler,
    HostCaptureWait,
    HostEncode,
    HostVideoQueue,
    HostVideoWrite,
    ViewerDecodeQueue,
    ViewerDecode,
    ViewerSubmit,
}

const STAGE_COUNT: usize = Stage::ViewerSubmit as usize + 1;
const LIMITS_MS: [u128; 9] = [1, 4, 8, 16, 32, 64, 128, 256, 512];
const BUCKET_COUNT: usize = LIMITS_MS.len() + 1;

#[derive(Clone, Copy)]
struct Window {
    started: Option<Instant>,
    counts: [u32; BUCKET_COUNT],
    max_ms: u128,
}

impl Window {
    const EMPTY: Self = Self {
        started: None,
        counts: [0; BUCKET_COUNT],
        max_ms: 0,
    };

    fn add(&mut self, now: Instant, ms: u128) -> Option<Self> {
        let prior = if self
            .started
            .is_some_and(|at| now.duration_since(at) >= Duration::from_secs(1))
        {
            Some(std::mem::replace(self, Self::EMPTY))
        } else {
            None
        };
        self.started.get_or_insert(now);
        let index = LIMITS_MS.partition_point(|&limit| ms > limit);
        self.counts[index] = self.counts[index].saturating_add(1);
        self.max_ms = self.max_ms.max(ms);
        prior
    }
}

thread_local! {
    static WINDOWS: RefCell<[Window; STAGE_COUNT]> = const { RefCell::new([Window::EMPTY; STAGE_COUNT]) };
}

pub(crate) fn enabled() -> bool {
    static ENABLED: OnceLock<bool> = OnceLock::new();
    *ENABLED.get_or_init(|| {
        std::env::var_os("DESKBRIDGE_LATENCY_PROBE").as_deref() == Some(OsStr::new("1"))
    })
}

pub(crate) fn start() -> Option<Instant> {
    enabled().then(Instant::now)
}

pub(crate) fn finish(stage: Stage, started: Option<Instant>) {
    let Some(started) = started else {
        return;
    };
    let now = Instant::now();
    let elapsed = now.saturating_duration_since(started);
    let ms = (elapsed.as_micros() + 999) / 1000;
    let previous = WINDOWS.with(|windows| windows.borrow_mut()[stage as usize].add(now, ms));
    if let Some(window) = previous {
        log::info!(target: "deskbridge_latency", "[latency-probe] {stage:?} buckets_ms={:?} counts={:?} max_ms={}", LIMITS_MS, window.counts, window.max_ms);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn buckets_include_their_upper_bound_and_keep_outliers() {
        let now = Instant::now();
        let mut window = Window::EMPTY;
        for ms in [1, 4, 128, 513] {
            assert!(window.add(now, ms).is_none());
        }
        let previous = window.add(now + Duration::from_secs(1), 16).unwrap();
        assert_eq!(previous.counts, [1, 1, 0, 0, 0, 0, 1, 0, 0, 1]);
        assert_eq!(previous.max_ms, 513);
        assert_eq!(window.counts, [0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
    }
}
