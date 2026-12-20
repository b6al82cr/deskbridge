import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/desktop/widgets/deskbridge_desktop_wallpaper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  testWidgets('desktop glass draws the wallpaper from desktop coordinates',
      (tester) async {
    const host = MethodChannel('org.rustdesk.rustdesk/host');
    final messenger = tester.binding.defaultBinaryMessenger;
    final wallpaper = File('assets/deskbridge/pc1.webp').absolute.path;
    var origin = 100;
    messenger.setMockMethodCallHandler(
        host,
        (_) async => {
              'client': [origin, 100, origin + 600, 500],
              'span': [0, 0, 1920, 1080],
              'color': 0x324231,
              'position': 4,
              'monitors': [
                {
                  'area': [0, 0, 1920, 1080],
                  'path': wallpaper
                },
              ],
            });
    addTearDown(() => messenger.setMockMethodCallHandler(host, null));
    await tester.pumpWidget(const MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 600,
          height: 400,
          child: DeskBridgeDesktopWallpaper(fallback: Text('fallback')),
        ),
      ),
    ));
    await tester.pump();
    final translated =
        find.ancestor(of: find.byType(Image), matching: find.byType(Transform));
    expect(tester.widget<Transform>(translated).transform.storage[12], -100);
    expect(find.text('fallback'), findsNothing);

    origin = 250;
    for (final listener in windowManager.listeners) {
      listener.onWindowMove();
    }
    await tester.pump(const Duration(milliseconds: 28));
    await tester.pump();
    expect(tester.widget<Transform>(translated).transform.storage[12], -250);
    expect(tester.takeException(), isNull);
  });
}
