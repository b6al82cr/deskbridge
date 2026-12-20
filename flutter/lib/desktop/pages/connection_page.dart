import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:window_manager/window_manager.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import '../../utils/multi_window_manager.dart';

import '../../common.dart';
import '../../common/deskbridge_appearance.dart';
import '../../common/widgets/deskbridge_connection_menu.dart';
import '../../common/widgets/deskbridge_directory.dart';
import '../../common/widgets/deskbridge_relay_toggle.dart';
import '../../models/deskbridge_saved_devices.dart';
import '../../common/formatter/id_formatter.dart';
import '../../common/widgets/autocomplete.dart';
import '../../common/widgets/peers_view.dart';
import '../../models/platform_model.dart';

class OnlineStatusWidget extends StatefulWidget {
  const OnlineStatusWidget(
      {Key? key, this.onSvcStatusChanged, this.compact = false})
      : super(key: key);

  final VoidCallback? onSvcStatusChanged;
  final bool compact;

  @override
  State<OnlineStatusWidget> createState() => _OnlineStatusWidgetState();
}

/// State for the connection page.
class _OnlineStatusWidgetState extends State<OnlineStatusWidget> {
  final _svcStopped = Get.find<RxBool>(tag: 'stop-service');
  final _svcIsUsingPublicServer = true.obs;
  Timer? _updateTimer;
  final _outgoingDesktop = false.obs;
  final _connectedSessionCount = 0.obs;
  bool _updating = false;

  double get em => 14.0;
  double? get height => bind.isIncomingOnly() ? null : em * 3;

  void onUsePublicServerGuide() {
    const url = "https://rustdesk.com/pricing";
    canLaunchUrlString(url).then((can) {
      if (can) {
        launchUrlString(url);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _updateTimer = periodic_immediate(Duration(seconds: 1), () async {
      updateStatus();
    });
  }

  @override
  void dispose() {
    _updateTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.compact) {
      return Obx(() {
        final stopped = _svcStopped.value;
        final status = stateGlobal.svcStatus.value;
        final outgoing = _outgoingDesktop.value;
        final incomingReady = !stopped && status == SvcStatus.ready;
        final ready = incomingReady || outgoing;
        final localStatus = stopped
            ? translate('Service is not running')
            : incomingReady
                ? deskBridgeText(
                    context, 'Ready for incoming connections', '可接收远控')
                : status == SvcStatus.connecting
                    ? deskBridgeText(
                        context, 'Registering this device…', '本机正在注册…')
                    : deskBridgeText(context, 'Incoming access is unavailable',
                        '本机暂时无法接收远控');
        final label = ready
            ? deskBridgeText(context, 'Ready', '已就绪')
            : deskBridgeText(context, 'Can start a connection', '可发起连接');
        final showGuide = !outgoing &&
            incomingReady &&
            _svcIsUsingPublicServer.value &&
            !bind.isCustomClient();
        final color = ready
            ? const Color(0xff239b72)
            : Theme.of(context).colorScheme.onSurfaceVariant;
        final outgoingStatus =
            deskBridgeText(context, 'Remote session active', '远控进行中');
        final connectedSessions = _connectedSessionCount.value;
        final labelStyle = Theme.of(context).textTheme.labelSmall;
        final countLabel = connectedSessions == 1
            ? deskBridgeText(context, '· 1 session', '· 1 个会话')
            : deskBridgeText(context, '· $connectedSessions sessions',
                '· $connectedSessions 个会话');
        final countStyle = labelStyle?.copyWith(
            fontSize: 10.5,
            letterSpacing: 0,
            color: Theme.of(context).colorScheme.onSurfaceVariant);
        final statusRow = Row(mainAxisSize: MainAxisSize.min, children: [
          DecoratedBox(
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            child: const SizedBox.square(dimension: 7),
          ),
          const SizedBox(width: 6),
          Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: labelStyle)),
          const SizedBox(width: 3),
          Text(countLabel, maxLines: 1, style: countStyle),
          if (stopped && !outgoing) ...[
            const SizedBox(width: 4),
            const Icon(Icons.play_arrow, size: 14),
          ],
        ]);
        final closeButton = _closeAllButton(context);
        return LayoutBuilder(builder: (context, constraints) {
          final narrow = constraints.maxWidth < 180;
          return Tooltip(
            message: outgoing
                ? '$outgoingStatus · $localStatus'
                : stopped
                    ? translate('Start service')
                    : showGuide
                        ? translate('setup_server_tip')
                        : localStatus,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: stopped && !outgoing
                  ? () => start_service(true)
                  : (showGuide ? onUsePublicServerGuide : null),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                child: narrow
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          statusRow,
                          const SizedBox(height: 4),
                          Padding(
                            padding: const EdgeInsets.only(left: 15),
                            child: closeButton,
                          ),
                        ],
                      )
                    : Row(children: [
                        Expanded(child: statusRow),
                        const SizedBox(width: 2),
                        closeButton,
                      ]),
              ),
            ),
          );
        });
      });
    }
    final isIncomingOnly = bind.isIncomingOnly();
    startServiceWidget() => Offstage(
          offstage: !_svcStopped.value,
          child: InkWell(
                  onTap: () async {
                    await start_service(true);
                  },
                  child: Text(translate("Start service"),
                      style: TextStyle(
                          decoration: TextDecoration.underline, fontSize: em)))
              .marginOnly(left: em),
        );

    setupServerWidget() => Flexible(
          child: Offstage(
            offstage: !(!_svcStopped.value &&
                stateGlobal.svcStatus.value == SvcStatus.ready &&
                _svcIsUsingPublicServer.value),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(', ', style: TextStyle(fontSize: em)),
                Flexible(
                  child: InkWell(
                    onTap: onUsePublicServerGuide,
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            translate('setup_server_tip'),
                            style: TextStyle(
                                decoration: TextDecoration.underline,
                                fontSize: em),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              ],
            ),
          ),
        );

    basicWidget() => Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              height: 8,
              width: 8,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                color: _svcStopped.value ||
                        stateGlobal.svcStatus.value == SvcStatus.connecting
                    ? kColorWarn
                    : (stateGlobal.svcStatus.value == SvcStatus.ready
                        ? Color.fromARGB(255, 50, 190, 166)
                        : Color.fromARGB(255, 224, 79, 95)),
              ),
            ).marginSymmetric(horizontal: em),
            Container(
              width: isIncomingOnly ? 226 : null,
              child: _buildConnStatusMsg(),
            ),
            // stop
            if (!isIncomingOnly) startServiceWidget(),
            // ready && public
            // No need to show the guide if is custom client.
            if (!isIncomingOnly) setupServerWidget(),
          ],
        );

    return Container(
      height: height,
      child: Obx(() => isIncomingOnly
          ? Column(
              children: [
                basicWidget(),
                Align(
                        child: startServiceWidget(),
                        alignment: Alignment.centerLeft)
                    .marginOnly(top: 2.0, left: 22.0),
              ],
            )
          : basicWidget()),
    ).paddingOnly(right: isIncomingOnly ? 8 : 0);
  }

  _buildConnStatusMsg() {
    widget.onSvcStatusChanged?.call();
    return Text(
      _svcStopped.value
          ? translate("Service is not running")
          : stateGlobal.svcStatus.value == SvcStatus.connecting
              ? translate("connecting_status")
              : stateGlobal.svcStatus.value == SvcStatus.notReady
                  ? translate("not_ready_status")
                  : translate('Ready'),
      style: TextStyle(fontSize: em),
    );
  }

  Future<void> _closeAllConnections() async {
    try {
      await bind.mainCloseAllConnections();
      if (mounted) _connectedSessionCount.value = 0;
      await rustDeskWinManager.closeAllSessionWindows();
    } catch (e) {
      debugPrint('Failed to close all connections: $e');
    }
  }

  Widget _closeAllButton(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // Same style as the device card's Connect button, scaled down 1:1.
    final style = deskBridgeDesktopActionStyle(colors, primary: true).copyWith(
      minimumSize: const WidgetStatePropertyAll(Size.zero),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 9, vertical: 10)),
      shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
      side: WidgetStatePropertyAll(
          BorderSide(color: colors.onSurface.withOpacity(.42))),
      textStyle: const WidgetStatePropertyAll(TextStyle(
        fontSize: 9.5,
        height: 1.05,
        fontWeight: FontWeight.w500,
        letterSpacing: 0,
      )),
    );
    return Tooltip(
      message: deskBridgeText(context, 'Close all connections', '关闭所有连接'),
      child: OutlinedButton(
        style: style,
        onPressed: _closeAllConnections,
        child: Text(
          deskBridgeText(context, 'Close all', '关闭所有连接'),
          maxLines: 1,
        ),
      ),
    );
  }

  Future<void> updateStatus() async {
    if (_updating) return;
    _updating = true;
    try {
      if (widget.compact) {
        final outgoing = await rustDeskWinManager.hasLiveOutgoingDesktop();
        if (!mounted) return;
        _outgoingDesktop.value = outgoing;
      }
      final response = await bind.mainGetConnectStatus();
      if (!mounted || response.isEmpty) return;
      final status = jsonDecode(response) as Map<String, dynamic>;
      stateGlobal.svcStatus.value = switch (status['status_num']) {
        0 => SvcStatus.connecting,
        1 => SvcStatus.ready,
        _ => SvcStatus.notReady,
      };
      final incoming = status['video_conn_count'];
      if (incoming is int) stateGlobal.videoConnCount.value = incoming;
      final sessions = status['connected_session_count'];
      if (sessions is int) _connectedSessionCount.value = sessions;
      final usingPublicServer = await bind.mainIsUsingPublicServer();
      if (mounted) _svcIsUsingPublicServer.value = usingPublicServer;
    } on FormatException catch (error) {
      debugPrint('Unable to read the local service status: $error');
    } finally {
      _updating = false;
    }
  }
}

/// Connection page for connecting to a remote peer.
class ConnectionPage extends StatefulWidget {
  const ConnectionPage({
    Key? key,
    required this.section,
    this.onSectionChanged,
  }) : super(key: key);

  final DeskBridgeDesktopSection section;
  final ValueChanged<DeskBridgeDesktopSection>? onSectionChanged;

  @override
  State<ConnectionPage> createState() => _ConnectionPageState();
}

enum DeskBridgeDesktopSection { connect, devices, history }

/// State for the connection page.
class _ConnectionPageState extends State<ConnectionPage> with WindowListener {
  /// Controller for the id input bar.
  final _idController = IDTextEditingController();

  final RxBool _idInputFocused = false.obs;
  final FocusNode _idFocusNode = FocusNode();
  final TextEditingController _idEditingController = TextEditingController();

  String selectedConnectionType = 'Connect';

  bool isWindowMinimized = false;

  final AllPeersLoader _allPeersLoader = AllPeersLoader();
  final _savedDevices = DeskBridgeSavedDevices();

  // Recent connection IDs stay masked until the user asks to see them.
  final Set<String> _revealedRecentIds = {};

  // https://github.com/flutter/flutter/issues/157244
  Iterable<Peer> _autocompleteOpts = [];

  @override
  void didUpdateWidget(covariant ConnectionPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.section != widget.section &&
        widget.section == DeskBridgeDesktopSection.devices) {
      _savedDevices.reload();
    }
  }

  @override
  void initState() {
    super.initState();
    _allPeersLoader.init(setState);
    _savedDevices.start();
    _idFocusNode.addListener(onFocusChanged);
    if (_idController.text.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final lastRemoteId = await bind.mainGetLastRemoteId();
        if (mounted && lastRemoteId != _idController.id) {
          setState(() {
            _idController.id = lastRemoteId;
          });
        }
      });
    }
    Get.put<TextEditingController>(_idEditingController);
    Get.put<IDTextEditingController>(_idController);
    windowManager.addListener(this);
  }

  @override
  void dispose() {
    _idController.dispose();
    windowManager.removeListener(this);
    _allPeersLoader.clear();
    _savedDevices.dispose();
    _idFocusNode.removeListener(onFocusChanged);
    _idFocusNode.dispose();
    _idEditingController.dispose();
    if (Get.isRegistered<IDTextEditingController>()) {
      Get.delete<IDTextEditingController>();
    }
    if (Get.isRegistered<TextEditingController>()) {
      Get.delete<TextEditingController>();
    }
    super.dispose();
  }

  @override
  void onWindowEvent(String eventName) {
    super.onWindowEvent(eventName);
    if (eventName == 'minimize') {
      isWindowMinimized = true;
    } else if (eventName == 'maximize' || eventName == 'restore') {
      if (isWindowMinimized && isWindows) {
        // windows can't update when minimized.
        Get.forceAppUpdate();
      }
      isWindowMinimized = false;
    }
  }

  @override
  void onWindowEnterFullScreen() {
    // Remove edge border by setting the value to zero.
    stateGlobal.resizeEdgeSize.value = 0;
  }

  @override
  void onWindowLeaveFullScreen() {
    // Restore edge border to default edge size.
    stateGlobal.resizeEdgeSize.value = stateGlobal.isMaximized.isTrue
        ? kMaximizeEdgeSize
        : windowResizeEdgeSize;
  }

  @override
  void onWindowClose() {
    super.onWindowClose();
    bind.mainOnMainWindowClose();
  }

  void onFocusChanged() {
    _idInputFocused.value = _idFocusNode.hasFocus;
    if (_idFocusNode.hasFocus) {
      if (_allPeersLoader.needLoad) {
        _allPeersLoader.getAllPeers();
      }

      final textLength = _idEditingController.value.text.length;
      // Select all to facilitate removing text, just following the behavior of address input of chrome.
      _idEditingController.selection =
          TextSelection(baseOffset: 0, extentOffset: textLength);
    }
  }

  @override
  Widget build(BuildContext context) => _buildSection(context);

  String _text(BuildContext context, String english, String chinese) =>
      deskBridgeText(context, english, chinese);

  Widget _buildSection(BuildContext context) {
    final title = switch (widget.section) {
      DeskBridgeDesktopSection.connect =>
        _text(context, 'Remote connection', '远程连接'),
      DeskBridgeDesktopSection.devices => _text(context, 'My devices', '我的设备'),
      DeskBridgeDesktopSection.history =>
        _text(context, 'Recent connections', '最近连接'),
    };
    final subtitle = switch (widget.section) {
      DeskBridgeDesktopSection.connect => _text(
          context,
          'Enter a device ID or connect from your directory.',
          '输入设备 ID，或从设备列表发起连接。'),
      DeskBridgeDesktopSection.devices => _text(context,
          'Your saved devices, grouped by availability.', '已保存的设备按在线状态分组。'),
      DeskBridgeDesktopSection.history => _text(context,
          'Reconnect to a device you visited recently.', '重新连接最近访问过的设备。'),
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 22, 24, 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(title,
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
              ])),
          if (widget.section == DeskBridgeDesktopSection.connect)
            const DeskBridgeRelayToggle(),
        ]),
      ),
      if (widget.section == DeskBridgeDesktopSection.connect)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: _buildRemoteIDTextField(context),
        ),
      Expanded(
        child: ListenableBuilder(
          listenable: deskBridgeAppearanceListenable,
          builder: (context, _) => _buildSectionContent(context),
        ),
      ),
    ]);
  }

  Widget _buildSectionContent(BuildContext context) {
    if (widget.section == DeskBridgeDesktopSection.history) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
        child: RecentPeersView(menuPadding: kDesktopMenuPadding),
      );
    }
    if (widget.section == DeskBridgeDesktopSection.devices) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          DeskBridgeSavedDirectory(
            model: _savedDevices,
            showTitle: false,
            suggestedId: () => _idController.id,
            desktop: true,
          ),
        ]),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DeskBridgeSavedDirectory(
          model: _savedDevices,
          showTitle: true,
          suggestedId: () => _idController.id,
          desktop: true,
        ),
        const SizedBox(height: 20),
        if (deskBridgeHomeLayout() == deskBridgeHomeLayoutCards)
          DeskBridgeGlass(
            preferenceSurface: true,
            radius: 13,
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _recentHeader(context),
                const SizedBox(height: 6),
                _recentPreview(context, cardMode: true),
              ],
            ),
          )
        else ...[
          _recentHeader(context),
          _recentPreview(context, cardMode: false),
        ],
      ]),
    );
  }

  Widget _recentHeader(BuildContext context) => Row(children: [
        Expanded(
            child: Text(_text(context, 'Recent connections', '最近连接'),
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w600))),
        TextButton(
          onPressed: () =>
              widget.onSectionChanged?.call(DeskBridgeDesktopSection.history),
          child: Text(_text(context, 'All history', '全部记录')),
        ),
      ]);

  String _recentName(BuildContext context, Peer peer) {
    final name = deskBridgePeerName(peer);
    return trimID(name) == trimID(peer.id)
        ? _text(context, 'Remote device', '远程设备')
        : name;
  }

  Widget _recentPreview(BuildContext context, {required bool cardMode}) {
    final model = gFFI.recentPeersModel;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final peers = model.peers.take(2).toList(growable: false);
        final colors = Theme.of(context).colorScheme;
        Widget row(Peer peer) => Row(children: [
              deskBridgeRecentDeviceCover(peer),
              const SizedBox(width: 10),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(_recentName(context, peer),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    Row(children: [
                      Flexible(
                        child: Text(
                            _revealedRecentIds.contains(peer.id)
                                ? formatID(peer.id)
                                : formatID(peer.id)
                                    .replaceAll(RegExp(r'\S'), '•'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 12, color: colors.onSurfaceVariant)),
                      ),
                      IconButton(
                        tooltip: _revealedRecentIds.contains(peer.id)
                            ? _text(context, 'Hide ID', '隐藏 ID')
                            : _text(context, 'Show ID', '显示 ID'),
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(
                            width: 26, height: 26),
                        padding: EdgeInsets.zero,
                        style: ButtonStyle(
                          splashFactory: NoSplash.splashFactory,
                          overlayColor: WidgetStateProperty.resolveWith(
                              (states) => states.contains(WidgetState.focused)
                                  ? null
                                  : Colors.transparent),
                        ),
                        onPressed: () => setState(() {
                          if (!_revealedRecentIds.remove(peer.id)) {
                            _revealedRecentIds.add(peer.id);
                          }
                        }),
                        icon: Icon(
                          _revealedRecentIds.contains(peer.id)
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                          size: 15,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ]),
                  ])),
              IconButton(
                tooltip: _text(context, 'Reconnect', '重新连接'),
                onPressed: () => connect(context, peer.id),
                icon: const Icon(Icons.arrow_forward_rounded, size: 18),
              ),
            ]);
        if (peers.isEmpty) {
          return Padding(
            padding: EdgeInsets.symmetric(
                vertical: cardMode ? 10 : 14, horizontal: cardMode ? 2 : 0),
            child: Text(_text(context, 'No recent connections', '暂无连接记录'),
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant)),
          );
        }
        if (cardMode) {
          return Column(children: [
            for (final (index, peer) in peers.indexed) ...[
              if (index != 0) const SizedBox(height: 6),
              DeskBridgeGlass(
                preferenceSurface: true,
                radius: 9,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: row(peer),
                ),
              ),
            ],
          ]);
        }
        return DeskBridgeGlass(
          radius: 13,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(children: [
            for (final (index, peer) in peers.indexed) ...[
              if (index != 0) const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: row(peer),
              ),
            ],
          ]),
        );
      },
    );
  }

  /// Callback for the connect button.
  /// Connects to the selected peer.
  void onConnect(
      {bool isFileTransfer = false,
      bool isViewCamera = false,
      bool isTerminal = false,
      bool isTcpTunneling = false}) {
    var id = _idController.id;
    connect(context, id,
        isFileTransfer: isFileTransfer,
        isViewCamera: isViewCamera,
        isTerminal: isTerminal,
        isTcpTunneling: isTcpTunneling);
  }

  /// UI for the remote ID TextField.
  /// Search for a peer.
  Widget _buildRemoteIDTextField(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final line = colors.onSurface.withOpacity(.20);
    OutlineInputBorder fieldBorder(Color color) => OutlineInputBorder(
          borderSide: BorderSide(color: color),
          borderRadius: BorderRadius.circular(10),
        );
    final field = RawAutocomplete<Peer>(
      optionsBuilder: (TextEditingValue textEditingValue) {
        if (textEditingValue.text == '') {
          _autocompleteOpts = const Iterable<Peer>.empty();
        } else if (_allPeersLoader.peers.isEmpty &&
            !_allPeersLoader.isPeersLoaded) {
          Peer emptyPeer = Peer(
            id: '',
            username: '',
            hostname: '',
            alias: '',
            platform: '',
            tags: [],
            hash: '',
            password: '',
            forceAlwaysRelay: false,
            rdpPort: '',
            rdpUsername: '',
            loginName: '',
            device_group_name: '',
            note: '',
          );
          _autocompleteOpts = [emptyPeer];
        } else {
          String textWithoutSpaces = textEditingValue.text.replaceAll(" ", "");
          if (int.tryParse(textWithoutSpaces) != null) {
            textEditingValue = TextEditingValue(
              text: textWithoutSpaces,
              selection: textEditingValue.selection,
            );
          }
          String textToFind = textEditingValue.text.toLowerCase();
          _autocompleteOpts = _allPeersLoader.peers
              .where((peer) =>
                  peer.id.toLowerCase().contains(textToFind) ||
                  peer.username.toLowerCase().contains(textToFind) ||
                  peer.hostname.toLowerCase().contains(textToFind) ||
                  peer.alias.toLowerCase().contains(textToFind))
              .toList();
          _allPeersLoader.queryOnlines(_autocompleteOpts);
        }
        return _autocompleteOpts;
      },
      focusNode: _idFocusNode,
      textEditingController: _idEditingController,
      fieldViewBuilder: (
        BuildContext context,
        TextEditingController fieldTextEditingController,
        FocusNode fieldFocusNode,
        VoidCallback onFieldSubmitted,
      ) {
        updateTextAndPreserveSelection(
            fieldTextEditingController, _idController.text);
        return Obx(() => TextField(
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.visiblePassword,
              focusNode: fieldFocusNode,
              style: const TextStyle(
                fontSize: 16,
                letterSpacing: .45,
                height: 1.4,
              ),
              maxLines: 1,
              cursorColor: Theme.of(context).textTheme.titleLarge?.color,
              decoration: InputDecoration(
                  filled: true,
                  fillColor: colors.surface.withOpacity(.32),
                  enabledBorder: fieldBorder(line),
                  focusedBorder: fieldBorder(colors.primary),
                  prefixIcon: Icon(Icons.tag_rounded,
                      size: 17, color: colors.onSurfaceVariant),
                  prefixIconConstraints: const BoxConstraints(minWidth: 34),
                  counterText: '',
                  hintText: _idInputFocused.value
                      ? null
                      : _text(context, 'Enter device ID', '输入设备 ID'),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 9)),
              controller: fieldTextEditingController,
              inputFormatters: [IDTextInputFormatter()],
              onChanged: (v) {
                _idController.id = v;
              },
              onSubmitted: (_) {
                onConnect();
              },
            ).workaroundFreezeLinuxMint());
      },
      onSelected: (option) {
        setState(() {
          _idController.id = option.id;
          FocusScope.of(context).unfocus();
        });
      },
      optionsViewBuilder: (BuildContext context,
          AutocompleteOnSelected<Peer> onSelected, Iterable<Peer> options) {
        options = _autocompleteOpts;
        double maxHeight = options.length * 50;
        if (options.length == 1) {
          maxHeight = 52;
        } else if (options.length == 3) {
          maxHeight = 146;
        } else if (options.length == 4) {
          maxHeight = 193;
        }
        maxHeight = maxHeight.clamp(0, 200);

        return Align(
          alignment: Alignment.topLeft,
          child: Container(
              decoration: BoxDecoration(
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.3),
                    blurRadius: 5,
                    spreadRadius: 1,
                  ),
                ],
              ),
              child: ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: Material(
                    elevation: 4,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: maxHeight,
                        maxWidth: 319,
                      ),
                      child: _allPeersLoader.peers.isEmpty &&
                              !_allPeersLoader.isPeersLoaded
                          ? Container(
                              height: 80,
                              child: Center(
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ))
                          : Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: ListView(
                                children: options
                                    .map((peer) => AutocompletePeerTile(
                                        onSelect: () => onSelected(peer),
                                        peer: peer))
                                    .toList(),
                              ),
                            ),
                    ),
                  ))),
        );
      },
    );
    final transfer = OutlinedButton.icon(
      style: deskBridgeDesktopActionStyle(colors),
      onPressed: () => onConnect(isFileTransfer: true),
      icon: const Icon(Icons.swap_horiz_rounded, size: 17),
      label: Text(translate('Transfer file')),
    );
    final connectButton = OutlinedButton(
      style: deskBridgeDesktopActionStyle(colors, primary: true, minWidth: 82),
      onPressed: () => onConnect(),
      child: Text(translate('Connect')),
    );
    final more = DeskBridgeConnectionMenu(
      allowTunnel: isDesktop,
      onConnect: (mode, {required requestApproval}) => connect(
        context,
        _idController.id,
        loginMethod: requestApproval ? 'request-approval' : '',
        isFileTransfer: mode == DeskBridgeConnectionMode.files,
        isViewCamera: mode == DeskBridgeConnectionMode.camera,
        isTerminal: mode == DeskBridgeConnectionMode.terminal,
        isTcpTunneling: mode == DeskBridgeConnectionMode.tunnel,
      ),
    );
    final actions = [
      transfer,
      const SizedBox(width: 8),
      more,
      const SizedBox(width: 8),
      connectButton
    ];
    return DeskBridgeGlass(
      radius: 15,
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      child: LayoutBuilder(
          builder: (context, constraints) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(_text(context, 'Device ID', '设备 ID'),
                      style: theme.textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  if (constraints.maxWidth >= 525)
                    Row(children: [
                      Expanded(child: field),
                      const SizedBox(width: 8),
                      ...actions
                    ])
                  else ...[
                    field,
                    const SizedBox(height: 8),
                    Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(
                            spacing: 7,
                            runSpacing: 5,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [transfer, more, connectButton])),
                  ],
                ],
              )),
    );
  }
}
