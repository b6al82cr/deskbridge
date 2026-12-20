import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/shared_state.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/deskbridge_privacy_wallpaper.dart';
import 'package:flutter_hbb/desktop/widgets/deskbridge_session_more.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

const _peerId = 'deskbridge-safety-test';
const _privacy = kPrivacyModeImplExcludeFromCapture;
const _clipboard = 'disable-clipboard';
const _lock = 'lock-after-session-end';

class _SafetyBridge extends Fake implements RustdeskImpl {
  bool fileClipboard = true;
  final options = <String, bool>{};
  final requests = <String>[];
  final privacyRequests = <(String, bool)>[];
  final wallpaperRequests = <(String, Uint8List)>[];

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
  int versionToNumber({required String v, dynamic hint}) =>
      v.split('.').fold(0, (n, part) => n * 1000 + int.parse(part));

  @override
  bool sessionGetToggleOptionSync(
          {required SessionID sessionId, required String arg, dynamic hint}) =>
      options[arg] ?? false;

  @override
  Future<void> sessionToggleOption(
      {required SessionID sessionId,
      required String value,
      dynamic hint}) async {
    requests.add(value);
    options[value] = !(options[value] ?? false);
  }

  @override
  bool mainHasFileClipboard({dynamic hint}) => fileClipboard;

  @override
  Future<void> sessionTogglePrivacyMode({
    required SessionID sessionId,
    required String implKey,
    required bool on,
    dynamic hint,
  }) async {
    privacyRequests.add((implKey, on));
  }

  @override
  Future<void> sessionSendPrivacyWallpaper({
    required SessionID sessionId,
    required Uint8List wallpaper,
    required String requestId,
    dynamic hint,
  }) async {
    wallpaperRequests.add((requestId, wallpaper));
  }
}

Future<FFI> _mount(WidgetTester tester, _SafetyBridge bridge,
    {String host = kPeerPlatformWindows,
    bool privacy = true,
    bool wallpaper = false,
    String section = 'Safety and permissions',
    Map<String, bool> permissions = const {}}) async {
  isTest = true;
  platformFFI.setBindingForTesting(bridge);
  initSharedStates(_peerId);
  addTearDown(() => removeSharedStates(_peerId));
  final ffi = FFI(null)..id = _peerId;
  final model = ffi.ffiModel;
  model.permissions.addAll(permissions);
  model.pi
    ..platform = host
    ..version = '1.5.3'
    ..platformAdditions = {
      kPlatformAdditionsHasFileClipboard: true,
      if (wallpaper) 'supported_privacy_wallpaper': true,
      if (wallpaper) 'supported_privacy_wallpaper_ack': true,
      kPlatformAdditionsSupportedPrivacyModeImpl: [
        if (privacy) [_privacy, 'Privacy mode'],
      ],
    };
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 382,
          height: 500,
          child: ChangeNotifierProvider.value(
            value: model,
            child: DeskBridgeSessionMore(
              id: _peerId,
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
  await _tap(tester, section);
  return ffi;
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

SwitchListTile _switch(WidgetTester tester, String label) => tester.widget(
    find.ancestor(of: find.text(label), matching: find.byType(SwitchListTile)));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('privacy wallpaper emits a PNG accepted by the overlay', () async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(Colors.green, BlendMode.src);
    final picture = recorder.endRecording();
    final source = await picture.toImage(4, 4);
    picture.dispose();
    final png = (await source.toByteData(format: ui.ImageByteFormat.png))!;
    source.dispose();
    final normalized = await renderDeskBridgePrivacyImage(
        png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
    expect(normalized.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
    final header = normalized.buffer.asByteData(normalized.offsetInBytes);
    expect(header.getUint32(16), 1280);
    expect(header.getUint32(20), 720);
    expect(header.getUint8(24), 8);
    expect(header.getUint8(25), anyOf(2, 6));
    expect(normalized.length, lessThanOrEqualTo(5 * 1024 * 1024));
  });

  testWidgets('connection and tools no longer list chat', (tester) async {
    final bridge = _SafetyBridge();
    await _mount(tester, bridge, section: 'Connection and tools');
    expect(find.text('Connection and tools'), findsOneWidget);
    expect(find.text('File transfer'), findsOneWidget);
    expect(find.text('Chat'), findsNothing);
    expect(find.text('聊天'), findsNothing);
  });

  testWidgets('windows safety menu offers auto unlock', (tester) async {
    final bridge = _SafetyBridge();
    await _mount(tester, bridge);
    expect(find.text('Auto unlock remote computer'), findsOneWidget);
  });

  testWidgets('macOS safety menu shows windows-only auto unlock disabled',
      (tester) async {
    final bridge = _SafetyBridge();
    await _mount(tester, bridge, host: kPeerPlatformMacOS);
    expect(find.text('Auto unlock remote computer'), findsOneWidget);
    expect(
        find.text('Only supported on Windows remote devices'), findsOneWidget);
  });

  testWidgets('privacy toggle waits for the host to confirm the real state',
      (tester) async {
    final bridge = _SafetyBridge();
    await _mount(tester, bridge);
    await _tap(tester, 'Privacy mode');
    expect(bridge.privacyRequests, [(_privacy, true)]);
    expect(_switch(tester, 'Privacy mode').value, isFalse);
    PrivacyModeState.find(_peerId).value = _privacy;
    await tester.pumpAndSettle();
    expect(_switch(tester, 'Privacy mode').value, isTrue);
    await _tap(tester, 'Privacy mode');
    expect(bridge.privacyRequests, [(_privacy, true), (_privacy, false)]);
    await _tap(tester, 'Privacy wallpaper');
    expect(find.text('Black'), findsOneWidget);
    expect(find.text('Upgrade the remote DeskBridge'), findsOneWidget);
    await tester.tap(find.byTooltip('Back to Safety and permissions'));
    await tester.pumpAndSettle();
    expect(_switch(tester, 'Privacy mode').value, isTrue);
  });

  testWidgets('macOS hosts show the wallpaper entry as system black only',
      (tester) async {
    final bridge = _SafetyBridge();
    await _mount(tester, bridge, host: kPeerPlatformMacOS);
    expect(_switch(tester, 'Privacy mode').onChanged, isNotNull);
    await _tap(tester, 'Privacy wallpaper');
    expect(find.text('Available for Windows hosts'), findsOneWidget);
    expect(find.textContaining('uses a system black screen'), findsOneWidget);
    final tile = tester.widget<ListTile>(find.ancestor(
        of: find.text('Custom wallpaper'), matching: find.byType(ListTile)));
    expect(tile.onTap, isNull);
    expect(bridge.wallpaperRequests, isEmpty);
  });

  testWidgets('Windows wallpaper reset waits for a matching host reply',
      (tester) async {
    final bridge = _SafetyBridge();
    final ffi = await _mount(tester, bridge, wallpaper: true);
    await _tap(tester, 'Privacy wallpaper');
    final reset = find.text('Restore default black');
    await tester.tap(reset);
    await tester.pump();
    final (requestId, payload) = bridge.wallpaperRequests.single;
    expect(payload, isEmpty);
    expect(find.textContaining('Black restored.'), findsNothing);
    final handle = ffi.ffiModel.startEventListener(ffi.sessionId, _peerId);
    await handle({
      'name': 'deskbridge_privacy_wallpaper',
      'request_id': 'unrelated-request',
      'status': 'reset',
    });
    await tester.pump();
    expect(find.textContaining('Black restored.'), findsNothing);
    await handle({
      'name': 'deskbridge_privacy_wallpaper',
      'request_id': requestId,
      'status': 'reset',
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('Black restored.'), findsOneWidget);
  });

  testWidgets('remote privacy permission and capability are respected',
      (tester) async {
    final bridge = _SafetyBridge();
    await _mount(tester, bridge, permissions: {'privacy_mode': false});
    expect(_switch(tester, 'Privacy mode').onChanged, isNull);
    expect(bridge.privacyRequests, isEmpty);
  });

  testWidgets('clipboard off disables both channels, lock uses the host option',
      (tester) async {
    final bridge = _SafetyBridge();
    await _mount(tester, bridge);
    expect(_switch(tester, 'Allow clipboard sharing').value, isTrue);
    await _tap(tester, 'Include files in clipboard sharing');
    expect(bridge.options[kOptionEnableFileCopyPaste], isTrue);
    await _tap(tester, 'Allow clipboard sharing');
    expect(bridge.options[kOptionEnableFileCopyPaste], isFalse);
    expect(bridge.options[_clipboard], isTrue);
    expect(_switch(tester, 'Allow clipboard sharing').value, isFalse);
    await _tap(tester, 'Allow clipboard sharing');
    expect(bridge.options[_clipboard], isFalse);
    expect(bridge.options[kOptionEnableFileCopyPaste], isTrue);
    await _tap(tester, 'Lock remote computer when the session ends');
    expect(bridge.options[_lock], isTrue);
  });

  testWidgets('unsupported hosts cannot enable file clipboard or lock screen',
      (tester) async {
    final bridge = _SafetyBridge()..fileClipboard = false;
    await _mount(tester, bridge, host: kPeerPlatformAndroid, privacy: false);
    expect(_switch(tester, 'Privacy mode').onChanged, isNull);
    expect(
        _switch(tester, 'Lock remote computer when the session ends').onChanged,
        isNull);
    expect(find.text('Include files in clipboard sharing'), findsNothing);
    await _tap(tester, 'Allow clipboard sharing');
    await _tap(tester, 'Allow clipboard sharing');
    expect(bridge.requests, [_clipboard, _clipboard]);
  });
}
