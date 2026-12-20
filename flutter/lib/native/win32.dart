import 'dart:ffi' hide Size;

import 'package:ffi/ffi.dart';

import 'package:win32/win32.dart' as win32;

/// Get windows target build number.
///
/// [Note]
/// Please use this function wrapped with `Platform.isWindows`.
int getWindowsTargetBuildNumber_() {
  final rtlGetVersion = DynamicLibrary.open('ntdll.dll').lookupFunction<
      Void Function(Pointer<win32.OSVERSIONINFOEX>),
      void Function(Pointer<win32.OSVERSIONINFOEX>)>('RtlGetVersion');
  final osVersionInfo = _getOSVERSIONINFOEXPointer();
  rtlGetVersion(osVersionInfo);
  int buildNumber = osVersionInfo.ref.dwBuildNumber;
  calloc.free(osVersionInfo);
  return buildNumber;
}

/// Returns the current user's real Windows Desktop folder, including folder
/// redirection. Call only on Windows.
String? getWindowsDesktopPath() => using((arena) {
      final desktop =
          win32.GUIDFromString(win32.FOLDERID_Desktop, allocator: arena);
      final path = arena<Pointer<Utf16>>();
      try {
        final result = win32.SHGetKnownFolderPath(
            desktop, win32.KNOWN_FOLDER_FLAG.KF_FLAG_DEFAULT, win32.NULL, path);
        if (win32.FAILED(result)) throw win32.WindowsException(result);
        return path.value == nullptr ? null : path.value.toDartString();
      } finally {
        win32.CoTaskMemFree(path.value);
      }
    });

/// Get Windows OS version pointer
///
/// [Note]
/// Please use this function wrapped with `Platform.isWindows`.
Pointer<win32.OSVERSIONINFOEX> _getOSVERSIONINFOEXPointer() {
  final pointer = calloc<win32.OSVERSIONINFOEX>();
  pointer.ref
    ..dwOSVersionInfoSize = sizeOf<win32.OSVERSIONINFOEX>()
    ..dwBuildNumber = 0
    ..dwMajorVersion = 0
    ..dwMinorVersion = 0
    ..dwPlatformId = 0
    ..szCSDVersion = ''
    ..wServicePackMajor = 0
    ..wServicePackMinor = 0
    ..wSuiteMask = 0
    ..wProductType = 0
    ..wReserved = 0;
  return pointer;
}
