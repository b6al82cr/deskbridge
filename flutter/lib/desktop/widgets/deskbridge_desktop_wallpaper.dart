import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

/// Draws the portion of the real desktop wallpaper under the Flutter window.
/// This gives the glass a stable background without capturing other windows.
class DeskBridgeDesktopWallpaper extends StatefulWidget {
  const DeskBridgeDesktopWallpaper({super.key, required this.fallback});

  final Widget fallback;

  @override
  State<DeskBridgeDesktopWallpaper> createState() =>
      _DeskBridgeDesktopWallpaperState();
}

class _DeskBridgeDesktopWallpaperState extends State<DeskBridgeDesktopWallpaper>
    with WindowListener {
  static const _host = MethodChannel('org.rustdesk.rustdesk/host');
  Timer? _poll;
  Timer? _pending;
  bool _reading = false;
  Map<Object?, Object?>? _wallpaper;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _poll = Timer.periodic(const Duration(seconds: 3), (_) => _refresh());
    _refresh();
  }

  void _refreshSoon() {
    // Coalesce native move/resize messages while tracking a live drag.
    _pending ??= Timer(const Duration(milliseconds: 28), () {
      _pending = null;
      _refresh();
    });
  }

  @override
  void onWindowMove() => _refreshSoon();
  @override
  void onWindowMoved() => _refreshSoon();
  @override
  void onWindowResize() => _refreshSoon();
  @override
  void onWindowResized() => _refreshSoon();
  @override
  void onWindowRestore() => _refreshSoon();

  Future<void> _refresh() async {
    if (_reading || !mounted) return;
    _reading = true;
    try {
      final value =
          await _host.invokeMapMethod<Object?, Object?>('readDesktopWallpaper');
      if (mounted && value.toString() != _wallpaper.toString()) {
        setState(() => _wallpaper = value);
      }
    } on MissingPluginException {
      // Older runners keep the bundled wallpaper.
      _poll?.cancel();
    } on PlatformException {
      if (mounted && _wallpaper != null) setState(() => _wallpaper = null);
    } finally {
      _reading = false;
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _pending?.cancel();
    windowManager.removeListener(this);
    super.dispose();
  }

  Rect _rect(Object? value) {
    final coords = value as List<Object?>;
    return Rect.fromLTRB(
        (coords[0] as num).toDouble(),
        (coords[1] as num).toDouble(),
        (coords[2] as num).toDouble(),
        (coords[3] as num).toDouble());
  }

  @override
  Widget build(BuildContext context) {
    final info = _wallpaper;
    if (info == null) return widget.fallback;
    final client = _rect(info['client']);
    if (client.isEmpty) return widget.fallback;
    final color = info['color'] as int;
    final fillColor = Color.fromARGB(
        255, color & 255, (color >> 8) & 255, (color >> 16) & 255);
    final position = info['position'] as int;
    final span = _rect(info['span']);
    return LayoutBuilder(builder: (context, constraints) {
      if (!constraints.hasBoundedWidth || !constraints.hasBoundedHeight) {
        return widget.fallback;
      }
      final sx = constraints.maxWidth / client.width;
      final sy = constraints.maxHeight / client.height;
      Rect localize(Rect rect) => Rect.fromLTRB(
          (rect.left - client.left) * sx,
          (rect.top - client.top) * sy,
          (rect.right - client.left) * sx,
          (rect.bottom - client.top) * sy);
      final view = Offset.zero & constraints.biggest;
      return Stack(fit: StackFit.expand, children: [
        ColoredBox(color: fillColor),
        for (final monitor in (info['monitors'] as List<Object?>)
            .cast<Map<Object?, Object?>>())
          if ((monitor['path'] as String).isNotEmpty)
            _placedWallpaper(
                view,
                localize(_rect(monitor['area'])),
                position == 5
                    ? localize(span)
                    : localize(_rect(monitor['area'])),
                monitor['path'] as String,
                position,
                sx),
      ]);
    });
  }

  Widget _placedWallpaper(Rect view, Rect monitor, Rect picture, String path,
      int position, double imageScale) {
    final clipped = monitor.intersect(view);
    return Positioned.fromRect(
      rect: clipped,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: picture.width,
          maxWidth: picture.width,
          minHeight: picture.height,
          maxHeight: picture.height,
          child: Transform.translate(
            offset: picture.topLeft - clipped.topLeft,
            child: Image.file(
              File(path),
              width: picture.width,
              height: picture.height,
              scale: 1 / imageScale,
              filterQuality: FilterQuality.medium,
              alignment: position == 1 ? Alignment.topLeft : Alignment.center,
              fit: switch (position) {
                0 || 1 => BoxFit.none,
                2 => BoxFit.fill,
                3 => BoxFit.contain,
                _ => BoxFit.cover,
              },
              repeat: position == 1 ? ImageRepeat.repeat : ImageRepeat.noRepeat,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
  }
}
