import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/mobile/widgets/dialog.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _NetworkBinding extends Fake implements RustdeskImpl {
  final writtenOptions = <String, String>{};

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';

  @override
  String mainGetCommonSync({required String key, dynamic hint}) => '{"url":""}';

  @override
  Future<String> mainGetApiServer({dynamic hint}) async => '';

  @override
  Future<String> mainTestIfValidServer(
          {required String server,
          required bool testWithProxy,
          dynamic hint}) async =>
      '';

  @override
  Future<void> mainSetOption(
      {required String key, required String value, dynamic hint}) async {
    writtenOptions[key] = value;
  }
}

void main() {
  test('the readable clipboard block fills every server field', () {
    const block = 'ID 服务器：id.example.com\n'
        '中继服务器：relay.example.com:21117\n'
        'Key：AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';
    final config = ServerConfig.decode(block);

    expect(config.idServer, 'id.example.com');
    expect(config.relayServer, 'relay.example.com:21117');
    expect(config.apiServer, '');
    expect(config.key, 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=');
    expect(config.encodeText(), block);
  });

  testWidgets('the export button copies the readable server block',
      (tester) async {
    platformFFI.setBindingForTesting(_NetworkBinding());
    String? copied;
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.pumpWidget(MaterialApp(
        navigatorKey: globalKey,
        theme: MyTheme.lightTheme,
        home: const Scaffold()));
    showServerSettingsWithValue(
        ServerConfig(
            idServer: 'id.example.com',
            relayServer: 'relay.example.com:21117',
            key: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='),
        OverlayDialogManager(),
        null,
        deskBridgeGlass: true);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Export Server Config'));
    await tester.pumpAndSettle();
    expect(copied, isNotNull);
    expect(copied, contains('ID 服务器：id.example.com'));
    expect(copied, contains('中继服务器：relay.example.com:21117'));
    expect(copied, contains('Key：AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='));
    expect(ServerConfig.decode(copied!).idServer, 'id.example.com');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('desktop relay import stays a draft until save is authorized',
      (tester) async {
    final binding = _NetworkBinding();
    platformFFI.setBindingForTesting(binding);
    final clipboard = ServerConfig(
            idServer: 'id.example.com', relayServer: 'relay.example.com')
        .encode();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      return call.method == 'Clipboard.getData' ? {'text': clipboard} : null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.pumpWidget(MaterialApp(
        navigatorKey: globalKey,
        theme: MyTheme.lightTheme,
        home: const Scaffold()));
    final manager = OverlayDialogManager();
    VoidCallback? pendingSave;
    var authorizationRequests = 0;
    showServerSettingsWithValue(ServerConfig(), manager, null,
        deskBridgeGlass: true, authorizeSave: (save) {
      authorizationRequests++;
      pendingSave = save;
    });
    await tester.pumpAndSettle();
    expect(find.byType(CustomAlertDialog), findsOneWidget);
    expect(authorizationRequests, 0);

    await tester.tap(find.byTooltip('Import server config'));
    await tester.pumpAndSettle();
    expect(find.text('id.example.com'), findsOneWidget);
    expect(find.text('relay.example.com'), findsOneWidget);
    expect(authorizationRequests, 0);
    expect(binding.writtenOptions, isEmpty);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(authorizationRequests, 1);
    expect(binding.writtenOptions, isEmpty);
    expect(find.byType(CustomAlertDialog), findsOneWidget);

    pendingSave!();
    await tester.pumpAndSettle();
    expect(
        binding.writtenOptions['custom-rendezvous-server'], 'id.example.com');
    expect(binding.writtenOptions['relay-server'], 'relay.example.com');
    expect(find.byType(CustomAlertDialog), findsNothing);
    await tester.pump(const Duration(seconds: 3));
  });
}
