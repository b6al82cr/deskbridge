import 'dart:async';

import 'package:auto_size_text_field/auto_size_text_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/widgets/connection_page_title.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_hbb/models/peer_model.dart';

import '../../common.dart';
import '../../common/deskbridge_appearance.dart';
import '../../common/widgets/peer_card.dart';
import '../../common/widgets/peer_tab_page.dart';
import '../../common/widgets/peers_view.dart';
import '../../common/widgets/autocomplete.dart';
import '../../consts.dart';
import '../../models/model.dart';
import '../../models/platform_model.dart';
import '../../models/peer_tab_model.dart';
import '../../common/widgets/deskbridge_directory.dart';
import '../../common/widgets/deskbridge_relay_toggle.dart';
import '../../models/deskbridge_saved_devices.dart';
import 'home_page.dart';

/// Connection page for connecting to a remote peer.
class ConnectionPage extends StatefulWidget implements PageShape {
  ConnectionPage(
      {Key? key, required this.appBarActions, this.devicesOnly = false})
      : super(key: key);

  final bool devicesOnly;

  @override
  Widget get icon =>
      Icon(devicesOnly ? Icons.grid_view_rounded : Icons.home_outlined);

  @override
  String get title => translate(devicesOnly ? 'Devices' : 'Connect');

  @override
  final List<Widget> appBarActions;

  @override
  State<ConnectionPage> createState() => _ConnectionPageState();
}

/// State for the connection page.
class _ConnectionPageState extends State<ConnectionPage> {
  /// Controller for the id input bar.
  final _idController = IDTextEditingController();
  final RxBool _idEmpty = true.obs;

  final FocusNode _idFocusNode = FocusNode();
  final TextEditingController _idEditingController = TextEditingController();

  final AllPeersLoader _allPeersLoader = AllPeersLoader();

  StreamSubscription? _uniLinksSubscription;
  final _savedDevices = DeskBridgeSavedDevices();

  // https://github.com/flutter/flutter/issues/157244
  Iterable<Peer> _autocompleteOpts = [];

  _ConnectionPageState() {
    if (!isWeb) _uniLinksSubscription = listenUniLinks();
    _idController.addListener(() {
      _idEmpty.value = _idController.text.isEmpty;
    });
    Get.put<IDTextEditingController>(_idController);
  }

  @override
  void initState() {
    super.initState();
    _allPeersLoader.init(setState);
    if (isAndroid) _savedDevices.start();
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
  }

  @override
  Widget build(BuildContext context) {
    Provider.of<FfiModel>(context);
    if (isWeb) {
      return Column(children: [
        _buildRemoteIDTextField(),
        const Expanded(child: PeerTabPage())
      ]);
    }
    if (isAndroid) return _buildDeskBridgeDirectory(context);
    return CustomScrollView(
      slivers: [
        SliverList(
            delegate: SliverChildListDelegate([
          if (!bind.isCustomClient() && !isIOS)
            Obx(() => _buildUpdateUI(stateGlobal.updateUrl.value)),
          _buildRemoteIDTextField(),
        ])),
        SliverToBoxAdapter(
            child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 15, 6, 8),
          child: Text(deskBridgeText(context, 'Recent connections', '最近连接'),
              style: Theme.of(context).textTheme.titleMedium),
        )),
        SliverFillRemaining(child: RecentPeersView()),
      ],
    ).marginOnly(top: 2, left: 10, right: 10);
  }

  String _text(String en, String zh) => deskBridgeText(context, en, zh);

  Widget _buildDeskBridgeDirectory(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
    final margin = wide ? 30.0 : 15.0;
    return SingleChildScrollView(
      key: PageStorageKey(widget.devicesOnly ? 'devices' : 'connect'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(margin, 15, margin, 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(
              header: true,
              child: Text(
                  widget.devicesOnly
                      ? _text('My devices', '我的设备')
                      : _text('Remote connection', '远程连接'),
                  style: Theme.of(context)
                      .textTheme
                      .headlineSmall
                      ?.copyWith(fontSize: 25, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 4),
            Text(
                widget.devicesOnly
                    ? _text(
                        'Connect to and manage your computers.', '连接和管理你的电脑。')
                    : _text('Enter a device ID or choose a device below.',
                        '输入设备 ID，或从下方设备发起连接。'),
                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
            const SizedBox(height: 14),
            if (!widget.devicesOnly) ...[
              if (!bind.isCustomClient())
                Obx(() => _buildUpdateUI(stateGlobal.updateUrl.value)),
              DeskBridgeGlass(
                radius: 13,
                padding: const EdgeInsets.fromLTRB(13, 11, 13, 12),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(_text('Device ID', '设备 ID'),
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 14)),
                      const SizedBox(height: 6),
                      _buildRemoteIDTextField(),
                      const Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: DeskBridgeRelayToggle(),
                      ),
                    ]),
              ),
              const SizedBox(height: 7),
            ],
            DeskBridgeSavedDirectory(
              model: _savedDevices,
              showTitle: !widget.devicesOnly,
              suggestedId: () => _idController.id,
            ),
            if (widget.devicesOnly)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  icon: const Icon(Icons.list_alt_outlined, size: 17),
                  label: Text(_text('Manage device sources', '管理设备来源')),
                  onPressed: () async {
                    await Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => DeskBridgeBackdrop(
                          child: Scaffold(
                        backgroundColor: Colors.transparent,
                        appBar: AppBar(
                            title: Text(_text('Device sources', '设备来源'))),
                        body: const PeerTabPage(),
                      )),
                    ));
                    if (mounted) _savedDevices.reload();
                  },
                ),
              )
            else
              ListenableBuilder(
                listenable: gFFI.recentPeersModel,
                builder: (context, _) {
                  final recent = gFFI.recentPeersModel.peers
                      .where((peer) =>
                          peer.id.isNotEmpty &&
                          peer.platform != kPeerPlatformAndroid)
                      .toList();
                  return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 8),
                        Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(_text('Recent connections', '最近连接'),
                                  style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700)),
                              if (recent.isNotEmpty)
                                TextButton(
                                  onPressed: () => Navigator.of(context)
                                      .push(MaterialPageRoute<void>(
                                    builder: (_) => DeskBridgeBackdrop(
                                        child: Scaffold(
                                      backgroundColor: Colors.transparent,
                                      appBar: AppBar(
                                          title: Text(_text(
                                              'Recent connections', '最近连接'))),
                                      body: ListView(
                                          padding: const EdgeInsets.all(16),
                                          children: [
                                            _history(recent,
                                                popBeforeConnect: true)
                                          ]),
                                    )),
                                  )),
                                  child: Text(_text('All records', '全部记录')),
                                ),
                            ]),
                        _history(recent.take(2)),
                      ]);
                },
              ),
          ]),
        ),
      ),
    );
  }

  Widget _history(Iterable<Peer> peers, {bool popBeforeConnect = false}) {
    return DeskBridgeGlass(
      radius: 12,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
      child: peers.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 11),
              child: Text(_text('No recent connections', '暂无最近连接'),
                  style: Theme.of(context).textTheme.bodySmall),
            )
          : Column(children: [
              for (final (index, peer) in peers.indexed) ...[
                if (index > 0) const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(children: [
                    Expanded(
                        child: deskBridgePeerIdentity(context,
                            platform: peer.platform,
                            name: deskBridgePeerName(peer),
                            detail: peer.platform == kPeerPlatformMacOS
                                ? 'macOS'
                                : peer.platform)),
                    IconButton(
                      tooltip: _text('Reconnect', '重新连接'),
                      icon: const Icon(Icons.arrow_forward_rounded, size: 19),
                      onPressed: () {
                        if (popBeforeConnect) Navigator.of(context).pop();
                        connectInPeerTab(context, peer, PeerTabIndex.recent);
                      },
                    ),
                  ]),
                ),
              ],
            ]),
    );
  }

  /// Callback for the connect button.
  /// Connects to the selected peer.
  void onConnect() {
    final id = _idController.id;
    if (isAndroid && id.isEmpty) return;
    _idFocusNode.unfocus();
    connect(context, id);
  }

  void onFocusChanged() {
    _idEmpty.value = _idEditingController.text.isEmpty;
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

  /// UI for software update.
  /// If _updateUrl] is not empty, shows a button to update the software.
  Widget _buildUpdateUI(String updateUrl) {
    return updateUrl.isEmpty
        ? const SizedBox(height: 0)
        : InkWell(
            onTap: () async {
              final url = 'https://rustdesk.com/download';
              // https://pub.dev/packages/url_launcher#configuration
              // https://developer.android.com/training/package-visibility/use-cases#open-urls-custom-tabs
              //
              // `await launchUrl(Uri.parse(url))` can also run if skip
              // 1. The following check
              // 2. `<action android:name="android.support.customtabs.action.CustomTabsService" />` in AndroidManifest.xml
              //
              // But it is better to add the check.
              await launchUrl(Uri.parse(url));
            },
            child: Container(
                alignment: AlignmentDirectional.center,
                width: double.infinity,
                color: Colors.pinkAccent,
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(translate('Download new version'),
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.bold))));
  }

  /// UI for the remote ID TextField.
  /// Search for a peer and connect to it if the id exists.
  Widget _buildRemoteIDTextField() {
    final w = SizedBox(
      height: isAndroid ? 48 : 84,
      child: Padding(
        padding: isAndroid
            ? EdgeInsets.zero
            : const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
        child: Ink(
          decoration: BoxDecoration(
            color: isAndroid ? null : Theme.of(context).cardColor,
            borderRadius: BorderRadius.all(Radius.circular(13)),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Container(
                  padding: EdgeInsets.symmetric(horizontal: isAndroid ? 9 : 16),
                  decoration: isAndroid
                      ? BoxDecoration(
                          border: Border.all(
                              color:
                                  Theme.of(context).colorScheme.outlineVariant),
                          borderRadius: BorderRadius.circular(9),
                        )
                      : null,
                  child: RawAutocomplete<Peer>(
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
                        String textWithoutSpaces =
                            textEditingValue.text.replaceAll(" ", "");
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
                                peer.username
                                    .toLowerCase()
                                    .contains(textToFind) ||
                                peer.hostname
                                    .toLowerCase()
                                    .contains(textToFind) ||
                                peer.alias.toLowerCase().contains(textToFind))
                            .toList();
                        _allPeersLoader.queryOnlines(_autocompleteOpts);
                      }
                      return _autocompleteOpts;
                    },
                    focusNode: _idFocusNode,
                    textEditingController: _idEditingController,
                    fieldViewBuilder: (BuildContext context,
                        TextEditingController fieldTextEditingController,
                        FocusNode fieldFocusNode,
                        VoidCallback onFieldSubmitted) {
                      updateTextAndPreserveSelection(
                          fieldTextEditingController, _idController.text);
                      return AutoSizeTextField(
                        controller: fieldTextEditingController,
                        focusNode: fieldFocusNode,
                        minFontSize: isAndroid ? 14 : 18,
                        autocorrect: false,
                        enableSuggestions: false,
                        keyboardType: TextInputType.visiblePassword,
                        // keyboardType: TextInputType.number,
                        onChanged: (String text) {
                          _idController.id = text;
                        },
                        style: TextStyle(
                          fontFamily: isAndroid ? null : 'WorkSans',
                          fontWeight:
                              isAndroid ? FontWeight.w600 : FontWeight.bold,
                          fontSize: isAndroid ? 15 : 30,
                          color: isAndroid
                              ? Theme.of(context).colorScheme.onSurface
                              : MyTheme.idColor,
                        ),
                        decoration: InputDecoration(
                          labelText: isAndroid ? null : translate('Remote ID'),
                          hintText: isAndroid
                              ? _text('Remote device ID', '远程设备 ID')
                              : null,
                          icon: isAndroid
                              ? const Icon(Icons.dialpad_rounded, size: 17)
                              : null,
                          border: InputBorder.none,
                          helperStyle: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                            color: MyTheme.darkGray,
                          ),
                          labelStyle: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 16,
                            letterSpacing: 0.2,
                            color: isAndroid
                                ? Theme.of(context).colorScheme.onSurfaceVariant
                                : MyTheme.darkGray,
                          ),
                        ),
                        inputFormatters: [IDTextInputFormatter()],
                        onSubmitted: (_) {
                          onConnect();
                        },
                      );
                    },
                    onSelected: (option) {
                      setState(() {
                        _idController.id = option.id;
                        FocusScope.of(context).unfocus();
                      });
                    },
                    optionsViewBuilder: (BuildContext context,
                        AutocompleteOnSelected<Peer> onSelected,
                        Iterable<Peer> options) {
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
                                            maxWidth: 320,
                                          ),
                                          child: _allPeersLoader
                                                      .peers.isEmpty &&
                                                  !_allPeersLoader.isPeersLoaded
                                              ? Container(
                                                  height: 80,
                                                  child: Center(
                                                      child:
                                                          CircularProgressIndicator(
                                                    strokeWidth: 2,
                                                  )))
                                              : ListView(
                                                  padding:
                                                      EdgeInsets.only(top: 5),
                                                  children: options
                                                      .map((peer) =>
                                                          AutocompletePeerTile(
                                                              onSelect: () =>
                                                                  onSelected(
                                                                      peer),
                                                              peer: peer))
                                                      .toList(),
                                                ))))));
                    },
                  ),
                ),
              ),
              if (!isAndroid)
                Obx(() => Offstage(
                      offstage: _idEmpty.value,
                      child: IconButton(
                          onPressed: () {
                            setState(() {
                              _idController.clear();
                            });
                          },
                          icon: Icon(Icons.clear, color: MyTheme.darkGray)),
                    )),
              if (isAndroid) ...[
                const SizedBox(width: 7),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: deskBridgeConnectBlue,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(68, 46),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9)),
                  ),
                  onPressed: () {
                    if (_idController.id.isEmpty) {
                      _idFocusNode.requestFocus();
                      return;
                    }
                    onConnect();
                  },
                  child: Text(_text('Connect', '连接')),
                ),
              ] else
                SizedBox(
                  width: 60,
                  height: 60,
                  child: IconButton(
                    icon: const Icon(Icons.arrow_forward,
                        color: MyTheme.darkGray, size: 45),
                    onPressed: onConnect,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (isAndroid) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 442), child: w),
      );
    }
    final child = Column(children: [
      if (isWebDesktop)
        getConnectionPageTitle(context, true)
            .marginOnly(bottom: 10, top: 15, left: 12),
      w
    ]);
    return Align(
        alignment: Alignment.topCenter,
        child: Container(constraints: kMobilePageConstraints, child: child));
  }

  @override
  void dispose() {
    _uniLinksSubscription?.cancel();
    _savedDevices.dispose();
    _idController.dispose();
    _idFocusNode.removeListener(onFocusChanged);
    _allPeersLoader.clear();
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
}
