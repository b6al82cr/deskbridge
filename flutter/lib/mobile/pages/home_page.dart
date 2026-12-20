import 'package:flutter/material.dart';
import 'package:flutter_hbb/mobile/pages/server_page.dart';
import 'package:flutter_hbb/mobile/pages/settings_page.dart';
import 'package:flutter_hbb/web/settings_page.dart';
import 'package:get/get.dart';
import '../../common.dart';
import '../../common/deskbridge_appearance.dart';
import '../../common/widgets/chat_page.dart';
import '../../common/widgets/peer_tab_page.dart';
import '../../models/platform_model.dart';
import '../../models/state_model.dart';
import 'connection_page.dart';

abstract class PageShape extends Widget {
  final String title = "";
  final Widget icon = Icon(null);
  final List<Widget> appBarActions = [];
}

class HomePage extends StatefulWidget {
  static final homeKey = GlobalKey<HomePageState>();

  HomePage() : super(key: homeKey);

  @override
  HomePageState createState() => HomePageState();
}

class HomePageState extends State<HomePage> {
  var _selectedIndex = 0;
  int get selectedIndex => _selectedIndex;
  final List<PageShape> _pages = [];
  int _chatPageTabIndex = -1;
  bool get isChatPageCurrentTab => isAndroid
      ? _selectedIndex == _chatPageTabIndex
      : false; // change this when ios have chat page

  void refreshPages() {
    setState(() {
      initPages();
    });
  }

  @override
  void initState() {
    super.initState();
    initPages();
  }

  void initPages() {
    _pages.clear();
    if (!bind.isIncomingOnly()) {
      _pages.add(ConnectionPage(
          key: isAndroid ? const ValueKey('deskbridge-directory') : null,
          appBarActions: []));
      _pages.add(isAndroid
          ? ConnectionPage(
              key: const ValueKey('deskbridge-directory'),
              appBarActions: [],
              devicesOnly: true)
          : _DevicesPage());
    }
    if (isAndroid && !bind.isOutgoingOnly()) {
      _chatPageTabIndex = _pages.length;
      _pages.addAll([ChatPage(type: ChatPageType.mobileMain), ServerPage()]);
    }
    _pages.add(SettingsPage(
        onOpenDevices:
            isAndroid && !bind.isIncomingOnly() ? () => _selectPage(1) : null));
  }

  @override
  Widget build(BuildContext context) {
    final page = _pages[_selectedIndex];
    return WillPopScope(
        onWillPop: () async {
          if (_selectedIndex != 0) {
            setState(() {
              _selectedIndex = 0;
            });
          } else {
            return true;
          }
          return false;
        },
        child: DeskBridgeBackdrop(
            child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            centerTitle: false,
            backgroundColor: Colors.transparent,
            toolbarHeight: isAndroid ? 51 : null,
            flexibleSpace: isAndroid
                ? const DeskBridgeGlass(
                    radius: 0, readability: .30, child: SizedBox.expand())
                : null,
            title: isAndroid && !isChatPageCurrentTab
                ? Row(children: [
                    Icon(Icons.device_hub_rounded,
                        size: 19, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 7),
                    Text(_tabLabel(page),
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w700)),
                  ])
                : appTitle(),
            actions: [
              ...page.appBarActions,
              if (isAndroid && page is! SettingsPage)
                IconButton(
                  tooltip: deskBridgeText(context, 'Appearance', '外观'),
                  icon: const Icon(Icons.dark_mode_outlined, size: 19),
                  onPressed: _openAppearance,
                ),
            ],
          ),
          bottomNavigationBar: isAndroid
              ? _floatingNavigation(context)
              : BottomNavigationBar(
                  key: navigationBarKey,
                  items: _pages
                      .map((page) => BottomNavigationBarItem(
                          icon: page.icon, label: page.title))
                      .toList(),
                  currentIndex: _selectedIndex,
                  type: BottomNavigationBarType.fixed,
                  selectedItemColor: MyTheme.accent, //
                  unselectedItemColor: MyTheme.darkGray,
                  onTap: _selectPage,
                ),
          body: page,
        )));
  }

  void _openAppearance() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => DeskBridgeBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar:
              AppBar(title: Text(deskBridgeText(context, 'Appearance', '外观'))),
          body: SettingsPage(openAppearance: true),
        ),
      ),
    ));
  }

  void _selectPage(int index) {
    if (_selectedIndex == index) return;
    setState(() {
      _selectedIndex = index;
      if (isChatPageCurrentTab) {
        gFFI.chatModel.hideChatIconOverlay();
        gFFI.chatModel.hideChatWindowOverlay();
        gFFI.chatModel
            .mobileClearClientUnread(gFFI.chatModel.currentKey.connId);
      }
    });
  }

  String _tabLabel(PageShape page) {
    if (page is ConnectionPage) {
      return page.devicesOnly
          ? deskBridgeText(context, 'My devices', '我的设备')
          : deskBridgeText(context, 'Connect', '连接');
    }
    return page.title;
  }

  Widget _floatingNavigation(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
    return DeskBridgeGlass(
      key: navigationBarKey,
      radius: 0,
      readability: .48,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(5, 3, 5, 4),
        child: Row(children: [
          for (var i = 0; i < _pages.length; i++)
            Expanded(
              child: Semantics(
                button: true,
                selected: _selectedIndex == i,
                child: Material(
                  color: _selectedIndex == i
                      ? colors.primary.withOpacity(.12)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _selectPage(i),
                    child: SizedBox(
                      height: wide ? 43 : 53,
                      child: IconTheme(
                        data: IconThemeData(
                            size: wide ? 17 : 19,
                            color: _selectedIndex == i
                                ? colors.primary
                                : colors.onSurfaceVariant),
                        child: Flex(
                          direction: wide ? Axis.horizontal : Axis.vertical,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _pages[i].icon,
                            const SizedBox(width: 4, height: 3),
                            Flexible(
                                child: Text(_tabLabel(_pages[i]),
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 1,
                                    style: TextStyle(
                                        fontSize: wide ? 12 : 10,
                                        color: _selectedIndex == i
                                            ? colors.primary
                                            : colors.onSurfaceVariant,
                                        fontWeight: FontWeight.w600))),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }

  Widget appTitle() {
    final currentUser = gFFI.chatModel.currentUser;
    final currentKey = gFFI.chatModel.currentKey;
    if (isChatPageCurrentTab &&
        currentUser != null &&
        currentKey.peerId.isNotEmpty) {
      final connected =
          gFFI.serverModel.clients.any((e) => e.id == currentKey.connId);
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Tooltip(
            message: currentKey.isOut
                ? translate('Outgoing connection')
                : translate('Incoming connection'),
            child: Icon(
              currentKey.isOut
                  ? Icons.call_made_rounded
                  : Icons.call_received_rounded,
            ),
          ),
          Expanded(
            child: Center(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    "${currentUser.firstName}   ${currentUser.id}",
                  ),
                  if (connected)
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color.fromARGB(255, 133, 246, 199)),
                    ).marginSymmetric(horizontal: 2),
                ],
              ),
            ),
          ),
        ],
      );
    }
    return const Text('DeskBridge',
        style: TextStyle(fontWeight: FontWeight.w700));
  }
}

class _DevicesPage extends StatelessWidget implements PageShape {
  @override
  final String title = translate('Devices');

  @override
  final Widget icon = const Icon(Icons.devices_rounded);

  @override
  final List<Widget> appBarActions = const [];

  @override
  Widget build(BuildContext context) => const PeerTabPage();
}

class WebHomePage extends StatelessWidget {
  final connectionPage =
      ConnectionPage(appBarActions: <Widget>[const WebSettingsPage()]);

  @override
  Widget build(BuildContext context) {
    stateGlobal.isInMainPage = true;
    handleUnilink(context);
    return Scaffold(
      // backgroundColor: MyTheme.grayBg,
      appBar: AppBar(
        centerTitle: true,
        title: Text("${bind.mainGetAppNameSync()} (Preview)"),
        actions: connectionPage.appBarActions,
      ),
      body: connectionPage,
    );
  }

  handleUnilink(BuildContext context) {
    if (webInitialLink.isEmpty) {
      return;
    }
    final link = webInitialLink;
    webInitialLink = '';
    final splitter = ["/#/", "/#", "#/", "#"];
    var fakelink = '';
    for (var s in splitter) {
      if (link.contains(s)) {
        var list = link.split(s);
        if (list.length < 2 || list[1].isEmpty) {
          return;
        }
        list.removeAt(0);
        fakelink = "rustdesk://${list.join(s)}";
        break;
      }
    }
    if (fakelink.isEmpty) {
      return;
    }
    final uri = Uri.tryParse(fakelink);
    if (uri == null) {
      return;
    }
    final args = urlLinkToCmdArgs(uri);
    if (args == null || args.isEmpty) {
      return;
    }
    bool isFileTransfer = false;
    bool isViewCamera = false;
    bool isTerminal = false;
    String? id;
    String? password;
    var loginMethod = '';
    for (int i = 0; i < args.length; i++) {
      switch (args[i]) {
        case '--connect':
        case '--play':
          id = args[i + 1];
          i++;
          break;
        case '--file-transfer':
          isFileTransfer = true;
          id = args[i + 1];
          i++;
          break;
        case '--view-camera':
          isViewCamera = true;
          id = args[i + 1];
          i++;
          break;
        case '--terminal':
          isTerminal = true;
          id = args[i + 1];
          i++;
          break;
        case '--terminal-admin':
          setEnvTerminalAdmin();
          isTerminal = true;
          id = args[i + 1];
          i++;
          break;
        case '--password':
          password = args[i + 1];
          i++;
          break;
        case '--request-approval':
          loginMethod = 'request-approval';
          break;
        default:
          break;
      }
    }
    if (id != null) {
      connect(context, id,
          isFileTransfer: isFileTransfer,
          isViewCamera: isViewCamera,
          isTerminal: isTerminal,
          loginMethod: loginMethod,
          password: password);
    }
  }
}
