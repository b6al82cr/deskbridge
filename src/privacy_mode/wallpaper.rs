use super::{INVALID_PRIVACY_MODE_CONN_ID, PRIVACY_MODE, PRIVACY_MODE_IMPL_WIN_VIRTUAL_DISPLAY};
use base::{
    config::keys::{OPTION_ACCESS_MODE, OPTION_ALLOW_REMOTE_CONFIG_MODIFICATION},
    message_proto::privacy_wallpaper_result::Status,
    platform::windows::RAIIHandle,
};
use hbb_common::{bail, config::Config, ResultType};
use image::{codecs::png::PngDecoder, ImageDecoder};
use std::{
    fs::{self, OpenOptions},
    io::{self, Write},
    os::windows::{ffi::OsStrExt, fs::MetadataExt},
    path::{Path, PathBuf},
};
use windows::{
    core::PCWSTR,
    Win32::{
        Foundation::HANDLE,
        Security::{ImpersonateLoggedOnUser, RevertToSelf},
        Storage::FileSystem::{GetDriveTypeW, FILE_ATTRIBUTE_REPARSE_POINT},
        System::{Com::CoTaskMemFree, WindowsProgramming::DRIVE_FIXED},
        UI::Shell::{FOLDERID_LocalAppData, SHGetKnownFolderPath, KF_FLAG_DEFAULT},
    },
};

const MAX_PNG: usize = 5 * 1024 * 1024;
const PNG_HEADER: &[u8] = b"\x89PNG\r\n\x1a\n\0\0\0\x0dIHDR\0\0\x05\0\0\0\x02\xd0\x08";
// Keep this marker aligned with the patched overlay; stock DLLs ignore the PNG.
const OVERLAY_MARKER: &[u8] =
    b"D\0e\0s\0k\0B\0r\0i\0d\0g\0e\0\\\0P\0r\0i\0v\0a\0c\0y\0\\\0s\0c\0r\0e\0e\0n\0.\0p\0n\0g\0";

pub(crate) fn supported() -> bool {
    use std::io::Read;
    let Ok(exe) = std::env::current_exe() else {
        return false;
    };
    let Ok(file) = fs::File::open(exe.with_file_name("WindowInjection.dll")) else {
        return false;
    };
    let mut bytes = Vec::new();
    file.take(8 * 1024 * 1024).read_to_end(&mut bytes).is_ok()
        && bytes
            .windows(OVERLAY_MARKER.len())
            .any(|window| window == OVERLAY_MARKER)
        && super::get_supported_privacy_mode_impl()
            .iter()
            .any(|(name, _)| *name != PRIVACY_MODE_IMPL_WIN_VIRTUAL_DISPLAY)
}

fn remote_config_allowed() -> bool {
    if Config::get_option(OPTION_ACCESS_MODE) == "view" {
        return false;
    }
    let option = Config::get_option(OPTION_ALLOW_REMOTE_CONFIG_MODIFICATION);
    option == "Y"
        || (option.is_empty()
            && !crate::is_custom_client()
            && !crate::ui_interface::is_option_fixed(OPTION_ALLOW_REMOTE_CONFIG_MODIFICATION))
}

fn validate_png(wallpaper: &[u8]) -> bool {
    if !(33..=MAX_PNG).contains(&wallpaper.len())
        || !wallpaper.starts_with(PNG_HEADER)
        || !matches!(wallpaper[25], 2 | 6)
    {
        return false;
    }
    let mut limits = image::io::Limits::default();
    limits.max_image_width = Some(1280);
    limits.max_image_height = Some(720);
    limits.max_alloc = Some(12 * 1024 * 1024);
    let Ok(decoder) = PngDecoder::with_limits(wallpaper, limits) else {
        return false;
    };
    if decoder.is_apng() {
        return false;
    }
    let decoded_len = decoder.total_bytes() as usize;
    if ![1280 * 720 * 3, 1280 * 720 * 4].contains(&decoded_len) {
        return false;
    }
    decoder.read_image(&mut vec![0; decoded_len]).is_ok()
}

pub(crate) fn apply(conn_id: i32, wallpaper: &[u8]) -> Status {
    if !remote_config_allowed() {
        return Status::DENIED;
    }
    if !supported() {
        return Status::UNAVAILABLE;
    }
    if !wallpaper.is_empty() && !validate_png(wallpaper) {
        return Status::INVALID;
    }
    with_console_profile(|root| commit(conn_id, root, wallpaper)).unwrap_or(Status::UNAVAILABLE)
}

fn commit(conn_id: i32, root: &Path, wallpaper: &[u8]) -> Status {
    // Serialize the final change with existing privacy-mode ownership. Before
    // activation, only the sole authorized controller may set the next image.
    if !remote_config_allowed() {
        return Status::DENIED;
    }
    let mode = match PRIVACY_MODE.lock() {
        Ok(mode) => mode,
        Err(_) => return Status::FAILED,
    };
    let owner = mode
        .as_ref()
        .map_or(INVALID_PRIVACY_MODE_CONN_ID, |m| m.pre_conn_id());
    let _connections = if owner == INVALID_PRIVACY_MODE_CONN_ID {
        use crate::server::{AuthConnType, AUTHED_CONNS};
        let Ok(connections) = AUTHED_CONNS.lock() else {
            return Status::FAILED;
        };
        let mut desktop = connections
            .iter()
            .filter(|c| c.conn_type == AuthConnType::Remote);
        if desktop.next().map(|c| c.conn_id) != Some(conn_id) || desktop.next().is_some() {
            return Status::DENIED;
        }
        Some(connections)
    } else {
        if owner != conn_id {
            return Status::DENIED;
        }
        if mode
            .as_ref()
            .is_some_and(|m| m.get_impl_key() == PRIVACY_MODE_IMPL_WIN_VIRTUAL_DISPLAY)
        {
            return Status::UNAVAILABLE;
        }
        None
    };
    let is_active_topmost = owner != INVALID_PRIVACY_MODE_CONN_ID
        && mode
            .as_ref()
            .is_some_and(|m| m.get_impl_key() != PRIVACY_MODE_IMPL_WIN_VIRTUAL_DISPLAY);
    match store(root, wallpaper) {
        Ok(()) => {
            // Apply the change right away when the overlay is currently shown;
            // the DLL reloads `screen.png` on WM_RUSTDESK_SHOW_WINDOWS.
            if is_active_topmost && super::win_topmost_window::refresh_privacy_windows() {
                hbb_common::log::info!("privacy wallpaper refreshed on the active overlay");
            }
            if wallpaper.is_empty() {
                Status::RESET
            } else {
                Status::SAVED
            }
        }
        Err(_) => Status::FAILED,
    }
}

fn with_console_profile<T>(f: impl FnOnce(&Path) -> T) -> ResultType<T> {
    use crate::platform::windows::{get_current_process_session_id, is_process_running_as_system};
    use winapi::um::{
        processthreadsapi::{GetCurrentProcess, OpenProcess, OpenProcessToken},
        winbase::WTSGetActiveConsoleSessionId,
        winnt::{PROCESS_QUERY_LIMITED_INFORMATION, TOKEN_QUERY},
        winuser::{GetShellWindow, GetWindowThreadProcessId},
    };
    let console_id = unsafe { WTSGetActiveConsoleSessionId() };
    if console_id == u32::MAX || get_current_process_session_id() != Some(console_id) {
        bail!("The Windows privacy overlay requires the active console session");
    }
    let mut shell_pid = 0;
    if unsafe { GetWindowThreadProcessId(GetShellWindow(), &mut shell_pid) } == 0 {
        bail!("No Windows console shell");
    }
    let shell = RAIIHandle(unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, shell_pid) });
    if shell.0.is_null() {
        return Err(io::Error::last_os_error().into());
    }
    let mut shell_token = RAIIHandle(std::ptr::null_mut());
    if unsafe { OpenProcessToken(shell.0, TOKEN_QUERY, &mut shell_token.0) } == 0 {
        return Err(io::Error::last_os_error().into());
    }
    let token = if is_process_running_as_system(std::process::id())? {
        // Use the console user's token and perform the write as that user.
        use winapi::shared::minwindef::{BOOL, DWORD};
        use winapi::um::winnt::HANDLE as RawHandle;
        #[link(name = "wtsapi32")]
        extern "system" {
            fn WTSQueryUserToken(session_id: DWORD, token: *mut RawHandle) -> BOOL;
        }
        let mut token = std::ptr::null_mut();
        if unsafe { WTSQueryUserToken(console_id, &mut token) } == 0 {
            return Err(io::Error::last_os_error().into());
        }
        Some(RAIIHandle(token))
    } else if crate::platform::windows::is_elevated(None)? {
        bail!("Remote privacy wallpaper requires a standard console user or the installed DeskBridge service");
    } else {
        None
    };
    let mut current = RAIIHandle(std::ptr::null_mut());
    let writer = match token.as_ref() {
        Some(token) => token,
        None => {
            if unsafe { OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut current.0) } == 0 {
                return Err(io::Error::last_os_error().into());
            }
            &current
        }
    };
    check_console_writer(writer, &shell_token, console_id)?;
    let handle = token.as_ref().map(|t| HANDLE(t.0.cast()));
    let _impersonation = if let Some(handle) = handle {
        unsafe { ImpersonateLoggedOnUser(handle) }?;
        struct Revert;
        impl Drop for Revert {
            fn drop(&mut self) {
                if unsafe { RevertToSelf() }.is_err() {
                    std::process::abort();
                }
            }
        }
        Some(Revert)
    } else {
        None
    };
    let value = unsafe { SHGetKnownFolderPath(&FOLDERID_LocalAppData, KF_FLAG_DEFAULT, handle) }?;
    let path = unsafe { value.to_string() };
    unsafe { CoTaskMemFree(Some(value.0.cast())) };
    let path = PathBuf::from(path?);
    let prefix: Vec<_> = path.as_os_str().encode_wide().take(3).collect();
    if prefix.len() != 3 || prefix[1] != b':' as u16 || prefix[2] != b'\\' as u16 {
        bail!("The Windows privacy overlay requires a local drive");
    }
    let drive = [prefix[0], prefix[1], prefix[2], 0];
    if unsafe { GetDriveTypeW(PCWSTR(drive.as_ptr())) } != DRIVE_FIXED {
        bail!("The Windows privacy overlay requires a fixed drive");
    }
    if path.canonicalize()? != PathBuf::from(format!("\\\\?\\{}", path.display())) {
        bail!("The Windows privacy overlay requires an unredirected local folder");
    }
    if unsafe { WTSGetActiveConsoleSessionId() } != console_id {
        bail!("The active console session changed");
    }
    Ok(f(&path))
}

fn check_console_writer(
    writer: &RAIIHandle,
    shell: &RAIIHandle,
    session_id: u32,
) -> ResultType<()> {
    use winapi::um::{
        securitybaseapi::{EqualSid, GetTokenInformation},
        winnt::{TokenElevation, TokenSessionId, TokenUser},
    };
    fn token_user(token: &RAIIHandle, buf: &mut [usize; 32]) -> ResultType<()> {
        let mut returned = 0;
        if unsafe {
            GetTokenInformation(
                token.0,
                TokenUser,
                buf.as_mut_ptr().cast(),
                std::mem::size_of_val(buf) as u32,
                &mut returned,
            )
        } == 0
        {
            return Err(io::Error::last_os_error().into());
        }
        Ok(())
    }
    let mut returned = 0;
    let mut actual_session = 0u32;
    let mut elevated = 0u32;
    for (kind, value) in [
        (TokenSessionId, &mut actual_session),
        (TokenElevation, &mut elevated),
    ] {
        if unsafe {
            GetTokenInformation(writer.0, kind, (value as *mut u32).cast(), 4, &mut returned)
        } == 0
        {
            return Err(io::Error::last_os_error().into());
        }
    }
    if actual_session != session_id || elevated != 0 {
        bail!("The wallpaper writer must be the non-elevated console user");
    }
    // Keep each buffer in place after GetTokenInformation: TOKEN_USER contains
    // an absolute pointer into that same buffer.
    use winapi::um::winnt::TOKEN_USER;
    let mut writer_buf = [0usize; 32];
    let mut shell_buf = [0usize; 32];
    token_user(writer, &mut writer_buf)?;
    token_user(shell, &mut shell_buf)?;
    let writer_sid = unsafe { (*writer_buf.as_ptr().cast::<TOKEN_USER>()).User.Sid };
    let shell_sid = unsafe { (*shell_buf.as_ptr().cast::<TOKEN_USER>()).User.Sid };
    if unsafe { EqualSid(writer_sid, shell_sid) } == 0 {
        bail!("The wallpaper writer must match the console shell user");
    }
    Ok(())
}

fn store(root: &Path, wallpaper: &[u8]) -> ResultType<()> {
    fn ensure_dir(path: &Path) -> ResultType<()> {
        match fs::create_dir(path) {
            Ok(()) => {}
            Err(err) if err.kind() == io::ErrorKind::AlreadyExists => {}
            Err(err) => return Err(err.into()),
        }
        let meta = fs::symlink_metadata(path)?;
        if !meta.is_dir() || meta.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT.0 != 0 {
            bail!("Invalid privacy wallpaper directory");
        }
        Ok(())
    }
    let dir = root.join("DeskBridge");
    ensure_dir(&dir)?;
    let dir = dir.join("Privacy");
    ensure_dir(&dir)?;
    let target = dir.join("screen.png");
    match fs::symlink_metadata(&target) {
        Ok(meta)
            if !meta.is_file() || meta.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT.0 != 0 =>
        {
            bail!("Invalid privacy wallpaper file");
        }
        Err(err) if err.kind() != io::ErrorKind::NotFound => return Err(err.into()),
        _ => {}
    }
    if wallpaper.is_empty() {
        return match fs::remove_file(target) {
            Err(err) if err.kind() != io::ErrorKind::NotFound => Err(err.into()),
            _ => Ok(()),
        };
    }
    let pending = dir.join(format!("screen-{}.tmp", uuid::Uuid::new_v4()));
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&pending)?;
    let written = file.write_all(wallpaper).and_then(|_| file.sync_all());
    drop(file);
    let result = written.and_then(|_| fs::rename(&pending, &target));
    if result.is_err() {
        let _ = fs::remove_file(pending);
    }
    result?;
    hbb_common::log::info!(
        "privacy wallpaper stored at {} ({} bytes)",
        target.display(),
        wallpaper.len()
    );
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{codecs::png::PngEncoder, ColorType, ImageEncoder};

    #[test]
    fn rejects_truncated_and_wrong_sized_privacy_images() {
        let mut encoded = Vec::new();
        PngEncoder::new(&mut encoded)
            .write_image(&vec![42; 1280 * 720 * 3], 1280, 720, ColorType::Rgb8)
            .unwrap();
        assert!(validate_png(&encoded));
        assert!(!validate_png(&encoded[..33]));
        encoded[19] = 1;
        assert!(!validate_png(&encoded));
    }

    #[test]
    fn replaces_and_resets_only_the_fixed_wallpaper_file() {
        let root =
            std::env::temp_dir().join(format!("deskbridge-wallpaper-{}", uuid::Uuid::new_v4()));
        fs::create_dir(&root).unwrap();
        let target = root.join("DeskBridge/Privacy/screen.png");
        store(&root, b"first").unwrap();
        store(&root, b"second").unwrap();
        assert_eq!(fs::read(&target).unwrap(), b"second");
        store(&root, &[]).unwrap();
        store(&root, &[]).unwrap();
        assert!(!target.exists());
        fs::remove_dir(target.parent().unwrap()).unwrap();
        fs::remove_dir(root.join("DeskBridge")).unwrap();
        fs::remove_dir(root).unwrap();
    }
}
