import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../common/deskbridge_appearance.dart';

const _maxSourceBytes = 20 * 1024 * 1024;
const _maxOutputBytes = 5 * 1024 * 1024;
const _width = 1280;
const _height = 720;

/// Local settings for the Windows privacy overlay.
class DeskBridgePrivacyWallpaperSettings extends StatefulWidget {
  const DeskBridgePrivacyWallpaperSettings({super.key});

  @override
  State<DeskBridgePrivacyWallpaperSettings> createState() =>
      _DeskBridgePrivacyWallpaperSettingsState();
}

class _DeskBridgePrivacyWallpaperSettingsState
    extends State<DeskBridgePrivacyWallpaperSettings> {
  late final File? _file = _privacyFile();
  bool _busy = false;
  String? _error;

  File? _privacyFile() {
    if (!Platform.isWindows) return null;
    final home = Platform.environment['LOCALAPPDATA'];
    if (home == null || home.isEmpty || !p.isAbsolute(home)) return null;
    return File(p.join(home, 'DeskBridge', 'Privacy', 'screen.png'));
  }

  String _text(String en, String zh) => deskBridgeText(context, en, zh);

  Future<void> _pick() async {
    final file = _file;
    if (file == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    File? pending;
    try {
      final data = await pickDeskBridgePrivacyImage();
      if (data == null) return;
      await file.parent.create(recursive: true);
      pending = File(p.join(file.parent.path,
          'screen-${DateTime.now().microsecondsSinceEpoch}.tmp'));
      await pending.writeAsBytes(data, flush: true);
      await pending.rename(file.path);
      pending = null;
    } catch (_) {
      if (mounted) {
        _error = _text(
            'Could not save the wallpaper. Choose a PNG, JPEG or WebP under 20 MB.',
            '无法保存壁纸，请选择 20 MB 以下的 PNG、JPEG 或 WebP 图片。');
      }
    } finally {
      try {
        if (pending != null && await pending.exists()) await pending.delete();
      } on FileSystemException {
        // A leftover temporary file is never read by the privacy screen.
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reset() async {
    final file = _file;
    if (_busy || file == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      if (mounted) {
        _error = _text('Could not restore the black screen.', '无法恢复黑底。');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final custom = _file?.existsSync() == true;
    return Padding(
      padding: const EdgeInsets.fromLTRB(15, 5, 15, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
              custom
                  ? _text('Custom wallpaper', '自定义壁纸')
                  : _text('Black (default)', '黑底（默认）'),
              style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(
              _text(
                  'Used on this computer the next time the Windows privacy overlay opens. The controller still sees the remote desktop.',
                  '下次开启本机 Windows 防窥遮罩时使用。控制端仍能看到远程桌面。'),
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 6, children: [
            OutlinedButton(
              onPressed: _file == null || _busy ? null : _pick,
              child: Text(_text('Choose wallpaper…', '选择壁纸…')),
            ),
            if (custom)
              TextButton(
                  onPressed: _busy ? null : _reset,
                  child: Text(_text('Restore black', '恢复黑底'))),
          ]),
          if (_error case final error?)
            Text(error,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ),
    );
  }
}

/// Picks and normalizes an image without reading an unbounded input file.
/// A cancelled picker produces no change.
Future<Uint8List?> pickDeskBridgePrivacyImage() async {
  final picked = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'],
  );
  if (picked == null) return null;
  final path = picked.files.single.path;
  if (path == null) throw const FormatException('No local image');
  final source = await File(path).open();
  final Uint8List bytes;
  try {
    bytes = await source.read(_maxSourceBytes + 1);
  } finally {
    await source.close();
  }
  return renderDeskBridgePrivacyImage(bytes);
}

/// Converts a user-selected image into the overlay's fixed PNG format and keeps
/// the local exit hint visible even when the selected artwork is busy.
Future<Uint8List> renderDeskBridgePrivacyImage(Uint8List bytes) async {
  if (bytes.isEmpty || bytes.length > _maxSourceBytes) {
    throw const FormatException('Unsupported privacy image size');
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      if (descriptor.width > 16000 ||
          descriptor.height > 16000 ||
          descriptor.width * descriptor.height > 60000000) {
        throw const FormatException('Unsupported privacy image dimensions');
      }
      final codec = await descriptor.instantiateCodec(
          targetWidth: descriptor.width > 1440 ? 1440 : descriptor.width);
      try {
        final frame = await codec.getNextFrame();
        try {
          return await _drawOverlay(frame.image);
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

Future<Uint8List> _drawOverlay(ui.Image image) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const bounds = Rect.fromLTWH(0, 0, _width * 1.0, _height * 1.0);
  canvas.drawColor(Colors.black, BlendMode.src);
  paintImage(
      canvas: canvas,
      rect: bounds,
      image: image,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.medium);
  const banner = Rect.fromLTWH(436, 597, 408, 77);
  canvas.drawRRect(RRect.fromRectAndRadius(banner, const Radius.circular(14)),
      Paint()..color = const Color(0xF0161B23));
  for (final (label, font, y, color) in const [
    ('DeskBridge · Privacy mode', 22.0, 608.0, Colors.white),
    ('Ctrl + P + password to exit locally', 16.0, 640.0, Color(0xFFD5DAE3)),
  ]) {
    final text = TextPainter(
      text:
          TextSpan(text: label, style: TextStyle(color: color, fontSize: font)),
      textDirection: TextDirection.ltr,
    )..layout();
    text.paint(canvas, Offset(banner.center.dx - text.width / 2, y));
    text.dispose();
  }
  final picture = recorder.endRecording();
  try {
    final output = await picture.toImage(_width, _height);
    try {
      final png = await output.toByteData(format: ui.ImageByteFormat.png);
      if (png == null || png.lengthInBytes > _maxOutputBytes) {
        throw const FormatException('Could not encode privacy image');
      }
      return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
    } finally {
      output.dispose();
    }
  } finally {
    picture.dispose();
  }
}
