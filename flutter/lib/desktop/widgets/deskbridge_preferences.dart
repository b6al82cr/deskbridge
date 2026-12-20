import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/deskbridge_appearance.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart'
    show deskBridgeCaptionHeight;

class DeskBridgePreferenceCategory {
  const DeskBridgePreferenceCategory({
    required this.title,
    required this.description,
    required this.icon,
  });

  final String title;
  final String description;
  final IconData icon;
}

/// Settings directory and the selected page share the workspace wallpaper.
class DeskBridgePreferences extends StatefulWidget {
  const DeskBridgePreferences({
    super.key,
    required this.categories,
    required this.selectedIndex,
    required this.onSelected,
    required this.detail,
    this.caption,
  });

  final List<DeskBridgePreferenceCategory> categories;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Widget detail;

  /// Optional caption row drawn inside the settings surface, including its
  /// window controls, so the page owns the top of the window.
  final Widget? caption;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PreferenceScope>() != null;

  @override
  State<DeskBridgePreferences> createState() => _DeskBridgePreferencesState();
}

class _DeskBridgePreferencesState extends State<DeskBridgePreferences> {
  bool _showCompactDetail = true;

  @override
  void didUpdateWidget(covariant DeskBridgePreferences oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      _showCompactDetail = true;
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: deskBridgeAppearanceListenable,
        builder: (context, _) => switch (deskBridgeAppearanceStyle()) {
          deskBridgeStyleAether => _buildAether(context),
          deskBridgeStyleClassic => _buildClassic(context),
          _ => _buildGlass(context),
        },
      );

  Widget _buildClassic(BuildContext context) =>
      _buildFlat(context, wideRail: 172, compactRail: 148);

  Widget _buildAether(BuildContext context) =>
      _buildFlat(context, wideRail: 204, compactRail: 176);

  /// Classic and Aether keep a transparent settings directory over the
  /// wallpaper; only the workspace rail and the cards carry glass.
  Widget _buildFlat(BuildContext context,
      {required double wideRail, required double compactRail}) {
    final theme = Theme.of(context);
    final palette = _PreferencePalette.of(theme);
    final colors = palette.colors;
    return _wrap(
      theme,
      palette,
      LayoutBuilder(builder: (context, constraints) {
        final wide = constraints.maxWidth >= 600;
        final rail = constraints.maxWidth >= 900 ? wideRail : compactRail;
        final edge = wide ? 26.0 : 15.0;
        final current = widget.categories[widget.selectedIndex];
        final showDirectory = wide || !_showCompactDetail;
        final showDetail = wide || _showCompactDetail;
        final captionInset =
            widget.caption == null ? 0.0 : deskBridgeCaptionHeight;
        return Stack(children: [
          const Positioned.fill(child: DeskBridgeReadabilityScrim()),
          Positioned(
            top: captionInset,
            left: 0,
            bottom: 0,
            width: wide ? rail : constraints.maxWidth,
            child: Offstage(
              offstage: !showDirectory,
              child: ExcludeFocus(
                excluding: !showDirectory,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(10, 20, 10, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!wide)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                          child: Text(
                            deskBridgeText(context, 'Settings', '设置'),
                            style: theme.textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                      for (var index = 0;
                          index < widget.categories.length;
                          index++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: _CategoryButton(
                            category: widget.categories[index],
                            selected: index == widget.selectedIndex,
                            onTap: () {
                              if (!_showCompactDetail) {
                                setState(() => _showCompactDetail = true);
                              }
                              widget.onSelected(index);
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: captionInset,
            left: wide ? rail : 0,
            right: 0,
            bottom: 0,
            child: Offstage(
              offstage: !showDetail,
              child: ExcludeFocus(
                excluding: !showDetail,
                child: _detailPane(context, colors,
                    wide: wide, edge: edge, current: current),
              ),
            ),
          ),
          if (widget.caption != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: deskBridgeCaptionHeight,
              child: widget.caption!,
            ),
        ]);
      }),
    );
  }

  Widget _detailPane(BuildContext context, ColorScheme colors,
          {required bool wide,
          required double edge,
          required DeskBridgePreferenceCategory current}) =>
      Padding(
        padding: EdgeInsets.fromLTRB(edge, 21, edge, 0),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!wide)
                      IconButton(
                        tooltip: deskBridgeText(
                            context, 'Settings categories', '返回设置目录'),
                        onPressed: () =>
                            setState(() => _showCompactDetail = false),
                        icon: const Icon(Icons.chevron_left, size: 21),
                        visualDensity: VisualDensity.compact,
                      ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Semantics(
                            header: true,
                            child: Text(current.title,
                                style: TextStyle(
                                    fontSize: 21,
                                    height: 1.18,
                                    fontWeight: FontWeight.w600,
                                    color: colors.onSurface)),
                          ),
                          const SizedBox(height: 5),
                          Text(current.description,
                              style: TextStyle(
                                  fontSize: 12,
                                  height: 1.4,
                                  color: colors.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Expanded(child: widget.detail),
              ],
            ),
          ),
        ),
      );

  Widget _wrap(ThemeData theme, _PreferencePalette palette, Widget child) {
    final colors = palette.colors;
    return Theme(
      data: theme.copyWith(
        colorScheme: colors,
        textTheme: theme.textTheme.apply(
          bodyColor: colors.onSurface,
          displayColor: colors.onSurface,
        ),
        dividerColor: colors.outlineVariant,
        textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(
          foregroundColor: colors.primary,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        )),
        outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
          foregroundColor: colors.primary,
          side: BorderSide(color: colors.outlineVariant),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        )),
      ),
      child: _PreferenceScope(child: child),
    );
  }

  Widget _buildGlass(BuildContext context) {
    final theme = Theme.of(context);
    final palette = _PreferencePalette.of(theme);
    final dark = palette.dark;
    final ivory = palette.ivory;
    final colors = palette.colors;
    // Classic goes from fully opaque at 0% to fully transparent at 100%.
    // Aether and glass keep the rail as part of their fixed surfaces.
    final classic = deskBridgeAppearanceStyle() == deskBridgeStyleClassic;
    final fade = (1 - deskBridgePanelTransparency() / 100).clamp(0.0, 1.0);
    final railBase = dark
        ? const Color(0x8508090c)
        : ivory
            ? const Color(0xd1faf6eb)
            : const Color(0xc7f7f9fd);
    final railBorder = dark
        ? const Color(0xff1b1c21)
        : ivory
            ? const Color(0x2e8c734c)
            : const Color(0x14141c2d);
    return _wrap(
      theme,
      palette,
      LayoutBuilder(builder: (context, constraints) {
        final wide = constraints.maxWidth >= 600;
        final rail = constraints.maxWidth >= 900 ? 204.0 : 176.0;
        final edge = wide ? 26.0 : 15.0;
        final current = widget.categories[widget.selectedIndex];
        final showDirectory = wide || !_showCompactDetail;
        final showDetail = wide || _showCompactDetail;
        final captionInset =
            widget.caption == null ? 0.0 : deskBridgeCaptionHeight;
        return Stack(children: [
          const Positioned.fill(child: DeskBridgeReadabilityScrim()),
          Positioned(
            top: captionInset,
            left: 0,
            bottom: 0,
            width: wide ? rail : constraints.maxWidth,
            child: Offstage(
              offstage: !showDirectory,
              child: ExcludeFocus(
                excluding: !showDirectory,
                child: Container(
                  decoration: BoxDecoration(
                    color: classic ? railBase.withOpacity(fade) : railBase,
                    border: BorderDirectional(
                      end: BorderSide(
                          color: classic
                              ? railBorder.withOpacity(fade)
                              : railBorder),
                    ),
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(10, 20, 10, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!wide)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                            child: Text(
                              deskBridgeText(context, 'Settings', '设置'),
                              style: theme.textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                        for (var index = 0;
                            index < widget.categories.length;
                            index++)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 3),
                            child: _CategoryButton(
                              category: widget.categories[index],
                              selected: index == widget.selectedIndex,
                              onTap: () {
                                if (!_showCompactDetail) {
                                  setState(() => _showCompactDetail = true);
                                }
                                widget.onSelected(index);
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: captionInset,
            left: wide ? rail : 0,
            right: 0,
            bottom: 0,
            child: Offstage(
              offstage: !showDetail,
              child: ExcludeFocus(
                excluding: !showDetail,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(edge, 21, edge, 0),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1180),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (!wide)
                                IconButton(
                                  tooltip: deskBridgeText(
                                      context, 'Settings categories', '返回设置目录'),
                                  onPressed: () => setState(
                                      () => _showCompactDetail = false),
                                  icon:
                                      const Icon(Icons.chevron_left, size: 21),
                                  visualDensity: VisualDensity.compact,
                                ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Semantics(
                                      header: true,
                                      child: Text(current.title,
                                          style: TextStyle(
                                              fontSize: 21,
                                              height: 1.18,
                                              fontWeight: FontWeight.w600,
                                              color: colors.onSurface)),
                                    ),
                                    const SizedBox(height: 5),
                                    Text(current.description,
                                        style: TextStyle(
                                            fontSize: 12,
                                            height: 1.4,
                                            color: colors.onSurfaceVariant)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          Expanded(child: widget.detail),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (widget.caption != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: deskBridgeCaptionHeight,
              child: widget.caption!,
            ),
        ]);
      }),
    );
  }
}

class _PreferencePalette {
  const _PreferencePalette(this.dark, this.ivory, this.colors);

  final bool dark;
  final bool ivory;
  final ColorScheme colors;

  factory _PreferencePalette.of(ThemeData theme) {
    final dark = theme.brightness == Brightness.dark;
    final original = theme.colorScheme;
    final ivory = original.surface == const Color(0xfffbf6ec);
    return _PreferencePalette(
      dark,
      ivory,
      original.copyWith(
        primary: dark
            ? const Color(0xff5aa2ff)
            : ivory
                ? const Color(0xff987238)
                : const Color(0xff0a84ff),
        onPrimary: Colors.white,
        primaryContainer: dark
            ? const Color(0xff25334a)
            : ivory
                ? const Color(0xfff0e4cb)
                : const Color(0xffdaeaff),
        surface: dark
            ? const Color(0xff141a28)
            : ivory
                ? const Color(0xfffbf6ec)
                : const Color(0xfffbfcfe),
        onSurface: dark
            ? const Color(0xfff5f7fc)
            : ivory
                ? const Color(0xff352f26)
                : const Color(0xff17181d),
        onSurfaceVariant: dark
            ? const Color(0xff9aa3b2)
            : ivory
                ? const Color(0xff746650)
                : const Color(0xff6a6f79),
        outlineVariant: dark
            ? const Color(0x2effffff)
            : ivory
                ? const Color(0x2e8c734c)
                : const Color(0x24141c2d),
      ),
    );
  }
}

class _PreferenceScope extends InheritedWidget {
  const _PreferenceScope({required super.child});

  @override
  bool updateShouldNotify(covariant _PreferenceScope oldWidget) => false;
}

class _CategoryButton extends StatelessWidget {
  const _CategoryButton(
      {required this.category, required this.selected, required this.onTap});

  final DeskBridgePreferenceCategory category;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(9);
    return Tooltip(
      message: category.description,
      child: Semantics(
        selected: selected,
        button: true,
        child: Material(
          color:
              selected ? colors.primary.withOpacity(.13) : Colors.transparent,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            hoverColor: colors.onSurface.withOpacity(.055),
            child: SizedBox(
              height: 38,
              child: Stack(children: [
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(children: [
                      Icon(category.icon,
                          size: 16,
                          color: selected
                              ? colors.primary
                              : colors.onSurfaceVariant),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(category.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: selected
                                    ? colors.onSurface
                                    : colors.onSurfaceVariant)),
                      ),
                    ]),
                  ),
                ),
                if (selected)
                  PositionedDirectional(
                    start: 0,
                    top: 3,
                    bottom: 3,
                    width: 2,
                    child: ColoredBox(color: colors.primary),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class DeskBridgePreferenceGroup extends StatelessWidget {
  const DeskBridgePreferenceGroup(
      {super.key,
      required this.title,
      required this.rows,
      this.titleTrailing});

  final String title;
  final List<Widget> rows;
  final Widget? titleTrailing;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DeskBridgeGlass(
        fixedSurface: true,
        radius: 13,
        padding: const EdgeInsets.fromLTRB(16, 13, 16, 9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title.isNotEmpty || titleTrailing != null) ...[
              Row(children: [
                if (title.isNotEmpty)
                  Expanded(
                    child: Text(title,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: colors.onSurface)),
                  ),
                if (titleTrailing != null) titleTrailing!,
              ]),
              const SizedBox(height: 6),
            ],
            ...rows,
          ],
        ),
      ),
    );
  }
}

class DeskBridgePreferenceRow extends StatelessWidget {
  const DeskBridgePreferenceRow(
      {super.key,
      required this.title,
      this.description,
      this.trailing,
      this.onTap});

  final String title;
  final String? description;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 45),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Expanded(
              child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: colors.onSurface)),
              if (description != null) ...[
                const SizedBox(height: 3),
                Text(description!,
                    style: TextStyle(
                        fontSize: 11, color: colors.onSurfaceVariant)),
              ],
            ],
          )),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
        ]),
      ),
    );
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
  }
}
