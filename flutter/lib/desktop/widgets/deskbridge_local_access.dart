import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' show translate;
import 'package:flutter_hbb/common/deskbridge_appearance.dart';
import 'package:window_manager/window_manager.dart';

enum DeskBridgeHostAvailability { available, unavailable, stopped }

/// The ID visibility preference is local. Password visibility is never saved.
class DeskBridgeLocalAccess extends StatefulWidget {
  const DeskBridgeLocalAccess({
    super.key,
    required this.deviceId,
    required this.temporaryPassword,
    required this.useTemporaryPassword,
    required this.onRefresh,
    this.availability = DeskBridgeHostAvailability.available,
    this.idHidden = false,
    this.onIdVisibilityChanged,
    this.onChangeId,
    this.onHostSettings,
    this.onEdit,
  });

  final ValueListenable<TextEditingValue> deviceId;
  final ValueListenable<TextEditingValue> temporaryPassword;
  final bool useTemporaryPassword;
  final Future<void> Function() onRefresh;
  final DeskBridgeHostAvailability availability;
  final bool idHidden;
  final ValueChanged<bool>? onIdVisibilityChanged;
  final VoidCallback? onChangeId;
  final VoidCallback? onHostSettings;
  final VoidCallback? onEdit;

  @override
  State<DeskBridgeLocalAccess> createState() => _DeskBridgeLocalAccessState();
}

class _DeskBridgeLocalAccessState extends State<DeskBridgeLocalAccess>
    with WindowListener {
  bool _revealed = false;
  bool _refreshing = false;
  bool _refreshFailed = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    widget.temporaryPassword.addListener(_passwordChanged);
  }

  @override
  void didUpdateWidget(DeskBridgeLocalAccess oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.temporaryPassword != widget.temporaryPassword) {
      oldWidget.temporaryPassword.removeListener(_passwordChanged);
      widget.temporaryPassword.addListener(_passwordChanged);
      _revealed = false;
      _refreshFailed = false;
    }
    if (!widget.useTemporaryPassword ||
        widget.availability != DeskBridgeHostAvailability.available) {
      _revealed = false;
      _refreshFailed = false;
    }
  }

  @override
  void dispose() {
    widget.temporaryPassword.removeListener(_passwordChanged);
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowBlur() => _hidePassword();

  void _hidePassword() {
    if (_revealed && mounted) setState(() => _revealed = false);
  }

  void _passwordChanged() {
    if (mounted && (_revealed || _refreshFailed)) {
      setState(() {
        _revealed = false;
        _refreshFailed = false;
      });
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _revealed = false;
      _refreshing = true;
      _refreshFailed = false;
    });
    try {
      await widget.onRefresh();
    } catch (_) {
      if (mounted) setState(() => _refreshFailed = true);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    String text(String en, String zh) => deskBridgeText(context, en, zh);
    final generating = translate('Generating ...');
    bool isReady(String value) =>
        value.isNotEmpty && value != '-' && value != generating;
    final id = ValueListenableBuilder(
      valueListenable: widget.deviceId,
      builder: (context, value, _) {
        final ready = isReady(value.text);
        final hidden = widget.idHidden && ready;
        return _AccessField(
          label: text('This device ID', '本机 ID'),
          value: !ready
              ? generating
              : hidden
                  ? '••• ••• •••'
                  : value.text,
          hiddenLabel: hidden ? text('Device ID hidden', '本机 ID 已隐藏') : null,
          actions: [
            _accessButton(
              hidden
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              hidden
                  ? text('Show device ID', '显示本机 ID')
                  : text('Hide device ID', '隐藏本机 ID'),
              ready && widget.onIdVisibilityChanged != null
                  ? () => widget.onIdVisibilityChanged!(!widget.idHidden)
                  : null,
            ),
            _accessButton(
              Icons.copy_rounded,
              text('Copy device ID', '复制本机 ID'),
              ready
                  ? () => Clipboard.setData(ClipboardData(text: value.text))
                  : null,
            ),
            if (widget.onChangeId != null)
              _accessButton(
                  Icons.edit_outlined,
                  text('Change device ID', '更改本机 ID'),
                  ready ? widget.onChangeId : null),
          ],
        );
      },
    );
    final password = ValueListenableBuilder(
      valueListenable: widget.temporaryPassword,
      builder: (context, value, _) {
        final enabled = widget.useTemporaryPassword;
        final availability = widget.availability;
        final available = availability == DeskBridgeHostAvailability.available;
        final ready =
            enabled && available && !_refreshing && isReady(value.text);
        final hidden = ready && !_revealed;
        return _AccessField(
          label: text('One-time password', '一次性密码'),
          value: !enabled
              ? text('Off', '未启用')
              : switch (availability) {
                  DeskBridgeHostAvailability.stopped =>
                    text('Service stopped', '本机服务已停止'),
                  DeskBridgeHostAvailability.unavailable =>
                    text('Host service unavailable', '本机服务不可用'),
                  DeskBridgeHostAvailability.available => _refreshing
                      ? generating
                      : _refreshFailed
                          ? text('Regeneration failed', '重新生成失败')
                          : !ready
                              ? text('Password unavailable', '暂未收到密码')
                              : _revealed
                                  ? value.text
                                  : '••••••',
                },
          hiddenLabel: hidden ? text('Password hidden', '密码已隐藏') : null,
          actions: [
            if (enabled) ...[
              _accessButton(
                _revealed
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                _revealed
                    ? text('Hide one-time password', '隐藏一次性密码')
                    : text('Show one-time password', '显示一次性密码'),
                ready
                    ? () => setState(() {
                          _revealed = !_revealed;
                          _refreshFailed = false;
                        })
                    : null,
              ),
              _accessButton(
                Icons.copy_rounded,
                text('Copy one-time password', '复制一次性密码'),
                ready
                    ? () => Clipboard.setData(ClipboardData(text: value.text))
                    : null,
              ),
              _accessButton(
                Icons.refresh_rounded,
                text('Generate a new one-time password', '重新生成一次性密码'),
                _refreshing || !available ? null : _refresh,
              ),
            ],
            if (!available && widget.onHostSettings != null)
              _accessButton(
                  Icons.settings_outlined,
                  text('Host service settings', '本机服务设置'),
                  widget.onHostSettings),
            if (widget.onEdit != null)
              _accessButton(
                Icons.edit_outlined,
                text('Edit permanent password', '编辑固定密码'),
                available
                    ? () {
                        _hidePassword();
                        widget.onEdit!();
                      }
                    : null,
              ),
          ],
        );
      },
    );
    return LayoutBuilder(builder: (context, constraints) {
      if (constraints.maxWidth >= 440) {
        return Row(children: [
          Expanded(flex: 2, child: id),
          const SizedBox(width: 8),
          Expanded(flex: 3, child: password),
        ]);
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [id, const SizedBox(height: 6), password],
      );
    });
  }
}

Widget _accessButton(IconData icon, String tooltip, VoidCallback? onPressed) =>
    IconButton(
      icon: Icon(icon, size: 16),
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 32, height: 36),
      hoverColor: Colors.transparent,
      highlightColor: Colors.transparent,
      splashColor: Colors.transparent,
      style: ButtonStyle(
        splashFactory: NoSplash.splashFactory,
        overlayColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.focused) ? null : Colors.transparent),
      ),
      onPressed: onPressed,
    );

class _AccessField extends StatelessWidget {
  const _AccessField({
    required this.label,
    required this.value,
    required this.actions,
    this.hiddenLabel,
  });

  final String label;
  final String value;
  final List<Widget> actions;
  final String? hiddenLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DeskBridgeGlass(
      radius: 9,
      preferenceSurface: true,
      padding: const EdgeInsetsDirectional.only(start: 10, end: 2),
      child: Row(children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall
                        ?.copyWith(letterSpacing: .25)),
                Text(value,
                    semanticsLabel: hiddenLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()])),
              ],
            ),
          ),
        ),
        ...actions,
      ]),
    );
  }
}
