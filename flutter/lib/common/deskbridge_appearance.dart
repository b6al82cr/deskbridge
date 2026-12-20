import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui'
    show FontFeature, ImageByteFormat, ImageFilter, instantiateImageCodec;

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'package:flutter/material.dart';

import '../common.dart' hide Dialog;
import '../consts.dart';
import '../desktop/widgets/deskbridge_desktop_wallpaper.dart';
import '../models/platform_model.dart' show bind;

String deskBridgeText(BuildContext context, String english, String chinese) {
  final configured =
      isDesktop ? bind.mainGetLocalOption(key: kCommConfKeyLang) : '';
  final language = configured.isEmpty || configured == 'default'
      ? Localizations.localeOf(context).languageCode
      : configured.toLowerCase().split(RegExp('[-_]')).first;
  return language == 'zh' ? chinese : english;
}

const _opacityKey = 'deskbridge-panel-transparency';
const _styleKey = 'deskbridge-appearance-style';
const _homeLayoutKey = 'deskbridge-home-layout';
const _ivoryKey = 'deskbridge-ivory';
const _clearKey = 'deskbridge-desktop-clear-glass';
const _readabilityKey = 'deskbridge-readable-glass';
const _wideKey = 'deskbridge-wallpaper-wide';
const _portraitKey = 'deskbridge-wallpaper-portrait';
const _wideLibraryKey = 'deskbridge-wallpaper-library-wide';
const _portraitLibraryKey = 'deskbridge-wallpaper-library-portrait';
const _incomingFollowKey = 'deskbridge-incoming-wallpaper-follow';
const _incomingNeverShowKey = 'deskbridge-incoming-never-show';
const _incomingApproveBackupKey = 'deskbridge-incoming-approve-mode-backup';
const _wallpaperDirectoryName = 'Wallpapers';
const _maxWallpaperBytes = 25 * 1024 * 1024;
final _customWallpaperName =
    RegExp(r'^[^\\/:*?"<>|,]+\.(png|jpe?g|webp)$', caseSensitive: false);

/// Interface styles. Classic restores the previous appearance layout, glass is
/// the fixed-card look with a dark settings rail, and aether follows Aether
/// Desktop's floating liquid-glass settings sheet.
const deskBridgeStyleClassic = 'classic';
const deskBridgeStyleGlass = 'glass';
const deskBridgeStyleAether = 'aether';

const deskBridgeHomeLayoutClassic = 'classic';
const deskBridgeHomeLayoutCards = 'cards';

/// The CM window is a separate process. A small snapshot next to the wallpaper
/// directory lets it pick up appearance edits without restarting the main
/// window. It only contains local appearance values.
const _incomingSnapshotName = 'appearance-sync.json';
final _appearanceProcessStartedAt = DateTime.now();

const _appearanceStyleChoices = [
  (deskBridgeStyleGlass, 'Classic', '经典'),
  (deskBridgeStyleClassic, 'Glass', '玻璃'),
  (deskBridgeStyleAether, 'Aether', 'Aether'),
];

String deskBridgeAppearanceStyle() => _appearance.style;

String deskBridgeHomeLayout() => _appearance.homeLayout;

/// Lets the settings shell rebuild when the interface style changes.
Listenable get deskBridgeAppearanceListenable => _appearance;

double deskBridgePanelTransparency() => _appearance.transparency;

/// Separate-window engines (file transfer, terminal, TCP tunneling) keep their
/// own appearance state, so they re-read the shared local options when the
/// window is created or focused.
void deskBridgeReloadAppearance() => _appearance.reloadFromOptions();

/// Applies an appearance snapshot published by the main window. The incoming
/// connection manager calls this from its own process.
void deskBridgeApplyAppearanceSnapshot(Map<String, dynamic> data) =>
    _appearance.applySnapshot(data);

// Preference values stay in RustDesk's local client config. No data is sent to
// a remote device and no new protocol or bridge calls are required.
class _Appearance extends ChangeNotifier {
  _Appearance()
      : transparency =
            (int.tryParse(bind.mainGetLocalOption(key: _opacityKey)) ?? 56)
                .clamp(0, 100)
                .toDouble(),
        style = _styleOption(bind.mainGetLocalOption(key: _styleKey)),
        homeLayout =
            _homeLayoutOption(bind.mainGetLocalOption(key: _homeLayoutKey)),
        ivory = bind.mainGetLocalOption(key: _ivoryKey) == 'Y',
        clear = isWindows && bind.mainGetLocalOption(key: _clearKey) == 'Y',
        readable = bind.mainGetLocalOption(key: _readabilityKey) == 'Y',
        wide = _wallpaperOption(_wideKey),
        portrait = _wallpaperOption(_portraitKey),
        incomingFollow =
            bind.mainGetLocalOption(key: _incomingFollowKey) == 'Y',
        incomingNeverShow =
            bind.mainGetLocalOption(key: _incomingNeverShowKey) == 'Y' {
    _wideLibrary = _wallpaperLibrary(_wideLibraryKey, wide);
    _portraitLibrary = _wallpaperLibrary(_portraitLibraryKey, portrait);
  }

  double transparency;
  String style;
  String homeLayout;
  bool ivory;
  bool clear;
  bool readable;
  String wide;
  String portrait;
  bool incomingFollow;
  bool incomingNeverShow;

  Future<void> _snapshotWrite = Future<void>.value();
  late Set<String> _wideLibrary;
  late Set<String> _portraitLibrary;

  /// Re-reads every appearance option from the shared local client config.
  void reloadFromOptions() {
    transparency =
        (int.tryParse(bind.mainGetLocalOption(key: _opacityKey)) ?? 56)
            .clamp(0, 100)
            .toDouble();
    style = _styleOption(bind.mainGetLocalOption(key: _styleKey));
    homeLayout =
        _homeLayoutOption(bind.mainGetLocalOption(key: _homeLayoutKey));
    ivory = bind.mainGetLocalOption(key: _ivoryKey) == 'Y';
    clear = isWindows && bind.mainGetLocalOption(key: _clearKey) == 'Y';
    readable = bind.mainGetLocalOption(key: _readabilityKey) == 'Y';
    wide = _wallpaperOption(_wideKey);
    portrait = _wallpaperOption(_portraitKey);
    incomingFollow = bind.mainGetLocalOption(key: _incomingFollowKey) == 'Y';
    incomingNeverShow =
        bind.mainGetLocalOption(key: _incomingNeverShowKey) == 'Y';
    _wideLibrary = _wallpaperLibrary(_wideLibraryKey, wide);
    _portraitLibrary = _wallpaperLibrary(_portraitLibraryKey, portrait);
    notifyListeners();
  }

  static String _styleOption(String value) => switch (value) {
        deskBridgeStyleGlass || deskBridgeStyleAether => value,
        _ => deskBridgeStyleClassic,
      };

  static String _homeLayoutOption(String value) =>
      value == deskBridgeHomeLayoutCards
          ? deskBridgeHomeLayoutCards
          : deskBridgeHomeLayoutClassic;

  bool get aetherStyle => style == deskBridgeStyleAether;
  bool get classicStyle => style == deskBridgeStyleClassic;

  Future<void> setStyle(String value) async {
    final next = _styleOption(value);
    if (next == style) return;
    style = next;
    notifyListeners();
    await bind.mainSetLocalOption(key: _styleKey, value: next);
    _publishAppearance();
  }

  Future<void> setHomeLayout(String value) async {
    final next = _homeLayoutOption(value);
    if (next == homeLayout) return;
    homeLayout = next;
    notifyListeners();
    await bind.mainSetLocalOption(key: _homeLayoutKey, value: next);
  }

  Future<void> setIncomingFollow(bool value) async {
    if (incomingFollow == value) return;
    incomingFollow = value;
    notifyListeners();
    await bind.mainSetLocalOption(
        key: _incomingFollowKey, value: value ? 'Y' : 'N');
    _publishAppearance();
  }

  /// Enables password-only approval and hides the connection manager window.
  /// Returns false when no permanent password is configured.
  Future<bool> setIncomingNeverShow(bool value) async {
    if (incomingNeverShow == value) return true;
    if (value) {
      final local =
          await bind.mainGetCommon(key: 'local-permanent-password-set');
      final daemon = await bind.mainGetCommon(key: 'permanent-password-set');
      if (local != 'true' && daemon != 'true') return false;
      final previous = bind.mainGetOptionSync(key: kOptionApproveMode);
      await bind.mainSetLocalOption(
          key: _incomingApproveBackupKey,
          value: previous.isEmpty ? 'both' : previous);
      await bind.mainSetOption(key: kOptionApproveMode, value: 'password');
      await bind.mainSetOption(key: 'allow-hide-cm', value: 'Y');
    } else {
      await bind.mainSetOption(key: 'allow-hide-cm', value: 'N');
      final backup =
          bind.mainGetLocalOption(key: _incomingApproveBackupKey);
      if (backup.isNotEmpty) {
        await bind.mainSetOption(key: kOptionApproveMode, value: backup);
        await bind.mainSetLocalOption(key: _incomingApproveBackupKey, value: '');
      }
    }
    incomingNeverShow = value;
    notifyListeners();
    await bind.mainSetLocalOption(
        key: _incomingNeverShowKey, value: value ? 'Y' : 'N');
    _publishAppearance();
    return true;
  }

  Set<String> library(bool portraitScreen) =>
      portraitScreen ? _portraitLibrary : _wideLibrary;

  static Set<String> _wallpaperLibrary(String key, String selected) => {
        ...bind
            .mainGetLocalOption(key: key)
            .split(',')
            .where(_customWallpaperName.hasMatch),
        // Migrate the one custom image selected in older versions.
        if (_customWallpaperName.hasMatch(selected)) selected,
      };

  static String _wallpaperOption(String key) {
    final value = bind.mainGetLocalOption(key: key);
    // Older builds could pin a preset independently of the theme. Only a
    // user-imported image is an override now; never migrate defaults to files.
    return _customWallpaperName.hasMatch(value) ? value : 'base';
  }

  void previewTransparency(double value) {
    transparency = value;
    notifyListeners();
  }

  Future<void> saveTransparency(double value) async {
    await bind.mainSetLocalOption(
        key: _opacityKey, value: value.round().toString());
    _publishAppearance();
  }

  Future<void> setTheme(String value) async {
    ivory = value == 'ivory';
    clear = value == 'clear';
    notifyListeners();
    await bind.mainSetLocalOption(key: _ivoryKey, value: ivory ? 'Y' : 'N');
    if (isWindows) {
      await bind.mainSetLocalOption(key: _clearKey, value: clear ? 'Y' : 'N');
    }
    await MyTheme.changeDarkMode(switch (value) {
      'dark' || 'clear' => ThemeMode.dark,
      'system' => ThemeMode.system,
      _ => ThemeMode.light,
    });
    _publishAppearance();
  }

  Future<void> setReadability(bool value) async {
    readable = value;
    notifyListeners();
    await bind.mainSetLocalOption(
        key: _readabilityKey, value: value ? 'Y' : 'N');
    _publishAppearance();
  }

  void _publishAppearance() {
    if (!isWindows) return;
    _snapshotWrite = _snapshotWrite.then((_) async {
      try {
        final support = await getApplicationSupportDirectory();
        final directory =
            Directory('${support.path}${Platform.pathSeparator}DeskBridge');
        await directory.create(recursive: true);
        final file = File(
            '${directory.path}${Platform.pathSeparator}$_incomingSnapshotName');
        final temporary = File('${file.path}.tmp');
        await temporary.writeAsString(
            jsonEncode({
              'writtenAt': DateTime.now().millisecondsSinceEpoch,
              'transparency': transparency,
              'style': style,
              'homeLayout': homeLayout,
              'ivory': ivory,
              'clear': clear,
              'readable': readable,
              'wide': wide,
              'portrait': portrait,
              'incomingFollow': incomingFollow,
              'themeMode': MyTheme.getThemeModePreference().toShortString(),
            }),
            flush: true);
        if (await file.exists()) await file.delete();
        await temporary.rename(file.path);
      } catch (_) {
        // A failed snapshot only delays cross-window appearance sync.
      }
    });
  }

  /// Applies a snapshot written by the main window without persisting it back.
  void applySnapshot(Map<String, dynamic> data) {
    var changed = false;
    void update(VoidCallback action) {
      action();
      changed = true;
    }

    final transparencyValue = (data['transparency'] as num?)?.toDouble();
    if (transparencyValue != null && transparencyValue != transparency) {
      update(() => transparency = transparencyValue.clamp(0, 100).toDouble());
    }
    final styleValue = data['style'];
    if (styleValue is String) {
      final next = _styleOption(styleValue);
      if (next != style) update(() => style = next);
    }
    final homeLayoutValue = data['homeLayout'];
    if (homeLayoutValue is String) {
      final next = _homeLayoutOption(homeLayoutValue);
      if (next != homeLayout) update(() => homeLayout = next);
    }
    void updateBool(
        String key, bool current, void Function(bool value) setter) {
      final value = data[key];
      if (value is bool && value != current) update(() => setter(value));
    }

    updateBool('ivory', ivory, (value) => ivory = value);
    updateBool('clear', clear, (value) => clear = value);
    updateBool('readable', readable, (value) => readable = value);
    updateBool(
        'incomingFollow', incomingFollow, (value) => incomingFollow = value);
    final wideValue = data['wide'];
    if (wideValue is String) {
      final next = _wallpaperOptionValue(wideValue);
      if (next != wide) update(() => wide = next);
    }
    final portraitValue = data['portrait'];
    if (portraitValue is String) {
      final next = _wallpaperOptionValue(portraitValue);
      if (next != portrait) update(() => portrait = next);
    }
    if (changed) notifyListeners();
  }

  static String _wallpaperOptionValue(String value) =>
      _customWallpaperName.hasMatch(value) ? value : 'base';

  Future<void> addWallpapers(bool portraitScreen, List<String> images) async {
    if (images.isEmpty) return;
    library(portraitScreen).addAll(images);
    await setWallpaper(portraitScreen, images.last);
  }

  Future<void> setWallpaper(bool portraitScreen, String value) async {
    if (portraitScreen) {
      portrait = value;
    } else {
      wide = value;
    }
    notifyListeners();
    // Persist the imported library even when the active image is reset.
    await _persistLibrary(portraitScreen);
    await bind.mainSetLocalOption(
        key: portraitScreen ? _portraitKey : _wideKey, value: value);
    _publishAppearance();
  }

  Future<void> _persistLibrary(bool portraitScreen) => bind.mainSetLocalOption(
        key: portraitScreen ? _portraitLibraryKey : _wideLibraryKey,
        value: library(portraitScreen).join(','),
      );

  Future<void> renameWallpaper(
      bool portraitScreen, String oldName, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    final extension = RegExp(r'\.(png|jpe?g|webp)$', caseSensitive: false)
            .firstMatch(oldName)
            ?.group(0)
            ?.toLowerCase() ??
        '.png';
    var base = trimmed;
    if (base.toLowerCase().endsWith(extension)) {
      base = base.substring(0, base.length - extension.length);
    }
    base = base.replaceAll(RegExp(r'[\\/:*?"<>|,]'), '_').trim();
    if (base.isEmpty) return;
    if (base.length > 60) base = base.substring(0, 60);
    final set = library(portraitScreen);
    var candidate = '$base$extension';
    var suffix = 2;
    while (set.contains(candidate) && candidate != oldName) {
      candidate = '$base ($suffix)$extension';
      suffix++;
    }
    if (candidate == oldName) return;
    final oldFile = await _customWallpaperFile(oldName);
    if (!await oldFile.exists()) return;
    final newFile = await _customWallpaperFile(candidate);
    await FileImage(oldFile).evict();
    await oldFile.copy(newFile.path);
    set.remove(oldName);
    set.add(candidate);
    if ((portraitScreen ? portrait : wide) == oldName) {
      if (portraitScreen) {
        portrait = candidate;
      } else {
        wide = candidate;
      }
      await bind.mainSetLocalOption(
          key: portraitScreen ? _portraitKey : _wideKey, value: candidate);
    }
    notifyListeners();
    await _persistLibrary(portraitScreen);
    _publishAppearance();
    try {
      await oldFile.delete();
    } catch (_) {}
  }

  Future<void> removeWallpaper(bool portraitScreen, String name) async {
    final set = library(portraitScreen);
    if (!set.remove(name)) return;
    if ((portraitScreen ? portrait : wide) == name) {
      if (portraitScreen) {
        portrait = 'base';
      } else {
        wide = 'base';
      }
      await bind.mainSetLocalOption(
          key: portraitScreen ? _portraitKey : _wideKey, value: 'base');
    }
    notifyListeners();
    await _persistLibrary(portraitScreen);
    _publishAppearance();
    try {
      final file = await _customWallpaperFile(name);
      await FileImage(file).evict();
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}

final _appearance = _Appearance();

const _lightWallpaper = Color(0xffe7eff2);
const _darkWallpaper = Color(0xff192631);
const _ivoryWallpaper = Color(0xfff0e7d7);

// Device covers are separate from the app's wallpapers.
const _deviceWallpapers = {
  'pc1': ('Snowy dusk', '雪山暮色'),
  'pc2': ('Forest overlook', '林间远景'),
  'pc3': ('Lake at night', '夜湖雪峰'),
  'phone1': ('Valley at dawn', '山谷晨光'),
  'phone2': ('Mountain afterglow', '群山余晖'),
  'phone3': ('Snow reflection', '雪峰倒影'),
};

String _wallpaperAsset(String name) => 'assets/deskbridge/$name.webp';

Future<File> _customWallpaperFile(String name) async {
  final support = await getApplicationSupportDirectory();
  return File(
      '${support.path}${Platform.pathSeparator}DeskBridge${Platform.pathSeparator}$_wallpaperDirectoryName${Platform.pathSeparator}$name');
}

Future<String> _importWallpaper(PlatformFile picked) async {
  final path = picked.path;
  final extension = picked.extension?.toLowerCase();
  if (path == null ||
      picked.size <= 0 ||
      picked.size > _maxWallpaperBytes ||
      !const {'png', 'jpg', 'jpeg', 'webp'}.contains(extension)) {
    throw const FormatException('Unsupported wallpaper');
  }

  final input = await File(path).open();
  final source =
      await input.read(_maxWallpaperBytes + 1).whenComplete(input.close);
  if (source.isEmpty || source.length > _maxWallpaperBytes) {
    throw const FormatException('Unsupported wallpaper size');
  }
  final codec = await instantiateImageCodec(source,
      targetWidth: 1920, allowUpscaling: false);
  try {
    (await codec.getNextFrame()).image.dispose();
  } finally {
    codec.dispose();
  }

  final filename = 'custom-${DateTime.now().microsecondsSinceEpoch}.$extension';
  final target = await _customWallpaperFile(filename);
  await target.parent.create(recursive: true);
  await target.writeAsBytes(source, flush: true);
  return filename;
}

Future<void> _pickCustomWallpaper(BuildContext context, bool portrait) async {
  if (isWeb) return;
  void showError() {
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: Text(deskBridgeText(
          context,
          'Some wallpapers could not be added. Choose PNG, JPEG or WebP images under 25 MB each.',
          '有壁纸未能添加。请选择单张小于 25 MB 的 PNG、JPEG 或 WebP 图片。')),
    ));
  }

  try {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'],
      allowMultiple: true,
    );
    if (result == null || !context.mounted) return;
    final images = <String>[];
    for (final file in result.files) {
      try {
        images.add(await _importWallpaper(file));
      } on Exception {
        // Keep the rest of this selection when one file is unreadable.
      }
    }
    await _appearance.addWallpapers(portrait, images);
    if (images.length < result.files.length) showError();
  } catch (_) {
    showError();
  }
}

bool _usesPortraitWallpaper(BuildContext context) =>
    isMobile && MediaQuery.orientationOf(context) == Orientation.portrait;

class DeskBridgeBackdrop extends StatelessWidget {
  const DeskBridgeBackdrop(
      {super.key, required this.child, this.incoming = false});

  final Widget child;

  /// The incoming connection window only follows the app wallpaper when the
  /// local option is enabled. Otherwise it keeps the theme default background.
  final bool incoming;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _appearance,
        child: child,
        builder: (context, child) {
          final theme = Theme.of(context);
          final dark = theme.brightness == Brightness.dark;
          final ivory = _appearance.ivory && !dark;
          final base = dark
              ? _darkWallpaper
              : ivory
                  ? _ivoryWallpaper
                  : _lightWallpaper;
          final followAppWallpaper =
              !incoming || !isWindows || _appearance.incomingFollow;
          final wallpaper = !followAppWallpaper
              ? 'base'
              : _usesPortraitWallpaper(context)
                  ? _appearance.portrait
                  : _appearance.wide;
          var palette = ivory
              ? theme.copyWith(
                  scaffoldBackgroundColor: base,
                  colorScheme: theme.colorScheme.copyWith(
                    surface: const Color(0xfffbf6ec),
                    onSurface: const Color(0xff352f26),
                    onSurfaceVariant: const Color(0xff746650),
                    primary: const Color(0xff987238),
                    secondary: const Color(0xffb59a69),
                    outline: const Color(0x2e8c734c),
                    outlineVariant: const Color(0x1f665030),
                  ),
                  textTheme: theme.textTheme.apply(
                    bodyColor: const Color(0xff352f26),
                    displayColor: const Color(0xff352f26),
                  ),
                )
              : theme;
          if (isWindows) {
            palette = palette.copyWith(
              textTheme: palette.textTheme.apply(
                fontFamily: 'Segoe UI Variable Text',
                fontFamilyFallback: const ['Segoe UI', 'Microsoft YaHei UI'],
              ),
            );
          }
          if (_appearance.readable) {
            palette =
                _deskBridgeReadablePalette(palette, dark: dark, ivory: ivory);
          }
          final useDesktopWallpaper =
              !incoming && _appearance.clear && isWindows && dark;
          final custom = _customWallpaperName.hasMatch(wallpaper);
          final wallpaperScrim = 1 - _appearance.transparency / 100;
          final background = Stack(fit: StackFit.expand, children: [
            ColoredBox(
                key: const ValueKey('deskbridge-wallpaper-base'), color: base),
            if (!custom && !useDesktopWallpaper)
              _DeskBridgeDefaultWallpaper(dark: dark, ivory: ivory),
            if (custom)
              _CustomWallpaperImage(
                  key: const ValueKey('deskbridge-custom-wallpaper'),
                  name: wallpaper,
                  cacheWidth: 1920),
          ]);

          // Keep the theme and app child at one stable position. Switching the
          // root from DecoratedBox to Stack used to dispose the selected
          // settings page (and the stateful tabs below it) when clear glass was
          // enabled or disabled.
          return Stack(fit: StackFit.passthrough, children: [
            Positioned.fill(
              child: useDesktopWallpaper
                  ? DeskBridgeDesktopWallpaper(fallback: background)
                  : background,
            ),
            if (_appearance.readable && (custom || useDesktopWallpaper))
              Positioned.fill(
                child: DecoratedBox(
                  key: const ValueKey('deskbridge-wallpaper-readability'),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: dark
                          ? [
                              const Color(0xff18202b)
                                  .withOpacity(.91 * wallpaperScrim),
                              const Color(0xff18202b)
                                  .withOpacity(.81 * wallpaperScrim),
                            ]
                          : [
                              base.withOpacity(.90 * wallpaperScrim),
                              base.withOpacity(.85 * wallpaperScrim),
                            ],
                    ),
                  ),
                ),
              ),
            Theme(data: palette, child: child!),
          ]);
        },
      );
}

/// Keeps a sub-window on the same appearance options as the main window.
/// Sub-windows are separate Flutter engines; they load the local options once
/// at startup, then this widget watches the snapshot published by the main
/// window when the user changes theme, readability or a wallpaper.
class DeskBridgeAppearanceSync extends StatefulWidget {
  const DeskBridgeAppearanceSync({super.key, required this.child});

  final Widget child;

  @override
  State<DeskBridgeAppearanceSync> createState() =>
      _DeskBridgeAppearanceSyncState();
}

class _DeskBridgeAppearanceSyncState extends State<DeskBridgeAppearanceSync>
    with WidgetsBindingObserver {
  Timer? _timer;
  DateTime? _lastModified;
  String? _themeMode;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    if (!isWindows) return;
    WidgetsBinding.instance.addObserver(this);
    _themeMode = MyTheme.getThemeModePreference().toShortString();
    _timer = Timer.periodic(
        const Duration(milliseconds: 800), (_) => _pollSnapshot());
    _pollSnapshot();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (isWindows && state == AppLifecycleState.resumed) _pollSnapshot();
  }

  Future<void> _pollSnapshot() async {
    if (_checking) return;
    _checking = true;
    try {
      final support = await getApplicationSupportDirectory();
      final file = File(
          '${support.path}${Platform.pathSeparator}DeskBridge${Platform.pathSeparator}$_incomingSnapshotName');
      if (!await file.exists()) return;
      final modified = (await file.stat()).modified;
      if (_lastModified != null && !modified.isAfter(_lastModified!)) return;
      _lastModified = modified;
      final data = jsonDecode(await file.readAsString());
      if (data is! Map<String, dynamic>) return;
      final writtenAt = (data['writtenAt'] as num?)?.toInt() ?? 0;
      if (writtenAt < _appearanceProcessStartedAt.millisecondsSinceEpoch) {
        // The options loaded at startup are already newer than this snapshot.
        return;
      }
      deskBridgeApplyAppearanceSnapshot(data);
      final themeValue = data['themeMode'];
      if (themeValue is String && themeValue != _themeMode) {
        _themeMode = themeValue;
        await MyTheme.changeDarkMode(MyTheme.themeModeFromString(themeValue));
      }
    } catch (_) {
      // A partial snapshot is ignored; the next write triggers another poll.
    } finally {
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _appearance,
        child: widget.child,
        builder: (context, child) => Theme(
          data: _deskBridgeWindowPalette(Theme.of(context)),
          child: child!,
        ),
      );
}

/// Applies the ivory and readability palettes to sub-windows, which do not
/// pass through [DeskBridgeBackdrop].
ThemeData _deskBridgeWindowPalette(ThemeData theme) {
  final dark = theme.brightness == Brightness.dark;
  final ivory = _appearance.ivory && !dark;
  var palette = ivory
      ? theme.copyWith(
          colorScheme: theme.colorScheme.copyWith(
            surface: const Color(0xfffbf6ec),
            onSurface: const Color(0xff352f26),
            onSurfaceVariant: const Color(0xff746650),
            primary: const Color(0xff987238),
            secondary: const Color(0xffb59a69),
            outline: const Color(0x2e8c734c),
            outlineVariant: const Color(0x1f665030),
          ),
          textTheme: theme.textTheme.apply(
            bodyColor: const Color(0xff352f26),
            displayColor: const Color(0xff352f26),
          ),
        )
      : theme;
  if (isWindows) {
    palette = palette.copyWith(
      textTheme: palette.textTheme.apply(
        fontFamily: 'Segoe UI Variable Text',
        fontFamilyFallback: const ['Segoe UI', 'Microsoft YaHei UI'],
      ),
    );
  }
  if (_appearance.readable) {
    palette = _deskBridgeReadablePalette(palette, dark: dark, ivory: ivory);
  }
  return palette;
}

/// The connection manager is a separate process. It reads appearance options
/// when it starts, then watches the small snapshot written by the main window
/// so wallpaper and incoming-window changes appear without a restart.
class DeskBridgeIncomingBackdrop extends StatelessWidget {
  const DeskBridgeIncomingBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DeskBridgeAppearanceSync(
        child: DeskBridgeBackdrop(incoming: isWindows, child: child),
      );
}

ThemeData _deskBridgeReadablePalette(ThemeData theme,
    {required bool dark, required bool ivory}) {
  final onSurface = theme.colorScheme.onSurface;
  final shadow = Shadow(
    color: dark
        ? Colors.black.withOpacity(.55)
        : Colors.white.withOpacity(ivory ? .62 : .72),
    blurRadius: 10,
    offset: const Offset(0, 1),
  );
  TextStyle? strong(TextStyle? style) =>
      style?.copyWith(color: onSurface, shadows: [shadow]);
  final text = theme.textTheme;
  return theme.copyWith(
    textTheme: text.copyWith(
      titleLarge: strong(text.titleLarge),
      titleMedium: strong(text.titleMedium),
      titleSmall: strong(text.titleSmall),
      bodyLarge: strong(text.bodyLarge),
      bodyMedium: strong(text.bodyMedium),
      bodySmall: strong(text.bodySmall),
      labelLarge: strong(text.labelLarge),
      labelMedium: strong(text.labelMedium),
      labelSmall: strong(text.labelSmall),
    ),
    colorScheme: theme.colorScheme.copyWith(
      onSurfaceVariant: onSurface.withOpacity(.82),
    ),
  );
}

class _DeskBridgeDefaultWallpaper extends StatelessWidget {
  const _DeskBridgeDefaultWallpaper({required this.dark, required this.ivory});

  final bool dark;
  final bool ivory;

  @override
  Widget build(BuildContext context) {
    final List<Color> base;
    late final Color w1;
    late final double a1;
    late final Color w2;
    late final double a2;
    late final Color w3;
    late final double a3;
    if (dark) {
      base = const [Color(0xff070b16), Color(0xff0c1222), Color(0xff070b16)];
      w1 = const Color(0xff2448ff);
      a1 = .34;
      w2 = const Color(0xffa13cff);
      a2 = .30;
      w3 = const Color(0xff00b8d9);
      a3 = .24;
    } else if (ivory) {
      base = const [Color(0xfff3ecdd), Color(0xfff8f2e6), Color(0xffefe6d3)];
      w1 = const Color(0xffd8c6a5);
      a1 = .55;
      w2 = const Color(0xffece0c5);
      a2 = .48;
      w3 = const Color(0xffb8c5b3);
      a3 = .30;
    } else {
      base = const [Color(0xffeef4ff), Color(0xfff6f0ff), Color(0xffedf6fb)];
      w1 = const Color(0xff8ab6ff);
      a1 = .55;
      w2 = const Color(0xffd6b7ff);
      a2 = .48;
      w3 = const Color(0xff9de7f4);
      a3 = .40;
    }
    Widget blob(Color color, double alpha, Alignment center) => DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: center,
              radius: 1.2,
              colors: [color.withOpacity(alpha), color.withOpacity(0)],
              stops: const [0, .62],
            ),
          ),
        );
    return IgnorePointer(
      key: const ValueKey('deskbridge-default-wallpaper'),
      child: Stack(fit: StackFit.expand, children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: base,
              stops: const [0, .48, 1],
            ),
          ),
        ),
        blob(w1, a1, const Alignment(-.6, -.6)),
        blob(w2, a2, const Alignment(.64, -.52)),
        blob(w3, a3, const Alignment(.4, .6)),
      ]),
    );
  }
}

class DeskBridgeGlass extends StatelessWidget {
  const DeskBridgeGlass({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.radius = 16,
    this.readability = 0,
    this.preferenceSurface = false,
    this.fixedSurface = false,
    this.solidSurface = false,
    this.glassChip = false,
    this.outlineOpacity = 1,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  /// A minimum surface tint for text over a remote screen.
  final double readability;
  final bool preferenceSurface;

  /// Content cards keep the Aether settings surface at every panel
  /// transparency. Only the surrounding window fades to the wallpaper.
  final bool fixedSurface;

  /// Session controls stay readable over the remote framebuffer. Unlike
  /// [fixedSurface], this also applies the flat themed surface in the Glass
  /// style; settings cards keep their translucent Glass look.
  final bool solidSurface;

  /// A small liquid-glass frame that stays visible on top of a card.
  final bool glassChip;
  final double outlineOpacity;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _appearance,
        child: child,
        builder: (context, child) {
          final theme = Theme.of(context);
          final dark = theme.brightness == Brightness.dark;
          final ivory = _appearance.ivory && !dark;
          final frost = 1 - _appearance.transparency / 100;
          final clear = _appearance.clear && dark;
          final style = _appearance.style;
          final corners = BorderRadius.circular(radius);
          late final Color start;
          late final Color end;
          late final Color borderColor;
          late final double sigma;
          late final BoxShadow? shadow;
          if (style == deskBridgeStyleAether) {
            // Aether Desktop tokens: cards are a white translucent fill on the
            // sheet, the sheet itself is a blue glass panel.
            if (fixedSurface || solidSurface) {
              start = dark
                  ? const Color(0x1cffffff)
                  : ivory
                      ? const Color(0x8cfdf9ef)
                      : const Color(0x94ffffff);
              end = dark
                  ? const Color(0x09ffffff)
                  : ivory
                      ? const Color(0x3de9dec9)
                      : const Color(0x52ffffff);
              final cardBorder = dark
                  ? const Color(0x26ffffff)
                  : ivory
                      ? const Color(0x4d8c734c)
                      : const Color(0xadffffff);
              borderColor = cardBorder
                  .withAlpha((cardBorder.alpha * outlineOpacity).round());
              sigma = 0;
              shadow = null;
            } else if (glassChip) {
              start = dark ? const Color(0x29ffffff) : const Color(0xb8ffffff);
              end = dark ? const Color(0x0dffffff) : const Color(0x66ffffff);
              final chipBorder =
                  dark ? const Color(0x3dffffff) : const Color(0xbfffffff);
              borderColor = chipBorder
                  .withAlpha((chipBorder.alpha * outlineOpacity).round());
              sigma = 10;
              shadow = null;
            } else {
              final opacity = frost;
              start = (dark
                      ? const Color(0xff24304a)
                      : ivory
                          ? const Color(0xfffaf6eb)
                          : const Color(0xffffffff))
                  .withOpacity(opacity);
              end = (dark
                      ? const Color(0xff0e1424)
                      : ivory
                          ? const Color(0xffebe1cc)
                          : const Color(0xfff4f9ff))
                  .withOpacity(opacity * .9);
              final outline = dark
                  ? const Color(0x2effffff)
                  : ivory
                      ? const Color(0x558c734c)
                      : const Color(0x8affffff);
              borderColor = outline.withAlpha(
                  (outline.alpha * outlineOpacity * (.35 + .65 * opacity))
                      .round());
              sigma = 34 * opacity;
              shadow = null;
            }
          } else if (style == deskBridgeStyleClassic) {
            // The previous appearance release, kept as the classic style.
            if (solidSurface) {
              final lightAlpha = _appearance.readable ? 0xd8 : 0x9e;
              final endAlpha = _appearance.readable ? 0xc8 : 0x8c;
              start = dark
                  ? const Color(0xff171a20)
                  : (ivory ? const Color(0xfffdf9ef) : const Color(0xffffffff))
                      .withAlpha(lightAlpha);
              end = dark
                  ? const Color(0xff121418)
                  : (ivory ? const Color(0xffe9dec9) : const Color(0xfff2f6ff))
                      .withAlpha(endAlpha);
              final fixedBorder = dark
                  ? const Color(0xff25262b)
                  : ivory
                      ? const Color(0x2e8c734c)
                      : const Color(0x9effffff);
              borderColor = fixedBorder
                  .withAlpha((fixedBorder.alpha * outlineOpacity).round());
              sigma = 0;
              shadow = BoxShadow(
                color:
                    Colors.black.withOpacity(dark ? .18 : (ivory ? .08 : .06)),
                blurRadius: 18,
                offset: const Offset(0, 6),
              );
            } else {
              final surfacePreference = preferenceSurface || fixedSurface;
              var alpha =
                  (surfacePreference ? .34 : .78).clamp(readability, 1.0) *
                      frost;
              if (glassChip) {
                alpha = alpha.clamp(dark ? .12 : .18, 1.0);
              }
              final outline = surfacePreference
                  ? (dark ? const Color(0x32e5eeff) : const Color(0x55ffffff))
                  : (dark ? const Color(0x53e5eeff) : const Color(0x9affffff));
              start = (dark
                      ? const Color(0xff24304a)
                      : ivory
                          ? const Color(0xfffdf9ef)
                          : const Color(0xffffffff))
                  .withAlpha((alpha * 255).round());
              end = (dark
                      ? const Color(0xff0e1424)
                      : ivory
                          ? const Color(0xffe9dec9)
                          : const Color(0xfff2f6ff))
                  .withAlpha((alpha * 180).round());
              final borderAlpha = glassChip
                  ? (outline.alpha * outlineOpacity)
                      .clamp(dark ? 0x20 : 0x30, 0xff)
                      .round()
                  : (outline.alpha * outlineOpacity * frost).round();
              borderColor = outline.withAlpha(borderAlpha);
              sigma = glassChip
                  ? 6.0
                  : (clear
                          ? 8
                          : surfacePreference
                              ? 12
                              : 28) *
                      frost;
              shadow = null;
            }
          } else {
            if (fixedSurface || solidSurface) {
              final lightAlpha = _appearance.readable ? 0xd8 : 0x9e;
              final endAlpha = _appearance.readable ? 0xc8 : 0x8c;
              start = dark
                  ? const Color(0xff171a20)
                  : (ivory ? const Color(0xfffdf9ef) : const Color(0xffffffff))
                      .withAlpha(lightAlpha);
              end = dark
                  ? const Color(0xff121418)
                  : (ivory ? const Color(0xffe9dec9) : const Color(0xfff2f6ff))
                      .withAlpha(endAlpha);
              final fixedBorder = dark
                  ? const Color(0xff25262b)
                  : ivory
                      ? const Color(0x2e8c734c)
                      : const Color(0x9effffff);
              borderColor = fixedBorder
                  .withAlpha((fixedBorder.alpha * outlineOpacity).round());
              sigma = 0;
              shadow = BoxShadow(
                color:
                    Colors.black.withOpacity(dark ? .18 : (ivory ? .08 : .06)),
                blurRadius: 18,
                offset: const Offset(0, 6),
              );
            } else {
              // Readability is a minimum tint at lower transparency settings.
              // Scale the floor too, so 100% always reveals the actual wallpaper.
              var alpha =
                  (preferenceSurface ? .34 : .78).clamp(readability, 1.0) *
                      frost;
              if (glassChip) {
                alpha = alpha.clamp(dark ? .12 : .18, 1.0);
              }
              final outline = preferenceSurface
                  ? (dark ? const Color(0x32e5eeff) : const Color(0x55ffffff))
                  : (dark ? const Color(0x53e5eeff) : const Color(0x9affffff));
              start = (dark
                      ? const Color(0xff24304a)
                      : ivory
                          ? const Color(0xfffdf9ef)
                          : const Color(0xffffffff))
                  .withAlpha((alpha * 255).round());
              end = (dark
                      ? const Color(0xff0e1424)
                      : ivory
                          ? const Color(0xffe9dec9)
                          : const Color(0xfff2f6ff))
                  .withAlpha((alpha * 180).round());
              final borderAlpha = glassChip
                  ? (outline.alpha * outlineOpacity)
                      .clamp(dark ? 0x20 : 0x30, 0xff)
                      .round()
                  : (outline.alpha * outlineOpacity * frost).round();
              borderColor = outline.withAlpha(borderAlpha);
              sigma = glassChip
                  ? 6.0
                  : (clear
                          ? 8
                          : preferenceSurface
                              ? 12
                              : 28) *
                      frost;
              shadow = null;
            }
          }
          final surface = DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: corners,
              border: Border.all(color: borderColor),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [start, end],
              ),
              boxShadow: shadow == null ? null : [shadow],
            ),
            child: Padding(padding: padding, child: child),
          );
          // Keep one wrapper even at 100%. Swapping it disposes settings and
          // slider state in the middle of the pointer gesture.
          return ClipRRect(
            borderRadius: corners,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
              child: surface,
            ),
          );
        },
      );
}

class DeskBridgeReadabilityScrim extends StatelessWidget {
  const DeskBridgeReadabilityScrim({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _appearance,
        builder: (context, _) {
          if (!_appearance.readable) return const SizedBox.shrink();
          final dark = Theme.of(context).brightness == Brightness.dark;
          final ivory = _appearance.ivory && !dark;
          // 0% frosted keeps the tint, 100% clear removes it completely.
          final strength = (1 - _appearance.transparency / 100).clamp(0.0, 1.0);
          final top = dark
              ? const Color(0xff080b12).withOpacity(.78 * strength)
              : ivory
                  ? const Color(0xfffffcf5).withOpacity(.82 * strength)
                  : const Color(0xffffffff).withOpacity(.78 * strength);
          final bottom = dark
              ? const Color(0xff080b12).withOpacity(.52 * strength)
              : ivory
                  ? const Color(0xfffffcf5).withOpacity(.56 * strength)
                  : const Color(0xffffffff).withOpacity(.52 * strength);
          return IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [top, bottom],
                ),
              ),
            ),
          );
        },
      );
}

class DeskBridgeSidebarSurface extends StatelessWidget {
  const DeskBridgeSidebarSurface({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _appearance,
        builder: (context, _) {
          final dark = Theme.of(context).brightness == Brightness.dark;
          final ivory = _appearance.ivory && !dark;
          // Classic goes from fully opaque at 0% to fully transparent at 100%.
          // Aether and glass keep their rail, which is part of their design.
          final classic = _appearance.style == deskBridgeStyleClassic;
          final fade = (1 - _appearance.transparency / 100).clamp(0.0, 1.0);
          final base = dark
              ? const Color(0x8508090c)
              : ivory
                  ? const Color(0xd1faf6eb)
                  : const Color(0xc7f7f9fd);
          final border = dark
              ? const Color(0xff1b1c21)
              : ivory
                  ? const Color(0x2e8c734c)
                  : const Color(0x14141c2d);
          return DecoratedBox(
            decoration: BoxDecoration(
              color: classic ? base.withOpacity(fade) : base,
              border: BorderDirectional(
                end: BorderSide(
                    color: classic ? border.withOpacity(fade) : border),
              ),
            ),
            child: child,
          );
        },
      );
}

class DeskBridgeAppearanceSettings extends StatelessWidget {
  const DeskBridgeAppearanceSettings(
      {super.key, this.desktopPreferences = false});

  final bool desktopPreferences;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _appearance,
        builder: (context, child) {
          if (desktopPreferences) {
            return switch (_appearance.style) {
              deskBridgeStyleAether => _buildAetherPreferences(context),
              deskBridgeStyleGlass => _buildGlassPreferences(context),
              _ => _buildClassicPreferences(context),
            };
          }
          final themeMode = MyTheme.getThemeModePreference();
          final themeValue = switch (themeMode) {
            ThemeMode.dark => 'dark',
            ThemeMode.system => 'system',
            _ => _appearance.ivory ? 'ivory' : 'light',
          };
          final portrait = _usesPortraitWallpaper(context);
          final type = Theme.of(context).textTheme;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(translate('Theme'), style: type.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 5,
                children: [
                  for (final (key, icon, english, chinese) in const [
                    ('light', Icons.light_mode_outlined, 'Light', '浅色'),
                    ('dark', Icons.dark_mode_outlined, 'Dark', '深色'),
                    ('ivory', Icons.palette_outlined, 'Ivory', '米白色'),
                    ('system', Icons.devices_outlined, 'System', '跟随系统'),
                  ])
                    ChoiceChip(
                      avatar: Icon(icon, size: 16),
                      label: Text(deskBridgeText(context, english, chinese)),
                      selected: themeValue == key,
                      onSelected: isOptionFixed(kCommConfKeyTheme)
                          ? null
                          : (select) {
                              if (select) _appearance.setTheme(key);
                            },
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Row(children: [
                Expanded(
                    child: Text(
                        deskBridgeText(context, 'Panel transparency', '面板透明度'),
                        style: type.titleSmall)),
                Text('${_appearance.transparency.round()}%'),
              ]),
              Slider(
                value: _appearance.transparency,
                min: 0,
                max: 100,
                divisions: 100,
                label: '${_appearance.transparency.round()}%',
                onChanged: _appearance.previewTransparency,
                onChangeEnd: _appearance.saveTransparency,
                semanticFormatterCallback: (value) => '${value.round()}%',
              ),
              Text(
                  deskBridgeText(
                      context, '0% Frosted · 100% Clear', '0% 磨砂 · 100% 清透'),
                  style: type.bodySmall),
              const Divider(height: 22),
              const _ReadabilitySetting(),
              const Divider(height: 22),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(deskBridgeText(context, 'App wallpaper', '应用壁纸'),
                      style: type.titleSmall),
                  ..._wallpaperActions(context, portrait: portrait),
                ],
              ),
              Text(
                portrait
                    ? deskBridgeText(context, 'Phone portrait', '当前调整：手机竖屏')
                    : deskBridgeText(
                        context, 'Desktop and landscape', '当前调整：桌面与手机横屏'),
                style: type.bodySmall,
              ),
              _CustomWallpaperLibrary(portrait: portrait),
            ],
          );
        },
      );

  Widget _buildClassicPreferences(BuildContext context) {
    final themeMode = MyTheme.getThemeModePreference();
    final themeValue = switch (themeMode) {
      ThemeMode.dark => _appearance.clear && isWindows ? 'clear' : 'dark',
      ThemeMode.system => 'system',
      _ => _appearance.ivory ? 'ivory' : 'light',
    };
    final fixed = isOptionFixed(kCommConfKeyTheme);
    final textStyle = Theme.of(context).textTheme;
    final portrait = _usesPortraitWallpaper(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _styleCard(context),
      const SizedBox(height: 12),
      DeskBridgeGlass(
        preferenceSurface: true,
        radius: 13,
        padding: const EdgeInsets.all(11),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(deskBridgeText(context, 'Theme and material', '主题与材质'),
              style:
                  textStyle.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 9),
          LayoutBuilder(builder: (context, constraints) {
            const gap = 7.0;
            final columns = constraints.maxWidth < 390
                ? 2
                : isWindows
                    ? (constraints.maxWidth < 470 ? 3 : 5)
                    : 4;
            final width =
                (constraints.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(spacing: gap, runSpacing: gap, children: [
              for (final (key, label, chinese) in [
                ('light', 'Light', '浅色'),
                ('dark', 'Dark', '深色'),
                ('ivory', 'Ivory', '米白色'),
                if (isWindows) ('clear', 'Clear glass', '通透玻璃'),
                ('system', 'System', '跟随系统'),
              ])
                SizedBox(
                  width: width,
                  child: _DesktopThemeTile(
                    label: deskBridgeText(context, label, chinese),
                    selected: themeValue == key,
                    enabled: !fixed,
                    classic: true,
                    onTap: () => _appearance.setTheme(key),
                  ),
                ),
            ]);
          }),
          if (themeValue == 'clear')
            Text(
                deskBridgeText(
                    context,
                    'Uses your Windows desktop wallpaper behind the glass.',
                    '玻璃后方显示 Windows 当前桌面壁纸。'),
                style: textStyle.bodySmall),
          const Divider(height: 24),
          LayoutBuilder(builder: (context, constraints) {
            final controlWidth =
                (constraints.maxWidth * .55).clamp(120.0, 245.0).toDouble();
            return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(deskBridgeText(
                              context, 'Panel transparency', '面板透明度')),
                          const SizedBox(height: 2),
                          Text(
                              deskBridgeText(context, '0% Frosted · 100% Clear',
                                  '0% 磨砂 · 100% 清透'),
                              style: textStyle.bodySmall),
                        ]),
                  ),
                  SizedBox(
                    width: controlWidth,
                    child: Row(children: [
                      Expanded(
                        child: Slider(
                          value: _appearance.transparency,
                          min: 0,
                          max: 100,
                          divisions: 100,
                          label: '${_appearance.transparency.round()}%',
                          onChanged: _appearance.previewTransparency,
                          onChangeEnd: _appearance.saveTransparency,
                          semanticFormatterCallback: (value) =>
                              '${value.round()}%',
                        ),
                      ),
                      SizedBox(
                        width: 40,
                        child: Text('${_appearance.transparency.round()}%',
                            textAlign: TextAlign.end,
                            style: textStyle.labelLarge),
                      ),
                    ]),
                  ),
                ]);
          }),
          const Divider(height: 22),
          const _ReadabilitySetting(classic: true),
        ]),
      ),
      const SizedBox(height: 15),
      _classicWallpaperGallery(context, portrait: portrait),
      if (isWindows) ...[
        const SizedBox(height: 15),
        _incomingWindowCard(context, classic: true),
      ],
    ]);
  }

  Widget _classicWallpaperGallery(BuildContext context,
      {required bool portrait}) {
    final library = _appearance.library(portrait);
    return DeskBridgeGlass(
      preferenceSurface: true,
      radius: 13,
      padding: const EdgeInsets.all(11),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(deskBridgeText(context, 'Wallpaper', '壁纸'),
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 9),
        _desktopWallpaperActions(context, portrait: portrait, classic: true),
        const SizedBox(height: 10),
        Divider(height: 1, color: Theme.of(context).colorScheme.outlineVariant),
        const SizedBox(height: 10),
        if (library.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              deskBridgeText(context,
                  'Right-click a wallpaper to rename or delete', '右键壁纸可重命名或删除'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 8),
        _CustomWallpaperLibrary(portrait: portrait),
      ]),
    );
  }

  Widget _buildAetherPreferences(BuildContext context) {
    final themeMode = MyTheme.getThemeModePreference();
    final themeValue = switch (themeMode) {
      ThemeMode.dark => _appearance.clear && isWindows ? 'clear' : 'dark',
      ThemeMode.system => 'system',
      _ => _appearance.ivory ? 'ivory' : 'light',
    };
    final fixed = isOptionFixed(kCommConfKeyTheme);
    final theme = Theme.of(context);
    final textStyle = theme.textTheme;
    final portrait = _usesPortraitWallpaper(context);
    final themeOptions = [
      ('light', 'Light', '浅色'),
      ('dark', 'Dark', '深色'),
      ('ivory', 'Ivory', '米白色'),
      if (isWindows) ('clear', 'Clear glass', '通透玻璃'),
      ('system', 'System', '跟随系统'),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _styleCard(context),
      const SizedBox(height: 12),
      _AetherCard(
        icon: Icons.tune_rounded,
        title: deskBridgeText(context, 'Appearance & display', '外观与显示'),
        subtitle: deskBridgeText(
            context,
            'Theme, panel transparency and readability apply immediately.',
            '调整应用主题、面板透明度与可读性，修改即时生效。'),
        child: Column(children: [
          _AetherRow(
            label: deskBridgeText(context, 'Theme', '主题'),
            child: _AetherSegmented(
              options: [
                for (final (key, en, zh) in themeOptions)
                  (key, deskBridgeText(context, en, zh)),
              ],
              selected: themeValue,
              enabled: !fixed,
              onSelect: _appearance.setTheme,
            ),
          ),
          _AetherRow(
            label: deskBridgeText(context, 'Panel', '面板'),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                width: 170,
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    activeTrackColor: theme.colorScheme.primary,
                    inactiveTrackColor:
                        theme.colorScheme.onSurface.withOpacity(.14),
                    thumbColor: theme.colorScheme.primary,
                    overlayColor: theme.colorScheme.primary.withOpacity(.12),
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 6),
                    overlayShape:
                        const RoundSliderOverlayShape(overlayRadius: 13),
                  ),
                  child: Slider(
                    value: _appearance.transparency,
                    min: 0,
                    max: 100,
                    divisions: 100,
                    label: '${_appearance.transparency.round()}%',
                    onChanged: _appearance.previewTransparency,
                    onChangeEnd: _appearance.saveTransparency,
                    semanticFormatterCallback: (value) => '${value.round()}%',
                  ),
                ),
              ),
              SizedBox(
                width: 38,
                child: Text('${_appearance.transparency.round()}%',
                    textAlign: TextAlign.end,
                    style: textStyle.bodySmall?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()])),
              ),
            ]),
          ),
          _AetherRow(
            label: deskBridgeText(context, 'Readability', '可读性'),
            child: _AetherSegmented(
              options: [
                (true, deskBridgeText(context, 'Clear', '清晰')),
                (false, deskBridgeText(context, 'Translucent', '通透')),
              ],
              selected: _appearance.readable,
              onSelect: _appearance.setReadability,
            ),
          ),
          if (themeValue == 'clear')
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                    deskBridgeText(
                        context,
                        'Uses your Windows desktop wallpaper behind the glass.',
                        '玻璃后方显示 Windows 当前桌面壁纸。'),
                    style: textStyle.bodySmall),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 12),
      _AetherCard(
        icon: Icons.wallpaper_rounded,
        title: deskBridgeText(context, 'Wallpaper', '壁纸'),
        subtitle: deskBridgeText(context,
            'Right-click a wallpaper to rename or delete.', '可随时右键壁纸重命名或删除。'),
        child: _aetherWallpaperSection(context, portrait: portrait),
      ),
      if (isWindows) ...[
        const SizedBox(height: 12),
        _AetherCard(
          icon: Icons.desktop_windows_outlined,
          title: deskBridgeText(context, 'Incoming window', '接入窗口'),
          subtitle: deskBridgeText(
              context,
              'Controls the window shown on this device when a remote session connects.',
              '控制本机接受远程连接时显示的窗口。'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: const [
              _IncomingNeverShowSetting(),
              SizedBox(height: 12),
              Divider(height: 1),
              SizedBox(height: 12),
              _IncomingWallpaperSetting(),
            ],
          ),
        ),
      ],
    ]);
  }

  Widget _aetherWallpaperSection(BuildContext context,
      {required bool portrait}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _desktopWallpaperActions(context,
          portrait: portrait, classic: false, aether: true),
      const SizedBox(height: 10),
      Divider(height: 1, color: Theme.of(context).colorScheme.outlineVariant),
      const SizedBox(height: 10),
      _CustomWallpaperLibrary(portrait: portrait),
    ]);
  }

  Widget _styleCard(BuildContext context) {
    final style = _appearance.style;
    if (style == deskBridgeStyleAether) {
      return _AetherCard(
        icon: Icons.auto_awesome_rounded,
        title: deskBridgeText(context, 'Interface style', '界面样式'),
        subtitle: deskBridgeText(
            context,
            'Classic uses fixed cards, Glass keeps the earlier layout, Aether follows the floating liquid-glass sheet.',
            '经典使用固定卡片，玻璃保留上一版布局，Aether 使用悬浮液态玻璃窗口。'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _AetherRow(
              label: deskBridgeText(context, 'Style', '样式'),
              child: _AetherSegmented(
                options: [
                  for (final (key, en, zh) in _appearanceStyleChoices)
                    (key, deskBridgeText(context, en, zh)),
                ],
                selected: style,
                onSelect: _appearance.setStyle,
              ),
            ),
            const SizedBox(height: 8),
            _deviceLayoutSubCard(context),
          ],
        ),
      );
    }
    final classic = style == deskBridgeStyleClassic;
    return DeskBridgeGlass(
      fixedSurface: true,
      radius: 13,
      padding: EdgeInsets.fromLTRB(
          classic ? 11 : 16, classic ? 11 : 14, classic ? 11 : 16, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(deskBridgeText(context, 'Interface style', '界面样式'),
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(fontSize: 14, fontWeight: FontWeight.w600)),
        const SizedBox(height: 3),
        Text(
            deskBridgeText(
                context,
                'Classic uses fixed cards; Glass keeps the earlier layout; Aether is the liquid-glass sheet.',
                '经典使用固定卡片，玻璃保留上一版布局，Aether 为液态玻璃窗口。'),
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 9),
        LayoutBuilder(builder: (context, constraints) {
          const gap = 7.0;
          final columns = constraints.maxWidth < 390 ? 2 : 3;
          final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
          return Wrap(spacing: gap, runSpacing: gap, children: [
            for (final (key, en, zh) in _appearanceStyleChoices)
              SizedBox(
                width: width,
                child: _DesktopThemeTile(
                  label: deskBridgeText(context, en, zh),
                  selected: style == key,
                  enabled: true,
                  classic: classic,
                  onTap: () => _appearance.setStyle(key),
                ),
              ),
          ]);
        }),
        const SizedBox(height: 10),
        _deviceLayoutSubCard(context),
      ]),
    );
  }

  Widget _deviceLayoutSubCard(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final classic = _appearance.style == deskBridgeStyleClassic;
    final options = [
      (
        deskBridgeHomeLayoutClassic,
        deskBridgeText(context, 'Classic layout', '经典版式')
      ),
      (
        deskBridgeHomeLayoutCards,
        deskBridgeText(context, 'Card layout', '卡片版式')
      ),
    ];
    final content =
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(deskBridgeText(context, 'Device layout', '设备版式'),
          style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: colors.onSurface)),
      const SizedBox(height: 2),
      Text(
          deskBridgeText(
              context,
              'Group online, offline and recent devices into cards.',
              '在线/离线设备与最近连接按卡片分组。'),
          style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 8),
      if (_appearance.style == deskBridgeStyleAether)
        _AetherSegmented(
          options: options,
          selected: _appearance.homeLayout,
          onSelect: _appearance.setHomeLayout,
        )
      else
        LayoutBuilder(builder: (context, constraints) {
          const gap = 7.0;
          final width = (constraints.maxWidth - gap) / 2;
          return Wrap(spacing: gap, runSpacing: gap, children: [
            for (final (key, label) in options)
              SizedBox(
                width: width,
                child: _DesktopThemeTile(
                  label: label,
                  selected: _appearance.homeLayout == key,
                  enabled: true,
                  classic: classic,
                  onTap: () => _appearance.setHomeLayout(key),
                ),
              ),
          ]);
        }),
    ]);
    if (_appearance.style == deskBridgeStyleAether) {
      return _AetherCard(
        icon: Icons.grid_view_rounded,
        title: deskBridgeText(context, 'Device layout', '设备版式'),
        subtitle: deskBridgeText(
            context,
            'Group online, offline and recent devices into cards.',
            '在线/离线设备与最近连接按卡片分组。'),
        child: _AetherSegmented(
          options: options,
          selected: _appearance.homeLayout,
          onSelect: _appearance.setHomeLayout,
        ),
      );
    }
    return DeskBridgeGlass(
      preferenceSurface: classic,
      fixedSurface: !classic,
      radius: 10,
      padding: EdgeInsets.all(classic ? 10 : 12),
      child: content,
    );
  }

  Widget _buildGlassPreferences(BuildContext context) {
    final themeMode = MyTheme.getThemeModePreference();
    final themeValue = switch (themeMode) {
      ThemeMode.dark => _appearance.clear && isWindows ? 'clear' : 'dark',
      ThemeMode.system => 'system',
      _ => _appearance.ivory ? 'ivory' : 'light',
    };
    final fixed = isOptionFixed(kCommConfKeyTheme);
    final theme = Theme.of(context);
    final textStyle = theme.textTheme;
    final portrait = _usesPortraitWallpaper(context);
    final dark = theme.brightness == Brightness.dark;
    final ivory = _appearance.ivory && !dark;
    final segBackground = dark
        ? const Color(0xff1a1b20)
        : ivory
            ? const Color(0xffede3ce)
            : const Color(0xffeceff5);
    final segBorder = dark
        ? const Color(0xff26272d)
        : ivory
            ? const Color(0x2e8c734c)
            : const Color(0x1a141c2d);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _styleCard(context),
      const SizedBox(height: 12),
      DeskBridgeGlass(
        fixedSurface: true,
        radius: 13,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(deskBridgeText(context, 'Appearance & display', '外观与显示'),
              style: textStyle.titleSmall
                  ?.copyWith(fontSize: 14, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(
              deskBridgeText(
                  context,
                  'Theme, panel transparency and readability apply immediately.',
                  '主题、面板透明度与可读性即时生效。'),
              style: textStyle.bodySmall?.copyWith(height: 1.5)),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: segBackground,
              border: Border.all(color: segBorder),
              borderRadius: BorderRadius.circular(9),
            ),
            child: LayoutBuilder(builder: (context, constraints) {
              const gap = 2.0;
              final columns = constraints.maxWidth < 360
                  ? 2
                  : isWindows
                      ? (constraints.maxWidth < 440 ? 3 : 5)
                      : 4;
              final width =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(spacing: gap, runSpacing: gap, children: [
                for (final (key, label, chinese) in [
                  ('light', 'Light', '浅色'),
                  ('dark', 'Dark', '深色'),
                  ('ivory', 'Ivory', '米白色'),
                  if (isWindows) ('clear', 'Clear glass', '通透玻璃'),
                  ('system', 'System', '跟随系统'),
                ])
                  SizedBox(
                    width: width,
                    child: _DesktopThemeTile(
                      label: deskBridgeText(context, label, chinese),
                      selected: themeValue == key,
                      enabled: !fixed,
                      onTap: () => _appearance.setTheme(key),
                    ),
                  ),
              ]);
            }),
          ),
          if (themeValue == 'clear')
            Text(
                deskBridgeText(
                    context,
                    'Uses your Windows desktop wallpaper behind the glass.',
                    '玻璃后方显示 Windows 当前桌面壁纸。'),
                style: textStyle.bodySmall),
          Divider(height: 26, color: theme.colorScheme.outlineVariant),
          LayoutBuilder(builder: (context, constraints) {
            final controlWidth =
                (constraints.maxWidth * .55).clamp(120.0, 245.0).toDouble();
            return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                              deskBridgeText(
                                  context, 'Panel transparency', '面板透明度'),
                              style: textStyle.bodyMedium
                                  ?.copyWith(fontWeight: FontWeight.w500)),
                          const SizedBox(height: 2),
                          Text(
                              deskBridgeText(context, '0% Frosted · 100% Clear',
                                  '0% 磨砂 · 100% 清透'),
                              style: textStyle.bodySmall),
                        ]),
                  ),
                  SizedBox(
                    width: controlWidth,
                    child: Row(children: [
                      Expanded(
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            activeTrackColor: theme.colorScheme.primary,
                            inactiveTrackColor:
                                theme.colorScheme.onSurface.withOpacity(.12),
                            thumbColor: theme.colorScheme.primary,
                            overlayColor:
                                theme.colorScheme.primary.withOpacity(.12),
                            thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 7),
                            overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 14),
                          ),
                          child: Slider(
                            value: _appearance.transparency,
                            min: 0,
                            max: 100,
                            divisions: 100,
                            label: '${_appearance.transparency.round()}%',
                            onChanged: _appearance.previewTransparency,
                            onChangeEnd: _appearance.saveTransparency,
                            semanticFormatterCallback: (value) =>
                                '${value.round()}%',
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 40,
                        child: Text('${_appearance.transparency.round()}%',
                            textAlign: TextAlign.end,
                            style: textStyle.labelLarge),
                      ),
                    ]),
                  ),
                ]);
          }),
          Divider(height: 24, color: theme.colorScheme.outlineVariant),
          const _ReadabilitySetting(),
        ]),
      ),
      const SizedBox(height: 12),
      _desktopWallpaperGallery(context, portrait: portrait),
      if (isWindows) ...[
        const SizedBox(height: 12),
        _incomingWindowCard(context),
      ],
      const SizedBox(height: 8),
    ]);
  }

  Widget _desktopWallpaperGallery(BuildContext context,
      {required bool portrait}) {
    final title = deskBridgeText(context, 'Wallpaper', '壁纸');
    return DeskBridgeGlass(
      fixedSurface: true,
      radius: 13,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title,
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(fontSize: 14, fontWeight: FontWeight.w600)),
        const SizedBox(height: 10),
        _desktopWallpaperActions(context, portrait: portrait, classic: false),
        const SizedBox(height: 10),
        Divider(height: 1, color: Theme.of(context).colorScheme.outlineVariant),
        const SizedBox(height: 10),
        if (_appearance.library(portrait).isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              deskBridgeText(context,
                  'Right-click a wallpaper to rename or delete', '右键壁纸可重命名或删除'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        _CustomWallpaperLibrary(portrait: portrait),
      ]),
    );
  }

  Widget _incomingWindowCard(BuildContext context, {bool classic = false}) {
    return DeskBridgeGlass(
      preferenceSurface: classic,
      fixedSurface: !classic,
      radius: 13,
      padding: EdgeInsets.all(classic ? 11 : 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
          deskBridgeText(context, 'Incoming window', '接入窗口'),
          style: Theme.of(context)
              .textTheme
              .titleSmall
              ?.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 3),
        Text(
          deskBridgeText(
              context,
              'Controls the window shown on this device when a remote session connects.',
              '控制本机接受远程连接时显示的窗口。'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        const _IncomingNeverShowSetting(),
        const SizedBox(height: 12),
        Divider(height: 1, color: Theme.of(context).colorScheme.outlineVariant),
        const SizedBox(height: 12),
        const _IncomingWallpaperSetting(),
      ]),
    );
  }
}

class _IncomingNeverShowSetting extends StatelessWidget {
  const _IncomingNeverShowSetting();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _appearance,
        builder: (context, _) {
          if (!isWindows) return const SizedBox.shrink();
          final theme = Theme.of(context);
          final colors = theme.colorScheme;
          final enabled = _appearance.incomingNeverShow;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      deskBridgeText(context, 'Incoming window', '接入窗口'),
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w500),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      deskBridgeText(
                        context,
                        'Password connections enter the session directly without showing the incoming window or asking for a click. Enabling this switches approval to password only.',
                        '使用密码连接时直接进入会话，不显示接入窗口，也不需要点击接受。开启后会改为仅密码验证。',
                      ),
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.45),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      enabled
                          ? deskBridgeText(context,
                              'Current: no window, password only', '当前：不显示窗口，仅密码验证')
                          : deskBridgeText(context, 'Current: window is shown',
                              '当前：仍显示接入窗口'),
                      style: theme.textTheme.labelSmall?.copyWith(
                          color: enabled
                              ? colors.primary
                              : colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch.adaptive(
                key: const ValueKey('deskbridge-incoming-never-show'),
                value: enabled,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onChanged: (value) async {
                  final ok = await _appearance.setIncomingNeverShow(value);
                  if (!ok && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(deskBridgeText(
                        context,
                        'Set a permanent password before enabling this option.',
                        '请先在主页设置固定密码，再开启此选项。',
                      )),
                    ));
                  }
                },
              ),
            ],
          );
        },
      );
}

class _IncomingWallpaperSetting extends StatelessWidget {
  const _IncomingWallpaperSetting();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _appearance,
        builder: (context, _) {
          if (!isWindows) return const SizedBox.shrink();
          final theme = Theme.of(context);
          final colors = theme.colorScheme;
          final follow = _appearance.incomingFollow;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      deskBridgeText(
                          context, 'Follow app wallpaper', '接入窗口跟随应用壁纸'),
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w500),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      deskBridgeText(
                        context,
                        'Only affects the accept, reject and connected windows on this device. When off, the theme default wallpaper is used.',
                        '仅影响本机接受、拒绝与已接入的窗口。关闭时使用主题默认壁纸。',
                      ),
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.45),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      follow
                          ? deskBridgeText(
                              context, 'Current: app wallpaper', '当前：当前应用壁纸')
                          : deskBridgeText(
                              context, 'Current: theme default', '当前：主题默认壁纸'),
                      style: theme.textTheme.labelSmall?.copyWith(
                          color: follow
                              ? colors.primary
                              : colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch.adaptive(
                key: const ValueKey('deskbridge-incoming-wallpaper-follow'),
                value: follow,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onChanged: (value) => _appearance.setIncomingFollow(value),
              ),
            ],
          );
        },
      );
}

class _CustomWallpaperImage extends StatefulWidget {
  const _CustomWallpaperImage(
      {super.key, required this.name, required this.cacheWidth});

  final String name;
  final int cacheWidth;

  @override
  State<_CustomWallpaperImage> createState() => _CustomWallpaperImageState();
}

class _CustomWallpaperImageState extends State<_CustomWallpaperImage> {
  late Future<File> _image;

  @override
  void initState() {
    super.initState();
    _image = _customWallpaperFile(widget.name);
  }

  @override
  void didUpdateWidget(covariant _CustomWallpaperImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.name != widget.name) {
      _image = _customWallpaperFile(widget.name);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<File>(
        future: _image,
        builder: (context, snapshot) => snapshot.hasData
            ? Image.file(snapshot.data!,
                fit: BoxFit.cover,
                cacheWidth: widget.cacheWidth,
                excludeFromSemantics: true,
                errorBuilder: (_, __, ___) => const SizedBox.expand())
            : const SizedBox.expand(),
      );
}

class _ReadabilitySetting extends StatelessWidget {
  const _ReadabilitySetting({this.classic = false});

  final bool classic;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final ivory = _appearance.ivory && !dark;
    final segmentBackground = classic
        ? colors.onSurface.withOpacity(.06)
        : dark
            ? const Color(0xff1a1b20)
            : ivory
                ? const Color(0xffede3ce)
                : const Color(0xffeceff5);
    final segmentBorder = classic
        ? colors.onSurface.withOpacity(.10)
        : dark
            ? const Color(0xff26272d)
            : ivory
                ? const Color(0x2e8c734c)
                : const Color(0x1a141c2d);
    final selectedBackground = classic
        ? colors.primary.withOpacity(.88)
        : dark
            ? const Color(0xff303138)
            : ivory
                ? const Color(0xfffbf6ec)
                : Colors.white;
    final selectedForeground = classic
        ? colors.onPrimary
        : dark
            ? const Color(0xfff2f3f5)
            : ivory
                ? const Color(0xff352f26)
                : const Color(0xff101115);
    final normalForeground = classic
        ? colors.onSurface.withOpacity(.76)
        : dark
            ? const Color(0xff9a9ba2)
            : ivory
                ? const Color(0xff746650)
                : const Color(0xff6a6f79);
    final copy =
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(deskBridgeText(context, 'Readability', '可读性'),
          style: theme.textTheme.titleSmall
              ?.copyWith(fontSize: 13, fontWeight: FontWeight.w600)),
      const SizedBox(height: 2),
      Text(
        deskBridgeText(
          context,
          'Clear keeps text readable over wallpaper. Panel transparency adjusts separately.',
          '清晰模式提高壁纸上的文字对比度，面板透明度仍可独立调节。',
        ),
        style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
      ),
    ]);
    final choices = Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: segmentBackground,
        border: Border.all(color: segmentBorder),
        borderRadius: BorderRadius.circular(classic ? 10 : 9),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final (value, en, zh) in const [
          (true, 'Clear', '清晰'),
          (false, 'Translucent', '通透'),
        ])
          Semantics(
            button: true,
            selected: _appearance.readable == value,
            label: deskBridgeText(context, en, zh),
            child: InkWell(
              borderRadius: BorderRadius.circular(classic ? 8 : 6),
              onTap: () => _appearance.setReadability(value),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                height: classic ? null : 26,
                padding: classic
                    ? const EdgeInsets.symmetric(horizontal: 11, vertical: 7)
                    : const EdgeInsets.symmetric(horizontal: 11),
                decoration: BoxDecoration(
                  color: _appearance.readable == value
                      ? selectedBackground
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(classic ? 8 : 6),
                  boxShadow: _appearance.readable == value && !dark
                      ? [
                          BoxShadow(
                              color: Colors.black.withOpacity(.10),
                              blurRadius: 3,
                              offset: const Offset(0, 1)),
                        ]
                      : null,
                ),
                child: Center(
                  child: Text(
                    deskBridgeText(context, en, zh),
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontSize: classic ? null : 11,
                      color: _appearance.readable == value
                          ? selectedForeground
                          : normalForeground,
                      fontWeight: _appearance.readable == value
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
    return LayoutBuilder(builder: (context, constraints) {
      if (constraints.maxWidth < 410) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [copy, const SizedBox(height: 6), choices],
        );
      }
      return Row(children: [
        Expanded(child: copy),
        const SizedBox(width: 12),
        choices
      ]);
    });
  }
}

class _AetherCard extends StatelessWidget {
  const _AetherCard({
    required this.title,
    required this.child,
    this.subtitle,
    this.icon,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final ivory = _appearance.ivory && !dark;
    final borderColor = dark
        ? const Color(0x21ffffff)
        : ivory
            ? const Color(0x338c734c)
            : const Color(0xadffffff);
    final start = dark
        ? const Color(0x1cffffff)
        : ivory
            ? const Color(0x8cfdf9ef)
            : const Color(0x94ffffff);
    final end = dark
        ? const Color(0x09ffffff)
        : ivory
            ? const Color(0x3de9dec9)
            : const Color(0x52ffffff);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: borderColor),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [start, end],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            if (icon != null) ...[
              Container(
                width: 25,
                height: 25,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  color: dark
                      ? const Color(0xff1d1f25)
                      : theme.colorScheme.onSurface.withOpacity(.06),
                ),
                child: Icon(icon,
                    size: 14, color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(width: 9),
            ],
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
          ]),
          if (subtitle != null) ...[
            const SizedBox(height: 6),
            Text(
              subtitle!,
              style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
            ),
          ],
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _AetherRow extends StatelessWidget {
  const _AetherRow({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        SizedBox(
          width: 64,
          child: Text(
            label,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        Expanded(
          child: Align(alignment: AlignmentDirectional.centerEnd, child: child),
        ),
      ]),
    );
  }
}

class _AetherSegmented<T> extends StatelessWidget {
  const _AetherSegmented({
    required this.options,
    required this.selected,
    required this.onSelect,
    this.enabled = true,
  });

  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onSelect;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final ivory = _appearance.ivory && !dark;
    final background = dark
        ? const Color(0xff1a1b20)
        : ivory
            ? const Color(0xffede3ce)
            : const Color(0xffeceff5);
    final border = dark
        ? const Color(0xff26272d)
        : ivory
            ? const Color(0x2e8c734c)
            : const Color(0x1a141c2d);
    final activeBackground = dark
        ? const Color(0xff303138)
        : ivory
            ? const Color(0xfffbf6ec)
            : Colors.white;
    final activeForeground = dark
        ? const Color(0xfff2f3f5)
        : ivory
            ? const Color(0xff352f26)
            : const Color(0xff101115);
    final normalForeground = dark
        ? const Color(0xff9a9ba2)
        : ivory
            ? const Color(0xff746650)
            : const Color(0xff6a6f79);
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerEnd,
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: background,
          border: Border.all(color: border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final (value, label) in options)
            Semantics(
              button: true,
              selected: selected == value,
              enabled: enabled,
              label: label,
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: enabled ? () => onSelect(value) : null,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  height: 24,
                  margin: const EdgeInsets.symmetric(horizontal: 1),
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  decoration: BoxDecoration(
                    color: selected == value
                        ? activeBackground
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(6),
                    boxShadow: selected == value && !dark
                        ? [
                            BoxShadow(
                                color: Colors.black.withOpacity(.10),
                                blurRadius: 3,
                                offset: const Offset(0, 1)),
                          ]
                        : null,
                  ),
                  child: Align(
                    alignment: Alignment.center,
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: selected == value
                            ? activeForeground
                            : normalForeground.withOpacity(enabled ? 1 : .45),
                        fontWeight: selected == value
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

class _CustomWallpaperLibrary extends StatelessWidget {
  const _CustomWallpaperLibrary({required this.portrait});

  final bool portrait;

  @override
  Widget build(BuildContext context) {
    final names = _appearance.library(portrait);
    if (names.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final selected = portrait ? _appearance.portrait : _appearance.wide;
    return Wrap(spacing: 7, runSpacing: 7, children: [
      for (final (index, name) in names.indexed)
        Listener(
          onPointerDown: (event) {
            if (event.buttons != 2) return;
            _showWallpaperMenu(context, event.position, name, portrait,
                _wallpaperLabel(context, name, index));
          },
          child: Semantics(
            selected: selected == name,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.all(5),
                side: selected == name
                    ? BorderSide(
                        color: colors.primary.withOpacity(.82), width: 1.5)
                    : BorderSide.none,
                backgroundColor: selected == name
                    ? colors.primary.withOpacity(.12)
                    : colors.onSurface.withOpacity(.035),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9)),
              ),
              onPressed: () => _appearance.setWallpaper(portrait, name),
              child: SizedBox(
                width: portrait ? 95 : 137,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: portrait ? 94 : 65,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(5),
                          child: _CustomWallpaperImage(
                              name: name, cacheWidth: 384),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(children: [
                        Expanded(
                            child: Text(
                          _wallpaperLabel(context, name, index),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall,
                        )),
                        if (selected == name)
                          Icon(Icons.check_rounded,
                              size: 14, color: colors.primary),
                      ]),
                    ]),
              ),
            ),
          ),
        ),
    ]);
  }
}

String _wallpaperBaseName(String name) {
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

String _wallpaperLabel(BuildContext context, String name, int index) {
  if (RegExp(r'^custom-[0-9]+\.', caseSensitive: false).hasMatch(name)) {
    return deskBridgeText(context, 'Wallpaper ${index + 1}', '壁纸 ${index + 1}');
  }
  return _wallpaperBaseName(name);
}

Future<void> _showWallpaperMenu(BuildContext context, Offset position,
    String name, bool portrait, String initialLabel) async {
  final action = await showMenu<String>(
    context: context,
    position: RelativeRect.fromLTRB(
        position.dx, position.dy, position.dx, position.dy),
    items: [
      PopupMenuItem(
        value: 'rename',
        child: Row(children: [
          const Icon(Icons.drive_file_rename_outline, size: 16),
          const SizedBox(width: 8),
          Text(deskBridgeText(context, 'Rename', '重命名')),
        ]),
      ),
      PopupMenuItem(
        value: 'delete',
        child: Row(children: [
          const Icon(Icons.delete_outline, size: 16, color: Colors.redAccent),
          const SizedBox(width: 8),
          Text(deskBridgeText(context, 'Delete', '删除'),
              style: const TextStyle(color: Colors.redAccent)),
        ]),
      ),
    ],
  );
  if (!context.mounted) return;
  if (action == 'rename') {
    await _renameWallpaper(context, name, portrait, initialLabel);
  } else if (action == 'delete') {
    await _appearance.removeWallpaper(portrait, name);
  }
}

Future<void> _renameWallpaper(BuildContext context, String name, bool portrait,
    String initialLabel) async {
  final result = await showDialog<String>(
    context: context,
    builder: (_) => _RenameWallpaperDialog(initialLabel: initialLabel),
  );
  if (result == null || result.trim().isEmpty) return;
  await _appearance.renameWallpaper(portrait, name, result);
}

class _RenameWallpaperDialog extends StatefulWidget {
  const _RenameWallpaperDialog({required this.initialLabel});

  final String initialLabel;

  @override
  State<_RenameWallpaperDialog> createState() => _RenameWallpaperDialogState();
}

class _RenameWallpaperDialogState extends State<_RenameWallpaperDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialLabel);
    _controller.selection =
        TextSelection(baseOffset: 0, extentOffset: _controller.text.length);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(deskBridgeText(context, 'Rename wallpaper', '重命名壁纸')),
        content: TextField(
          controller: _controller,
          autofocus: true,
          decoration: InputDecoration(
            hintText: deskBridgeText(context, 'Wallpaper name', '壁纸名称'),
          ),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(deskBridgeText(context, 'Cancel', '取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _controller.text),
            child: Text(deskBridgeText(context, 'Save', '保存')),
          ),
        ],
      );
}

List<Widget> _wallpaperActions(BuildContext context, {required bool portrait}) {
  final current = portrait ? _appearance.portrait : _appearance.wide;
  return [
    if (!isWeb)
      _AppearanceAction(
        icon: Icons.add_photo_alternate_outlined,
        label: deskBridgeText(context, 'Add custom wallpaper', '添加自定义壁纸'),
        onPressed: () => _pickCustomWallpaper(context, portrait),
      ),
    _AppearanceAction(
      icon: Icons.restore_rounded,
      label: deskBridgeText(context, 'Restore default wallpaper', '恢复默认壁纸'),
      onPressed: current == 'base'
          ? null
          : () => _appearance.setWallpaper(portrait, 'base'),
    ),
  ];
}

Widget _desktopWallpaperActions(BuildContext context,
    {required bool portrait, required bool classic, bool aether = false}) {
  final current = portrait ? _appearance.portrait : _appearance.wide;
  final actions = <(String, bool, VoidCallback)>[
    (
      deskBridgeText(context, 'Add custom wallpaper', '添加自定义壁纸'),
      !isWeb,
      () => _pickCustomWallpaper(context, portrait),
    ),
    (
      deskBridgeText(context, 'Restore default wallpaper', '恢复默认壁纸'),
      current != 'base',
      () => _appearance.setWallpaper(portrait, 'base'),
    ),
  ];
  if (aether) return _AetherWallpaperActions(actions: actions);
  return LayoutBuilder(builder: (context, constraints) {
    const gap = 7.0;
    final width = (constraints.maxWidth - gap) / 2;
    if (classic) {
      return Wrap(spacing: gap, runSpacing: gap, children: [
        for (final (label, enabled, onTap) in actions)
          SizedBox(
            width: width,
            child: _DesktopThemeTile(
              label: label,
              selected: false,
              enabled: enabled,
              classic: true,
              onTap: onTap,
            ),
          ),
      ]);
    }
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final ivory = _appearance.ivory && !dark;
    final segBackground = dark
        ? const Color(0xff1a1b20)
        : ivory
            ? const Color(0xffede3ce)
            : const Color(0xffeceff5);
    final segBorder = dark
        ? const Color(0xff26272d)
        : ivory
            ? const Color(0x2e8c734c)
            : const Color(0x1a141c2d);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: segBackground,
        border: Border.all(color: segBorder),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(children: [
        for (final (label, enabled, onTap) in actions) ...[
          if (label != actions.first.$1)
            Container(
              width: 1,
              height: 16,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              color: Theme.of(context).colorScheme.onSurface.withOpacity(.16),
            ),
          Expanded(
            child: _DesktopThemeTile(
              label: label,
              selected: false,
              enabled: enabled,
              onTap: onTap,
            ),
          ),
        ],
      ]),
    );
  });
}

class _AetherWallpaperActions extends StatelessWidget {
  const _AetherWallpaperActions({required this.actions});

  final List<(String, bool, VoidCallback)> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final ivory = _appearance.ivory && !dark;
    final background = dark
        ? const Color(0xff1a1b20)
        : ivory
            ? const Color(0xffede3ce)
            : const Color(0xffeceff5);
    final border = dark
        ? const Color(0xff26272d)
        : ivory
            ? const Color(0x2e8c734c)
            : const Color(0x1a141c2d);
    final normalForeground = dark
        ? const Color(0xff9a9ba2)
        : ivory
            ? const Color(0xff746650)
            : const Color(0xff6a6f79);
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: background,
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(children: [
        for (final (index, (label, enabled, onTap)) in actions.indexed) ...[
          if (index > 0)
            Container(
              width: 1,
              height: 16,
              color: normalForeground.withOpacity(.22),
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1),
              child: Semantics(
                button: true,
                enabled: enabled,
                label: label,
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: enabled ? onTap : null,
                  child: Container(
                    height: 24,
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Center(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          color:
                              normalForeground.withOpacity(enabled ? 1 : .45),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ]),
    );
  }
}

class _AppearanceAction extends StatelessWidget {
  const _AppearanceAction({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DeskBridgeGlass(
      glassChip: true,
      radius: 999,
      padding: EdgeInsets.zero,
      child: TextButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 15),
        label: Text(label),
        style: TextButton.styleFrom(
          foregroundColor: onPressed == null
              ? colors.onSurface.withOpacity(.42)
              : colors.primary,
          textStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w500,
              ),
          minimumSize: const Size(0, 30),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          shape: const StadiumBorder(),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }
}

class _DesktopThemeTile extends StatelessWidget {
  const _DesktopThemeTile({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
    this.classic = false,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  final bool classic;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (classic) {
      // The previous appearance page used filled accent tiles.
      return Semantics(
        button: true,
        selected: selected,
        enabled: enabled,
        label: label,
        child: Tooltip(
          message: label,
          child: InkWell(
            onTap: enabled ? onTap : null,
            borderRadius: BorderRadius.circular(8),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: selected
                      ? Colors.transparent
                      : colors.onSurface.withOpacity(.10),
                ),
                color: selected
                    ? colors.primary.withOpacity(.88)
                    : colors.onSurface.withOpacity(.035),
              ),
              child: Center(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: selected
                        ? colors.onPrimary
                        : colors.onSurface.withOpacity(enabled ? .76 : .42),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    final dark = theme.brightness == Brightness.dark;
    final ivory = _appearance.ivory && !dark;
    final selectedBackground = dark
        ? const Color(0xff303138)
        : ivory
            ? const Color(0xfffbf6ec)
            : Colors.white;
    final selectedForeground = dark
        ? const Color(0xfff2f3f5)
        : ivory
            ? const Color(0xff352f26)
            : const Color(0xff101115);
    final normalForeground = dark
        ? const Color(0xff9a9ba2)
        : ivory
            ? const Color(0xff746650)
            : const Color(0xff6a6f79);
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: label,
      child: Tooltip(
        message: label,
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(6),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              color: selected ? selectedBackground : Colors.transparent,
              boxShadow: selected && !dark
                  ? [
                      BoxShadow(
                          color: Colors.black.withOpacity(.10),
                          blurRadius: 3,
                          offset: const Offset(0, 1)),
                    ]
                  : null,
            ),
            child: Center(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontSize: 11,
                  color: selected
                      ? selectedForeground
                      : normalForeground.withOpacity(enabled ? 1 : .45),
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WallpaperTile extends StatelessWidget {
  const _WallpaperTile(
      {required this.name,
      required this.label,
      required this.selected,
      required this.onTap});

  final String name;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      selected: selected,
      child: Tooltip(
        message: label,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.all(4),
            side: selected
                ? BorderSide(color: theme.colorScheme.primary, width: 2)
                : null,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          ),
          onPressed: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: AspectRatio(
                  aspectRatio: 2,
                  child: Image.asset(_wallpaperAsset(name),
                      fit: BoxFit.cover,
                      cacheWidth: 384,
                      excludeFromSemantics: true),
                ),
              ),
              const SizedBox(height: 4),
              Text(label,
                  style: theme.textTheme.labelSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
      ),
    );
  }
}

Widget deskBridgePeerIdentity(BuildContext context,
    {required String platform, required String name, required String detail}) {
  final theme = Theme.of(context);
  return Row(children: [
    DeskBridgeDeviceCover(platform: platform, width: 60, height: 40),
    const SizedBox(width: 9),
    Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700)),
        if (detail.isNotEmpty)
          Text(detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ]),
    ),
  ]);
}

Widget _cardWallpaperDialog(Widget child, {double maxWidth = 460}) {
  return Dialog(
    backgroundColor: Colors.transparent,
    elevation: 0,
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: DeskBridgeGlass(
        preferenceSurface: true,
        readability: .76,
        radius: 18,
        padding: const EdgeInsets.all(16),
        child: SingleChildScrollView(child: child),
      ),
    ),
  );
}

Future<String?> showDeskBridgeCardWallpaperPicker(
    BuildContext context, String selected,
    {required String platform,
    required String deviceName,
    bool allowImport = false}) async {
  const importWallpaper = 'pick-local-cover';
  final selection = await showDialog<String>(
    context: context,
    barrierColor: const Color(0x550e1824),
    builder: (context) {
      final theme = Theme.of(context);
      String text(String en, String zh) => deskBridgeText(context, en, zh);
      final close = text('Close', '关闭');
      return _cardWallpaperDialog(Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(text('Card wallpaper', '卡片壁纸'),
                      style: theme.textTheme.titleLarge),
                  Text(deviceName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant)),
                ],
              ),
            ),
            IconButton(
              tooltip: close,
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close_rounded, size: 19),
            ),
          ]),
          const SizedBox(height: 10),
          DeskBridgeDeviceCover(
            width: double.infinity,
            height: 104,
            radius: 10,
            platform: platform,
            wallpaper: selected,
          ),
          const SizedBox(height: 6),
          OverflowBar(
            spacing: 6,
            alignment: MainAxisAlignment.start,
            overflowAlignment: OverflowBarAlignment.start,
            children: [
              if (allowImport && !isWeb)
                OutlinedButton.icon(
                  onPressed: () => Navigator.pop(context, importWallpaper),
                  icon: const Icon(Icons.image_outlined, size: 17),
                  label: Text(text('Import wallpaper', '导入壁纸')),
                ),
              TextButton.icon(
                onPressed:
                    selected.isEmpty ? null : () => Navigator.pop(context, ''),
                icon: const Icon(Icons.restart_alt, size: 17),
                label: Text(text('Restore automatic cover', '恢复自动壁纸')),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(text('Wallpaper presets', '壁纸预设'),
              style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          DeskBridgeGlass(
            preferenceSurface: true,
            radius: 12,
            padding: const EdgeInsets.all(7),
            child: LayoutBuilder(builder: (context, constraints) {
              const gap = 6.0;
              final columns = constraints.maxWidth >= 330 ? 3 : 2;
              final width =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(spacing: gap, runSpacing: gap, children: [
                for (final entry in _deviceWallpapers.entries)
                  SizedBox(
                    width: width,
                    child: _WallpaperTile(
                      name: entry.key,
                      label: text(entry.value.$1, entry.value.$2),
                      selected: entry.key == selected,
                      onTap: () => Navigator.pop(context, entry.key),
                    ),
                  ),
              ]);
            }),
          ),
        ],
      ));
    },
  );
  if (selection != importWallpaper || !context.mounted) return selection;
  try {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['png', 'jpg', 'jpeg', 'webp'],
    );
    if (result == null) return null;
    final picked = result.files.single;
    if (picked.path == null || picked.size > 20 * 1024 * 1024) {
      throw const FormatException('Unsupported file size');
    }
    final bytes = await File(picked.path!).readAsBytes();
    final codec = await instantiateImageCodec(bytes,
        targetWidth: 640, allowUpscaling: false);
    final frame = await codec.getNextFrame();
    codec.dispose();
    try {
      // Save a local thumbnail; the original file can be moved afterwards.
      final folder = await _coverDirectory();
      final name = 'cover-${DateTime.now().microsecondsSinceEpoch}.png';
      await folder.create(recursive: true);
      final encoded = await frame.image.toByteData(format: ImageByteFormat.png);
      if (encoded == null) {
        throw const FormatException('Could not encode image');
      }
      await File('${folder.path}${Platform.pathSeparator}$name').writeAsBytes(
          encoded.buffer
              .asUint8List(encoded.offsetInBytes, encoded.lengthInBytes),
          flush: true);
      return name;
    } finally {
      frame.image.dispose();
    }
  } catch (error) {
    if (context.mounted) {
      await showDialog<void>(
          context: context,
          barrierColor: const Color(0x550e1824),
          builder: (context) => _cardWallpaperDialog(
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                        deskBridgeText(
                            context, 'Could not import wallpaper', '无法导入壁纸'),
                        style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 8),
                    Text(deskBridgeText(
                        context,
                        'Choose a PNG, JPEG or WebP image under 20 MB.',
                        '请选择 20 MB 以下的 PNG、JPEG 或 WebP 图片。')),
                    const SizedBox(height: 10),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: Text(deskBridgeText(context, 'OK', '确定'))),
                    ),
                  ],
                ),
                maxWidth: 370,
              ));
    }
    return null;
  }
}

final _localCoverName = RegExp(r'^cover-[0-9]+\.png$');
Future<Directory> _coverDirectory() async {
  final data = await getApplicationSupportDirectory();
  return Directory(
      '${data.path}${Platform.pathSeparator}DeskBridge${Platform.pathSeparator}covers');
}

class _ImportedDeviceCover extends StatefulWidget {
  const _ImportedDeviceCover({required this.name, required this.fallback});
  final String name;
  final Widget fallback;

  @override
  State<_ImportedDeviceCover> createState() => _ImportedDeviceCoverState();
}

class _ImportedDeviceCoverState extends State<_ImportedDeviceCover> {
  late Future<File> _file = _resolve();
  Future<File> _resolve() async {
    final root = await _coverDirectory();
    return File('${root.path}${Platform.pathSeparator}${widget.name}');
  }

  @override
  void didUpdateWidget(covariant _ImportedDeviceCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.name != widget.name) _file = _resolve();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<File>(
        future: _file,
        builder: (context, snapshot) => snapshot.hasData
            ? Image.file(snapshot.data!,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => widget.fallback)
            : widget.fallback,
      );
}

class DeskBridgeDeviceCover extends StatelessWidget {
  const DeskBridgeDeviceCover({
    super.key,
    required this.platform,
    this.width = 65,
    this.height = 50,
    this.wallpaper = '',
    this.radius = 8,
  });

  final String platform;
  final double width;
  final double height;
  final String wallpaper;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final markSize = height <= 18 ? 10.0 : (height >= 80 ? 35.0 : 23.0);
    final tileGap = markSize <= 10 ? 1.0 : 2.0;
    final fallback = Center(
        child: switch (platform) {
      kPeerPlatformWindows => SizedBox.square(
          dimension: markSize,
          child: Column(children: [
            for (var row = 0; row < 2; row++) ...[
              if (row != 0) SizedBox(height: tileGap),
              Expanded(
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    const Expanded(child: ColoredBox(color: Colors.white)),
                    SizedBox(width: tileGap),
                    const Expanded(child: ColoredBox(color: Colors.white)),
                  ])),
            ],
          ]),
        ),
      '' =>
        const Icon(Icons.devices_other, size: 22, color: Color(0xff273b4b)),
      kPeerPlatformAndroid => SvgPicture.asset(
          'assets/deskbridge/android_device_badge.svg',
          width: markSize,
          height: markSize),
      _ => getPlatformImage(platform, size: markSize),
    });
    return Container(
      width: width,
      height: height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        color: switch (platform) {
          kPeerPlatformWindows => const Color(0xff2f6d9b),
          kPeerPlatformMacOS => const Color(0xff27292b),
          kPeerPlatformAndroid => const Color(0xff6a8339),
          _ => const Color(0xffe1e8ef),
        },
      ),
      child: _deviceWallpapers.containsKey(wallpaper)
          ? Image.asset(_wallpaperAsset(wallpaper),
              fit: BoxFit.cover, errorBuilder: (_, __, ___) => fallback)
          : !isWeb && _localCoverName.hasMatch(wallpaper)
              ? _ImportedDeviceCover(name: wallpaper, fallback: fallback)
              : fallback,
    );
  }
}
