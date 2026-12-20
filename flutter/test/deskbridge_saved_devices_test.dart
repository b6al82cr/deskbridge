import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/widgets/deskbridge_directory.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/deskbridge_saved_devices.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class _DirectoryBinding extends Fake implements RustdeskImpl {
  var favorites = <String>[];
  final options = <String, String>{};
  final queries = <List<String>>[];

  @override
  String translate(
          {required String locale, required String name, dynamic hint}) =>
      name;

  @override
  Future<List<String>> mainGetFav({dynamic hint}) async => [...favorites];

  @override
  Future<void> mainStoreFav({required List<String> favs, dynamic hint}) async {
    favorites = [...favs];
  }

  @override
  String mainGetLocalOption({required String key, dynamic hint}) =>
      options[key] ?? '';

  @override
  String mainGetOptionSync({required String key, dynamic hint}) => '';

  @override
  Future<void> mainSetLocalOption(
      {required String key, required String value, dynamic hint}) async {
    options[key] = value;
  }

  @override
  Future<void> mainLoadFavPeers({dynamic hint}) async {}

  @override
  Future<void> queryOnlines({required List<String> ids, dynamic hint}) async {
    queries.add([...ids]);
  }
}

void main() {
  late _DirectoryBinding binding;

  setUp(() {
    binding = _DirectoryBinding();
    platformFFI.setBindingForTesting(binding);
  });

  test('a saved device exists before any connection and survives a new model',
      () async {
    final recent = Peers(
        name: 'recent-test',
        loadEvent: 'recent-test-event',
        getInitPeers: () => RxList([
              Peer.fromJson({
                'id': '123456789',
                'platform': 'Windows',
                'hostname': 'TEST-PC'
              }),
              Peer.fromJson({'id': '987654321'}),
            ]));
    addTearDown(recent.dispose);
    final first = DeskBridgeSavedDevices.withTestSources([recent]);
    await first.save('555 444 333', ' New PC ');
    expect(binding.favorites, ['555444333']);
    expect(recent.peers.map((peer) => peer.id), ['123456789', '987654321']);
    expect(first.devices.single.peer.alias, 'New PC');
    first.dispose();

    final reopened = DeskBridgeSavedDevices.withTestSources([recent])..start();
    addTearDown(reopened.dispose);
    await reopened.refresh();
    expect(reopened.devices.single.peer.alias, 'New PC');
    await reopened.save('123 456 789', 'Office');
    final office = reopened.devices.last.peer;
    expect((office.alias, office.platform, office.hostname),
        ('Office', 'Windows', 'TEST-PC'));
    await reopened.remove(office.id);
    expect(binding.favorites, ['555444333']);
    expect(recent.peers.map((peer) => peer.id), ['123456789', '987654321']);
    expect(reopened.devices.single.peer.id, '555444333');
  });

  test('only IDs at the current server receive online and offline state',
      () async {
    final model = DeskBridgeSavedDevices.withTestSources([])..start();
    addTearDown(model.dispose);
    await model.save('555 444 333', 'Desktop');
    await model.save('192.168.1.100:21118', 'LAN');
    await model.save('444555333@other.example', 'Other');
    expect(binding.queries.last, ['555444333']);
    expect(model.devices.map((device) => device.presence),
        everyElement(DeskBridgePresence.unknown));
    model.applyPresenceForTesting(
        {'onlines': '555444333,192.168.1.100:21118,444555333'});
    expect(model.devices.map((device) => device.presence), [
      DeskBridgePresence.online,
      DeskBridgePresence.unknown,
      DeskBridgePresence.unknown
    ]);
    model.applyPresenceForTesting({'offlines': '555444333'});
    expect(model.devices.first.presence, DeskBridgePresence.offline);
  });

  testWidgets('add, categorize, rename and remove through My devices',
      (tester) async {
    final model = DeskBridgeSavedDevices.withTestSources([])..start();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
      child: DeskBridgeSavedDirectory(model: model),
    ))));
    await tester.tap(find.text('Add device'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '123 456 789');
    await tester.enterText(find.byType(TextFormField).last, 'Work PC');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(binding.favorites, ['123456789']);
    expect(model.devices.single.presence, DeskBridgePresence.unknown);
    expect(find.text('Work PC'), findsOneWidget);
    expect(find.text('Status unknown'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget);

    model.applyPresenceForTesting({'onlines': '123456789'});
    await tester.pumpAndSettle();
    expect(find.text('Status unknown'), findsNothing);
    final transfer = find.byIcon(Icons.swap_horiz_rounded);
    expect(transfer, findsOneWidget);
    expect(tester.getCenter(transfer).dx,
        lessThan(tester.getCenter(find.text('Connect')).dx));
    model.applyPresenceForTesting({'offlines': '123456789'});
    await tester.pumpAndSettle();
    expect(find.text('Connect'), findsNothing);
    expect(find.text('Work PC'), findsOneWidget);

    await tester.tap(find.text('Work PC'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'Home PC');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Home PC'), findsOneWidget);
    await tester.tap(find.byTooltip('Device actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove device'));
    await tester.pumpAndSettle();
    expect(find.text('Remove device?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(binding.favorites, ['123456789']);
    await tester.tap(find.byTooltip('Device actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove device'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(binding.favorites, isEmpty);
    expect(find.text('Home PC'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    model.dispose();
  });

  testWidgets('secondary click on a device opens its card wallpaper chooser',
      (tester) async {
    const wallpaperKey = 'deskbridge-peer-wall-123456789';
    final model = DeskBridgeSavedDevices.withTestSources([]);
    addTearDown(model.dispose);
    await model.save('123456789', 'Work PC');
    await model.save('222333444', 'Other PC');
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
      child: DeskBridgeSavedDirectory(model: model, desktop: true),
    ))));

    Future<void> open() async {
      final click = await tester.startGesture(
          tester.getCenter(find.text('Work PC').first),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton);
      await click.up();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change card wallpaper'));
      await tester.pumpAndSettle();
    }

    await open();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Wallpaper presets'), findsOneWidget);
    expect(find.text('Import wallpaper'), findsOneWidget);
    await tester.tap(find.text('Snowy dusk'));
    await tester.pumpAndSettle();
    expect(binding.options[wallpaperKey], 'pc1');
    expect(binding.options['deskbridge-peer-wall-222333444'], isNull);
    await open();
    await tester.tap(find.text('Restore automatic cover'));
    await tester.pumpAndSettle();
    expect(binding.options[wallpaperKey], '');
  });
}
