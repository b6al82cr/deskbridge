@TestOn('browser')

import 'dart:js' as js;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/mobile/widgets/deskbridge_session_controls.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    js.context['getByName'] =
        js.allowInterop((String name, [String? key]) => '');
  });
  tearDown(() => js.context.deleteProperty('getByName'));

  void viewport(WidgetTester tester, Size size) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  for (final landscape in [false, true]) {
    testWidgets(
        'virtual mouse drag stays distinct from left and right clicks '
        'in ${landscape ? 'landscape' : 'portrait'}', (tester) async {
      viewport(tester, landscape ? const Size(800, 410) : const Size(390, 760));
      final moves = <Offset>[];
      final clicks = <bool>[];
      var screenTaps = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Stack(fit: StackFit.expand, children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => screenTaps++,
            ),
            DeskBridgeVirtualMouse(
              landscape: landscape,
              dockOpen: true,
              onMove: moves.add,
              onClick: clicks.add,
            ),
          ]),
        ),
      ));
      final left = find.byKey(const ValueKey('deskbridge-mouse-left'));
      final right = find.byKey(const ValueKey('deskbridge-mouse-right'));
      final initialPosition = tester.getTopLeft(left);
      expect(tester.getSize(left).width, greaterThan(60));
      await tester.drag(left, const Offset(-52, -41));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(left).dx, lessThan(initialPosition.dx));
      expect(moves, isNotEmpty);
      expect(clicks, isEmpty);
      await tester.tap(find.text('Drag mouse'));
      expect(clicks, isEmpty);
      await tester.tap(left);
      await tester.tap(right);
      expect(clicks, [false, true]);
      expect(screenTaps, 0);
      await tester.tapAt(const Offset(8, 8));
      expect(screenTaps, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('26-key, 9-key, and shortcut inputs use distinct actions',
      (tester) async {
    viewport(tester, const Size(390, 760));
    final keys = <String>[];
    final shortcuts = <String>[];
    var systemInput = 0;
    var nineKey = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(builder: (context, setState) {
          return DeskBridgeSessionKeyboard(
            nineKey: nineKey,
            onLayout: (nine) => setState(() => nineKey = nine),
            onKey: keys.add,
            onShortcut: shortcuts.add,
            onSystemKeyboard: () => systemInput++,
            onClose: () {},
          );
        }),
      ),
    ));
    await tester.tap(find.text('q'));
    expect(keys, ['q']);
    await tester.tap(find.text('9 keys'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ABC'));
    expect(keys, ['q']);
    await tester.pumpAndSettle();
    await tester.tap(find.text('b'));
    expect(keys, ['q', 'b']);
    await tester.tap(find.text('System input'));
    expect(systemInput, 1);
    await tester.tap(find.text('Shortcuts'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ctrl+C'));
    expect(shortcuts, ['Ctrl+C']);
    expect(keys, ['q', 'b']);
    expect(tester.takeException(), isNull);
  });
}
