import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show SessionID, isTest;
import 'package:flutter_hbb/common/shared_state.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/deskbridge_session_more.dart';
import 'package:flutter_hbb/generated_bridge.dart' show RustdeskImpl;
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _DisplayBridge extends Fake implements RustdeskImpl {
  final List<String> qualitySelections = [];
  final List<int> customQuality = [];
  final List<int> customFps = [];
  final List<String> codecCalls = [];
  final List<(int, int, int)> resolutionRequests = [];
  String quality = kRemoteImageQualityBalanced;
  String codec = 'auto';
  bool usesPublicServer = false;

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  bool isDisableAb({dynamic hint}) => false;

  @override
  bool isDisableAccount({dynamic hint}) => false;

  @override
  bool isDisableGroupPanel({dynamic hint}) => false;

  @override
  String getLocalFlutterOption({required String k, dynamic hint}) => '';

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';

  @override
  String mainGetMainDisplay({dynamic hint}) => '{"w":1920,"h":1080}';

  @override
  bool mainCurrentIsWayland({dynamic hint}) => false;

  @override
  Future<bool> mainIsUsingPublicServer({dynamic hint}) async =>
      usesPublicServer;

  @override
  int versionToNumber({required String v, dynamic hint}) {
    return v.split('.').fold(0, (n, part) => n * 1000 + int.parse(part));
  }

  @override
  Future<String?> sessionGetViewStyle(
          {required SessionID sessionId, dynamic hint}) async =>
      kRemoteViewStyleAdaptive;

  @override
  bool sessionGetToggleOptionSync(
          {required SessionID sessionId, required String arg, dynamic hint}) =>
      false;

  @override
  Future<String?> sessionGetImageQuality(
          {required SessionID sessionId, dynamic hint}) async =>
      quality;

  @override
  Future<void> sessionSetImageQuality(
      {required SessionID sessionId,
      required String value,
      dynamic hint}) async {
    quality = value;
    qualitySelections.add(value);
  }

  @override
  Future<Int32List?> sessionGetCustomImageQuality(
          {required SessionID sessionId, dynamic hint}) async =>
      Int32List.fromList([65]);

  @override
  Future<void> sessionSetCustomImageQuality(
      {required SessionID sessionId, required int value, dynamic hint}) async {
    customQuality.add(value);
  }

  @override
  Future<void> sessionSetCustomFps(
      {required SessionID sessionId, required int fps, dynamic hint}) async {
    customFps.add(fps);
  }

  @override
  Future<String?> sessionGetOption(
      {required SessionID sessionId, required String arg, dynamic hint}) async {
    return switch (arg) {
      kOptionCodecPreference => codec,
      'custom-fps' => '45',
      _ => null,
    };
  }

  @override
  Future<String> sessionAlternativeCodecs(
          {required SessionID sessionId, dynamic hint}) async =>
      '{"vp8":true,"av1":false,"h264":true,"h265":true}';

  @override
  Future<void> sessionPeerOption(
      {required SessionID sessionId,
      required String name,
      required String value,
      dynamic hint}) async {
    codec = value;
    codecCalls.add('$name=$value');
  }

  @override
  Future<void> sessionChangePreferCodec(
      {required SessionID sessionId, dynamic hint}) async {
    codecCalls.add('renegotiate');
  }

  @override
  Future<void> sessionChangeResolution(
      {required SessionID sessionId,
      required int display,
      required int width,
      required int height,
      dynamic hint}) async {
    resolutionRequests.add((display, width, height));
  }
}

Future<FFI> _mountDisplayPanel(
    WidgetTester tester, _DisplayBridge bridge) async {
  isTest = true;
  platformFFI.setBindingForTesting(bridge);
  const peerId = 'deskbridge-display-settings';
  initSharedStates(peerId);
  addTearDown(() => removeSharedStates(peerId));
  final ffi = FFI(null)..id = peerId;
  final pi = ffi.ffiModel.pi;
  pi
    ..platform = kPeerPlatformWindows
    ..version = '1.4.0'
    ..currentDisplay = 1
    ..displays.addAll([
      Display()
        ..width = 1920
        ..height = 1080,
      Display()
        ..width = 2560
        ..height = 1440
        ..originalWidth = 2560
        ..originalHeight = 1440,
    ])
    ..setDisplayResolutions(1, [
      Resolution(2560, 1440),
      Resolution(1920, 1080),
      Resolution(1280, 960),
    ]);
  pi.displaysCount.value = 2;
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 382,
          height: 450,
          child: ChangeNotifierProvider.value(
            value: ffi.ffiModel,
            child: DeskBridgeSessionMore(
              id: peerId,
              ffi: ffi,
              fullscreen: false,
              onFullscreen: (_) {},
              onDisconnect: () {},
              onClose: () {},
              onKeyboard: () {},
            ),
          ),
        ),
      ),
    ),
  ));
  await _tapVisible(tester, 'Display and quality');
  return ffi;
}

Future<void> _tapVisible(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _goBackToDisplay(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Back to display and quality'));
  await tester.pumpAndSettle();
}

void main() {
  test('a monitor switch does not reuse another monitor’s resolutions', () {
    final peer = PeerInfo()..setDisplayResolutions(0, [Resolution(1920, 1080)]);
    expect(peer.resolutions.single.width, 1920);
    peer.currentDisplay = 1;
    expect(peer.resolutions, isEmpty);
    peer.setDisplayResolutions(0, [Resolution(2560, 1440)]);
    expect(peer.resolutions, isEmpty);
    peer.setDisplayResolutions(1, [Resolution(1280, 720)]);
    expect(peer.resolutions.single.width, 1280);
  });
  testWidgets('quality presets and custom settings write the session options',
      (tester) async {
    final bridge = _DisplayBridge();
    await _mountDisplayPanel(tester, bridge);

    await _tapVisible(tester, 'High');
    await _tapVisible(tester, 'Fast');
    await _tapVisible(tester, 'Balanced');
    expect(bridge.qualitySelections, [
      kRemoteImageQualityBest,
      kRemoteImageQualityLow,
      kRemoteImageQualityBalanced,
    ]);

    await _tapVisible(tester, 'Custom');
    expect(find.text('Custom image quality'), findsOneWidget);
    expect(tester.widgetList<Slider>(find.byType(Slider)).map((s) => s.value),
        [65.0, 45.0]);
    expect(bridge.quality, kRemoteImageQualityBalanced);
    await _tapVisible(tester, 'Apply');
    expect(bridge.quality, kRemoteImageQualityCustom);
    expect(bridge.customQuality, [65]);
    expect(bridge.customFps, [45]);
    expect(find.text('Display and quality'), findsOneWidget);
    expect(find.byType(SubmenuButton), findsNothing);
  });

  testWidgets('a public relay keeps the legacy quality and FPS limits',
      (tester) async {
    final bridge = _DisplayBridge()..usesPublicServer = true;
    await _mountDisplayPanel(tester, bridge);
    await _tapVisible(tester, 'Custom');
    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.max, kMaxQuality);
    expect(find.text('Frame rate'), findsNothing);
    expect(find.text('Extended bitrate range'), findsNothing);
    slider.onChanged!(80);
    await tester.pumpAndSettle();
    await _tapVisible(tester, 'Apply');
    expect(bridge.customQuality, [80]);
    expect(bridge.customFps, isEmpty);
  });

  testWidgets('preset estimates reflect the remote size and active codec',
      (tester) async {
    final ffi = await _mountDisplayPanel(tester, _DisplayBridge());
    expect(find.text('≈ 4.5 Mbps'), findsOneWidget);
    expect(find.text('≈ 2.0 Mbps'), findsOneWidget);
    expect(find.text('≈ 1.5 Mbps'), findsOneWidget);
    expect(
      find.text('2560 × 1440 · VP9 estimate. Actual bitrate varies.'),
      findsOneWidget,
    );

    ffi.qualityMonitorModel.updateQualityStatus({'codec_format': 'H265'});
    await tester.pump();
    expect(find.text('≈ 5.1 Mbps'), findsOneWidget);
    expect(find.text('≈ 3.0 Mbps'), findsOneWidget);
    expect(find.textContaining('H.265 estimate'), findsOneWidget);
  });

  testWidgets('codec choice respects capabilities and auto renegotiates',
      (tester) async {
    final bridge = _DisplayBridge();
    await _mountDisplayPanel(tester, bridge);
    await _tapVisible(tester, 'Codec');
    for (final name in ['Automatic', 'VP8', 'VP9', 'AV1', 'H.264', 'H.265']) {
      expect(find.text(name), findsOneWidget);
    }
    await _tapVisible(tester, 'AV1');
    expect(bridge.codecCalls, isEmpty);
    await _tapVisible(tester, 'H.265');
    expect(bridge.codecCalls, ['$kOptionCodecPreference=h265', 'renegotiate']);
    if (find.text('Automatic').evaluate().isEmpty) {
      await _tapVisible(tester, 'Codec');
    }
    await _tapVisible(tester, 'Automatic');
    expect(bridge.codecCalls, [
      '$kOptionCodecPreference=h265',
      'renegotiate',
      '$kOptionCodecPreference=auto',
      'renegotiate',
    ]);
  });

  testWidgets('resolution page sends a mode reported by the current monitor',
      (tester) async {
    final bridge = _DisplayBridge();
    await _mountDisplayPanel(tester, bridge);
    await _tapVisible(tester, 'Resolution');
    expect(find.text('1280 × 960'), findsOneWidget);
    expect(find.text('3840 × 2160'), findsNothing);
    await _goBackToDisplay(tester);
    expect(find.text('Image quality'), findsOneWidget);
    await _tapVisible(tester, 'Resolution');
    await _tapVisible(tester, '1920 × 1080');
    expect(bridge.resolutionRequests, [(1, 1920, 1080)]);
  });
}
