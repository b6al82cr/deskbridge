import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/desktop/widgets/deskbridge_local_access.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:window_manager/window_manager.dart';

class _AccessBridge extends Fake implements RustdeskImpl {
  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';

  @override
  String translate({
    required String name,
    required String locale,
    dynamic hint,
  }) =>
      name;
}

void main() {
  testWidgets('temporary password is only visible on request', (tester) async {
    platformFFI.setBindingForTesting(_AccessBridge());
    final id = TextEditingController(text: '123 456 789');
    final password = TextEditingController(text: 'demo-01');
    final refresh = Completer<void>();
    var editCount = 0;
    var refreshCount = 0;
    addTearDown(id.dispose);
    addTearDown(password.dispose);

    Future<void> mount(
            {required bool useTemporaryPassword,
            double width = 480,
            bool canEdit = true}) =>
        tester.pumpWidget(MaterialApp(
            home: Scaffold(
                body: Center(
                    child: SizedBox(
          width: width,
          child: DeskBridgeLocalAccess(
            deviceId: id,
            temporaryPassword: password,
            useTemporaryPassword: useTemporaryPassword,
            onRefresh: () async {
              refreshCount++;
              await refresh.future;
              password.text = 'demo-02';
            },
            onEdit: canEdit ? () => editCount++ : null,
          ),
        )))));

    const show = 'Show one-time password';
    const hide = 'Hide one-time password';
    const edit = 'Edit permanent password';
    final regenerate = find.byTooltip('Generate a new one-time password');

    await mount(useTemporaryPassword: true);
    expect(find.text('123 456 789'), findsOneWidget);
    expect(find.text('demo-01'), findsNothing);
    expect(find.text('••••••'), findsOneWidget);
    await tester.tap(find.byTooltip(show));
    await tester.pump();
    expect(find.text('demo-01'), findsOneWidget);
    await tester.tap(find.byTooltip(hide));
    await tester.pump();
    expect(find.text('demo-01'), findsNothing);

    await tester.tap(find.byTooltip(show));
    await tester.pump();
    final listener =
        tester.state(find.byType(DeskBridgeLocalAccess)) as WindowListener;
    listener.onWindowBlur();
    await tester.pump();
    expect(find.text('demo-01'), findsNothing);

    await tester.tap(find.byTooltip(show));
    await tester.pump();
    await tester.tap(regenerate);
    await tester.pump();
    expect(find.text('demo-01'), findsNothing);
    expect(
        tester
            .widget<IconButton>(
                find.widgetWithIcon(IconButton, Icons.refresh_rounded))
            .onPressed,
        isNull);
    expect(refreshCount, 1);
    refresh.complete();
    await tester.pumpAndSettle();
    expect(find.text('demo-02'), findsNothing);
    await tester.tap(find.byTooltip(show));
    await tester.pump();
    expect(find.text('demo-02'), findsOneWidget);
    await tester.tap(find.byTooltip(edit));
    await tester.pumpAndSettle();
    expect(editCount, 1);
    expect(find.text('demo-02'), findsNothing);

    await mount(useTemporaryPassword: false, width: 260, canEdit: false);
    expect(find.text('Off'), findsOneWidget);
    expect(find.byTooltip(show), findsNothing);
    expect(regenerate, findsNothing);
    expect(find.byTooltip(edit), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'the idle password field reports failure and the ID can stay private',
      (tester) async {
    platformFFI.setBindingForTesting(_AccessBridge());
    final id = TextEditingController(text: 'test-device');
    final password = TextEditingController(text: 'Generating ...');
    addTearDown(id.dispose);
    addTearDown(password.dispose);
    var hidden = false;
    var availability = DeskBridgeHostAvailability.available;
    late StateSetter updateHostState;
    var changeCount = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StatefulBuilder(
      builder: (context, update) {
        updateHostState = update;
        return DeskBridgeLocalAccess(
          deviceId: id,
          temporaryPassword: password,
          useTemporaryPassword: true,
          availability: availability,
          idHidden: hidden,
          onIdVisibilityChanged: (next) => update(() => hidden = next),
          onChangeId: () => changeCount++,
          onHostSettings: () =>
              update(() => availability = DeskBridgeHostAvailability.available),
          onRefresh: () async => throw StateError('No daemon reply'),
        );
      },
    ))));
    expect(find.text('Password unavailable'), findsOneWidget);
    expect(find.text('Generating ...'), findsNothing);
    await tester.tap(find.byTooltip('Hide device ID'));
    await tester.pump();
    expect(find.text('test-device'), findsNothing);
    expect(find.text('••• ••• •••'), findsOneWidget);
    await tester.tap(find.byTooltip('Change device ID'));
    expect(changeCount, 1);
    await tester.tap(find.byTooltip('Show device ID'));
    await tester.pump();
    expect(find.text('test-device'), findsOneWidget);

    await tester.tap(find.byTooltip('Generate a new one-time password'));
    await tester.pumpAndSettle();
    expect(find.text('Regeneration failed'), findsOneWidget);
    updateHostState(
        () => availability = DeskBridgeHostAvailability.unavailable);
    await tester.pump();
    expect(find.text('Host service unavailable'), findsOneWidget);
    expect(
        tester
            .widget<IconButton>(
                find.widgetWithIcon(IconButton, Icons.refresh_rounded))
            .onPressed,
        isNull);
    await tester.tap(find.byTooltip('Host service settings'));
    await tester.pump();
    password.text = 'new-demo';
    await tester.pump();
    expect(find.text('••••••'), findsOneWidget);
    expect(find.text('new-demo'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
