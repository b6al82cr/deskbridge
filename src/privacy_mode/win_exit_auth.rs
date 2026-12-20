//! Password-gated local exit for Windows privacy mode.
//!
//! While privacy mode is on, Ctrl+P no longer turns it off directly. The
//! server asks the UI process to show a full-screen password prompt; once the
//! prompt covers the desktop the privacy overlays are hidden, local input is
//! released to the prompt window and the controller's injected input is
//! suspended. Only the permanent password turns privacy mode off.

use super::{
    win_topmost_window::{
        find_privacy_hwnds, rect_covers, WM_RUSTDESK_HIDE_WINDOWS, WM_RUSTDESK_SHOW_WINDOWS,
    },
    PrivacyModeState, INVALID_PRIVACY_MODE_CONN_ID, PRIVACY_MODE_IMPL_WIN_VIRTUAL_DISPLAY,
};
use crate::ipc::PrivacyExitSnapshot;
use hbb_common::{log, tokio::sync::watch};
use std::{
    sync::{
        atomic::{AtomicBool, Ordering},
        Mutex,
    },
    time::{Duration, Instant},
};
use winapi::{
    shared::windef::{HWND, RECT},
    um::winuser::{
        BringWindowToTop, FindWindowW, GetWindowRect, PostMessageA, SetForegroundWindow,
        SetWindowPos, HWND_TOPMOST, KEYEVENTF_KEYUP, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE,
        VK_MENU,
    },
};

/// Must match `kPrivacyExitPromptWindowTitle` on the Flutter side.
pub(crate) const PROMPT_WINDOW_TITLE: &str = "DeskBridgePrivacyExitPrompt";
pub(crate) const PHASE_IDLE: &str = "idle";
pub(crate) const PHASE_REQUESTED: &str = "requested";
pub(crate) const PHASE_ACTIVE: &str = "active";

const MAX_ATTEMPTS: u32 = 5;
const REQUEST_TIMEOUT: Duration = Duration::from_secs(12);
const ACTIVE_TIMEOUT: Duration = Duration::from_secs(180);

pub(crate) enum CtrlPOutcome {
    /// A password prompt was requested; the caller must keep privacy mode on.
    Requested,
    /// A prompt is already pending or active.
    Ignored,
    /// No prompt is needed (no permanent password or virtual display mode).
    ExitDirectly,
}

struct State {
    version: u64,
    request_id: u64,
    phase: &'static str,
    conn_id: i32,
    attempts: u32,
    last_activity: Instant,
}

lazy_static::lazy_static! {
    static ref STATE: Mutex<State> = Mutex::new(State {
        version: 0,
        request_id: 0,
        phase: PHASE_IDLE,
        conn_id: INVALID_PRIVACY_MODE_CONN_ID,
        attempts: 0,
        last_activity: Instant::now(),
    });
    static ref SNAPSHOT: watch::Sender<PrivacyExitSnapshot> = {
        let (tx, _rx) = watch::channel(PrivacyExitSnapshot::idle());
        tx
    };
    static ref PROMPT_ACTIVE: AtomicBool = AtomicBool::new(false);
    static ref WATCHDOG_STARTED: std::sync::Once = std::sync::Once::new();
}

fn snapshot_from(state: &State) -> PrivacyExitSnapshot {
    PrivacyExitSnapshot {
        version: state.version,
        request_id: state.request_id,
        phase: state.phase.to_owned(),
    }
}

fn bump(state: &mut State) {
    state.version = state.version.wrapping_add(1);
    SNAPSHOT.send_replace(snapshot_from(state));
}

#[inline]
pub(crate) fn is_prompt_active() -> bool {
    PROMPT_ACTIVE.load(Ordering::SeqCst)
}

/// Long-poll helper for the UI process: returns as soon as the snapshot
/// version differs from `last_version`, or after a bounded wait.
pub(crate) async fn wait_snapshot(last_version: u64) -> PrivacyExitSnapshot {
    let mut rx = SNAPSHOT.subscribe();
    if rx.borrow().version != last_version {
        return rx.borrow().clone();
    }
    let _ = hbb_common::timeout(
        25_000,
        rx.wait_for(|snapshot| snapshot.version != last_version),
    )
    .await;
    let snapshot = rx.borrow().clone();
    snapshot
}

fn start_watchdog() {
    WATCHDOG_STARTED.call_once(|| {
        std::thread::spawn(|| loop {
            std::thread::sleep(Duration::from_millis(500));
            let mut state = match STATE.lock() {
                Ok(state) => state,
                Err(_) => continue,
            };
            match state.phase {
                PHASE_REQUESTED if state.last_activity.elapsed() > REQUEST_TIMEOUT => {
                    log::warn!("privacy exit prompt request timed out before the UI was ready");
                    state.phase = PHASE_IDLE;
                    PROMPT_ACTIVE.store(false, Ordering::SeqCst);
                    bump(&mut state);
                }
                PHASE_ACTIVE if state.last_activity.elapsed() > ACTIVE_TIMEOUT => {
                    log::warn!("privacy exit prompt timed out, restoring privacy overlay");
                    restore_overlays();
                    state.phase = PHASE_IDLE;
                    PROMPT_ACTIVE.store(false, Ordering::SeqCst);
                    bump(&mut state);
                }
                _ => {}
            }
        });
    });
}

fn find_prompt_hwnd() -> Option<HWND> {
    let title: Vec<u16> = PROMPT_WINDOW_TITLE
        .encode_utf16()
        .chain(std::iter::once(0))
        .collect();
    let hwnd = unsafe { FindWindowW(std::ptr::null(), title.as_ptr()) };
    if hwnd.is_null() {
        None
    } else {
        Some(hwnd)
    }
}

fn overlay_hwnds() -> Vec<HWND> {
    find_privacy_hwnds().unwrap_or_default()
}

fn restore_overlays() {
    for hwnd in overlay_hwnds() {
        unsafe {
            PostMessageA(hwnd, WM_RUSTDESK_SHOW_WINDOWS, 0, 0);
        }
    }
}

/// Hides the privacy overlays only when the prompt window fully covers every
/// overlay, so the local desktop is never exposed during the transition.
fn hide_overlays_for_prompt() -> bool {
    let Some(prompt) = find_prompt_hwnd() else {
        return false;
    };
    let mut prompt_rect = RECT {
        left: 0,
        top: 0,
        right: 0,
        bottom: 0,
    };
    if unsafe { GetWindowRect(prompt, &mut prompt_rect) } == 0 {
        return false;
    }
    let hwnds = overlay_hwnds();
    if hwnds.is_empty() {
        return false;
    }
    for &hwnd in hwnds.iter() {
        let mut rect = RECT {
            left: 0,
            top: 0,
            right: 0,
            bottom: 0,
        };
        if unsafe { GetWindowRect(hwnd, &mut rect) } == 0 || !rect_covers(&prompt_rect, &rect) {
            log::warn!("privacy exit prompt does not cover the privacy overlay");
            return false;
        }
    }
    for hwnd in hwnds {
        unsafe {
            PostMessageA(hwnd, WM_RUSTDESK_HIDE_WINDOWS, 0, 0);
        }
    }
    true
}

/// Called from the keyboard hook on Ctrl+P.
pub(crate) fn on_ctrl_p() -> CtrlPOutcome {
    if !super::is_in_privacy_mode() {
        return CtrlPOutcome::Ignored;
    }
    // The virtual display implementation hides the physical monitors, so a
    // local password prompt could never be seen; keep the legacy exit there.
    if super::is_current_privacy_mode_impl(PRIVACY_MODE_IMPL_WIN_VIRTUAL_DISPLAY) {
        return CtrlPOutcome::ExitDirectly;
    }
    let conn_id = super::get_privacy_mode_conn_id().unwrap_or(INVALID_PRIVACY_MODE_CONN_ID);
    let mut state = match STATE.lock() {
        Ok(state) => state,
        Err(_) => return CtrlPOutcome::Ignored,
    };
    if state.phase != PHASE_IDLE {
        return CtrlPOutcome::Ignored;
    }
    state.request_id = state.request_id.wrapping_add(1);
    state.phase = PHASE_REQUESTED;
    state.conn_id = conn_id;
    state.attempts = 0;
    state.last_activity = Instant::now();
    bump(&mut state);
    start_watchdog();
    log::info!(
        "privacy mode local exit requested, waiting for password prompt {}",
        state.request_id
    );
    CtrlPOutcome::Requested
}

/// Called by the server IPC handler when the prompt window is on screen.
pub(crate) fn prompt_ready(request_id: u64) -> bool {
    let mut state = match STATE.lock() {
        Ok(state) => state,
        Err(_) => return false,
    };
    if state.phase != PHASE_REQUESTED || state.request_id != request_id {
        return false;
    }
    let Some(prompt) = find_prompt_hwnd() else {
        log::warn!("privacy exit prompt window was not found");
        return false;
    };
    if !hide_overlays_for_prompt() {
        return false;
    }
    // Local input now belongs to the prompt window; remote injected input is
    // suspended by the hook while the prompt is active.
    PROMPT_ACTIVE.store(true, Ordering::SeqCst);
    unsafe {
        SetWindowPos(
            prompt,
            HWND_TOPMOST,
            0,
            0,
            0,
            0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE,
        );
        BringWindowToTop(prompt);
        // Tap Alt to satisfy the foreground lock so the prompt window really
        // receives the keyboard focus for the password field.
        winapi::um::winuser::keybd_event(VK_MENU as u8, 0, 0, 0);
        SetForegroundWindow(prompt);
        winapi::um::winuser::keybd_event(VK_MENU as u8, 0, KEYEVENTF_KEYUP, 0);
    }
    state.phase = PHASE_ACTIVE;
    state.last_activity = Instant::now();
    bump(&mut state);
    log::info!("privacy exit prompt {} is active", request_id);
    true
}

/// Called by the server IPC handler with the password typed on this computer.
pub(crate) fn submit(request_id: u64, password: &str) -> String {
    let locked = {
        let mut state = match STATE.lock() {
            Ok(state) => state,
            Err(_) => return "error".to_owned(),
        };
        if state.phase != PHASE_ACTIVE || state.request_id != request_id {
            return "expired".to_owned();
        }
        match super::exit_password::verify(password) {
            None => {
                // No privacy-mode password configured yet; never fall back to
                // the remote-control permanent password.
                state.last_activity = Instant::now();
                return "unset".to_owned();
            }
            Some(true) => {
                state.phase = PHASE_IDLE;
                PROMPT_ACTIVE.store(false, Ordering::SeqCst);
                bump(&mut state);
                false
            }
            Some(false) => {
                state.attempts = state.attempts.saturating_add(1);
                state.last_activity = Instant::now();
                if state.attempts >= MAX_ATTEMPTS {
                    log::warn!(
                        "privacy exit prompt {} locked after {} wrong passwords",
                        request_id,
                        state.attempts
                    );
                    // Restore the overlay before the UI learns the prompt ended,
                    // so the desktop is covered again by the time the window closes.
                    restore_overlays();
                    state.phase = PHASE_IDLE;
                    PROMPT_ACTIVE.store(false, Ordering::SeqCst);
                    bump(&mut state);
                    true
                } else {
                    return "wrong".to_owned();
                }
            }
        }
    };
    if locked {
        return "locked".to_owned();
    }
    match super::turn_off_privacy(INVALID_PRIVACY_MODE_CONN_ID, Some(PrivacyModeState::OffByPeer))
    {
        Some(Ok(())) => {
            log::info!("privacy mode turned off locally after password verification");
            "ok".to_owned()
        }
        Some(Err(e)) => {
            log::error!(
                "Failed to turn off privacy mode after local verification: {}",
                e
            );
            "error".to_owned()
        }
        None => "error".to_owned(),
    }
}

/// Called by the server IPC handler when the local user cancels the prompt.
pub(crate) fn cancel(request_id: u64) -> bool {
    let mut state = match STATE.lock() {
        Ok(state) => state,
        Err(_) => return false,
    };
    if state.phase == PHASE_IDLE {
        return true;
    }
    if state.request_id != request_id {
        return false;
    }
    if state.phase == PHASE_ACTIVE {
        // Restore the overlay before notifying the UI to close the prompt.
        restore_overlays();
    }
    state.phase = PHASE_IDLE;
    PROMPT_ACTIVE.store(false, Ordering::SeqCst);
    bump(&mut state);
    log::info!("privacy exit prompt {} cancelled", request_id);
    true
}

/// Called whenever privacy mode turns off through any path.
pub(crate) fn on_privacy_off() {
    PROMPT_ACTIVE.store(false, Ordering::SeqCst);
    let mut state = match STATE.lock() {
        Ok(state) => state,
        Err(_) => return,
    };
    if state.phase != PHASE_IDLE {
        state.phase = PHASE_IDLE;
        bump(&mut state);
    }
}
