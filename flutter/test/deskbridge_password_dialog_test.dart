import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/desktop/widgets/deskbridge_password_dialog.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _PasswordBridge extends Fake implements RustdeskImpl {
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
  setUp(() => platformFFI.setBindingForTesting(_PasswordBridge()));

  test('generated password meets permanent-password policy', () {
    final password = generateDeskBridgePassword(maxLength: 40);
    expect(password.length, 32);
    expect(password, matches(RegExp(r'^[A-Za-z0-9]+$')));
    expect(password, matches(RegExp(r'[A-Z]')));
    expect(password, matches(RegExp(r'[a-z]')));
    expect(password, matches(RegExp(r'[0-9]')));
    expect(() => generateDeskBridgePassword(maxLength: 7), throwsArgumentError);
  });

  testWidgets('generated password can be copied and saved as a draft',
      (tester) async {
    var saved = '';
    var removeCount = 0;
    var closeCount = 0;
    var savedCount = 0;
    String? copied;
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DeskBridgePasswordEditor(
          maxLength: 128,
          passwordExists: true,
          onSave: (value) async {
            saved = value;
            return true;
          },
          onRemove: () async {
            removeCount++;
            return true;
          },
          onSaved: () => savedCount++,
          onClose: () => closeCount++,
        ),
      ),
    ));

    await tester.tap(find.text('Generate strong password'));
    await tester.pumpAndSettle();
    final passwordField = find.byType(TextField).first;
    final generated = tester.widget<TextField>(passwordField).controller!.text;
    expect(generated.length, 32);
    expect(tester.widget<TextField>(passwordField).obscureText, isFalse);
    expect(find.textContaining('shown once'), findsOneWidget);

    await tester.tap(find.byTooltip('Copy password draft'));
    await tester.pump();
    expect(copied, generated);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(saved, generated);
    expect(savedCount, 1);
    expect(closeCount, 1);

    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(removeCount, 1);
    expect(closeCount, 2);
  });

  testWidgets('password and confirmation must match before save',
      (tester) async {
    var saveCount = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DeskBridgePasswordEditor(
          maxLength: 128,
          passwordExists: false,
          onSave: (_) async {
            saveCount++;
            return true;
          },
          onRemove: () async => true,
          onSaved: () {},
          onClose: () {},
        ),
      ),
    ));
    await tester.enterText(find.byType(TextField).first, 'Abcdef123');
    await tester.enterText(find.byType(TextField).last, 'Abcdef124');
    await tester.pump();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(
        find.textContaining('confirmation is not identical'), findsOneWidget);
    expect(saveCount, 0);
  });
}
