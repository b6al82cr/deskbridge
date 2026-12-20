import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:math' as math;

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/deskbridge_appearance.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/main.dart' show kWindowId;
import 'package:flutter_hbb/models/platform_model.dart';

// ---------------------------------------------------------------------------
// Win32 helpers (dart:ffi) for the full-screen, capture-excluded prompt window.
// ---------------------------------------------------------------------------

typedef _FindWindowWNative = IntPtr Function(Pointer<Utf16>, Pointer<Utf16>);
typedef _FindWindowWDart = int Function(Pointer<Utf16>, Pointer<Utf16>);
typedef _GetSystemMetricsNative = Int32 Function(Int32);
typedef _GetSystemMetricsDart = int Function(int);
typedef _GetWindowLongPtrWNative = IntPtr Function(IntPtr, Int32);
typedef _GetWindowLongPtrWDart = int Function(int, int);
typedef _SetWindowLongPtrWNative = IntPtr Function(IntPtr, Int32, IntPtr);
typedef _SetWindowLongPtrWDart = int Function(int, int, int);
typedef _SetWindowPosNative = Int32 Function(
    IntPtr, IntPtr, Int32, Int32, Int32, Int32, Uint32);
typedef _SetWindowPosDart = int Function(int, int, int, int, int, int, int);
typedef _SetWindowDisplayAffinityNative = Int32 Function(IntPtr, Uint32);
typedef _SetWindowDisplayAffinityDart = int Function(int, int);

final DynamicLibrary? _privacyUser32 =
    isWindows ? DynamicLibrary.open('user32.dll') : null;
final _findWindowW = _privacyUser32
    ?.lookupFunction<_FindWindowWNative, _FindWindowWDart>('FindWindowW');
final _getSystemMetrics = _privacyUser32?.lookupFunction<
    _GetSystemMetricsNative, _GetSystemMetricsDart>('GetSystemMetrics');
final _getWindowLongPtrW = _privacyUser32?.lookupFunction<
    _GetWindowLongPtrWNative, _GetWindowLongPtrWDart>('GetWindowLongPtrW');
final _setWindowLongPtrW = _privacyUser32?.lookupFunction<
    _SetWindowLongPtrWNative, _SetWindowLongPtrWDart>('SetWindowLongPtrW');
final _setWindowPos = _privacyUser32
    ?.lookupFunction<_SetWindowPosNative, _SetWindowPosDart>('SetWindowPos');
final _setWindowDisplayAffinity = _privacyUser32?.lookupFunction<
    _SetWindowDisplayAffinityNative,
    _SetWindowDisplayAffinityDart>('SetWindowDisplayAffinity');

const int _gwlExStyle = -20;
const int _wsExTopmost = 0x00000008;
const int _wsExToolWindow = 0x00000080;
const int _wsExAppWindow = 0x00040000;
const int _hwndTopmost = -1;
const int _swpNoSize = 0x0001;
const int _swpNoMove = 0x0002;
const int _swpNoActivate = 0x0010;
const int _swpFrameChanged = 0x0020;
const int _swpShowWindow = 0x0040;
const int _wdaExcludeFromCapture = 0x11;
const int _wdaMonitor = 0x01;

/// Physical-pixel geometry of the virtual desktop and primary monitor.
class PrivacyPromptMetrics {
  const PrivacyPromptMetrics({
    required this.virtualLeft,
    required this.virtualTop,
    required this.virtualWidth,
    required this.virtualHeight,
    required this.primaryWidth,
    required this.primaryHeight,
  });

  final int virtualLeft;
  final int virtualTop;
  final int virtualWidth;
  final int virtualHeight;
  final int primaryWidth;
  final int primaryHeight;
}

PrivacyPromptMetrics? readPrivacyPromptMetrics() {
  final getMetrics = _getSystemMetrics;
  if (!isWindows || getMetrics == null) return null;
  final vx = getMetrics(76);
  final vy = getMetrics(77);
  final vw = getMetrics(78);
  final vh = getMetrics(79);
  final pw = getMetrics(0);
  final ph = getMetrics(1);
  if (vw <= 0 || vh <= 0 || pw <= 0 || ph <= 0) return null;
  return PrivacyPromptMetrics(
    virtualLeft: vx,
    virtualTop: vy,
    virtualWidth: vw,
    virtualHeight: vh,
    primaryWidth: pw,
    primaryHeight: ph,
  );
}

int _findPromptHwnd(String title) {
  final findWindow = _findWindowW;
  if (!isWindows || findWindow == null) return 0;
  final titlePtr = title.toNativeUtf16();
  try {
    return findWindow(nullptr, titlePtr);
  } finally {
    malloc.free(titlePtr);
  }
}

/// Hides the prompt from the taskbar/Alt+Tab, marks it topmost and excludes it
/// from capture so the controller never sees the local password dialog.
bool stylePrivacyPromptWindow(String title) {
  if (!isWindows) return false;
  final hwnd = _findPromptHwnd(title);
  if (hwnd == 0) return false;
  final exStyle = _getWindowLongPtrW?.call(hwnd, _gwlExStyle) ?? 0;
  _setWindowLongPtrW?.call(hwnd, _gwlExStyle,
      (exStyle | _wsExTopmost | _wsExToolWindow) & ~_wsExAppWindow);
  final excluded =
      (_setWindowDisplayAffinity?.call(hwnd, _wdaExcludeFromCapture) ?? 0) !=
              0 ||
          (_setWindowDisplayAffinity?.call(hwnd, _wdaMonitor) ?? 0) != 0;
  debugPrint('privacy prompt capture excluded: $excluded');
  _setWindowPos?.call(hwnd, _hwndTopmost, 0, 0, 0, 0,
      _swpNoMove | _swpNoSize | _swpNoActivate | _swpFrameChanged);
  return true;
}

/// Stretches the prompt window over the whole virtual desktop so every
/// monitor stays covered when the privacy overlays are hidden.
bool positionPrivacyPromptWindow(String title, PrivacyPromptMetrics metrics) {
  if (!isWindows) return false;
  final hwnd = _findPromptHwnd(title);
  if (hwnd == 0) return false;
  final ok = _setWindowPos?.call(
          hwnd,
          _hwndTopmost,
          metrics.virtualLeft,
          metrics.virtualTop,
          metrics.virtualWidth,
          metrics.virtualHeight,
          _swpNoActivate | _swpFrameChanged | _swpShowWindow) ??
      0;
  return ok != 0;
}

// ---------------------------------------------------------------------------
// Prompt window app.
// ---------------------------------------------------------------------------

/// Local password prompt shown on the controlled computer when Ctrl+P is
/// pressed during privacy mode. Matches the DeskBridge permanent-password
/// dialog style.
class DeskBridgePrivacyExitPromptScreen extends StatefulWidget {
  const DeskBridgePrivacyExitPromptScreen({super.key, required this.requestId});

  final int requestId;

  @override
  State<DeskBridgePrivacyExitPromptScreen> createState() =>
      _DeskBridgePrivacyExitPromptScreenState();
}

class _DeskBridgePrivacyExitPromptScreenState
    extends State<DeskBridgePrivacyExitPromptScreen> {
  final _password = TextEditingController();
  final _focus = FocusNode();
  bool _showPassword = false;
  bool _busy = false;
  bool _closing = false;
  String? _error;
  Timer? _timeout;
  PrivacyPromptMetrics? _metrics;

  @override
  void initState() {
    super.initState();
    platformFFI.registerEventHandler(kPrivacyExitPromptEventName,
        kPrivacyExitPromptEventName, _onPromptEvent);
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _timeout?.cancel();
    platformFFI.unregisterEventHandler(
        kPrivacyExitPromptEventName, kPrivacyExitPromptEventName);
    _password.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _onPromptEvent(Map<String, dynamic> evt) async {
    final phase = evt['phase']?.toString() ?? '';
    if (phase != 'requested' && phase != 'active') {
      // The server already turned privacy mode off (or the prompt expired).
      if (mounted && !_closing) {
        _closing = true;
        await _close();
      }
    }
  }

  Future<void> _start() async {
    final controller = WindowController.fromWindowId(kWindowId!);
    try {
      await controller.setTitle(kPrivacyExitPromptWindowTitle);
      await controller.setFullscreen(true);
    } catch (e) {
      debugPrint('privacy prompt window setup failed: $e');
    }
    final metrics = readPrivacyPromptMetrics();
    _metrics = metrics;
    if (isWindows) {
      stylePrivacyPromptWindow(kPrivacyExitPromptWindowTitle);
      if (metrics != null) {
        positionPrivacyPromptWindow(kPrivacyExitPromptWindowTitle, metrics);
      }
    }
    try {
      await controller.show();
      await controller.focus();
    } catch (e) {
      debugPrint('privacy prompt show failed: $e');
    }
    if (isWindows) {
      stylePrivacyPromptWindow(kPrivacyExitPromptWindowTitle);
    }
    // Let the first frame paint before the server hides the privacy overlay.
    await WidgetsBinding.instance.endOfFrame;
    await Future.delayed(const Duration(milliseconds: 80));
    if (!mounted || _closing) return;
    bool ready = false;
    try {
      ready =
          await bind.mainPrivacyExitPromptReady(requestId: widget.requestId);
    } catch (e) {
      debugPrint('privacy prompt ready failed: $e');
    }
    if (!mounted) return;
    if (!ready) {
      _closing = true;
      await _close();
      return;
    }
    _timeout = Timer(const Duration(seconds: 150), () {
      if (mounted && !_busy && !_closing) _cancel();
    });
    _focus.requestFocus();
  }

  Future<void> _close() async {
    _timeout?.cancel();
    try {
      final controller = WindowController.fromWindowId(kWindowId!);
      await controller.setPreventClose(false);
      await controller.close();
    } catch (e) {
      debugPrint('privacy prompt close failed: $e');
    }
  }

  Future<void> _cancel() async {
    if (_busy || _closing) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await bind.mainPrivacyExitCancel(requestId: widget.requestId);
    } catch (e) {
      debugPrint('privacy prompt cancel failed: $e');
    }
    _closing = true;
    await _close();
  }

  Future<void> _submit() async {
    if (_busy || _closing) return;
    final password = _password.text;
    if (password.isEmpty) {
      setState(() => _error = deskBridgeText(
          context, 'Enter the password to continue.', '请输入密码后再确认。'));
      _focus.requestFocus();
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    String result = 'error';
    try {
      result = await bind.mainPrivacyExitSubmit(
          requestId: widget.requestId, password: password);
    } catch (e) {
      debugPrint('privacy prompt submit failed: $e');
    }
    if (!mounted) return;
    switch (result) {
      case 'wrong':
        setState(() {
          _busy = false;
          _error = deskBridgeText(
              context, 'Wrong password. Try again.', '密码错误，请重试。');
          _password.clear();
        });
        _focus.requestFocus();
        break;
      case 'unset':
        setState(() {
          _busy = false;
          _error = deskBridgeText(
              context,
              'No privacy mode password is set. Set it in Settings → Security & Permissions → Password on this computer.',
              '尚未设置防窥密码，请在被控端「设置 → 安全与权限 → 密码」中设置。');
          _password.clear();
        });
        _focus.requestFocus();
        break;
      case 'ok':
      case 'locked':
      case 'expired':
      default:
        _closing = true;
        await _close();
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final metrics = _metrics;
    return Scaffold(
      backgroundColor: const Color(0xFF05070A),
      body: LayoutBuilder(builder: (context, constraints) {
        final dpr = MediaQuery.of(context).devicePixelRatio;
        Offset center = constraints.biggest.center(Offset.zero);
        if (metrics != null && dpr > 0) {
          center = Offset(
            (-metrics.virtualLeft + metrics.primaryWidth / 2) / dpr,
            (-metrics.virtualTop + metrics.primaryHeight / 2) / dpr,
          );
        }
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): _cancel,
          },
          child: Stack(children: [
            const Positioned.fill(child: _PrivacyPromptBackdrop()),
            Positioned.fill(
              child: CustomSingleChildLayout(
                delegate: _CenterAtLayout(center),
                child: _buildCard(context),
              ),
            ),
          ]),
        );
      }),
    );
  }

  Widget _buildCard(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = deskBridgeText(context, 'Exit privacy mode', '退出防窥模式');
    final subtitle =
        deskBridgeText(context, 'Privacy mode password required', '需要验证防窥密码');
    final description = deskBridgeText(
        context,
        'Enter the privacy mode password set on this computer to turn off privacy mode locally. The controller can still turn it off from the session toolbar.',
        '输入本机防窥密码后才会关闭防窥模式；控制端仍可在会话工具栏中随时关闭防窥模式。');
    final inputDecoration = InputDecoration(
      labelText: deskBridgeText(context, 'Privacy mode password', '防窥密码'),
      errorText: _error,
      filled: true,
      fillColor: colors.surface.withOpacity(.34),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(11)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: BorderSide(color: colors.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: BorderSide(color: colors.primary, width: 1.4),
      ),
      suffixIcon: IconButton(
        tooltip: deskBridgeText(
            context,
            _showPassword ? 'Hide password' : 'Show password',
            _showPassword ? '隐藏密码' : '显示密码'),
        onPressed:
            _busy ? null : () => setState(() => _showPassword = !_showPassword),
        icon: Icon(_showPassword
            ? Icons.visibility_off_outlined
            : Icons.visibility_outlined),
      ),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 500),
      child: DeskBridgeGlass(
        preferenceSurface: true,
        readability: theme.brightness == Brightness.dark ? .78 : .88,
        radius: 20,
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.primary.withOpacity(.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: SizedBox(
                width: 42,
                height: 42,
                child: Icon(Icons.lock_rounded, color: colors.primary),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: theme.textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: colors.onSurfaceVariant)),
                ],
              ),
            ),
            IconButton(
              tooltip: deskBridgeText(context, 'Cancel', '取消'),
              onPressed: _busy ? null : _cancel,
              icon: const Icon(Icons.close_rounded),
            ),
          ]),
          const SizedBox(height: 14),
          DeskBridgeGlass(
            preferenceSurface: true,
            radius: 10,
            padding: const EdgeInsets.all(10),
            child: Row(children: [
              Icon(Icons.info_outline_rounded, size: 17, color: colors.primary),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(description, style: theme.textTheme.bodySmall)),
            ]),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            focusNode: _focus,
            autofocus: true,
            enabled: !_busy,
            obscureText: !_showPassword,
            maxLength: 128,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _submit(),
            decoration: inputDecoration,
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 10),
              child: Text(
                deskBridgeText(context, 'Press Esc to cancel.', '按 Esc 可取消。'),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ),
          ),
          Row(children: [
            const Spacer(),
            TextButton(
              onPressed: _busy ? null : _cancel,
              child: Text(deskBridgeText(context, 'Cancel', '取消')),
            ),
            const SizedBox(width: 5),
            FilledButton.icon(
              onPressed: _busy ? null : _submit,
              icon: _busy
                  ? const SizedBox.square(
                      dimension: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check_rounded, size: 17),
              label: Text(deskBridgeText(context, 'Confirm', '确认')),
            ),
          ]),
        ]),
      ),
    );
  }
}

class _PrivacyPromptBackdrop extends StatelessWidget {
  const _PrivacyPromptBackdrop();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0, -0.15),
          radius: 1.1,
          colors: [Color(0xFF141A22), Color(0xFF07090D), Color(0xFF020304)],
          stops: [0.0, 0.55, 1.0],
        ),
      ),
    );
  }
}

class _CenterAtLayout extends SingleChildLayoutDelegate {
  _CenterAtLayout(this.center);

  final Offset center;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final dx = (center.dx - childSize.width / 2)
        .clamp(0.0, math.max(0.0, size.width - childSize.width))
        .toDouble();
    final dy = (center.dy - childSize.height / 2)
        .clamp(0.0, math.max(0.0, size.height - childSize.height))
        .toDouble();
    return Offset(dx, dy);
  }

  @override
  bool shouldRelayout(_CenterAtLayout oldDelegate) =>
      oldDelegate.center != center;
}
