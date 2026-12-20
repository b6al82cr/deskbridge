import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../models/platform_model.dart' show bind;
import '../deskbridge_appearance.dart';

const _option = 'deskbridge-relay-only';

class DeskBridgeRelayToggle extends StatefulWidget {
  const DeskBridgeRelayToggle({super.key});

  @override
  State<DeskBridgeRelayToggle> createState() => _DeskBridgeRelayToggleState();
}

class _DeskBridgeRelayToggleState extends State<DeskBridgeRelayToggle> {
  bool? _enabled;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) _load();
  }

  Future<void> _load() async {
    try {
      final value = await bind.mainGetOption(key: _option);
      if (mounted) setState(() => _enabled = value == 'Y');
    } catch (error) {
      debugPrint('Could not read the relay preference: $error');
    }
  }

  Future<void> _setEnabled(bool value) async {
    setState(() => _saving = true);
    try {
      await bind.mainSetOption(key: _option, value: value ? 'Y' : '');
      if (mounted) setState(() => _enabled = value);
    } catch (error) {
      debugPrint('Could not save the relay preference: $error');
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(deskBridgeText(
            context, 'Could not save the relay setting.', '无法保存中继设置。')),
      ));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return const SizedBox.shrink();
    return Tooltip(
      message: deskBridgeText(
        context,
        'For new connections. Proxy and TUN routing remain unchanged.',
        '对新连接生效，不改变代理和 TUN 路由。',
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(deskBridgeText(context, 'Relay only', '仅中继')),
          const SizedBox(width: 8),
          Switch(
            value: _enabled ?? false,
            onChanged: _enabled == null || _saving ? null : _setEnabled,
          ),
        ],
      ),
    );
  }
}
