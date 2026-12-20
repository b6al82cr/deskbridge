import 'package:flutter/material.dart';

import '../../common/deskbridge_appearance.dart';

/// Frosted surfaces for the controls above a real remote framebuffer.
class DeskBridgeSessionGlass extends StatelessWidget {
  const DeskBridgeSessionGlass(
      {super.key, required this.child, this.radius = 17});

  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) => DeskBridgeGlass(
        radius: radius,
        readability: .37,
        child: Material(type: MaterialType.transparency, child: child),
      );
}

class DeskBridgeVirtualMouse extends StatefulWidget {
  const DeskBridgeVirtualMouse({
    super.key,
    required this.landscape,
    required this.dockOpen,
    required this.onMove,
    required this.onClick,
  });

  final bool landscape;
  final bool dockOpen;
  final ValueChanged<Offset> onMove;
  final ValueChanged<bool> onClick;

  @override
  State<DeskBridgeVirtualMouse> createState() => _DeskBridgeVirtualMouseState();
}

class _DeskBridgeVirtualMouseState extends State<DeskBridgeVirtualMouse> {
  Offset? _position;

  @override
  void didUpdateWidget(covariant DeskBridgeVirtualMouse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.landscape != widget.landscape) _position = null;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        if (box.maxWidth < 130 || box.maxHeight < 118) {
          return const SizedBox.shrink();
        }
        final width =
            widget.landscape ? 150.0 : (box.maxWidth * .42).clamp(138.0, 164.0);
        final height = widget.landscape ? 143.0 : 158.0;
        if (box.maxWidth < width || box.maxHeight < height) {
          return const SizedBox.shrink();
        }
        final maxX = box.maxWidth - width;
        final maxY = box.maxHeight - height;
        Offset clamp(Offset p) => Offset(
              p.dx.clamp(0.0, maxX),
              p.dy.clamp(0.0, maxY),
            );
        final position = clamp(_position ??
            Offset(
                maxX - 12,
                maxY -
                    (widget.landscape
                        ? 10
                        : widget.dockOpen
                            ? 64
                            : 12)));
        final scheme = Theme.of(context).colorScheme;
        void drag(DragUpdateDetails event) {
          setState(
              () => _position = clamp((_position ?? position) + event.delta));
          widget.onMove(event.delta);
        }

        Widget button(bool right) {
          final label = right
              ? deskBridgeText(context, 'Right button', '右键')
              : deskBridgeText(context, 'Left button', '左键');
          return Expanded(
              child: InkWell(
            key: ValueKey(
                right ? 'deskbridge-mouse-right' : 'deskbridge-mouse-left'),
            onTap: () => widget.onClick(right),
            child: ColoredBox(
                color: scheme.surface.withOpacity(.16),
                child: Center(
                    child: Text(label,
                        style: const TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600)))),
          ));
        }

        return Stack(children: [
          Positioned(
            left: position.dx,
            top: position.dy,
            width: width,
            height: height,
            child: GestureDetector(
              // Pan and the inner buttons' tap recognizers compete. A drag
              // from the palm or either button moves the whole mouse and
              // cancels the click. A palm tap never clicks.
              onPanUpdate: drag,
              behavior: HitTestBehavior.opaque,
              child: DeskBridgeSessionGlass(
                radius: 23,
                child: Column(children: [
                  Expanded(
                      flex: 53,
                      child: Row(children: [
                        button(false),
                        VerticalDivider(
                            width: 1,
                            thickness: 1,
                            color: scheme.outlineVariant.withOpacity(.55)),
                        button(true),
                      ])),
                  Divider(
                      height: 1,
                      thickness: 1,
                      color: scheme.outlineVariant.withOpacity(.55)),
                  Expanded(
                      flex: 47,
                      child: Center(
                          child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.drag_handle,
                              size: 23, color: scheme.onSurfaceVariant),
                          Text(deskBridgeText(context, 'Drag mouse', '拖动鼠标'),
                              style: TextStyle(
                                  fontSize: 11,
                                  color: scheme.onSurfaceVariant)),
                        ],
                      ))),
                ]),
              ),
            ),
          ),
        ]);
      });
}

enum _KeyboardPage { input, shortcuts, computer }

class DeskBridgeSessionKeyboard extends StatefulWidget {
  const DeskBridgeSessionKeyboard({
    super.key,
    required this.nineKey,
    required this.onLayout,
    required this.onKey,
    required this.onShortcut,
    this.onSystemKeyboard,
    required this.onClose,
  });

  final bool nineKey;
  final ValueChanged<bool> onLayout;
  final ValueChanged<String> onKey;
  final ValueChanged<String> onShortcut;
  final VoidCallback? onSystemKeyboard;
  final VoidCallback onClose;

  @override
  State<DeskBridgeSessionKeyboard> createState() =>
      _DeskBridgeSessionKeyboardState();
}

class _DeskBridgeSessionKeyboardState extends State<DeskBridgeSessionKeyboard> {
  _KeyboardPage page = _KeyboardPage.input;
  String group = '';
  bool shift = false;
  bool symbols = false;

  void _send(String key) {
    widget.onKey(shift && key.length == 1 ? key.toUpperCase() : key);
    if (group.isNotEmpty) setState(() => group = '');
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.orientationOf(context) == Orientation.landscape;
    final colors = Theme.of(context).colorScheme;
    String text(String english, String chinese) =>
        deskBridgeText(context, english, chinese);
    final back = text('Backspace', '退格');
    final enter = text('Enter', '回车');
    final space = text('Space', '空格');
    Widget key(String label, String value,
        {VoidCallback? action, String? semantic, bool modifier = false}) {
      return Padding(
        padding: const EdgeInsets.all(2),
        child: Semantics(
            label: semantic,
            child: TextButton(
              style: TextButton.styleFrom(
                foregroundColor: colors.onSurface,
                backgroundColor: modifier
                    ? colors.primary.withOpacity(.12)
                    : colors.surface.withOpacity(.42),
                minimumSize: Size(0, compact ? 36 : 43),
                padding: const EdgeInsets.symmetric(horizontal: 2),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(7)),
              ),
              onPressed: action ?? () => _send(value),
              child: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
            )),
      );
    }

    Widget row(List<Widget> keys) =>
        Row(children: keys.map((item) => Expanded(child: item)).toList());
    Widget letters(String values) => row([
          for (final ch in values.split(''))
            key(shift ? ch.toUpperCase() : ch, ch),
        ]);
    final digits = letters('1234567890');
    final footer = Row(children: [
      Expanded(
          child: key(symbols ? 'ABC' : text('Symbols', '符号'), '',
              modifier: true,
              action: () => setState(() {
                    symbols = !symbols;
                    group = '';
                  }))),
      Expanded(child: key(',', ',')),
      Expanded(flex: 3, child: key(space, ' ')),
      Expanded(child: key('.', '.')),
      Expanded(child: key('↵', 'VK_RETURN', semantic: enter, modifier: true)),
    ]);
    final Widget keys;
    if (page == _KeyboardPage.shortcuts) {
      keys = Column(children: [
        row([
          for (final value in ['Esc', 'Tab', 'Ctrl+A'])
            key(value, '',
                action: () => widget.onShortcut(value), modifier: true)
        ]),
        row([
          for (final value in ['Ctrl+C', 'Ctrl+V', 'Ctrl+S'])
            key(value, '',
                action: () => widget.onShortcut(value), modifier: true)
        ]),
      ]);
    } else if (symbols) {
      keys = Column(children: [
        digits,
        row([
          for (final c in ['-', ':', '!', '?', '/', '+']) key(c, c),
          key('⌫', 'VK_BACK', semantic: back, modifier: true)
        ]),
        footer
      ]);
    } else if (page == _KeyboardPage.input && widget.nineKey) {
      Widget cluster(String value) =>
          key(value, '', action: () => setState(() => group = value));
      keys = Column(children: [
        if (group.isNotEmpty) letters(group.toLowerCase()),
        row([
          key('1', '1'),
          cluster('ABC'),
          cluster('DEF'),
          key('⌫', 'VK_BACK', semantic: back, modifier: true)
        ]),
        row([
          cluster('GHI'),
          cluster('JKL'),
          cluster('MNO'),
          key('0', '0', modifier: true)
        ]),
        row([cluster('PQRS'), cluster('TUV'), cluster('WXYZ'), key('!', '!')]),
        digits,
        footer,
      ]);
    } else {
      keys = Column(children: [
        if (page == _KeyboardPage.computer) digits,
        letters('qwertyuiop'),
        letters('asdfghjkl'),
        row([
          key(shift ? '⇧ ·' : '⇧', '',
              modifier: true,
              semantic: text('Shift', '大小写'),
              action: () => setState(() => shift = !shift)),
          for (final c in 'zxcvbnm'.split(''))
            key(shift ? c.toUpperCase() : c, c),
          key('⌫', 'VK_BACK', semantic: back, modifier: true)
        ]),
        footer,
      ]);
    }
    return DeskBridgeSessionGlass(
      radius: 15,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 7),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            for (final item in _KeyboardPage.values)
              Expanded(
                  child: key(
                      switch (item) {
                        _KeyboardPage.input => text('Input', '输入法'),
                        _KeyboardPage.shortcuts => text('Shortcuts', '快捷键'),
                        _KeyboardPage.computer =>
                          text('Computer keyboard', '电脑键盘'),
                      },
                      '',
                      modifier: item == page,
                      action: () => setState(() {
                            page = item;
                            group = '';
                            symbols = false;
                            shift = false;
                          }))),
            IconButton(
                tooltip: text('Close keyboard', '关闭键盘'),
                onPressed: widget.onClose,
                icon: const Icon(Icons.close, size: 19)),
          ]),
          if (page == _KeyboardPage.input)
            Row(children: [
              ChoiceChip(
                  label: Text(text('9 keys', '九键')),
                  selected: widget.nineKey,
                  onSelected: (_) {
                    setState(() {
                      group = '';
                      shift = false;
                      symbols = false;
                    });
                    widget.onLayout(true);
                  }),
              const SizedBox(width: 4),
              ChoiceChip(
                  label: Text(text('26 keys', '26 键')),
                  selected: !widget.nineKey,
                  onSelected: (_) {
                    setState(() {
                      group = '';
                      shift = false;
                      symbols = false;
                    });
                    widget.onLayout(false);
                  }),
              const Spacer(),
              if (widget.onSystemKeyboard != null)
                Flexible(
                    flex: 3,
                    child: TextButton(
                        onPressed: widget.onSystemKeyboard,
                        child: Text(text('System input', '系统输入法'),
                            overflow: TextOverflow.ellipsis))),
            ]),
          keys,
        ]),
      ),
    );
  }
}
