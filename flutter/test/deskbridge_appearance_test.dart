import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' as common
    show isWindows, desktopType, DesktopType;
import 'package:flutter_hbb/common/deskbridge_appearance.dart';
import 'package:flutter_hbb/desktop/widgets/deskbridge_desktop_wallpaper.dart';
import 'package:flutter_hbb/desktop/widgets/deskbridge_preferences.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _AppearanceBinding extends Fake implements RustdeskImpl {
  final options = <String, String>{};

  @override
  String mainGetLocalOption({required String key, dynamic hint}) =>
      options[key] ?? '';

  @override
  bool mainIsOptionFixed({required String key, dynamic hint}) => false;

  @override
  Future<void> mainSetLocalOption(
      {required String key, required String value, dynamic hint}) async {
    options[key] = value;
  }

  @override
  Future<void> mainChangeTheme({required String dark, dynamic hint}) async {}
}

class _WallpaperPicker extends FilePicker {
  _WallpaperPicker(this.files);

  final List<File> files;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
  }) async =>
      FilePickerResult([
        for (final file in (allowMultiple ? files : files.take(1)))
          PlatformFile(
              name: 'original.png', path: file.path, size: file.lengthSync()),
      ]);
}

class _WallpaperPaths extends PathProviderPlatform {
  _WallpaperPaths(this.support);

  final Directory support;

  @override
  Future<String?> getApplicationSupportPath() async => support.path;
}

class _AppearanceStateProbe extends StatefulWidget {
  const _AppearanceStateProbe();

  @override
  State<_AppearanceStateProbe> createState() => _AppearanceStateProbeState();
}

class _AppearanceStateProbeState extends State<_AppearanceStateProbe> {
  var count = 0;

  @override
  Widget build(BuildContext context) => Row(children: [
        Text('Probe $count'),
        TextButton(
          onPressed: () => setState(() => count++),
          child: const Text('Increment probe'),
        ),
      ]);
}

void main() {
  late _AppearanceBinding binding;

  setUp(() {
    binding = _AppearanceBinding();
    platformFFI.setBindingForTesting(binding);
    common.desktopType = common.DesktopType.main;
  });

  testWidgets('clear glass appearance controls remain interactive',
      (tester) async {
    if (!common.isWindows) return;
    binding.options['deskbridge-wallpaper-wide'] = 'solid-ivory';
    var selectedIndex = 0;
    await tester.pumpWidget(GetMaterialApp(
      darkTheme: ThemeData.dark(),
      home: Scaffold(
        body: SizedBox(
          width: 760,
          height: 700,
          child: StatefulBuilder(builder: (context, setState) {
            return DeskBridgeBackdrop(
              child: DeskBridgePreferences(
                categories: const [
                  DeskBridgePreferenceCategory(
                    title: 'Appearance',
                    description: 'Theme and wallpaper',
                    icon: Icons.wallpaper_outlined,
                  ),
                  DeskBridgePreferenceCategory(
                    title: 'Security',
                    description: 'Permissions',
                    icon: Icons.shield_outlined,
                  ),
                ],
                selectedIndex: selectedIndex,
                onSelected: (index) => setState(() => selectedIndex = index),
                detail: selectedIndex == 0
                    ? const SingleChildScrollView(
                        child: Column(
                          children: [
                            DeskBridgeGlass(
                                key: ValueKey('transparency-probe'),
                                radius: 8,
                                child: SizedBox(width: 40, height: 40)),
                            _AppearanceStateProbe(),
                            DeskBridgeAppearanceSettings(
                                desktopPreferences: true),
                          ],
                        ),
                      )
                    : const Center(child: Text('Permission options')),
              ),
            );
          }),
        ),
      ),
    ));

    final wallpaper = find.byKey(const ValueKey('deskbridge-wallpaper-base'));
    expect(tester.widget<ColoredBox>(wallpaper).color, const Color(0xffe7eff2));
    await tester.tap(find.text('Increment probe'));
    await tester.pump();
    expect(find.text('Probe 1'), findsOneWidget);
    final slider = find.byType(Slider);
    final sliderBounds = tester.getRect(slider);
    final gesture = await tester.startGesture(sliderBounds.center);
    await tester.pump();
    await gesture.moveTo(sliderBounds.centerRight - const Offset(1, 0));
    await tester.pump();
    expect(tester.widget<Slider>(slider).value, 100);
    expect(find.text('Probe 1'), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(binding.options['deskbridge-panel-transparency'], '100');
    final glass = find.byKey(const ValueKey('transparency-probe'));
    final surface = find
        .descendant(
          of: glass,
          matching: find.byType(DecoratedBox),
        )
        .first;
    final decoration =
        tester.widget<DecoratedBox>(surface).decoration as BoxDecoration;
    final gradient = decoration.gradient! as LinearGradient;
    expect(gradient.colors.first.alpha, 0);
    expect(gradient.colors.last.alpha, 0);
    expect(decoration.border!.top.color.alpha, 0);
    expect(find.text('Probe 1'), findsOneWidget);
    expect(find.text('Permission options'), findsNothing);
    await tester.tap(find.text('Clear glass'));
    await tester.pumpAndSettle();
    expect(find.text('Probe 1'), findsOneWidget);
    expect(binding.options['deskbridge-desktop-clear-glass'], 'Y');
    expect(find.byType(DeskBridgeDesktopWallpaper), findsOneWidget);
    await tester.ensureVisible(find.text('Clear'));
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(find.byType(DeskBridgeReadabilityScrim), findsOneWidget);
    final scrim = find
        .descendant(
          of: find.byType(DeskBridgeReadabilityScrim),
          matching: find.byType(DecoratedBox),
        )
        .first;
    final scrimGradient =
        (tester.widget<DecoratedBox>(scrim).decoration as BoxDecoration)
            .gradient! as LinearGradient;
    // 100% clear must not keep a dark readability card behind the settings.
    expect(scrimGradient.colors.first.alpha, 0);
    expect(find.text('Uses your Windows desktop wallpaper behind the glass.'),
        findsOneWidget);
    expect(find.text('Wallpaper'), findsOneWidget);
    expect(find.text('Light solid'), findsNothing);
    expect(find.text('Dark solid'), findsNothing);
    expect(find.text('Ivory solid'), findsNothing);
    expect(find.text('Forest overlook'), findsNothing);

    await tester.tap(find.text('Security'));
    await tester.pumpAndSettle();
    expect(find.text('Permission options'), findsOneWidget);
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    expect(find.text('Wallpaper'), findsOneWidget);

    await tester.ensureVisible(find.text('Increment probe'));
    await tester.tap(find.text('Increment probe'));
    await tester.pump();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(find.byType(DeskBridgeDesktopWallpaper), findsNothing);
    expect(tester.widget<ColoredBox>(wallpaper).color, const Color(0xff192631));
    await tester.tap(find.text('Ivory'));
    await tester.pumpAndSettle();
    expect(tester.widget<ColoredBox>(wallpaper).color, const Color(0xfff0e7d7));
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(tester.widget<ColoredBox>(wallpaper).color, const Color(0xffe7eff2));
    expect(find.text('Probe 1'), findsOneWidget);
    expect(find.text('Uses your Windows desktop wallpaper behind the glass.'),
        findsNothing);
    expect(find.text('Wallpaper'), findsOneWidget);

    await tester.ensureVisible(find.text('Translucent'));
    await tester.tap(find.text('Translucent'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('incoming window wallpaper only follows the app when enabled',
      (tester) async {
    if (!common.isWindows) return;
    final support =
        Directory.systemTemp.createTempSync('deskbridge-incoming-wallpaper-');
    final previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _WallpaperPaths(support);
    final wallpapers = Directory([
      support.path,
      'DeskBridge',
      'Wallpapers',
    ].join(Platform.pathSeparator))
      ..createSync(recursive: true);
    final custom = File(
        '${wallpapers.path}${Platform.pathSeparator}custom-test.png')
      ..writeAsBytesSync(base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAYAAACp8Z5+AAAAFUlEQVR4nGN0q9j3nwEJMDGgAcICAKKUAoNGf4kAAAAAAElFTkSuQmCC'));
    addTearDown(() async {
      PathProviderPlatform.instance = previousPaths;
      binding.options.remove('deskbridge-wallpaper-wide');
      binding.options.remove('deskbridge-incoming-wallpaper-follow');
      deskBridgeReloadAppearance();
      if (custom.existsSync()) custom.deleteSync();
      if (wallpapers.existsSync()) wallpapers.deleteSync();
      try {
        Directory('${support.path}${Platform.pathSeparator}DeskBridge')
            .deleteSync(recursive: true);
      } catch (_) {}
      if (support.existsSync()) support.deleteSync();
    });
    binding.options['deskbridge-wallpaper-wide'] = 'custom-test.png';
    binding.options['deskbridge-incoming-wallpaper-follow'] = 'N';
    deskBridgeReloadAppearance();
    await tester.pumpWidget(GetMaterialApp(
      home: Scaffold(
        body: DeskBridgeBackdrop(
          incoming: true,
          child: const SingleChildScrollView(
            child: DeskBridgeAppearanceSettings(desktopPreferences: true),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('deskbridge-default-wallpaper')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('deskbridge-custom-wallpaper')),
        findsNothing);

    final toggle =
        find.byKey(const ValueKey('deskbridge-incoming-wallpaper-follow'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(binding.options['deskbridge-incoming-wallpaper-follow'], 'Y');
    expect(find.byKey(const ValueKey('deskbridge-custom-wallpaper')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('deskbridge-default-wallpaper')),
        findsNothing);

    expect(tester.widget<Switch>(toggle).value, isTrue);
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isFalse);
    expect(binding.options['deskbridge-incoming-wallpaper-follow'], 'N');
    expect(find.byKey(const ValueKey('deskbridge-default-wallpaper')),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'glass settings cards stay translucent while session surfaces are solid',
      (tester) async {
    if (!common.isWindows) return;
    binding.options['deskbridge-appearance-style'] = 'classic';
    deskBridgeReloadAppearance();
    addTearDown(() {
      binding.options.remove('deskbridge-appearance-style');
      deskBridgeReloadAppearance();
    });
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Column(children: [
          DeskBridgeGlass(
            key: ValueKey('settings-card'),
            fixedSurface: true,
            child: SizedBox(width: 40, height: 40),
          ),
          DeskBridgeGlass(
            key: ValueKey('session-surface'),
            solidSurface: true,
            child: SizedBox(width: 40, height: 40),
          ),
        ]),
      ),
    ));
    LinearGradient gradientOf(String key) {
      final surface = tester.widget<DecoratedBox>(find
          .descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byType(DecoratedBox))
          .first);
      return (surface.decoration as BoxDecoration).gradient! as LinearGradient;
    }

    expect(gradientOf('settings-card').colors.first.alpha, lessThan(100));
    expect(gradientOf('session-surface').colors.first.alpha, greaterThan(100));
  });

  testWidgets('sub-window appearance sync applies ivory and readability',
      (tester) async {
    if (!common.isWindows) return;
    binding.options['deskbridge-ivory'] = 'Y';
    binding.options['deskbridge-readable-glass'] = 'Y';
    deskBridgeReloadAppearance();
    addTearDown(() {
      binding.options.remove('deskbridge-ivory');
      binding.options.remove('deskbridge-readable-glass');
      deskBridgeReloadAppearance();
    });
    await tester.pumpWidget(GetMaterialApp(
      theme: ThemeData.light(),
      home: DeskBridgeAppearanceSync(
        child: Builder(builder: (context) {
          final theme = Theme.of(context);
          return ColoredBox(
            key: const ValueKey('palette-probe'),
            color: theme.colorScheme.surface,
            child: Text('probe', style: theme.textTheme.bodyMedium),
          );
        }),
      ),
    ));
    await tester.pumpAndSettle();
    final probe =
        tester.widget<ColoredBox>(find.byKey(const ValueKey('palette-probe')));
    expect(probe.color, const Color(0xfffbf6ec));
    expect(tester.widget<Text>(find.text('probe')).style?.shadows, isNotEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('interface style switches between classic, glass and aether',
      (tester) async {
    if (!common.isWindows) return;
    await tester.pumpWidget(GetMaterialApp(
      darkTheme: ThemeData.dark(),
      home: Scaffold(
        body: SizedBox(
          width: 960,
          height: 720,
          child: DeskBridgeBackdrop(
            child: DeskBridgePreferences(
              categories: const [
                DeskBridgePreferenceCategory(
                  title: 'Appearance',
                  description: 'Theme and wallpaper',
                  icon: Icons.wallpaper_outlined,
                ),
              ],
              selectedIndex: 0,
              onSelected: (_) {},
              detail: const SingleChildScrollView(
                child: DeskBridgeAppearanceSettings(desktopPreferences: true),
              ),
            ),
          ),
        ),
      ),
    ));
    // The earlier flat layout is the default; the UI calls it Glass.
    expect(binding.options['deskbridge-appearance-style'], isNull);
    expect(find.text('Theme and material'), findsOneWidget);
    expect(
        find.byKey(const ValueKey('deskbridge-aether-settings')), findsNothing);

    await tester.tap(find.text('Classic'));
    await tester.pumpAndSettle();
    expect(binding.options['deskbridge-appearance-style'], 'glass');
    expect(find.text('Theme and material'), findsNothing);
    expect(find.text('Appearance & display'), findsOneWidget);

    await tester.tap(find.text('Aether'));
    await tester.pumpAndSettle();
    expect(binding.options['deskbridge-appearance-style'], 'aether');
    expect(find.text('Appearance & display'), findsOneWidget);
    // Aether must not nest its own settings window inside the workspace
    // sheet; it uses the same flat rail as the classic style.
    expect(
        find.byKey(const ValueKey('deskbridge-aether-settings')), findsNothing);
    expect(find.text('Device layout'), findsOneWidget);
    await tester.tap(find.text('Card layout'));
    await tester.pumpAndSettle();
    expect(binding.options['deskbridge-home-layout'], 'cards');

    await tester.tap(find.text('Glass'));
    await tester.pumpAndSettle();
    expect(binding.options['deskbridge-appearance-style'], 'classic');
    expect(find.text('Theme and material'), findsOneWidget);
    expect(
        find.byKey(const ValueKey('deskbridge-aether-settings')), findsNothing);
  });

  testWidgets('wallpaper library survives theme changes and a reset',
      (tester) async {
    final support =
        Directory.systemTemp.createTempSync('deskbridge-wallpaper-test-');
    final source = File('${support.path}${Platform.pathSeparator}original.png')
      ..writeAsBytesSync(base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAYAAACp8Z5+AAAAFUlEQVR4nGN0q9j3nwEJMDGgAcICAKKUAoNGf4kAAAAAAElFTkSuQmCC'));
    final second = File('${support.path}${Platform.pathSeparator}second.png')
      ..writeAsBytesSync(source.readAsBytesSync());
    final previousPicker = FilePicker.platform;
    final previousPaths = PathProviderPlatform.instance;
    FilePicker.platform = _WallpaperPicker([source, second]);
    PathProviderPlatform.instance = _WallpaperPaths(support);
    final storage = Directory([
      support.path,
      'DeskBridge',
      'Wallpapers',
    ].join(Platform.pathSeparator));
    addTearDown(() async {
      FilePicker.platform = previousPicker;
      PathProviderPlatform.instance = previousPaths;
      if (source.existsSync()) source.deleteSync();
      if (second.existsSync()) second.deleteSync();
      if (storage.existsSync()) {
        for (final file in storage.listSync().whereType<File>()) {
          try {
            await FileImage(file).evict();
            file.deleteSync();
          } catch (_) {}
        }
        try {
          storage.deleteSync();
          storage.parent.deleteSync();
        } catch (_) {}
      }
      try {
        support.deleteSync();
      } catch (_) {}
    });
    await tester.pumpWidget(GetMaterialApp(
      darkTheme: ThemeData.dark(),
      home: const Scaffold(
        body: DeskBridgeBackdrop(
          child: SingleChildScrollView(
            child: DeskBridgeAppearanceSettings(desktopPreferences: true),
          ),
        ),
      ),
    ));
    final add = find.ancestor(
      of: find.text('Add custom wallpaper').first,
      matching: find.byWidgetPredicate((widget) => widget is InkWell),
    );
    final onAdd = tester.widget<InkWell>(add.first).onTap!;
    await tester.runAsync(() async => onAdd());
    for (var i = 0;
        i < 100 && binding.options['deskbridge-wallpaper-wide'] == null;
        i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    final library =
        binding.options['deskbridge-wallpaper-library-wide']!.split(',');
    expect(library, hasLength(2));
    expect(library[0], isNot(library[1]));
    expect(binding.options['deskbridge-wallpaper-wide'], library.last);
    final expectedBytes = source.readAsBytesSync();
    source.deleteSync();
    second.deleteSync();
    expect(storage.listSync().whereType<File>(), hasLength(2));
    for (final file in storage.listSync().whereType<File>()) {
      expect(file.readAsBytesSync(), orderedEquals(expectedBytes));
    }
    await tester.pumpAndSettle();
    expect(find.text('Wallpaper 1'), findsOneWidget);
    expect(find.text('Wallpaper 2'), findsOneWidget);
    final first = find.text('Wallpaper 1');
    await tester.ensureVisible(first);
    await tester.tap(first);
    await tester.pumpAndSettle();
    expect(binding.options['deskbridge-wallpaper-wide'], library.first);

    final setting = find.text('Clear');
    final tint = find.byKey(const ValueKey('deskbridge-wallpaper-readability'));
    final initialTransparency =
        tester.widget<Slider>(find.byType(Slider)).value;
    expect(tint, findsNothing);
    await tester.ensureVisible(setting);
    await tester.tap(setting);
    await tester.pumpAndSettle();
    expect(tint, findsOneWidget);
    expect(binding.options['deskbridge-readable-glass'], 'Y');
    expect(
        tester.widget<Slider>(find.byType(Slider)).value, initialTransparency);

    for (final theme in ['Dark', 'Ivory', 'Light']) {
      await tester.ensureVisible(find.text(theme));
      await tester.tap(find.text(theme));
      await tester.pumpAndSettle();
      expect(binding.options['deskbridge-wallpaper-wide'], library.first);
      expect(find.text('Wallpaper 1'), findsOneWidget);
      expect(tint, findsOneWidget);
    }
    final restore = find.text('Restore default wallpaper').first;
    await tester.ensureVisible(restore);
    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(binding.options['deskbridge-wallpaper-wide'], 'base');
    expect(binding.options['deskbridge-wallpaper-library-wide'],
        library.join(','));
    expect(find.text('Wallpaper 1'), findsOneWidget);
    expect(find.text('Wallpaper 2'), findsOneWidget);
    expect(tint, findsNothing);

    final translucent = find.text('Translucent');
    await tester.ensureVisible(translucent);
    await tester.tap(translucent);
    await tester.pumpAndSettle();
    expect(binding.options['deskbridge-readable-glass'], 'N');
    await tester.tap(find.text('Clear').last);
    await tester.pumpAndSettle();
    expect(binding.options['deskbridge-readable-glass'], 'Y');
    await tester.tap(translucent);
    await tester.pumpAndSettle();
    expect(binding.options['deskbridge-readable-glass'], 'N');
    await tester.tap(find.text('Clear').last);
    await tester.pumpAndSettle();
    expect(binding.options['deskbridge-readable-glass'], 'Y');

    final firstTile = find.text('Wallpaper 1');
    await tester.ensureVisible(firstTile);
    await tester.tap(firstTile, buttons: 2);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '海边日落');
    final renamedFile =
        File('${storage.path}${Platform.pathSeparator}海边日落.png');
    await tester.tap(find.text('Save'));
    for (var i = 0;
        i < 100 &&
            binding.options['deskbridge-wallpaper-library-wide']
                    ?.contains('海边日落') !=
                true;
        i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('海边日落'), findsOneWidget);
    expect(binding.options['deskbridge-wallpaper-library-wide'],
        isNot(contains(library.first)));
    expect(renamedFile.existsSync(), isTrue);

    await tester.tap(find.text('海边日落'), buttons: 2);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    for (var i = 0;
        i < 100 &&
            binding.options['deskbridge-wallpaper-library-wide']
                    ?.contains('海边日落') ==
                true;
        i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('海边日落'), findsNothing);
    expect(binding.options['deskbridge-wallpaper-library-wide'],
        isNot(contains('海边日落')));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
