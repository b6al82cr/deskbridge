#[cfg(target_os = "linux")]
pub use linux::*;
#[cfg(target_os = "macos")]
pub use macos::*;
#[cfg(windows)]
pub use windows::*;

#[cfg(windows)]
pub mod windows;

#[cfg(windows)]
pub mod win_device;

#[cfg(target_os = "macos")]
pub mod macos;

#[cfg(target_os = "macos")]
pub mod delegate;

#[cfg(target_os = "linux")]
pub mod linux;

#[cfg(target_os = "linux")]
pub mod gtk_sudo;

#[cfg(target_os = "android")]
pub mod android_log;

#[cfg(not(any(target_os = "android", target_os = "ios")))]
use base::message_proto::CursorData;
#[cfg(all(
    not(all(target_os = "windows", not(target_pointer_width = "64"))),
    not(any(target_os = "android", target_os = "ios"))
))]
use hbb_common::sysinfo::System;
#[cfg(not(any(target_os = "android", target_os = "ios")))]
use hbb_common::{sysinfo::Pid, ResultType};
use std::sync::{Arc, Mutex};

#[cfg(not(any(target_os = "android", target_os = "ios")))]
static HOST_AUDIO_MUTE_SAVED: Mutex<Option<bool>> = Mutex::new(None);

/// Mute or unmute the controlled device's audio output while keeping audio capture running.
/// The original mute state is remembered so unmuting restores it.
#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub fn set_host_audio_muted(mute: bool) {
    let mut saved = HOST_AUDIO_MUTE_SAVED.lock().unwrap();
    if mute {
        if saved.is_none() {
            let current = get_audio_output_muted();
            hbb_common::log::info!("Mute host audio output, previous muted: {}", current);
            *saved = Some(current);
        }
        if !set_audio_output_muted(true) {
            hbb_common::log::warn!("Failed to mute host audio output");
        }
    } else if let Some(previous) = saved.take() {
        hbb_common::log::info!("Restore host audio output mute state to {}", previous);
        if !set_audio_output_muted(previous) {
            hbb_common::log::warn!("Failed to restore host audio output mute state");
        }
    }
}

#[cfg(any(target_os = "android", target_os = "ios"))]
pub fn set_host_audio_muted(_mute: bool) {}

#[cfg(target_os = "windows")]
fn with_audio_endpoint_volume<F, R>(f: F) -> Option<R>
where
    F: FnOnce(
        &::windows::Win32::Media::Audio::Endpoints::IAudioEndpointVolume,
    ) -> ::windows::core::Result<R>,
{
    use ::windows::Win32::Media::Audio::Endpoints::IAudioEndpointVolume;
    use ::windows::Win32::Media::Audio::{
        eConsole, eRender, IMMDeviceEnumerator, MMDeviceEnumerator,
    };
    use ::windows::Win32::System::Com::{
        CoCreateInstance, CoInitializeEx, CoUninitialize, CLSCTX_ALL, COINIT_MULTITHREADED,
    };
    unsafe {
        let hr = CoInitializeEx(None, COINIT_MULTITHREADED);
        let should_uninit = hr.is_ok();
        if hr.is_err() && hr != ::windows::Win32::Foundation::RPC_E_CHANGED_MODE {
            return None;
        }
        let result = (|| -> ::windows::core::Result<R> {
            let enumerator: IMMDeviceEnumerator =
                CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)?;
            let device = enumerator.GetDefaultAudioEndpoint(eRender, eConsole)?;
            let volume: IAudioEndpointVolume = device.Activate(CLSCTX_ALL, None)?;
            f(&volume)
        })();
        if should_uninit {
            CoUninitialize();
        }
        result.ok()
    }
}

#[cfg(target_os = "windows")]
fn get_audio_output_muted() -> bool {
    with_audio_endpoint_volume(|v| unsafe { v.GetMute() })
        .map(|b| b.as_bool())
        .unwrap_or(false)
}

#[cfg(target_os = "windows")]
fn set_audio_output_muted(mute: bool) -> bool {
    with_audio_endpoint_volume(|v| unsafe { v.SetMute(mute, std::ptr::null()) }).is_some()
}

#[cfg(target_os = "macos")]
fn get_audio_output_muted() -> bool {
    std::process::Command::new("osascript")
        .args(["-e", "output muted of (get volume settings)"])
        .output()
        .map(|o| String::from_utf8_lossy(&o.stdout).trim() == "true")
        .unwrap_or(false)
}

#[cfg(target_os = "macos")]
fn set_audio_output_muted(mute: bool) -> bool {
    std::process::Command::new("osascript")
        .args([
            "-e",
            if mute {
                "set volume output muted true"
            } else {
                "set volume output muted false"
            },
        ])
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

#[cfg(target_os = "linux")]
fn get_audio_output_muted() -> bool {
    std::process::Command::new("pactl")
        .args(["get-sink-mute", "@DEFAULT_SINK@"])
        .output()
        .map(|o| String::from_utf8_lossy(&o.stdout).trim().ends_with("yes"))
        .unwrap_or(false)
}

#[cfg(target_os = "linux")]
fn set_audio_output_muted(mute: bool) -> bool {
    std::process::Command::new("pactl")
        .args([
            "set-sink-mute",
            "@DEFAULT_SINK@",
            if mute { "1" } else { "0" },
        ])
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

// Restrict names because installers interpolate them into privileged scripts and paths.
#[cfg(any(windows, target_os = "macos"))]
fn validate_install_app_name(app_name: &str) -> ResultType<()> {
    let mut bytes = app_name.bytes();
    let Some(first) = bytes.next() else {
        hbb_common::bail!("Application name must not be empty.");
    };
    // Keep leading hyphens valid on Windows for existing custom clients. macOS
    // rejects them because pgrep interprets a leading hyphen as an option.
    let valid_first =
        first.is_ascii_alphanumeric() || first == b'_' || (cfg!(windows) && first == b'-');
    if !valid_first
        || !bytes.all(|byte| byte.is_ascii_alphanumeric() || byte == b'-' || byte == b'_')
    {
        let valid_prefix = if cfg!(windows) {
            "a letter, number, underscore, or hyphen"
        } else {
            "a letter, number, or underscore"
        };
        hbb_common::bail!(
            "Application name must start with {valid_prefix} and contain only letters, numbers, hyphens, and underscores."
        );
    }
    Ok(())
}

#[cfg(not(any(target_os = "macos", target_os = "android", target_os = "ios")))]
pub const SERVICE_INTERVAL: u64 = 300;

lazy_static::lazy_static! {
    static ref INSTALLING_SERVICE: Arc<Mutex<bool>>= Default::default();
}

pub fn installing_service() -> bool {
    INSTALLING_SERVICE.lock().unwrap().clone()
}

pub fn is_xfce() -> bool {
    #[cfg(target_os = "linux")]
    {
        return std::env::var_os("XDG_CURRENT_DESKTOP") == Some(std::ffi::OsString::from("XFCE"));
    }
    #[cfg(not(target_os = "linux"))]
    {
        return false;
    }
}

pub fn breakdown_callback() {
    #[cfg(target_os = "linux")]
    crate::input_service::clear_remapped_keycode();
    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    crate::input_service::release_device_modifiers();
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub fn change_resolution(name: &str, width: usize, height: usize) -> ResultType<()> {
    let cur_resolution = current_resolution(name)?;
    // For MacOS
    // to-do: Make sure the following comparison works.
    // For Linux
    // Just run "xrandr", dpi may not be taken into consideration.
    // For Windows
    // dmPelsWidth and dmPelsHeight is the same to width and height
    // Because this process is running in dpi awareness mode.
    if cur_resolution.width as usize == width && cur_resolution.height as usize == height {
        return Ok(());
    }
    hbb_common::log::warn!("Change resolution of '{}' to ({},{})", name, width, height);
    change_resolution_directly(name, width, height)
}

// Android
#[cfg(target_os = "android")]
pub fn get_active_username() -> String {
    // TODO
    "android".into()
}

#[cfg(target_os = "android")]
pub const PA_SAMPLE_RATE: u32 = 48000;

#[cfg(target_os = "android")]
#[derive(Default)]
pub struct WakeLock(Option<android_wakelock::WakeLock>);

#[cfg(target_os = "android")]
impl WakeLock {
    pub fn new(tag: &str) -> Self {
        let tag = format!("{}:{tag}", crate::get_app_name());
        match android_wakelock::partial(tag) {
            Ok(lock) => Self(Some(lock)),
            Err(e) => {
                hbb_common::log::error!("Failed to get wakelock: {e:?}");
                Self::default()
            }
        }
    }
}

#[cfg(not(target_os = "ios"))]
pub fn get_wakelock(_display: bool) -> WakeLock {
    hbb_common::log::info!("new wakelock, require display on: {_display}");
    #[cfg(target_os = "android")]
    return crate::platform::WakeLock::new("server");
    // display: keep screen on
    // idle: keep cpu on
    // sleep: prevent system from sleeping, even manually
    #[cfg(not(target_os = "android"))]
    return crate::platform::WakeLock::new(_display, true, false);
}

#[cfg(any(target_os = "windows", target_os = "linux"))]
pub(crate) struct InstallingService; // please use new

#[cfg(any(target_os = "windows", target_os = "linux"))]
impl InstallingService {
    pub fn new() -> Self {
        *INSTALLING_SERVICE.lock().unwrap() = true;
        Self
    }
}

#[cfg(any(target_os = "windows", target_os = "linux"))]
impl Drop for InstallingService {
    fn drop(&mut self) {
        *INSTALLING_SERVICE.lock().unwrap() = false;
    }
}

#[cfg(any(target_os = "android", target_os = "ios"))]
#[inline]
pub fn is_prelogin() -> bool {
    false
}

// Note: This method is inefficient on Windows. It will get all the processes.
// It should only be called when performance is not critical.
// If we wanted to get the command line ourselves, there would be a lot of new code.
#[allow(dead_code)]
#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn get_pids_of_process_with_args<S1: AsRef<str>, S2: AsRef<str>>(
    name: S1,
    args: &[S2],
) -> Vec<Pid> {
    // This function does not work when the process is 32-bit and the OS is 64-bit Windows,
    // `process.cmd()` always returns [] in this case.
    // So we use `windows::get_pids_with_args_by_wmic()` instead.
    #[cfg(all(target_os = "windows", not(target_pointer_width = "64")))]
    {
        return windows::get_pids_with_args_by_wmic(name, args);
    }
    #[cfg(not(all(target_os = "windows", not(target_pointer_width = "64"))))]
    {
        let name = name.as_ref().to_lowercase();
        let system = System::new_all();
        system
            .processes()
            .iter()
            .filter(|(_, process)| {
                process.name().to_lowercase() == name
                    && process.cmd().len() == args.len() + 1
                    && args.iter().enumerate().all(|(i, arg)| {
                        process.cmd()[i + 1].to_lowercase() == arg.as_ref().to_lowercase()
                    })
            })
            .map(|(&pid, _)| pid)
            .collect()
    }
}

// Note: This method is inefficient on Windows. It will get all the processes.
// It should only be called when performance is not critical.
#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub fn get_pids_of_process_with_first_arg<S1: AsRef<str>, S2: AsRef<str>>(
    name: S1,
    arg: S2,
) -> Vec<Pid> {
    // This function does not work when the process is 32-bit and the OS is 64-bit Windows,
    // `process.cmd()` always returns [] in this case.
    // So we use `windows::get_pids_with_first_arg_by_wmic()` instead.
    #[cfg(all(target_os = "windows", not(target_pointer_width = "64")))]
    {
        return windows::get_pids_with_first_arg_by_wmic(name, arg);
    }
    #[cfg(not(all(target_os = "windows", not(target_pointer_width = "64"))))]
    {
        let name = name.as_ref().to_lowercase();
        let system = System::new_all();
        system
            .processes()
            .iter()
            .filter(|(_, process)| {
                process.name().to_lowercase() == name
                    && process.cmd().len() >= 2
                    && process.cmd()[1].to_lowercase() == arg.as_ref().to_lowercase()
            })
            .map(|(&pid, _)| pid)
            .collect()
    }
}

#[cfg(all(test, any(windows, target_os = "macos")))]
mod tests {
    use super::*;

    #[test]
    fn install_app_names_enforce_ascii_command_safety() {
        for app_name in [
            "RustDesk",
            "RustDesk-2",
            "A",
            "A-0",
            "1RustDesk",
            "_RustDesk",
            "Rust_Desk",
        ] {
            assert!(validate_install_app_name(app_name).is_ok(), "{app_name}");
        }
        for app_name in ["", "Rust.Desk", "Rust Desk", "RüstDesk", "RustDesk;touch"] {
            assert!(validate_install_app_name(app_name).is_err(), "{app_name}");
        }

        #[cfg(windows)]
        assert!(validate_install_app_name("-RustDesk").is_ok());
        #[cfg(target_os = "macos")]
        assert!(validate_install_app_name("-RustDesk").is_err());
    }
}
