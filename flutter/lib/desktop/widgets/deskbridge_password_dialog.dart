import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' show CustomAlertDialog, translate;
import 'package:flutter_hbb/common/deskbridge_appearance.dart';

/// Generates a long ASCII password that meets the RustDesk password rules.
/// SecureRandom's nextInt provides an unbiased index for each character pick.
String generateDeskBridgePassword({int maxLength = 128}) {
  if (maxLength < 8) {
    throw ArgumentError.value(maxLength, 'maxLength', 'must be at least 8');
  }
  final random = Random.secure();
  const upper = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
  const lower = 'abcdefghijkmnopqrstuvwxyz';
  const digits = '23456789';
  const all = '$upper$lower$digits';
  final length = min(32, maxLength);
  final chars = <String>[
    upper[random.nextInt(upper.length)],
    lower[random.nextInt(lower.length)],
    digits[random.nextInt(digits.length)],
    for (var i = 3; i < length; i++) all[random.nextInt(all.length)],
  ];
  for (var i = chars.length - 1; i > 0; i--) {
    final j = random.nextInt(i + 1);
    final value = chars[i];
    chars[i] = chars[j];
    chars[j] = value;
  }
  return chars.join();
}

class DeskBridgePasswordEditor extends CustomAlertDialog {
  const DeskBridgePasswordEditor({
    Key? key,
    required this.maxLength,
    required this.passwordExists,
    this.statusTip = '',
    this.dialogTitle,
    this.dialogSubtitle,
    this.minLength = 8,
    this.requireComplexity = true,
    required this.onSave,
    required this.onRemove,
    required this.onSaved,
    required this.onClose,
  }) : super(key: key, content: const SizedBox.shrink());

  final int maxLength;
  final bool passwordExists;
  final String statusTip;

  /// Optional dialog title; defaults to "Set Password".
  final String? dialogTitle;

  /// Optional subtitle under the title; defaults to "Permanent password".
  final String? dialogSubtitle;

  /// Minimum password length; defaults to 8.
  final int minLength;

  /// Whether to require digits, uppercase and lowercase letters.
  final bool requireComplexity;
  final Future<bool> Function(String password) onSave;
  final Future<bool> Function() onRemove;
  final VoidCallback onSaved;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => _DeskBridgePasswordEditorBody(
        maxLength: maxLength,
        passwordExists: passwordExists,
        statusTip: statusTip,
        dialogTitle: dialogTitle,
        dialogSubtitle: dialogSubtitle,
        minLength: minLength,
        requireComplexity: requireComplexity,
        onSave: onSave,
        onRemove: onRemove,
        onSaved: onSaved,
        onClose: onClose,
      );
}

class _DeskBridgePasswordEditorBody extends StatefulWidget {
  const _DeskBridgePasswordEditorBody({
    required this.maxLength,
    required this.passwordExists,
    required this.statusTip,
    this.dialogTitle,
    this.dialogSubtitle,
    this.minLength = 8,
    this.requireComplexity = true,
    required this.onSave,
    required this.onRemove,
    required this.onSaved,
    required this.onClose,
  });

  final int maxLength;
  final bool passwordExists;
  final String statusTip;
  final String? dialogTitle;
  final String? dialogSubtitle;
  final int minLength;
  final bool requireComplexity;
  final Future<bool> Function(String password) onSave;
  final Future<bool> Function() onRemove;
  final VoidCallback onSaved;
  final VoidCallback onClose;

  @override
  State<_DeskBridgePasswordEditorBody> createState() =>
      _DeskBridgePasswordEditorState();
}

class _DeskBridgePasswordEditorState
    extends State<_DeskBridgePasswordEditorBody> {
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _showPassword = false;
  bool _showConfirmation = false;
  bool _busy = false;
  bool _generated = false;
  String? _passwordError;
  String? _confirmationError;

  int get _maxLength => widget.maxLength > 0 ? widget.maxLength : 128;

  int get _minLength => widget.minLength > 0 ? widget.minLength : 8;

  bool get _canSave =>
      !_busy &&
      _password.text.trim().isNotEmpty &&
      _confirmation.text.trim().isNotEmpty;

  void _changed({bool password = false}) {
    setState(() {
      if (password) _generated = false;
      _passwordError = null;
      _confirmationError = null;
    });
  }

  void _generate() {
    final generated = generateDeskBridgePassword(maxLength: _maxLength);
    _password.value = TextEditingValue(
      text: generated,
      selection: TextSelection.collapsed(offset: generated.length),
    );
    _confirmation.text = generated;
    setState(() {
      _generated = true;
      _showPassword = true;
      _showConfirmation = false;
      _passwordError = null;
      _confirmationError = null;
    });
    _passwordFocus.requestFocus();
  }

  Future<void> _copyDraft() async {
    final value = _password.text.trim();
    if (value.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: Text(deskBridgeText(
          context,
          'Password copied. Save it in your password manager.',
          '密码已复制，请保存到密码管理器。')),
    ));
  }

  Future<void> _submit() async {
    final pass = _password.text.trim();
    final confirmation = _confirmation.text.trim();
    final violations = <String>[];
    if (widget.requireComplexity) {
      if (pass.isNotEmpty && !RegExp(r'[0-9]').hasMatch(pass)) {
        violations.add(translate('digit'));
      }
      if (pass.isNotEmpty && !RegExp(r'[A-Z]').hasMatch(pass)) {
        violations.add(translate('uppercase'));
      }
      if (pass.isNotEmpty && !RegExp(r'[a-z]').hasMatch(pass)) {
        violations.add(translate('lowercase'));
      }
    }
    if (pass.isNotEmpty && pass.length < _minLength) {
      violations.add(widget.requireComplexity && _minLength == 8
          ? translate('length>=8')
          : deskBridgeText(
              context, 'length >= $_minLength', '长度不小于 $_minLength'));
    }
    setState(() {
      _passwordError = violations.isEmpty
          ? null
          : '${translate('Prompt')}: ${violations.join(', ')}';
      _confirmationError = confirmation == pass
          ? null
          : '${translate('Prompt')}: ${translate('The confirmation is not identical.')}';
    });
    if (_passwordError != null || _confirmationError != null) return;

    setState(() => _busy = true);
    try {
      if (await widget.onSave(pass)) {
        widget.onSaved();
        widget.onClose();
      } else {
        setState(() =>
            _passwordError = '${translate('Prompt')}: ${translate('Failed')}');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    setState(() => _busy = true);
    try {
      if (await widget.onRemove()) {
        widget.onClose();
      } else {
        setState(() =>
            _passwordError = '${translate('Prompt')}: ${translate('Failed')}');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _password.dispose();
    _confirmation.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = widget.dialogTitle ?? translate('Set Password');
    final inputDecoration = (String label, String? error, VoidCallback toggle,
            bool visible) =>
        InputDecoration(
          labelText: translate(label),
          errorText: error,
          filled: true,
          fillColor: colors.surface.withOpacity(.34),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(11)),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(11),
            borderSide: BorderSide(color: colors.outlineVariant),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(11),
            borderSide: BorderSide(color: colors.primary, width: 1.4),
          ),
          suffixIcon: IconButton(
            tooltip: translate(visible ? 'Hide password' : 'Show password'),
            onPressed: toggle,
            icon: Icon(visible
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined),
          ),
        );

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: DeskBridgeGlass(
            preferenceSurface: true,
            readability: theme.brightness == Brightness.dark ? .78 : .88,
            radius: 20,
            padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.primary.withOpacity(.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SizedBox(
                    width: 42,
                    height: 42,
                    child: Icon(Icons.key_rounded, color: colors.primary),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: theme.textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(
                        widget.dialogSubtitle ??
                            deskBridgeText(
                                context, 'Permanent password', '固定密码'),
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: translate('Close'),
                  onPressed: _busy ? null : widget.onClose,
                  icon: const Icon(Icons.close_rounded),
                ),
              ]),
              const SizedBox(height: 17),
              if (widget.statusTip.isNotEmpty) ...[
                DeskBridgeGlass(
                  preferenceSurface: true,
                  radius: 10,
                  padding: const EdgeInsets.all(10),
                  child: Row(children: [
                    Icon(Icons.info_outline_rounded,
                        size: 17, color: colors.primary),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(widget.statusTip,
                            style: theme.textTheme.bodySmall)),
                  ]),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _password,
                focusNode: _passwordFocus,
                autofocus: true,
                obscureText: !_showPassword,
                maxLength: _maxLength,
                onChanged: (_) => _changed(password: true),
                decoration: inputDecoration('Password', _passwordError, () {
                  setState(() => _showPassword = !_showPassword);
                }, _showPassword),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _confirmation,
                obscureText: !_showConfirmation,
                maxLength: _maxLength,
                onChanged: (_) => _changed(),
                decoration:
                    inputDecoration('Confirmation', _confirmationError, () {
                  setState(() => _showConfirmation = !_showConfirmation);
                }, _showConfirmation),
              ),
              const SizedBox(height: 9),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy || _maxLength < 8 ? null : _generate,
                    icon: const Icon(Icons.auto_awesome_rounded, size: 17),
                    label: Text(deskBridgeText(
                        context, 'Generate strong password', '生成高强度密码')),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip:
                      deskBridgeText(context, 'Copy password draft', '复制密码草稿'),
                  onPressed:
                      _busy || _password.text.isEmpty ? null : _copyDraft,
                  icon: const Icon(Icons.copy_rounded, size: 18),
                ),
              ]),
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(top: 7, bottom: 10),
                  child: Text(
                    _generated
                        ? deskBridgeText(
                            context,
                            'Generated passwords are shown once. Copy and save this draft before confirming.',
                            '生成的密码只显示本次。确认前请复制并保存到密码管理器。')
                        : widget.requireComplexity
                            ? deskBridgeText(
                                context,
                                'Use at least $_minLength characters with uppercase, lowercase and a number.',
                                '至少 $_minLength 位，并包含大写字母、小写字母和数字。')
                            : deskBridgeText(
                                context,
                                'Use at least $_minLength characters. Digits or letters are both fine.',
                                '至少 $_minLength 位，纯数字或字母均可。'),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ),
              ),
              Row(children: [
                if (widget.passwordExists)
                  TextButton.icon(
                    onPressed: _busy ? null : _remove,
                    style: TextButton.styleFrom(foregroundColor: colors.error),
                    icon: const Icon(Icons.delete_outline_rounded, size: 17),
                    label: Text(translate('Remove')),
                  ),
                const Spacer(),
                TextButton(
                    onPressed: _busy ? null : widget.onClose,
                    child: Text(translate('Cancel'))),
                const SizedBox(width: 5),
                FilledButton.icon(
                  onPressed: _canSave ? _submit : null,
                  icon: _busy
                      ? const SizedBox.square(
                          dimension: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check_rounded, size: 17),
                  label: Text(translate('OK')),
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}
