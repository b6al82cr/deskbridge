import 'package:flutter/material.dart';

class ControllerConnectionCard extends StatelessWidget {
  const ControllerConnectionCard({
    super.key,
    required this.title,
    required this.child,
  });

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final contrast = MediaQuery.highContrastOf(context);
    final base = colors.surface;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(22),
      side: contrast ? BorderSide(color: colors.onSurface) : BorderSide.none,
    );

    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: shape,
        color: contrast ? base : null,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 8, end: 8),
              child: Row(
                children: [
                  Icon(Icons.laptop_rounded, size: 22, color: colors.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Material(type: MaterialType.transparency, child: child),
          ],
        ),
      ),
    );
  }
}

class ControllerConnectButton extends StatelessWidget {
  const ControllerConnectButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: SizedBox.square(
          dimension: 48,
          child: FilledButton(
            style: FilledButton.styleFrom(
              padding: EdgeInsets.zero,
              shape: const CircleBorder(),
            ),
            onPressed: onPressed,
            child: Icon(Icons.arrow_forward_rounded, semanticLabel: label),
          ),
        ),
      );
}
