import 'dart:ffi';

import '../common.dart' show isWindows;

// Disable the local IME while the remote canvas owns the keyboard. Otherwise
// a controller-side Chinese IME consumes the composition and the remote
// Windows/macOS input method never receives the keys.
typedef _GetForegroundWindowNative = IntPtr Function();
typedef _GetForegroundWindowDart = int Function();
typedef _ImmAssociateContextNative = IntPtr Function(IntPtr, IntPtr);
typedef _ImmAssociateContextDart = int Function(int, int);
typedef _ImmAssociateContextExNative = Int32 Function(IntPtr, IntPtr, Uint32);
typedef _ImmAssociateContextExDart = int Function(int, int, int);

final DynamicLibrary? _user32 =
    isWindows ? DynamicLibrary.open('user32.dll') : null;
final DynamicLibrary? _imm32 =
    isWindows ? DynamicLibrary.open('imm32.dll') : null;
final _getForegroundWindow = _user32
    ?.lookupFunction<_GetForegroundWindowNative, _GetForegroundWindowDart>(
        'GetForegroundWindow');
final _immAssociateContext = _imm32?.lookupFunction<
    _ImmAssociateContextNative, _ImmAssociateContextDart>(
  'ImmAssociateContext',
);
final _immAssociateContextEx = _imm32?.lookupFunction<
    _ImmAssociateContextExNative, _ImmAssociateContextExDart>(
  'ImmAssociateContextEx',
);

const int _iaceDefault = 0x0010;
int _imeDisabledWindow = 0;

void disableWindowsIme() {
  if (!isWindows || _imeDisabledWindow != 0) return;
  final hwnd = _getForegroundWindow?.call() ?? 0;
  if (hwnd == 0) return;
  _immAssociateContext?.call(hwnd, 0);
  _imeDisabledWindow = hwnd;
}

void restoreWindowsIme() {
  if (!isWindows || _imeDisabledWindow == 0) return;
  final hwnd = _imeDisabledWindow;
  _imeDisabledWindow = 0;
  _immAssociateContextEx?.call(hwnd, 0, _iaceDefault);
}
