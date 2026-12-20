import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common/widgets/deskbridge_connection_menu.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _MenuBinding extends Fake implements RustdeskImpl {
  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';
}

void main() {
  setUpAll(() => platformFFI.setBindingForTesting(_MenuBinding()));

  testWidgets('dark connection and approval menus share glass and dismiss',
      (tester) async {
    final selections = <(DeskBridgeConnectionMode, bool)>[];
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: Center(
          child: DeskBridgeConnectionMenu(
            onConnect: (mode, {required requestApproval}) =>
                selections.add((mode, requestApproval)),
          ),
        ),
      ),
    ));

    final toggle = find.byTooltip('More connection options');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsOneWidget);
    final approval = find.text('Request approval');
    await tester.tap(approval);
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsNWidgets(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsNothing);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(approval);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(selections, [(DeskBridgeConnectionMode.desktop, true)]);
    expect(find.byType(BackdropFilter), findsNothing);
  });
}
