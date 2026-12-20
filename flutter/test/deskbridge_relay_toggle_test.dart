import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/widgets/deskbridge_relay_toggle.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _RelayBinding extends Fake implements RustdeskImpl {
  final Map<String, String> options = {};

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';

  @override
  Future<String> mainGetOption({required String key, dynamic hint}) async =>
      options[key] ?? '';

  @override
  Future<void> mainSetOption(
      {required String key, required String value, dynamic hint}) async {
    options[key] = value;
  }
}

void main() {
  testWidgets('relay selection survives rebuilding the connection page',
      (tester) async {
    final bridge = _RelayBinding();
    platformFFI.setBindingForTesting(bridge);
    const view = MaterialApp(home: Scaffold(body: DeskBridgeRelayToggle()));
    final control = find.byType(Switch);
    await tester.pumpWidget(view);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(control).value, isFalse);

    await tester.tap(control);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(view);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(control).value, isTrue);

    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(control).value, isFalse);
    expect(bridge.options['deskbridge-relay-only'], '');
  });
}
