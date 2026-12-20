import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../common.dart' show translate;
import '../deskbridge_appearance.dart';

const deskBridgeConnectBlue = Color(0xff1265c4);

ButtonStyle deskBridgeDesktopActionStyle(ColorScheme colors,
    {bool primary = false, double minWidth = 0, double? width}) {
  bool active(Set<WidgetState> states) =>
      states.contains(WidgetState.hovered) ||
      states.contains(WidgetState.pressed) ||
      states.contains(WidgetState.focused);
  return ButtonStyle(
    shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
    side: WidgetStatePropertyAll(
        BorderSide(color: colors.onSurface.withOpacity(primary ? .42 : .28))),
    minimumSize: WidgetStatePropertyAll(Size(minWidth, 44)),
    fixedSize: width == null ? null : WidgetStatePropertyAll(Size(width, 44)),
    padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: width == null ? 11 : 6)),
    backgroundColor: WidgetStateProperty.resolveWith((states) => active(states)
        ? primary
            ? deskBridgeConnectBlue
            : colors.onSurface.withOpacity(.10)
        : Colors.transparent),
    foregroundColor: WidgetStateProperty.resolveWith((states) =>
        primary && active(states) ? Colors.white : colors.onSurface),
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    splashFactory: NoSplash.splashFactory,
  );
}

enum DeskBridgeConnectionMode { desktop, files, camera, terminal, tunnel }

typedef DeskBridgeConnectAction = void Function(DeskBridgeConnectionMode mode,
    {required bool requestApproval});

class DeskBridgeConnectionMenu extends StatefulWidget {
  const DeskBridgeConnectionMenu({
    super.key,
    required this.onConnect,
    this.enabled = true,
    this.compact = false,
    this.allowTunnel = true,
  });

  final DeskBridgeConnectAction onConnect;
  final bool enabled;
  final bool compact;
  final bool allowTunnel;

  @override
  State<DeskBridgeConnectionMenu> createState() =>
      _DeskBridgeConnectionMenuState();
}

class _DeskBridgeConnectionMenuState extends State<DeskBridgeConnectionMenu> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final light = Theme.of(context).brightness == Brightness.light;
    final menuStyle = MenuStyle(
      backgroundColor: WidgetStatePropertyAll(
          light ? colors.surface.withOpacity(.88) : Colors.transparent),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      elevation: WidgetStatePropertyAll(light ? 3 : 0),
      side: WidgetStatePropertyAll(light
          ? BorderSide(color: colors.onSurface.withOpacity(.14))
          : BorderSide.none),
      shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
      padding: WidgetStatePropertyAll(
          light ? const EdgeInsets.all(4) : EdgeInsets.zero),
    );
    List<Widget> menuSurface(List<Widget> items) =>
        light ? items : [_DarkConnectionMenuGlass(items: items)];
    final itemStyle = MenuItemButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
    final modes = [
      (DeskBridgeConnectionMode.files, 'Transfer file', Icons.swap_horiz),
      (DeskBridgeConnectionMode.terminal, 'Terminal', Icons.terminal_rounded),
      if (widget.allowTunnel)
        (DeskBridgeConnectionMode.tunnel, 'TCP tunneling', Icons.hub_outlined),
    ];
    MenuItemButton entry(
            (DeskBridgeConnectionMode, String, IconData) item, bool approval) =>
        MenuItemButton(
          style: itemStyle,
          leadingIcon: Icon(item.$3, size: 17),
          onPressed: widget.enabled
              ? () => widget.onConnect(item.$1, requestApproval: approval)
              : null,
          child: Text(item.$1 == DeskBridgeConnectionMode.terminal
              ? '${translate(item.$2)} (beta)'
              : translate(item.$2)),
        );

    final tooltip = widget.enabled
        ? deskBridgeText(context, 'More connection options', '更多连接方式')
        : deskBridgeText(context, 'This device is offline', '设备离线');
    return MenuAnchor(
      alignmentOffset: const Offset(0, 4),
      style: menuStyle,
      onOpen: () => setState(() => _open = true),
      onClose: () => setState(() => _open = false),
      menuChildren: menuSurface([
        for (final item in modes) entry(item, false),
        const Divider(height: 8, indent: 8, endIndent: 8),
        SubmenuButton(
          menuStyle: menuStyle,
          style: itemStyle,
          leadingIcon: const Icon(Icons.person_outline, size: 17),
          menuChildren: menuSurface([
            entry((
              DeskBridgeConnectionMode.desktop,
              'Connect',
              Icons.desktop_windows_outlined
            ), true),
            for (final item in modes) entry(item, true),
          ]),
          child: Text(translate('Request approval')),
        ),
      ]),
      builder: (context, controller, _) => Tooltip(
        message: tooltip,
        child: OutlinedButton(
          style: widget.compact
              ? deskBridgeDesktopActionStyle(colors, width: 26).copyWith(
                  minimumSize: const WidgetStatePropertyAll(Size.zero),
                  fixedSize: const WidgetStatePropertyAll(Size(26, 22)),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const WidgetStatePropertyAll(EdgeInsets.zero),
                  shape: WidgetStatePropertyAll(RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6))),
                )
              : deskBridgeDesktopActionStyle(colors, width: 38),
          onPressed: widget.enabled
              ? () => controller.isOpen ? controller.close() : controller.open()
              : null,
          child: AnimatedRotation(
            turns: _open ? .5 : 0,
            duration: const Duration(milliseconds: 150),
            child:
                Icon(Icons.expand_more_rounded, size: widget.compact ? 15 : 17),
          ),
        ),
      ),
    );
  }
}

class _DarkConnectionMenuGlass extends StatelessWidget {
  const _DarkConnectionMenuGlass({required this.items});

  final List<Widget> items;
  static final _blur = ImageFilter.blur(sigmaX: 10, sigmaY: 10);
  static const _corners = BorderRadius.all(Radius.circular(12));

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        borderRadius: _corners,
        boxShadow: [
          BoxShadow(
            color: Color(0x33081220),
            blurRadius: 14,
            offset: Offset(0, 3),
          )
        ],
      ),
      child: ClipRRect(
        borderRadius: _corners,
        child: BackdropFilter(
          filter: _blur,
          child: DecoratedBox(
            decoration: const BoxDecoration(
              borderRadius: _corners,
              color: Color(0xA4233040),
              border:
                  Border.fromBorderSide(BorderSide(color: Color(0x49E1ECFA))),
            ),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: items,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
