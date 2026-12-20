import 'package:flutter/material.dart';
import 'package:flutter_hbb/desktop/widgets/deskbridge_preferences.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _PreferencesBinding extends Fake implements RustdeskImpl {
  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';
}

void main() {
  setUpAll(() => platformFFI.setBindingForTesting(_PreferencesBinding()));

  testWidgets('desktop settings keep an adjacent category list at 730px',
      (tester) async {
    const categories = [
      DeskBridgePreferenceCategory(
          title: 'Appearance',
          description: 'Theme and wallpaper',
          icon: Icons.wallpaper_outlined),
      DeskBridgePreferenceCategory(
          title: 'Security',
          description: 'Connection approval and permissions',
          icon: Icons.shield_outlined),
    ];
    var selected = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 730,
            height: 560,
            child: StatefulBuilder(builder: (context, setState) {
              return DeskBridgePreferences(
                categories: categories,
                selectedIndex: selected,
                onSelected: (index) => setState(() => selected = index),
                detail: Center(
                    child: Text(selected == 0
                        ? 'Theme controls'
                        : 'Permission controls')),
              );
            }),
          )),
    )));
    expect(find.text('Settings'), findsNothing);
    await tester.tap(find.text('Security'));
    await tester.pumpAndSettle();
    expect(find.text('Theme and wallpaper'), findsNothing);
    expect(find.text('Connection approval and permissions'), findsOneWidget);
    expect(tester.getCenter(find.text('Appearance')).dx,
        lessThan(tester.getCenter(find.text('Permission controls')).dx));
    expect(find.byType(ChoiceChip), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
