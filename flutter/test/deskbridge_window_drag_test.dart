import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/deskbridge_appearance.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/main.dart' as app;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:flutter_test/flutter_test.dart' hide isWindows;
import 'package:visibility_detector/visibility_detector.dart';

class _WindowBinding extends Fake implements RustdeskImpl {
  @override
  bool isIncomingOnly({dynamic hint}) => false;

  @override
  bool isOutgoingOnly({dynamic hint}) => false;

  @override
  int getDoubleClickTime({dynamic hint}) => 500;

  @override
  String mainGetLocalOption({required String key, dynamic hint}) =>
      key == 'deskbridge-appearance-style' ? 'glass' : '';

  @override
  String translate({
    required String name,
    required String locale,
    dynamic hint,
  }) =>
      name;
}

void main() {
  testWidgets(
      'Windows DeskBridge caption stays draggable without duplicating the workspace brand',
      (tester) async {
    platformFFI.setBindingForTesting(_WindowBinding());
    final controller = DesktopTabController(tabType: DesktopTabType.main)
      ..add(TabInfo(
          key: kTabLabelHomePage,
          label: kTabLabelHomePage,
          page: const SizedBox.shrink()));
    final calls = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('window_manager');
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return false;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      stateGlobal.setMaximized(false);
    });
    await tester.pumpWidget(MaterialApp(
      theme: MyTheme.lightTheme,
      home: Scaffold(
        body: DesktopTab(
            controller: controller,
            showTitle: true,
            showLogo: false,
            showTabStrip: false),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 550));

    final caption = find.byKey(const ValueKey('deskbridge-window-caption'));
    final glass = tester.widget<DeskBridgeGlass>(caption);
    expect(glass.preferenceSurface, isTrue);
    expect(glass.outlineOpacity, lessThan(.25));
    final workspaceRail =
        find.byKey(const ValueKey('deskbridge-workspace-sidebar-underlay'));
    expect(tester.getTopLeft(workspaceRail).dy, tester.getTopLeft(caption).dy);
    expect(tester.getBottomLeft(workspaceRail).dy,
        greaterThan(tester.getBottomLeft(caption).dy));
    expect(tester.getTopRight(workspaceRail).dx, tester.getTopLeft(caption).dx);
    expect(find.text('DeskBridge'), findsNothing);
    expect(find.text('RustDesk'), findsNothing);
    for (final label in ['Minimize', 'Maximize', 'Close']) {
      expect(find.byTooltip(label), findsOneWidget);
      expect(tester.getSize(find.byTooltip(label)).width, 46);
    }
    await tester.dragFrom(
        Offset(20, tester.getCenter(caption).dy), const Offset(70, 30));

    final centerOfBlankTitle = Offset(240, tester.getCenter(caption).dy);
    await tester.dragFrom(centerOfBlankTitle, const Offset(70, 30));
    expect(calls.where((method) => method == 'startDragging'), hasLength(2));

    await tester.tapAt(centerOfBlankTitle);
    await tester.tapAt(centerOfBlankTitle);
    await tester.pump();
    expect(calls, contains('maximize'));

    await tester.tap(find.byTooltip('Minimize'));
    expect(calls, contains('minimize'));
    expect(calls.where((method) => method == 'startDragging'), hasLength(2));
  }, skip: !isWindows);

  testWidgets('remote tab contour follows selection and keeps new tab last',
      (tester) async {
    platformFFI.setBindingForTesting(_WindowBinding());
    const channel = MethodChannel('mixin.one/flutter_multi_window');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => false);
    final oldWindowId = app.kWindowId;
    app.kWindowId = 1;
    final visibility = VisibilityDetectorController.instance;
    final oldInterval = visibility.updateInterval;
    visibility.updateInterval = Duration.zero;
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      app.kWindowId = oldWindowId;
      visibility.updateInterval = oldInterval;
    });
    final controller =
        DesktopTabController(tabType: DesktopTabType.remoteScreen)
          ..add(TabInfo(
            key: 'sample-one',
            label: 'First computer',
            selectedIcon: Icons.desktop_windows_outlined,
            unselectedIcon: Icons.desktop_windows_outlined,
            page: const SizedBox.shrink(),
          ))
          ..add(TabInfo(
            key: 'sample-two',
            label: 'Second computer',
            selectedIcon: Icons.desktop_windows_outlined,
            unselectedIcon: Icons.desktop_windows_outlined,
            page: const SizedBox.shrink(),
          ));
    await tester.pumpWidget(MaterialApp(
      theme: MyTheme.lightTheme,
      home: Scaffold(body: DesktopTab(controller: controller)),
    ));
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pumpAndSettle();

    final active = find.byKey(const ValueKey('deskbridge-active-remote-tab'));
    final sill = find.byKey(const ValueKey('deskbridge-remote-tab-sill'));
    final add = find.byTooltip('New Connection');
    expect(stateGlobal.tabBarHeight, kDesktopRemoteSessionTabBarHeight);
    expect(tester.getSize(active).width, greaterThanOrEqualTo(156));
    expect(tester.getSize(add).height, greaterThanOrEqualTo(41));
    final activeSurface = tester.widget<Material>(active);
    final bounds = Offset.zero & tester.getSize(active);
    final contour = activeSurface.shape!.getOuterPath(bounds);
    expect(contour.contains(Offset(4, bounds.center.dy)), isFalse);
    expect(contour.contains(Offset(4, bounds.bottom - .5)), isTrue);
    expect(contour.contains(Offset(bounds.center.dx, 1)), isTrue);
    expect(activeSurface.color, tester.widget<ColoredBox>(sill).color);
    expect(tester.getBottomLeft(active).dy, tester.getBottomLeft(sill).dy);
    expect(
        tester.getTopLeft(sill).dy, lessThan(tester.getBottomLeft(active).dy));

    final close = find.byIcon(Icons.close);
    expect(
        tester.getTopLeft(add).dx, greaterThan(tester.getTopRight(close).dx));
    expect(tester.getTopLeft(close).dx,
        greaterThan(tester.getTopRight(find.text('Second computer')).dx));
    final remoteIcon =
        tester.widgetList<Icon>(find.byIcon(Icons.desktop_windows_outlined));
    expect(remoteIcon.map((icon) => icon.color),
        everyElement(MyTheme.lightTheme.colorScheme.onSurface));
    await tester.tap(find.text('First computer'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: active, matching: find.text('First computer')),
        findsOneWidget);
    expect(tester.getTopLeft(add).dx,
        greaterThan(tester.getTopRight(find.text('Second computer')).dx));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(stateGlobal.tabBarHeight, kDesktopRemoteTabBarHeight);
  }, skip: !isDesktop);
}
