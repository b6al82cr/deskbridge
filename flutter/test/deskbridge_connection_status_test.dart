import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/connection_page.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/multi_window_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class _UnregisteredBridge extends Fake implements RustdeskImpl {
  @override
  String mainGetPeerOptionSync(
          {required String id, required String key, dynamic hint}) =>
      '';

  @override
  String mainGetAppNameSync({dynamic hint}) => 'DeskBridge';
  @override
  Future<String> mainGetConnectStatus({dynamic hint}) async =>
      '{"status_num":-1,"video_conn_count":0}';

  @override
  Future<bool> mainIsUsingPublicServer({dynamic hint}) async => false;

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';
}

void main() {
  testWidgets(
      'outgoing remote video marks the home ready without local registration',
      (tester) async {
    platformFFI.setBindingForTesting(_UnregisteredBridge());
    Get.put(false.obs, tag: 'stop-service');
    final messenger = tester.binding.defaultBinaryMessenger;
    const windows = MethodChannel('mixin.one/flutter_multi_window');
    const events = MethodChannel('mixin.one/flutter_multi_window_channel');
    var live = false;
    messenger.setMockMethodCallHandler(
        windows, (call) async => call.method == 'createWindow' ? 17 : null);
    messenger.setMockMethodCallHandler(
        events,
        (call) async =>
            call.method == kWindowHasLiveDesktop &&
            (call.arguments as Map)['targetWindowId'] == 17 &&
            live);
    addTearDown(() {
      rustDeskWinManager.clearWindowType(WindowType.RemoteDesktop);
      messenger.setMockMethodCallHandler(windows, null);
      messenger.setMockMethodCallHandler(events, null);
      Get.delete<RxBool>(tag: 'stop-service');
    });
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: OnlineStatusWidget(compact: true)),
    ));
    await tester.pump();
    expect(find.text('Can start a connection'), findsOneWidget);
    expect(find.byTooltip('Incoming access is unavailable'), findsOneWidget);

    await rustDeskWinManager.newRemoteDesktop('123456789');
    await rustDeskWinManager.unregisterActiveWindow(17);
    live = true;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('Ready'), findsOneWidget);
    expect(
        find.byTooltip(
            'Remote session active · Incoming access is unavailable'),
        findsOneWidget);

    live = false;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('Can start a connection'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
