import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/common/widgets/deskbridge_directory.dart';
import 'package:flutter_hbb/common/deskbridge_appearance.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _PreferenceBinding extends Fake implements RustdeskImpl {
  @override
  String translate(
          {required String locale, required String name, dynamic hint}) =>
      name;

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';
}

void main() {
  setUpAll(() => platformFFI.setBindingForTesting(_PreferenceBinding()));

  final peer = Peer.fromJson(
      {'id': '312654987', 'alias': 'Work laptop', 'platform': 'Windows'});

  testWidgets('the compact online card puts transfer before Connect',
      (tester) async {
    var connected = 0;
    var transferred = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Center(
                child: SizedBox(
      width: 292,
      child: DeskBridgeMobileDeviceCard(
        peer: peer,
        cover: const ColoredBox(color: Colors.blue),
        onRename: () {},
        onWallpaper: () {},
        onConnect: () => connected++,
        onTransfer: () => transferred++,
      ),
    )))));
    final connect = find.text('Connect');
    final transfer = find.byIcon(Icons.swap_horiz_rounded);
    expect(
        tester.getCenter(transfer).dx, lessThan(tester.getCenter(connect).dx));
    await tester.tap(transfer);
    expect((transferred, connected), (1, 0));
    await tester.tap(connect);
    expect((transferred, connected), (1, 1));
  });

  testWidgets('clicking a device name edits it without a pencil affordance',
      (tester) async {
    var renamed = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Center(
                child: SizedBox(
      width: 340,
      child: DeskBridgeMobileDeviceCard(
        peer: peer,
        cover: const ColoredBox(color: Colors.blue),
        onRename: () => renamed++,
        onWallpaper: () {},
      ),
    )))));
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    final badge = tester
        .widget<DeskBridgeDeviceCover>(find.byType(DeskBridgeDeviceCover));
    expect(badge.platform, 'Windows');
    expect(badge.width, 16);
    await tester.tap(find.text('Work laptop'));
    expect(renamed, 1);
  });

  testWidgets('desktop card chevron and right click expose separate actions',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 400,
            child: DeskBridgeMobileDeviceCard(
              peer: peer,
              cover: const ColoredBox(color: Colors.blue),
              desktopPresentation: true,
              onRename: () {},
              onWallpaper: () {},
              onConnect: () {},
              onRemove: () {},
            ),
          ),
        ),
      ),
    ));
    final chevron = find.byTooltip('More connection options');
    await tester.tap(chevron);
    await tester.pumpAndSettle();
    expect(find.text('View camera'), findsNothing);
    expect(find.text('Request approval'), findsOneWidget);
    expect(find.text('Remove device'), findsNothing);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Work laptop'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(find.text('Remove device'), findsOneWidget);
    expect(find.text('Change card wallpaper'), findsOneWidget);
  });

  testWidgets('recent device cover ignores per-device wallpaper selection',
      (tester) async {
    final customized = Peer.fromJson({
      'id': '312654987',
      'alias': 'Work laptop',
      'platform': 'Windows',
    });
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: deskBridgeRecentDeviceCover(customized))));
    final cover = tester
        .widget<DeskBridgeDeviceCover>(find.byType(DeskBridgeDeviceCover));
    expect(cover.wallpaper, isEmpty);
    expect(cover.platform, 'Windows');
  });

  testWidgets(
      'device groups can collapse without duplicating presence on cards',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DeskBridgeDeviceGroup(
      title: 'Offline devices',
      emptyLabel: 'No offline devices',
      peers: [peer],
      cardBuilder: (value) => DeskBridgeMobileDeviceCard(
        peer: value,
        cover: const ColoredBox(color: Colors.blue),
        onRename: () {},
        onWallpaper: () {},
      ),
    ))));
    expect(find.text('Work laptop'), findsOneWidget);
    expect(find.text('Connect'), findsNothing);
    expect(find.text('Offline devices'), findsOneWidget);
    await tester.tap(find.text('Offline devices'));
    await tester.pump();
    expect(find.text('Work laptop'), findsNothing);
    await tester.tap(find.text('Offline devices'));
    await tester.pump();
    expect(find.text('Work laptop'), findsOneWidget);
  });
}
