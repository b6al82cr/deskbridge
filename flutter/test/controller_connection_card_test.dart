import 'package:flutter/material.dart';
import 'package:flutter_hbb/mobile/widgets/controller_connection_card.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('connection action remains usable in a narrow window',
      (tester) async {
    var attempts = 0;

    Future<void> pumpCard({required bool hasDeviceId}) async {
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(useMaterial3: false),
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(
              textScaler: TextScaler.linear(2),
              highContrast: true,
            ),
            child: SizedBox(
              width: 280,
              child: ControllerConnectionCard(
                title: 'Connect to a computer',
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: ControllerConnectButton(
                    label: 'Connect',
                    onPressed: hasDeviceId ? () => attempts++ : null,
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
    }

    await pumpCard(hasDeviceId: false);
    final connect = find.byTooltip('Connect');
    expect(find.text('Connect to a computer'), findsOneWidget);
    final action =
        find.widgetWithIcon(FilledButton, Icons.arrow_forward_rounded);
    final area = tester.getRect(action);
    expect(area.size, const Size(48, 48));
    await tester.tapAt(area.topCenter + const Offset(0, 6));
    expect(attempts, 0);

    await pumpCard(hasDeviceId: true);
    expect(connect, findsOneWidget);
    expect(tester.getSemantics(action).label, 'Connect');
    await tester.tapAt(tester.getRect(action).topCenter + const Offset(0, 6));
    expect(attempts, 1);
    expect(tester.takeException(), isNull);
  });
}
