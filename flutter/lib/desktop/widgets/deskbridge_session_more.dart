import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../common.dart';
import '../../common/deskbridge_appearance.dart';
import '../../common/shared_state.dart';
import '../../common/widgets/dialog.dart';
import '../../common/widgets/toolbar.dart'
    show
        SessionCodecOptions,
        allowDisplaySwitchInPrivacyMode,
        loadSessionCodecOptions,
        setSessionCodecPreference,
        togglePrivacyModeTime;
import '../../consts.dart';
import '../../models/model.dart';
import '../../models/platform_model.dart';
import 'deskbridge_privacy_wallpaper.dart';

/// The desktop session's single in-place menu. Native session operations are
/// shared with the original toolbar; Flutter menu overlays are not involved.
class DeskBridgeSessionMore extends StatefulWidget {
  const DeskBridgeSessionMore({
    super.key,
    required this.id,
    required this.ffi,
    required this.fullscreen,
    required this.onFullscreen,
    required this.onDisconnect,
    required this.onClose,
    required this.onKeyboard,
  });

  final String id;
  final FFI ffi;
  final bool fullscreen;
  final ValueChanged<bool> onFullscreen;
  final VoidCallback onDisconnect;
  final VoidCallback onClose;
  final VoidCallback onKeyboard;

  @override
  State<DeskBridgeSessionMore> createState() => _DeskBridgeSessionMoreState();
}

enum _Section { display, input, safety, connection, system }

enum _DisplayDetail { quality, codec, resolution }

typedef _CustomQuality = ({double bitrate, double? fps, bool canExtendBitrate});

// Mirrors the desktop encoder reference in scrap's codec.rs and hwcodec.rs.
// This is the preset target before the sender's video QoS adjusts the stream.
const _presetBitrateRatios = {
  kRemoteImageQualityBest: 1.5,
  kRemoteImageQualityBalanced: .67,
  kRemoteImageQualityLow: .5,
};

int _baseVideoBitrate(int width, int height) {
  const references = [
    (640 * 480, 400),
    (800 * 600, 500),
    (1024 * 768, 800),
    (1280 * 720, 1000),
    (1366 * 768, 1100),
    (1440 * 900, 1300),
    (1600 * 900, 1500),
    (1920 * 1080, 2073),
    (2048 * 1080, 2200),
    (2560 * 1440, 3000),
    (3440 * 1440, 4000),
    (3840 * 2160, 5000),
    (7680 * 4320, 12000),
  ];
  final pixels = width * height;
  final (refPixels, refKbps) = references.reduce((best, candidate) =>
      (candidate.$1 - pixels).abs() < (best.$1 - pixels).abs()
          ? candidate
          : best);
  return (refKbps * pixels / refPixels).round();
}

double _presetVideoMbps(int baseKbps, double ratio, String codec) {
  final targetKbps = baseKbps * ratio;
  final multiplier = switch (codec) {
    'H264' => 1.0,
    'H265' => .5,
    _ => 0.0,
  };
  final divisor = targetKbps > 2000 ? 1 + (targetKbps - 2000) * .001 : 1;
  return (targetKbps * (1 + multiplier / divisor)).floor() / 1000;
}

class _DeskBridgeSessionMoreState extends State<DeskBridgeSessionMore> {
  _Section? _section;
  Future<List<String?>>? _selection;
  _DisplayDetail? _displayDetail;
  bool _showPrivacyScreen = false;
  Future<SessionCodecOptions?>? _codecs;
  Future<_CustomQuality>? _customQuality;
  bool _busy = false;
  String? _privacyWallpaperStatus;
  StreamIterator<({String requestId, String status})>? _wallpaperReply;
  FFI get ffi => widget.ffi;
  FfiModel get model => ffi.ffiModel;
  PeerInfo get pi => model.pi;
  SessionID get _id => ffi.sessionId;
  bool get _canInput => model.keyboard && !model.viewOnly;
  ColorScheme get _colors => Theme.of(context).colorScheme;
  String _text(String en, String zh) => deskBridgeText(context, en, zh);

  bool _option(String name) =>
      bind.sessionGetToggleOptionSync(sessionId: _id, arg: name);

  Future<void> _change(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    unawaited(_wallpaperReply?.cancel());
    _wallpaperReply = null;
    super.dispose();
  }

  Future<void> _toggle(String name) =>
      _change(() => bind.sessionToggleOption(sessionId: _id, value: name));

  void _open(_Section? section) {
    setState(() {
      _section = section;
      _displayDetail = null;
      _showPrivacyScreen = false;
      _codecs = null;
      _customQuality = null;
      _selection = switch (section) {
        _Section.display => Future.wait([
            bind.sessionGetViewStyle(sessionId: _id),
            bind.sessionGetImageQuality(sessionId: _id),
          ]),
        _Section.input =>
          Future.wait([bind.sessionGetKeyboardMode(sessionId: _id)]),
        _ => null,
      };
    });
  }

  void _openDisplayDetail(_DisplayDetail detail) {
    setState(() {
      _displayDetail = detail;
      if (detail == _DisplayDetail.codec) {
        _codecs = loadSessionCodecOptions(ffi);
      } else if (detail == _DisplayDetail.quality) {
        _customQuality = _loadCustomQuality();
      }
    });
  }

  Future<_CustomQuality> _loadCustomQuality() async {
    final savedQuality = bind.sessionGetCustomImageQuality(sessionId: _id);
    final savedFps = bind.sessionGetOption(sessionId: _id, arg: 'custom-fps');
    final isPublicRelay =
        await bind.mainIsUsingPublicServer() && model.direct != true;
    final canSetFps = !isPublicRelay &&
        (versionCmp(pi.version, '1.2.0') >= 0 ||
            isDeskBridgeVersion(pi.version));
    final canExtendBitrate =
        !isPublicRelay && versionCmp(pi.version, '1.2.2') >= 0;
    final bitrate =
        (await savedQuality)?.firstOrNull?.toDouble() ?? kDefaultQuality;
    final fps = double.tryParse(await savedFps ?? '') ?? kDefaultFps;
    return (
      bitrate: bitrate >= kMinQuality &&
              bitrate <= (canExtendBitrate ? kMaxMoreQuality : kMaxQuality)
          ? bitrate
          : kDefaultQuality,
      fps: canSetFps
          ? (fps >= kMinFps && fps <= kMaxFps ? fps : kDefaultFps)
          : null,
      canExtendBitrate: canExtendBitrate,
    );
  }

  String _resolutionLabel(int width, int height) => '$width × $height';

  String? _currentResolution(Display? display) =>
      display == null || display.width <= 0 || display.height <= 0
          ? null
          : _resolutionLabel((display.width / display.scale).toInt(),
              (display.height / display.scale).toInt());

  @override
  Widget build(BuildContext context) {
    context.watch<FfiModel>();
    final sections = <_Section, (IconData, String, String)>{
      _Section.display: (
        Icons.monitor_outlined,
        _text('Display and quality', '显示与画质'),
        _text('Scale · Quality · View only', '画面比例 · 画质 · 仅观看')
      ),
      _Section.input: (
        Icons.keyboard_outlined,
        _text('Input and peripherals', '输入与外设'),
        _text('Keyboard and shortcuts', '键盘与快捷键')
      ),
      _Section.safety: (
        Icons.shield_outlined,
        _text('Safety and permissions', '安全与权限'),
        _text('Privacy · Clipboard · Lock on exit', '防窥 · 剪贴板 · 结束后锁屏')
      ),
      _Section.connection: (
        Icons.network_check_outlined,
        _text('Connection and tools', '连接与工具'),
        _text('Refresh · File transfer', '刷新画面 · 文件传输')
      ),
      _Section.system: (
        Icons.tune_rounded,
        _text('System actions', '系统操作'),
        _text('Lock remote desktop', '锁定桌面')
      ),
    };
    final title = _showPrivacyScreen
        ? _text('Privacy wallpaper', '防窥壁纸')
        : switch (_displayDetail) {
            _DisplayDetail.quality => _text('Custom image quality', '自定义画质'),
            _DisplayDetail.codec => _text('Codec', '编解码'),
            _DisplayDetail.resolution => _text('Resolution', '分辨率'),
            null => sections[_section]?.$2 ?? _text('More', '更多'),
          };
    return DeskBridgeGlass(
      key: const ValueKey('deskbridge-session-more'),
      solidSurface: true,
      radius: 19,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: _colors.onSurface.withOpacity(.04),
                border: Border(bottom: BorderSide(color: _rule)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(children: [
                  if (_section != null)
                    IconButton(
                      tooltip: _showPrivacyScreen
                          ? _text('Back to Safety and permissions', '返回安全与权限')
                          : _displayDetail == null
                              ? _text('Back to More', '返回更多')
                              : _text('Back to display and quality', '返回显示与画质'),
                      onPressed: _busy
                          ? null
                          : () => _open(_showPrivacyScreen
                              ? _Section.safety
                              : _displayDetail == null
                                  ? null
                                  : _Section.display),
                      icon: const Icon(Icons.chevron_left_rounded, size: 21),
                    )
                  else
                    const SizedBox(width: 8),
                  Expanded(
                      child: Text(title,
                          style: const TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w600))),
                  IconButton(
                    tooltip: _text('Close menu', '关闭菜单'),
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close_rounded, size: 17),
                  ),
                ]),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                key: ValueKey((_section, _displayDetail, _showPrivacyScreen)),
                padding: const EdgeInsets.all(10),
                child: switch (_section) {
                  _Section.display => switch (_displayDetail) {
                      _DisplayDetail.quality => _qualitySettings(),
                      _DisplayDetail.codec => _codecSettings(),
                      _DisplayDetail.resolution => _resolutionSettings(),
                      null => _display(),
                    },
                  _Section.input => _input(),
                  _Section.safety =>
                    _showPrivacyScreen ? _privacyScreen() : _safety(),
                  _Section.connection => _connection(),
                  _Section.system => _system(),
                  null => Column(mainAxisSize: MainAxisSize.min, children: [
                      _quickActions(),
                      const SizedBox(height: 8),
                      _group(sections.entries
                          .map((entry) => _row(entry.value.$1, entry.value.$2,
                              () => _open(entry.key),
                              detail: entry.value.$3, navigate: true))
                          .toList()),
                    ]),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Color get _rule => _colors.onSurface.withOpacity(.13);

  Widget _group(List<Widget> children) => Material(
        color: _colors.onSurface.withOpacity(.05),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
            side: BorderSide(color: _rule)),
        clipBehavior: Clip.antiAlias,
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) Divider(height: 1, thickness: 1, color: _rule),
                children[i],
              ],
            ]),
      );

  Widget _indent(Widget child) =>
      Padding(padding: const EdgeInsets.only(left: 14), child: child);

  Widget _row(IconData icon, String title, VoidCallback? tap,
          {String? detail, bool navigate = false}) =>
      ListTile(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 11),
        minLeadingWidth: 18,
        leading:
            Icon(icon, size: 18, color: tap == null ? null : _colors.primary),
        title: Text(title,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        subtitle: detail == null
            ? null
            : Text(detail,
                style:
                    TextStyle(fontSize: 11, color: _colors.onSurfaceVariant)),
        trailing:
            navigate ? const Icon(Icons.chevron_right_rounded, size: 16) : null,
        enabled: tap != null,
        onTap: tap,
      );

  Widget _switch(String label, bool value, VoidCallback? change,
          {String? detail, String? tip}) =>
      SwitchListTile(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 11),
        title: tip == null
            ? Text(label, style: const TextStyle(fontSize: 13))
            : Row(children: [
                Flexible(
                    child: Text(label, style: const TextStyle(fontSize: 13))),
                const SizedBox(width: 5),
                Tooltip(
                  waitDuration: const Duration(milliseconds: 300),
                  message: tip,
                  child: Icon(Icons.error_outline,
                      size: 15, color: _colors.onSurface.withOpacity(.85)),
                ),
              ]),
        subtitle: detail == null
            ? null
            : Text(detail, style: const TextStyle(fontSize: 11)),
        value: value,
        onChanged: change == null || _busy ? null : (_) => change(),
      );

  Widget _segments(String label, String? selected, Map<String, String> choices,
          ValueChanged<String>? change,
          {String? openWhenSelected,
          Map<String, String> details = const {},
          String? caption}) =>
      Padding(
        padding: const EdgeInsets.all(9),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(label, style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 6),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              color: _colors.onSurface.withOpacity(.05),
              border: Border.all(color: _rule),
            ),
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Row(
                  children: choices.entries
                      .map((item) => Expanded(
                            child: Semantics(
                              selected: item.key == selected,
                              child: TextButton(
                                onPressed: change == null ||
                                        _busy ||
                                        (item.key == selected &&
                                            item.key != openWhenSelected)
                                    ? null
                                    : () => change(item.key),
                                style: TextButton.styleFrom(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 3),
                                  minimumSize: const Size(0, 34),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  foregroundColor: item.key == selected
                                      ? _colors.primary
                                      : _colors.onSurface,
                                  backgroundColor: item.key == selected
                                      ? _colors.primary.withOpacity(.13)
                                      : null,
                                  disabledForegroundColor: item.key == selected
                                      ? _colors.primary
                                      : null,
                                  disabledBackgroundColor: item.key == selected
                                      ? _colors.primary.withOpacity(.13)
                                      : null,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(7)),
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(item.value,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(fontSize: 11)),
                                    if (details.isNotEmpty)
                                      Text(
                                        details[item.key] ?? '',
                                        style: TextStyle(
                                            fontSize: 9,
                                            color: _colors.onSurfaceVariant),
                                        textAlign: TextAlign.center,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ))
                      .toList()),
            ),
          ),
          if (caption != null) ...[
            const SizedBox(height: 4),
            Text(caption,
                style:
                    TextStyle(fontSize: 10, color: _colors.onSurfaceVariant)),
          ],
        ]),
      );

  Widget _quickActions() {
    final sound = !_option('disable-audio');
    Widget tile(IconData icon, String label, VoidCallback? tap,
            {Color? color, bool selected = false}) =>
        Expanded(
            child: TextButton(
          style: TextButton.styleFrom(
            foregroundColor: color ?? _colors.onSurface,
            backgroundColor: (selected ? _colors.primary : _colors.onSurface)
                .withOpacity(selected ? .15 : .06),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 9),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: _rule)),
          ),
          onPressed: tap,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 19),
            const SizedBox(height: 4),
            Text(label,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11)),
          ]),
        ));
    return Row(children: [
      tile(
          widget.fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
          widget.fullscreen
              ? _text('Exit full screen', '退出全屏')
              : _text('Full screen', '全屏'),
          () => widget.onFullscreen(!widget.fullscreen)),
      const SizedBox(width: 6),
      tile(
          sound ? Icons.volume_up_outlined : Icons.volume_off_outlined,
          sound ? _text('Sound on', '声音开启') : _text('Muted', '声音静音'),
          model.permissions['audio'] == false || _busy
              ? null
              : () => _toggle('disable-audio'),
          selected: sound),
      const SizedBox(width: 6),
      tile(Icons.logout_rounded, _text('Disconnect', '退出远控'),
          widget.onDisconnect,
          color: _colors.error),
    ]);
  }

  Widget _qualityPresets(String? selected) => ListenableBuilder(
        listenable: ffi.qualityMonitorModel,
        builder: (context, _) {
          final display = pi.tryGetDisplayIfNotAllDisplay();
          final (width, height) =
              display != null && display.width > 0 && display.height > 0
                  ? (display.width, display.height)
                  : (1920, 1080);
          final actualCodec = ffi.qualityMonitorModel.data.codecFormat;
          final codec = !model.isPeerAndroid &&
                  const ['VP8', 'VP9', 'AV1', 'H264', 'H265']
                      .contains(actualCodec)
              ? actualCodec!
              : 'VP9';
          final codecLabel = switch (codec) {
            'H264' => 'H.264',
            'H265' => 'H.265',
            _ => codec,
          };
          final baseKbps = _baseVideoBitrate(width, height);
          return _segments(_text('Image quality', '画质预设'), selected, {
            kRemoteImageQualityBest: _text('High', '清晰'),
            kRemoteImageQualityBalanced: _text('Balanced', '均衡'),
            kRemoteImageQualityLow: _text('Fast', '流畅'),
            kRemoteImageQualityCustom: _text('Custom', '自定义'),
          }, (value) {
            if (value == kRemoteImageQualityCustom) {
              _openDisplayDetail(_DisplayDetail.quality);
              return;
            }
            _change(() async {
              await bind.sessionSetImageQuality(sessionId: _id, value: value);
              if (mounted && _section == _Section.display) {
                _open(_Section.display);
              }
            });
          },
              openWhenSelected: kRemoteImageQualityCustom,
              details: _presetBitrateRatios.map((preset, ratio) => MapEntry(
                  preset,
                  '≈ ${_presetVideoMbps(baseKbps, ratio, codec).toStringAsFixed(1)} Mbps')),
              caption: _text(
                  '$width × $height · $codecLabel estimate. Actual bitrate varies.',
                  '$width × $height · $codecLabel 码率参考，实际随画面和网络变化。'));
        },
      );

  Widget _display() => FutureBuilder<List<String?>>(
        future: _selection,
        builder: (context, snapshot) => _group([
          _switch(
              _text('View only', '仅观看'),
              model.viewOnly,
              model.keyboard && versionCmp(pi.version, '1.2.0') >= 0
                  ? () => _change(() async {
                        await bind.sessionToggleOption(
                            sessionId: _id, value: kOptionToggleViewOnly);
                        model.setViewOnly(
                            widget.id, _option(kOptionToggleViewOnly));
                        model.setShowMyCursor(
                            _option(kOptionToggleShowMyCursor));
                      })
                  : null,
              detail: _text('Pause mouse and keyboard input', '暂停鼠标和键盘输入')),
          if (snapshot.hasData) ...[
            _segments(
                _text('Scale', '画面比例'),
                snapshot.data![0],
                {
                  kRemoteViewStyleOriginal: _text('Original', '原始'),
                  kRemoteViewStyleAdaptive: _text('Fit', '适应窗口'),
                },
                (value) => _change(() async {
                      await bind.sessionSetViewStyle(
                          sessionId: _id, value: value);
                      ffi.canvasModel.updateViewStyle();
                      if (mounted && _section == _Section.display) {
                        _open(_Section.display);
                      }
                    })),
            _qualityPresets(snapshot.data![1]),
          ],
          _row(Icons.video_settings_outlined, _text('Codec', '编解码'),
              _busy ? null : () => _openDisplayDetail(_DisplayDetail.codec),
              navigate: true),
          _row(
              Icons.aspect_ratio_rounded,
              _text('Resolution', '分辨率'),
              _busy
                  ? null
                  : () => _openDisplayDetail(_DisplayDetail.resolution),
              detail: _currentResolution(pi.tryGetDisplayIfNotAllDisplay()),
              navigate: true),
          _switch(
              _text('Quality monitor', '显示质量监测'),
              _option('show-quality-monitor'),
              () => _change(() async {
                    await bind.sessionToggleOption(
                        sessionId: _id, value: 'show-quality-monitor');
                    ffi.qualityMonitorModel.checkShowQualityMonitor(_id);
                  })),
          if (!model.isPeerAndroid &&
              !ffi.canvasModel.cursorEmbedded &&
              !pi.isWayland)
            Obx(() => _switch(
                _text('Show remote pointer', '显示远程指针'),
                ShowRemoteCursorState.find(widget.id).value,
                !model.viewOnly &&
                        !ShowRemoteCursorLockState.find(widget.id).value
                    ? () => _change(() async {
                          await bind.sessionToggleOption(
                              sessionId: _id, value: 'show-remote-cursor');
                          ShowRemoteCursorState.find(widget.id).value =
                              _option('show-remote-cursor');
                        })
                    : null)),
          Obx(() {
            final privacy = PrivacyModeState.find(widget.id);
            if (pi.displaysCount.value <= 1 ||
                (privacy.isNotEmpty &&
                    !allowDisplaySwitchInPrivacyMode(pi, privacy.value))) {
              return const SizedBox.shrink();
            }
            return _segments(
                _text('Remote monitor', '远程显示器'), '${pi.currentDisplay}', {
              for (var i = 0; i < pi.displaysCount.value; i++) '$i': '${i + 1}',
            }, (value) {
              openMonitorInTheSameTab(int.parse(value), ffi, pi);
              setState(() {});
            });
          }),
        ]),
      );

  Widget _settingsNotice(String label) => Padding(
        padding: const EdgeInsets.all(12),
        child: Text(label,
            style: TextStyle(fontSize: 12, color: _colors.onSurfaceVariant)),
      );

  Widget _choice(String label, bool selected, VoidCallback? onTap,
          {String? detail}) =>
      Semantics(
        selected: selected,
        child: ListTile(
          dense: true,
          visualDensity: VisualDensity.compact,
          contentPadding: const EdgeInsets.symmetric(horizontal: 11),
          title: Text(label, style: const TextStyle(fontSize: 13)),
          subtitle: detail == null
              ? null
              : Text(detail, style: const TextStyle(fontSize: 11)),
          trailing: selected
              ? Icon(Icons.check_rounded, size: 18, color: _colors.primary)
              : null,
          selected: selected,
          selectedTileColor: _colors.primary.withOpacity(.08),
          enabled: onTap != null || selected,
          onTap: selected || _busy ? null : onTap,
        ),
      );

  Widget _codecSettings() => FutureBuilder<SessionCodecOptions?>(
        future: _codecs,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return _settingsNotice(
                _text('Checking available codecs…', '正在检查可用编解码…'));
          }
          final options = snapshot.data;
          if (options == null) {
            return _settingsNotice(
                _text('Could not read the session codecs', '暂时无法获取此会话的编解码选项'));
          }
          final choices = {
            'auto': _text('Automatic', '自动'),
            'vp8': 'VP8',
            'vp9': 'VP9',
            'av1': 'AV1',
            'h264': 'H.264',
            'h265': 'H.265',
          };
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _group([
                  for (final option in choices.entries)
                    _choice(
                        option.value,
                        option.key == options.preferred,
                        options.available.contains(option.key)
                            ? () => _change(() async {
                                  await setSessionCodecPreference(
                                      ffi, option.key);
                                  if (mounted &&
                                      _displayDetail == _DisplayDetail.codec) {
                                    _openDisplayDetail(_DisplayDetail.codec);
                                  }
                                })
                            : null,
                        detail: !options.available.contains(option.key)
                            ? _text('Unavailable in this session', '当前会话不支持')
                            : option.key == 'auto'
                                ? _text('Negotiate with the remote device',
                                    '与被控设备自动协商')
                                : null),
                ]),
              ]);
        },
      );

  Widget _resolutionSettings() {
    final display = pi.tryGetDisplayIfNotAllDisplay();
    final index = pi.currentDisplay;
    final current = _currentResolution(display);
    if (display == null) {
      return _settingsNotice(index == kAllDisplayValue
          ? _text('Select a single remote display to change its resolution.',
              '请先选择一台远程显示器，再调整它的分辨率。')
          : _text('Waiting for display information', '正在等待被控端的显示器信息'));
    }
    final modes = <String, Resolution>{
      for (final mode in pi.resolutions)
        if (mode.width > 0 && mode.height > 0)
          _resolutionLabel(mode.width, mode.height): mode,
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (current != null)
        _settingsNotice('${_text('Current resolution', '当前分辨率')} · $current'),
      if (modes.isEmpty)
        _settingsNotice(_text(
            'The remote display did not report any selectable modes.',
            '被控显示器没有上报可切换的分辨率。'))
      else
        _group([
          for (final mode in modes.entries)
            _choice(
                mode.key,
                mode.key == current,
                model.keyboard
                    ? () => _change(() async {
                          if (!model.keyboard ||
                              pi.currentDisplay != index ||
                              !pi.resolutions.any((r) =>
                                  r.width == mode.value.width &&
                                  r.height == mode.value.height)) return;
                          await bind.sessionChangeResolution(
                              sessionId: _id,
                              display: index,
                              width: mode.value.width,
                              height: mode.value.height);
                          // The remote display event updates the selection after the change.
                        })
                    : null,
                detail: display.originalWidth == mode.value.width &&
                        display.originalHeight == mode.value.height
                    ? _text('Original resolution', '原始分辨率')
                    : null),
        ]),
      if (!model.keyboard)
        _settingsNotice(_text(
            'The remote session has not granted control.', '当前会话未授予控制权限。')),
    ]);
  }

  Widget _qualitySettings() => FutureBuilder<_CustomQuality>(
        future: _customQuality,
        builder: (context, snapshot) {
          final initial = snapshot.data;
          if (initial == null) {
            return _settingsNotice(snapshot.hasError
                ? _text('Could not load custom image quality', '暂时无法读取自定义画质')
                : _text('Loading custom image quality…', '正在读取自定义画质…'));
          }
          return _CustomQualityEditor(
            initial: initial,
            busy: _busy,
            apply: (bitrate, fps) => _change(() async {
              await bind.sessionSetCustomImageQuality(
                  sessionId: _id, value: bitrate);
              if (fps != null) {
                await bind.sessionSetCustomFps(sessionId: _id, fps: fps);
              }
              await bind.sessionSetImageQuality(
                  sessionId: _id, value: kRemoteImageQualityCustom);
              if (mounted && _displayDetail == _DisplayDetail.quality) {
                _open(_Section.display);
              }
            }),
          );
        },
      );

  Future<void> _showTextInputDialog() async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_text('Type text', '输入文字')),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 3,
          maxLines: 6,
          decoration: InputDecoration(
            hintText: _text(
                'Use the local input method, then send the text to the remote device.',
                '使用本机输入法输入，再发送到被控端。'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(_text('Cancel', '取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: Text(_text('Send', '发送')),
          ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    if (text != null && text.isNotEmpty) {
      await bind.sessionInputString(sessionId: _id, value: text);
    }
  }

  Widget _input() => FutureBuilder<List<String?>>(
        future: _selection,
        builder: (context, snapshot) {
          final modes = <String, String>{
            kKeyLegacyMode: _text('Legacy', '兼容'),
            kKeyMapMode: _text('Map', '映射'),
            kKeyTranslateMode: _text('Translate', '转译'),
          }..removeWhere((mode, _) =>
              (pi.isWayland && mode != kKeyMapMode) ||
              !bind.sessionIsKeyboardModeSupported(sessionId: _id, mode: mode));
          if (isInputSourceFlutter && modes.containsKey(kKeyMapMode)) {
            modes.removeWhere((mode, _) => mode != kKeyMapMode);
          } else if (isInputSourceFlutter &&
              modes.containsKey(kKeyLegacyMode)) {
            modes.removeWhere((mode, _) => mode != kKeyLegacyMode);
          }
          return _group([
            _row(
                Icons.keyboard_outlined,
                _text('Open keyboard and shortcuts', '打开键盘和快捷键'),
                _canInput ? widget.onKeyboard : null,
                navigate: true),
            _row(
                Icons.edit_note_rounded,
                _text('Type text (local input method)', '输入文字（本机输入法）'),
                _canInput ? _showTextInputDialog : null,
                navigate: true),
            if (snapshot.hasData && modes.isNotEmpty)
              _segments(
                  _text('Physical keyboard mode', '实体键盘模式'),
                  snapshot.data!.first,
                  modes,
                  _canInput && modes.length > 1
                      ? (value) => _change(() async {
                            await bind.sessionSetKeyboardMode(
                                sessionId: _id, value: value);
                            await ffi.inputModel.updateKeyboardMode();
                            if (mounted && _section == _Section.input) {
                              _open(_Section.input);
                            }
                          })
                      : null),
          ]);
        },
      );

  static const _disableClipboard = 'disable-clipboard';
  static const _lockAfterSession = 'lock-after-session-end';
  static const _virtualPrivacyDisplay = 'privacy_mode_impl_virtual_display';

  bool get _hasFileClipboard {
    if (pi.version.isEmpty) return false;
    if (versionCmp(pi.version, '1.2.4') < 0) {
      return isWindows && pi.platform == kPeerPlatformWindows;
    }
    return pi.platformAdditions
            .containsKey(kPlatformAdditionsHasFileClipboard) &&
        bind.mainHasFileClipboard();
  }

  List<Widget> _clipboardControls() {
    final canSyncText = model.permissions['clipboard'] != false;
    final canSyncFiles =
        _hasFileClipboard && model.permissions['file'] != false;
    final textOn = canSyncText && !_option(_disableClipboard);
    final filesOn = canSyncFiles && _option(kOptionEnableFileCopyPaste);
    final enabled = _canInput && (textOn || filesOn);
    final String detail;
    if (!_canInput || (!canSyncText && !canSyncFiles)) {
      detail =
          _text('Unavailable with current session permissions', '当前会话权限不允许');
    } else if (!enabled) {
      detail = _text('Clipboard sharing is off', '跨端剪贴板已关闭');
    } else if (textOn && filesOn) {
      detail = _text('Text and files', '文字和文件');
    } else if (filesOn) {
      detail = _text('Files only', '仅文件');
    } else if (canSyncFiles) {
      detail = _text('Currently sharing text', '当前同步文字');
    } else {
      detail =
          _text('Text only · file clipboard unavailable', '仅文字，当前会话不支持文件粘贴');
    }
    return [
      _switch(
        _text('Allow clipboard sharing', '允许跨端复制粘贴'),
        enabled,
        _canInput && (canSyncText || canSyncFiles)
            ? () => _change(() async {
                  final turnOn = !enabled;
                  if (turnOn && canSyncText && !textOn) {
                    await bind.sessionToggleOption(
                        sessionId: _id, value: _disableClipboard);
                  }
                  if (_hasFileClipboard &&
                      _option(kOptionEnableFileCopyPaste) !=
                          (turnOn && canSyncFiles)) {
                    await bind.sessionToggleOption(
                        sessionId: _id, value: kOptionEnableFileCopyPaste);
                  }
                  if (!turnOn && !_option(_disableClipboard)) {
                    await bind.sessionToggleOption(
                        sessionId: _id, value: _disableClipboard);
                  }
                })
            : null,
        detail: detail,
      ),
      if (_canInput && textOn && canSyncFiles && !filesOn)
        _row(
            Icons.content_paste_rounded,
            _text('Include files in clipboard sharing', '启用文件复制粘贴'),
            _busy ? null : () => _toggle(kOptionEnableFileCopyPaste)),
    ];
  }

  List<String> get _privacyImplementations {
    final advertised =
        pi.platformAdditions[kPlatformAdditionsSupportedPrivacyModeImpl];
    if (advertised is! List) return const [];
    return [
      for (final item in advertised)
        if (item is List && item.isNotEmpty && item.first is String)
          item.first as String,
    ];
  }

  bool get _legacyPrivacy =>
      pi.platform == kPeerPlatformWindows &&
      pi.version.isNotEmpty &&
      !pi.platformAdditions
          .containsKey(kPlatformAdditionsSupportedPrivacyModeImpl);

  String? _preferredPrivacyImplementation(List<String> supported) {
    for (final impl in [
      kPrivacyModeImplExcludeFromCapture,
      kPrivacyModeImplMag
    ]) {
      if (supported.contains(impl)) return impl;
    }
    return supported.firstOrNull;
  }

  Widget _safety() => _group([
        Obx(() {
          final active = PrivacyModeState.find(widget.id).value;
          final preferred =
              _preferredPrivacyImplementation(_privacyImplementations);
          final supported = preferred != null || _legacyPrivacy;
          final permitted = model.permissions['privacy_mode'] != false;
          final detail = active.isNotEmpty
              ? _text(
                  'The remote computer confirmed privacy mode', '被控端已确认开启防窥')
              : !supported
                  ? _text('Unavailable on the remote computer', '被控端未提供防窥模式')
                  : !permitted
                      ? _text('Disabled by the remote computer', '被控端未允许防窥模式')
                      : _text('Hide the desktop on the remote computer',
                          '遮住被控端本地屏幕');
          return _switch(
            _text('Privacy mode', '防窥模式'),
            active.isNotEmpty,
            !model.viewOnly && (active.isNotEmpty || (supported && permitted))
                ? () => _setPrivacy(active, preferred)
                : null,
            detail: detail,
            tip: _text(
                'To let the remote computer unlock privacy mode locally, set the privacy mode password in Settings → Security & Permissions → Password on the remote computer.',
                '若想被控端可以实现解锁，请在设置→安全与权限→密码设置防窥密码'),
          );
        }),
        if (pi.platform == kPeerPlatformWindows ||
            pi.platform == kPeerPlatformMacOS) ...[
          _indent(_switch(
            _text('Privacy mode popup reminder', '防窥模式弹窗提醒'),
            !_option('privacy-mode-notify-off'),
            _canInput ? () => _toggle('privacy-mode-notify-off') : null,
            detail: _text('Show a popup when privacy mode turns on or off',
                '防窥模式开启或关闭时弹窗提醒'),
          )),
          _indent(_row(
            Icons.wallpaper_outlined,
            _text('Privacy wallpaper', '防窥壁纸'),
            () => setState(() => _showPrivacyScreen = true),
            detail: pi.platform == kPeerPlatformMacOS
                ? _text('macOS uses a black screen', 'macOS 使用系统黑屏')
                : _text(
                    'Change or restore the privacy wallpaper', '更换防窥壁纸或恢复黑底'),
            navigate: true,
          )),
        ],
        ..._clipboardControls(),
        _row(
          Icons.lock_open_rounded,
          _text('Auto unlock remote computer', '自动解锁被控端'),
          pi.platform == kPeerPlatformWindows ||
                  pi.platform == kPeerPlatformMacOS
              ? () => showSetOSPassword(
                  _id, false, ffi.dialogManager, null, null,
                  defaultAutoLogin: true)
              : null,
          detail: switch (pi.platform) {
            kPeerPlatformWindows => _text(
                'Remember the Windows lock screen password and sign in after connecting',
                '记住 Windows 锁屏密码，连接后自动登录系统'),
            kPeerPlatformMacOS => _text(
                'Remember the macOS lock screen password and sign in after connecting',
                '记住 macOS 锁屏密码，连接后自动登录系统'),
            _ => _text('Only supported on Windows or macOS remote devices',
                '仅 Windows 或 macOS 被控端支持'),
          },
          navigate: pi.platform == kPeerPlatformWindows ||
              pi.platform == kPeerPlatformMacOS,
        ),
        _switch(
          _text('Lock remote computer when the session ends', '会话结束后锁定远程电脑'),
          _option(_lockAfterSession),
          _canInput &&
                  [kPeerPlatformWindows, kPeerPlatformMacOS, kPeerPlatformLinux]
                      .contains(pi.platform)
              ? () => _toggle(_lockAfterSession)
              : null,
        ),
        _switch(
          _text('Mute audio on the controlled device', '被控端音频静音'),
          _option('mute-host-audio'),
          _canInput ? () => _toggle('mute-host-audio') : null,
          detail: _text(
              'Keep hearing remote audio here while the remote device stays muted',
              '控制端仍可听到被控端声音，被控端本地保持静音'),
        ),
      ]);

  Future<void> _setPrivacy(String active, String? preferred) async {
    final on = active.isEmpty;
    final impl = on ? preferred ?? kPrivacyModeImplMag : active;
    if (on &&
        !allowDisplaySwitchInPrivacyMode(pi, impl) &&
        (pi.currentDisplay != 0 ||
            bind.sessionIsMultiUiSession(sessionId: _id))) {
      msgBox(_id, 'custom-nook-nocancel-hasclose', 'info',
          'Please switch to Display 1 first', '', ffi.dialogManager);
      return;
    }
    await _change(() async {
      togglePrivacyModeTime = DateTime.now();
      if (_legacyPrivacy && preferred == null) {
        await bind.sessionToggleOption(sessionId: _id, value: 'privacy-mode');
      } else {
        await bind.sessionTogglePrivacyMode(
            sessionId: _id, implKey: impl, on: on);
      }
    });
  }

  bool get _privacyWallpaperSupported =>
      pi.platform == kPeerPlatformWindows &&
      pi.platformAdditions['supported_privacy_wallpaper'] == true &&
      pi.platformAdditions['supported_privacy_wallpaper_ack'] == true;

  bool get _privacyWallpaperPermitted =>
      _canInput && model.permissions['privacy_mode'] != false;

  Future<void> _setPrivacyWallpaper({required bool reset}) async {
    if (!_privacyWallpaperSupported || !_privacyWallpaperPermitted) return;
    await _change(() async {
      setState(() => _privacyWallpaperStatus = null);
      Uint8List? image;
      try {
        image = reset ? Uint8List(0) : await pickDeskBridgePrivacyImage();
      } catch (_) {
        if (mounted) {
          setState(() => _privacyWallpaperStatus = _text(
              'Choose a valid PNG, JPEG or WebP image under 20 MB.',
              '请选择 20 MB 以下的有效 PNG、JPEG 或 WebP 图片。'));
        }
        return;
      }
      if (!mounted ||
          image == null ||
          !_privacyWallpaperSupported ||
          !_privacyWallpaperPermitted) {
        return;
      }

      final request = const Uuid().v4();
      final response = StreamIterator(model.privacyWallpaperResults
          .where((event) => event.requestId == request));
      _wallpaperReply = response;
      var status = 'failed';
      try {
        status = await (() async {
          final next = response.moveNext();
          await bind.sessionSendPrivacyWallpaper(
              sessionId: _id, wallpaper: image!, requestId: request);
          return await next ? response.current.status : 'failed';
        })()
            .timeout(const Duration(seconds: 20));
      } on TimeoutException {
        status = 'timeout';
      } catch (_) {
        // A send failure never means the host changed its wallpaper.
      } finally {
        if (identical(_wallpaperReply, response)) {
          _wallpaperReply = null;
          unawaited(response.cancel());
        }
      }
      if (!mounted) return;
      setState(() => _privacyWallpaperStatus = switch (status) {
            'saved' when !reset => _text(
                'Saved and applied to the remote privacy screen. It stays for the next open.',
                '被控端已保存并应用到防窥遮罩，下次开启继续生效。'),
            'reset' when reset => _text(
                'Default black restored and applied to the remote privacy screen.',
                '被控端已恢复默认黑底并应用到防窥遮罩。'),
            'denied' => _text(
                'The remote computer refused the change. Check permissions and privacy mode.',
                '被控端拒绝更换。请检查权限和防窥模式。'),
            'invalid' =>
              _text('The remote computer rejected this image.', '被控端拒绝了这张图片。'),
            'unavailable' => _text(
                'Wallpaper changes are unavailable on the remote computer.',
                '当前被控端环境无法更换防窥壁纸。'),
            'timeout' => _text(
                'The remote computer did not confirm the change.', '未收到被控端确认。'),
            _ => _text('Could not change the remote privacy wallpaper.',
                '无法更换被控端的防窥壁纸。'),
          });
    });
  }

  Widget _privacyScreen() {
    final mac = pi.platform == kPeerPlatformMacOS;
    final preferred = _preferredPrivacyImplementation(_privacyImplementations);
    final supported = _privacyWallpaperSupported;
    final enabled = supported && _privacyWallpaperPermitted && !_busy;
    final explanation = mac
        ? _text(
            'macOS privacy mode uses a system black screen. Custom wallpaper is unavailable for this device.',
            'macOS 防窥模式使用系统黑屏，这台设备不支持自定义防窥壁纸。')
        : preferred == _virtualPrivacyDisplay
            ? _text(
                'The remote computer uses a virtual display and turns off its physical screen.',
                '被控端使用虚拟显示器，物理屏幕关闭。')
            : _text(
                'Changes apply to the remote privacy screen right away and stay for the next open.',
                '更换后立即应用到被控端防窥遮罩，下次开启继续生效。');
    return _group([
      ListTile(
        dense: true,
        leading: Container(
          width: 34,
          height: 23,
          decoration: BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: _rule)),
        ),
        title: Text(_text('Black', '全黑（默认）'),
            style: const TextStyle(fontSize: 13)),
        subtitle: Text(explanation, style: const TextStyle(fontSize: 11)),
      ),
      _row(
        Icons.image_outlined,
        _text('Custom wallpaper', '自定义壁纸'),
        enabled ? () => _setPrivacyWallpaper(reset: false) : null,
        detail: mac
            ? _text('Available for Windows hosts', '仅 Windows 被控端支持')
            : !supported
                ? _text('Upgrade the remote DeskBridge', '请升级被控端 DeskBridge')
                : !_privacyWallpaperPermitted
                    ? _text(
                        'Requires control and privacy permissions', '需要控制和防窥权限')
                    : _text('Choose a picture to use as the privacy screen',
                        '选择要用作防窥壁纸的图片'),
      ),
      if (!mac)
        _row(
          Icons.restart_alt_rounded,
          _text('Restore default black', '恢复默认黑底'),
          enabled ? () => _setPrivacyWallpaper(reset: true) : null,
        ),
      if (supported && _busy) const LinearProgressIndicator(minHeight: 2),
      if (_privacyWallpaperStatus case final status?)
        Padding(
          padding: const EdgeInsets.fromLTRB(11, 8, 11, 8),
          child: Semantics(
            liveRegion: true,
            child: Text(status, style: Theme.of(context).textTheme.bodySmall),
          ),
        ),
    ]);
  }

  Widget _connection() => _group([
        _row(
            Icons.refresh_rounded,
            _text('Refresh video', '刷新画面'),
            pi.version.isEmpty
                ? null
                : () {
                    widget.onClose();
                    sessionRefreshVideo(_id, pi);
                  }),
        _row(
            Icons.swap_horiz_rounded,
            _text('File transfer', '文件传输'),
            model.permissions['file'] == false
                ? null
                : () {
                    widget.onClose();
                    connect(context, widget.id,
                        isFileTransfer: true,
                        loginMethod: bind.sessionGetCommonSync(
                                sessionId: _id,
                                key: 'login_method',
                                param: '') ??
                            '',
                        connToken: bind.sessionGetConnToken(sessionId: _id));
                  }),
        ListTile(
          dense: true,
          leading: Icon(Icons.network_check_outlined,
              size: 18, color: _colors.primary),
          title: Text(_text('Connection status', '连接状态')),
          subtitle: Text(model.direct == null || model.secure == null
              ? _text('Waiting for connection details', '正在获取连接信息')
              : getConnectionText(model.secure!, model.direct!,
                  model.cachedPeerData.streamType)),
        ),
      ]);

  Widget _system() => _group([
        _row(
            Icons.lock_outline,
            _text('Lock remote desktop', '锁定桌面'),
            _canInput
                ? () {
                    widget.onClose();
                    bind.sessionLockScreen(sessionId: _id);
                  }
                : null),
        if (pi.platform == kPeerPlatformLinux || pi.sasEnabled)
          _row(
              Icons.keyboard_command_key_rounded,
              'Ctrl + Alt + Del',
              !_canInput
                  ? null
                  : () {
                      widget.onClose();
                      bind.sessionCtrlAltDel(sessionId: _id);
                    }),
        if ([kPeerPlatformWindows, kPeerPlatformMacOS, kPeerPlatformLinux]
            .contains(pi.platform))
          _row(
              Icons.restart_alt_rounded,
              _text('Restart remote device', '重启远程电脑'),
              model.permissions['restart'] == false
                  ? null
                  : () {
                      widget.onClose();
                      showRestartRemoteDevice(
                          pi, widget.id, _id, ffi.dialogManager);
                    }),
      ]);
}

class _CustomQualityEditor extends StatefulWidget {
  const _CustomQualityEditor(
      {required this.initial, required this.busy, required this.apply});

  final _CustomQuality initial;
  final bool busy;
  final void Function(int bitrate, int? fps) apply;

  @override
  State<_CustomQualityEditor> createState() => _CustomQualityEditorState();
}

class _CustomQualityEditorState extends State<_CustomQualityEditor> {
  late double _bitrate = widget.initial.bitrate;
  late double? _fps = widget.initial.fps;
  late bool _extended =
      widget.initial.canExtendBitrate && _bitrate > kMaxQuality;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    String text(String en, String zh) => deskBridgeText(context, en, zh);
    Widget slider(
            {required String label,
            required String unit,
            required double value,
            required double min,
            required double max,
            required int divisions,
            required ValueChanged<double> change}) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text(label,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600)),
              Text('${value.round()}$unit',
                  style: TextStyle(fontSize: 12, color: colors.primary)),
            ]),
            Slider(
                semanticFormatterCallback: (value) =>
                    '$label ${value.round()}$unit',
                value: value,
                min: min,
                max: max,
                divisions: divisions,
                onChanged: widget.busy ? null : change),
          ],
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DecoratedBox(
        decoration: BoxDecoration(
          color: colors.onSurface.withOpacity(.05),
          border: Border.all(color: colors.onSurface.withOpacity(.13)),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(children: [
            slider(
                label: text('Bitrate', '码率'),
                unit: '%',
                value: _bitrate,
                min: kMinQuality,
                max: _extended ? kMaxMoreQuality : kMaxQuality,
                divisions: _extended
                    ? ((kMaxMoreQuality - kMinQuality) / 10).round()
                    : ((kMaxQuality - kMinQuality) / 5).round(),
                change: (value) => setState(() => _bitrate = value)),
            if (widget.initial.canExtendBitrate)
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(text('Extended bitrate range', '扩展码率范围'),
                    style: const TextStyle(fontSize: 12)),
                value: _extended,
                onChanged: widget.busy
                    ? null
                    : (value) => setState(() {
                          _extended = value;
                          if (!value && _bitrate > kMaxQuality) {
                            _bitrate = kMaxQuality;
                          }
                        }),
              ),
            if (_fps != null)
              slider(
                  label: text('Frame rate', '帧率'),
                  unit: ' FPS',
                  value: _fps!,
                  min: kMinFps,
                  max: kMaxFps,
                  divisions: (kMaxFps - kMinFps).round(),
                  change: (value) => setState(() => _fps = value)),
          ]),
        ),
      ),
      const SizedBox(height: 8),
      FilledButton(
        onPressed: widget.busy
            ? null
            : () => widget.apply(_bitrate.round(), _fps?.round()),
        child: Text(text('Apply', '应用')),
      ),
    ]);
  }
}
