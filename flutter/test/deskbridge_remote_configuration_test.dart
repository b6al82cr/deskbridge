import 'package:flutter_hbb/common.dart' show canBeBlocked, isDesktop;
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _PermissionBridge extends Fake implements RustdeskImpl {
  var accessMode = '';
  var preference = '';
  var sessionPermission = '';
  var managed = false;

  @override
  bool isCustomClient({dynamic hint}) => false;

  @override
  bool mainIsOptionFixed({required String key, dynamic hint}) =>
      key == kOptionAllowRemoteConfigModification && managed;

  @override
  Future<String> mainGetCommon({required String key, dynamic hint}) async =>
      sessionPermission;

  @override
  Future<String> mainGetOption({required String key, dynamic hint}) async =>
      key == kOptionAccessMode ? accessMode : preference;
}

void main() {
  test('desktop remote config defaults to enabled and honors explicit off',
      () async {
    if (!isDesktop) return;
    final bridge = _PermissionBridge();
    platformFFI.setBindingForTesting(bridge);
    expect(await canBeBlocked(), isFalse);
    bridge.preference = 'N';
    expect(await canBeBlocked(), isTrue);
    bridge.preference = 'Y';
    expect(await canBeBlocked(), isFalse);
    bridge.preference = '';
    bridge.managed = true;
    expect(await canBeBlocked(), isTrue);
  });

  test('remote permission and view-only mode still take precedence', () async {
    if (!isDesktop) return;
    final bridge = _PermissionBridge()..preference = 'Y';
    platformFFI.setBindingForTesting(bridge);
    bridge.accessMode = 'view';
    expect(await canBeBlocked(), isTrue);
    bridge.accessMode = 'full';
    expect(await canBeBlocked(), isFalse);
    bridge.sessionPermission = 'false';
    expect(await canBeBlocked(), isTrue);
  });
}
