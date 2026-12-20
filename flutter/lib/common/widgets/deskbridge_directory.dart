import 'package:flutter/material.dart';

import '../deskbridge_appearance.dart';
import 'deskbridge_connection_menu.dart';
import '../formatter/id_formatter.dart';
import '../../common.dart' show connect, isDesktop;
import '../../consts.dart';
import '../../models/deskbridge_saved_devices.dart';
import '../../models/platform_model.dart';
import '../../models/peer_model.dart';

export 'deskbridge_connection_menu.dart'
    show deskBridgeDesktopActionStyle, deskBridgeConnectBlue;

String deskBridgePeerName(Peer peer) => peer.alias.isNotEmpty
    ? peer.alias
    : peer.hostname.isNotEmpty
        ? peer.hostname
        : formatID(peer.id);

/// Recent-history thumbnails always show the operating-system mark. Per-device
/// wallpaper choices belong to the online/offline device cards only.
Widget deskBridgeRecentDeviceCover(Peer peer,
        {double width = 42, double height = 36}) =>
    DeskBridgeDeviceCover(
      platform: peer.platform,
      wallpaper: '',
      width: width,
      height: height,
      radius: 8,
    );

class DeskBridgeDeviceGroup extends StatefulWidget {
  const DeskBridgeDeviceGroup({
    super.key,
    required this.title,
    required this.peers,
    required this.emptyLabel,
    required this.cardBuilder,
    this.desktop = false,
  });

  final String title;
  final List<Peer> peers;
  final String emptyLabel;
  final Widget Function(Peer) cardBuilder;
  final bool desktop;

  @override
  State<DeskBridgeDeviceGroup> createState() => _DeskBridgeDeviceGroupState();
}

class _DeskBridgeDeviceGroupState extends State<DeskBridgeDeviceGroup> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(
        expanded: _expanded,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: EdgeInsets.symmetric(
                horizontal: 2, vertical: widget.desktop ? 6 : 10),
            child: Row(children: [
              Text(widget.title,
                  style: TextStyle(
                      fontSize: widget.desktop ? 13 : 14,
                      fontWeight: FontWeight.w600)),
              const SizedBox(width: 8),
              Text('${widget.peers.length}',
                  style:
                      TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
              const Spacer(),
              Icon(_expanded ? Icons.expand_less : Icons.expand_more,
                  size: widget.desktop ? 15 : 17),
            ]),
          ),
        ),
      ),
      if (_expanded)
        if (widget.peers.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 1, 2, 10),
            child: Text(widget.emptyLabel,
                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
          )
        else
          LayoutBuilder(builder: (context, constraints) {
            const gap = 8.0;
            final columns =
                constraints.maxWidth >= (widget.desktop ? 820 : 660) ? 2 : 1;
            final width =
                (constraints.maxWidth - (columns - 1) * gap) / columns;
            return Wrap(spacing: gap, runSpacing: gap, children: [
              for (final peer in widget.peers)
                SizedBox(width: width, child: widget.cardBuilder(peer)),
            ]);
          }),
    ]);
  }
}

class DeskBridgeMobileDeviceCard extends StatelessWidget {
  const DeskBridgeMobileDeviceCard({
    super.key,
    required this.peer,
    required this.cover,
    required this.onRename,
    required this.onWallpaper,
    this.onConnect,
    this.onTransfer,
    this.onRemove,
    this.desktopPresentation = false,
    this.androidOfflineHint = false,
  });

  final Peer peer;
  final Widget cover;
  final VoidCallback onRename;
  final VoidCallback onWallpaper;
  final VoidCallback? onConnect;
  final VoidCallback? onTransfer;
  final VoidCallback? onRemove;
  final bool desktopPresentation;
  final bool androidOfflineHint;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final platform = switch (peer.platform) {
      kPeerPlatformMacOS => 'macOS',
      '' => deskBridgeText(context, 'Unknown device', '未知设备'),
      _ => peer.platform,
    };
    if (onRemove == null) {
      return _buildCard(context, cover, platform,
          androidOfflineHint: androidOfflineHint);
    }

    String text(String en, String zh) => deskBridgeText(context, en, zh);
    Widget action(IconData icon, String label, VoidCallback onPressed,
            {bool destructive = false}) =>
        MenuItemButton(
          leadingIcon: Icon(icon, size: 17),
          style: MenuItemButton.styleFrom(
            foregroundColor: destructive ? colors.error : colors.onSurface,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
          ),
          onPressed: onPressed,
          child: Text(label),
        );
    return MenuAnchor(
      style: const MenuStyle(
        alignment: AlignmentDirectional.bottomEnd,
        backgroundColor: WidgetStatePropertyAll(Colors.transparent),
        surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
        elevation: WidgetStatePropertyAll(0),
        padding: WidgetStatePropertyAll(EdgeInsets.zero),
      ),
      menuChildren: [
        DeskBridgeGlass(
          preferenceSurface: true,
          readability: .87,
          radius: 12,
          padding: const EdgeInsets.all(4),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                action(Icons.edit_outlined, text('Change device name', '修改备注名'),
                    onRename),
                action(Icons.image_outlined,
                    text('Change card wallpaper', '更换卡片壁纸'), onWallpaper),
                const Divider(height: 8, indent: 8, endIndent: 8),
                action(Icons.remove_circle_outline,
                    text('Remove device', '移除设备'), onRemove!,
                    destructive: true),
              ],
            ),
          ),
        ),
      ],
      builder: (context, controller, _) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapDown: (details) =>
            controller.open(position: details.localPosition),
        child: _buildCard(context, cover, platform,
            androidOfflineHint: androidOfflineHint,
            onMenu: desktopPresentation
                ? null
                : () {
                    if (controller.isOpen) {
                      controller.close();
                    } else {
                      controller.open();
                    }
                  }),
      ),
    );
  }

  Widget _buildCard(BuildContext context, Widget artwork, String platform,
      {VoidCallback? onMenu, bool androidOfflineHint = false}) {
    final colors = Theme.of(context).colorScheme;
    return DeskBridgeGlass(
      radius: 12,
      child: LayoutBuilder(builder: (context, constraints) {
        final compact =
            constraints.maxWidth < (desktopPresentation ? 360 : 435);
        final artworkWidth =
            (constraints.maxWidth * (constraints.maxWidth >= 340 ? .36 : .28))
                .clamp(56.0, 165.0);
        return Row(children: [
          SizedBox(
            width: artworkWidth,
            height: 86,
            child: Tooltip(
              message: deskBridgeText(context, 'Card wallpaper', '卡片壁纸'),
              child: InkWell(
                onTap: onWallpaper,
                onSecondaryTap: onMenu == null ? onWallpaper : null,
                child: IgnorePointer(child: artwork),
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Flexible(
                        child: Tooltip(
                          message: deskBridgeText(
                              context, 'Click to rename', '点击修改备注名'),
                          child: InkWell(
                            onTap: onRename,
                            borderRadius: BorderRadius.circular(5),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Text(deskBridgePeerName(peer),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600)),
                            ),
                          ),
                        ),
                      ),
                      if (androidOfflineHint) ...[
                        const SizedBox(width: 4),
                        Tooltip(
                          message: deskBridgeText(
                              context,
                              'If screen recording is turned off on the Android device, it stays offline. On the Android connection page, open Permissions and turn on screen recording.',
                              '若安卓端关闭屏幕录制服务则会一直处于离线状态，请在安卓端连接页面 → 权限 → 打开屏幕录制。'),
                          waitDuration: const Duration(milliseconds: 1000),
                          child: Icon(Icons.help_outline,
                              size: 14,
                              color: colors.onSurfaceVariant.withOpacity(.7)),
                        ),
                      ],
                    ]),
                    Row(children: [
                      if (peer.platform == kPeerPlatformWindows ||
                          peer.platform == kPeerPlatformMacOS ||
                          peer.platform == kPeerPlatformAndroid) ...[
                        DeskBridgeDeviceCover(
                            platform: peer.platform,
                            width: 16,
                            height: 16,
                            radius: 4),
                        const SizedBox(width: 4),
                      ],
                      Flexible(
                        child: Text(platform,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 11, color: colors.onSurfaceVariant)),
                      ),
                      if (desktopPresentation && onRemove != null) ...[
                        const SizedBox(width: 5),
                        DeskBridgeConnectionMenu(
                          compact: true,
                          enabled: onConnect != null,
                          allowTunnel: isDesktop,
                          onConnect: (mode, {required requestApproval}) =>
                              connect(
                            context,
                            peer.id,
                            loginMethod:
                                requestApproval ? 'request-approval' : '',
                            isFileTransfer:
                                mode == DeskBridgeConnectionMode.files,
                            isViewCamera:
                                mode == DeskBridgeConnectionMode.camera,
                            isTerminal:
                                mode == DeskBridgeConnectionMode.terminal,
                            isTcpTunneling:
                                mode == DeskBridgeConnectionMode.tunnel,
                          ),
                        ),
                      ],
                      if (onMenu != null)
                        IconButton(
                          style: ButtonStyle(
                            overlayColor: const WidgetStatePropertyAll(
                                Colors.transparent),
                            backgroundColor: const WidgetStatePropertyAll(
                                Colors.transparent),
                            splashFactory: NoSplash.splashFactory,
                            foregroundColor: WidgetStateProperty.resolveWith(
                                (states) => states.contains(WidgetState.focused)
                                    ? colors.primary
                                    : colors.onSurfaceVariant),
                            shape: WidgetStatePropertyAll(
                              RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(7)),
                            ),
                          ),
                          tooltip:
                              deskBridgeText(context, 'Device actions', '设备操作'),
                          onPressed: onMenu,
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                              width: 32, height: 34),
                          icon: const Icon(Icons.more_horiz_rounded, size: 17),
                        ),
                    ]),
                  ]),
            ),
          ),
          if (onTransfer != null)
            OutlinedButton(
              style: deskBridgeDesktopActionStyle(colors,
                  width: compact ? 44 : 97),
              onPressed: onTransfer,
              child: Tooltip(
                message: deskBridgeText(context, 'File transfer', '文件传输'),
                child: compact
                    ? const Icon(Icons.swap_horiz_rounded, size: 17)
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          if (desktopPresentation) ...[
                            const Icon(Icons.swap_horiz_rounded, size: 17),
                            const SizedBox(width: 5),
                          ],
                          Text(
                              deskBridgeText(context, 'File transfer', '文件传输')),
                        ]),
                      ),
              ),
            ),
          if (onConnect != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 7, start: 2),
              child: OutlinedButton(
                style: deskBridgeDesktopActionStyle(colors,
                    primary: true, width: compact ? 62 : 77),
                onPressed: onConnect,
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(deskBridgeText(context, 'Connect', '连接'))),
              ),
            ),
        ]);
      }),
    );
  }
}

/// Local device list shared by the Android home and the desktop connection view.
class DeskBridgeSavedDirectory extends StatelessWidget {
  const DeskBridgeSavedDirectory({
    super.key,
    required this.model,
    this.showTitle = true,
    this.suggestedId,
    this.desktop = false,
  });

  final DeskBridgeSavedDevices model;
  final bool showTitle;
  final String Function()? suggestedId;
  final bool desktop;

  @override
  Widget build(BuildContext context) {
    String text(String en, String zh) => deskBridgeText(context, en, zh);
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([model, deskBridgeAppearanceListenable]),
      builder: (context, _) {
        final devices = model.devices;
        final groups = [
          (
            DeskBridgePresence.online,
            text('Online devices', '在线设备'),
            text('No online devices', '暂无在线设备')
          ),
          (
            DeskBridgePresence.offline,
            text('Offline devices', '离线设备'),
            text('No offline devices', '暂无离线设备')
          ),
          (DeskBridgePresence.unknown, text('Status unknown', '状态未知'), ''),
        ];
        final cardMode =
            desktop && deskBridgeHomeLayout() == deskBridgeHomeLayoutCards;
        final groupWidgets = <Widget>[
          for (final (presence, title, emptyLabel) in groups)
            if (presence != DeskBridgePresence.unknown ||
                devices.any((device) => device.presence == presence))
              DeskBridgeDeviceGroup(
                key: ValueKey(presence),
                title: title,
                peers: devices
                    .where((device) => device.presence == presence)
                    .map((device) => device.peer)
                    .toList(growable: false),
                emptyLabel: emptyLabel,
                desktop: desktop,
                cardBuilder: (peer) => _buildCard(context, peer, presence),
              ),
        ];
        Widget headerRow() => Row(children: [
              if (showTitle)
                Expanded(
                    child: Semantics(
                        header: true,
                        child: Text(
                          text('My devices', '我的设备'),
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w600),
                        )))
              else
                const Spacer(),
              OutlinedButton.icon(
                style: desktop ? deskBridgeDesktopActionStyle(colors) : null,
                onPressed: () => _showEditor(context),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: Text(text('Add device', '添加设备')),
              ),
            ]);
        final emptyHint = Padding(
          padding: const EdgeInsets.fromLTRB(2, 5, 2, 10),
          child: Text(
              text('Add a computer by ID to keep it here.',
                  '输入电脑的设备 ID，即可添加到这里。'),
              style: Theme.of(context).textTheme.bodySmall),
        );
        if (cardMode) {
          return DeskBridgeGlass(
            preferenceSurface: true,
            radius: 13,
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                headerRow(),
                if (devices.isEmpty)
                  emptyHint
                else
                  for (final group in groupWidgets)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: DeskBridgeGlass(
                        preferenceSurface: true,
                        radius: 10,
                        padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
                        child: group,
                      ),
                    ),
              ],
            ),
          );
        }
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              headerRow(),
              if (devices.isEmpty) emptyHint else ...groupWidgets,
            ]);
      },
    );
  }

  Widget _buildCard(
      BuildContext context, Peer peer, DeskBridgePresence presence) {
    return _SavedDeviceCard(
      key: ValueKey(peer.id),
      peer: peer,
      canConnect: presence != DeskBridgePresence.offline,
      desktopPresentation: desktop,
      onEdit: () => _showEditor(context, peer),
      onRemove: () => showDialog<void>(
        context: context,
        builder: (_) => _RemoveSavedDeviceDialog(model: model, peer: peer),
      ),
    );
  }

  Future<void> _showEditor(BuildContext context, [Peer? peer]) {
    final id = peer?.id ??
        normalizeDeskBridgeDeviceId(suggestedId?.call() ?? '') ??
        '';
    return showDialog<void>(
      context: context,
      builder: (_) => _SavedDeviceEditor(model: model, id: id, peer: peer),
    );
  }
}

class _SavedDeviceCard extends StatefulWidget {
  const _SavedDeviceCard(
      {super.key,
      required this.peer,
      required this.canConnect,
      required this.desktopPresentation,
      required this.onEdit,
      required this.onRemove});

  final Peer peer;
  final bool canConnect;
  final bool desktopPresentation;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  State<_SavedDeviceCard> createState() => _SavedDeviceCardState();
}

class _SavedDeviceCardState extends State<_SavedDeviceCard> {
  String get _wallpaperKey => 'deskbridge-peer-wall-${widget.peer.id}';

  @override
  Widget build(BuildContext context) {
    final peer = widget.peer;
    final wallpaper = bind.mainGetLocalOption(key: _wallpaperKey);
    return DeskBridgeMobileDeviceCard(
      peer: peer,
      cover: DeskBridgeDeviceCover(
          platform: peer.platform, wallpaper: wallpaper, radius: 0),
      onRename: widget.onEdit,
      onRemove: widget.onRemove,
      desktopPresentation: widget.desktopPresentation,
      androidOfflineHint:
          peer.platform == kPeerPlatformAndroid && !widget.canConnect,
      onWallpaper: () async {
        final selection = await showDeskBridgeCardWallpaperPicker(
            context, wallpaper,
            platform: peer.platform,
            deviceName: deskBridgePeerName(peer),
            allowImport: widget.desktopPresentation);
        if (!mounted || selection == null || selection == wallpaper) return;
        await bind.mainSetLocalOption(key: _wallpaperKey, value: selection);
        if (mounted) setState(() {});
      },
      onConnect: widget.canConnect ? () => connect(context, peer.id) : null,
      onTransfer: widget.canConnect
          ? () => connect(context, peer.id, isFileTransfer: true)
          : null,
    );
  }
}

class _SavedDeviceEditor extends StatefulWidget {
  const _SavedDeviceEditor({required this.model, required this.id, this.peer});

  final DeskBridgeSavedDevices model;
  final String id;
  final Peer? peer;

  @override
  State<_SavedDeviceEditor> createState() => _SavedDeviceEditorState();
}

class _SavedDeviceEditorState extends State<_SavedDeviceEditor> {
  late final _id = TextEditingController(text: widget.id);
  late final _alias = TextEditingController(text: widget.peer?.alias ?? '');
  final _form = GlobalKey<FormState>();
  bool _working = false;
  String? _error;

  String _text(String en, String zh) => deskBridgeText(context, en, zh);

  @override
  Widget build(BuildContext context) {
    final editing = widget.peer != null;
    return Dialog(
      backgroundColor: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: DeskBridgeGlass(
          radius: 18,
          readability: .76,
          padding: const EdgeInsets.all(18),
          child: SingleChildScrollView(
            child: Form(
              key: _form,
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                        editing
                            ? _text('Edit device', '编辑设备')
                            : _text('Add device', '添加设备'),
                        style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _id,
                      readOnly: editing || _working,
                      autofocus: !editing && widget.id.isEmpty,
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                          labelText: _text('Device ID', '设备 ID')),
                      validator: (value) {
                        final id = normalizeDeskBridgeDeviceId(value ?? '');
                        if (id == null) {
                          return _text(
                              'Enter a valid device ID.', '请输入有效的设备 ID。');
                        }
                        if (!editing &&
                            widget.model.devices
                                .any((device) => device.peer.id == id)) {
                          return _text(
                              'This device is already saved.', '这个设备已添加。');
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _alias,
                      readOnly: _working,
                      textInputAction: TextInputAction.done,
                      decoration: InputDecoration(
                          labelText:
                              _text('Device name (optional)', '备注名（选填）')),
                      onFieldSubmitted: (_) => _submit(),
                    ),
                    if (_error case final String error)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(error,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error)),
                      ),
                    const SizedBox(height: 12),
                    OverflowBar(
                        alignment: MainAxisAlignment.end,
                        spacing: 4,
                        children: [
                          TextButton(
                              onPressed: _working
                                  ? null
                                  : () => Navigator.of(context).pop(),
                              child: Text(_text('Cancel', '取消'))),
                          FilledButton(
                              onPressed: _working ? null : _submit,
                              child: Text(_text('Save', '保存'))),
                        ]),
                  ]),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _submit() async {
    if (_working || !_form.currentState!.validate()) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await widget.model.save(_id.text, _alias.text);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error =
            _text('Could not update the device. Try again.', '设备列表更新失败，请重试。');
        _working = false;
      });
    }
  }

  @override
  void dispose() {
    _id.dispose();
    _alias.dispose();
    super.dispose();
  }
}

class _RemoveSavedDeviceDialog extends StatefulWidget {
  const _RemoveSavedDeviceDialog({required this.model, required this.peer});

  final DeskBridgeSavedDevices model;
  final Peer peer;

  @override
  State<_RemoveSavedDeviceDialog> createState() =>
      _RemoveSavedDeviceDialogState();
}

class _RemoveSavedDeviceDialogState extends State<_RemoveSavedDeviceDialog> {
  bool _working = false;
  bool _failed = false;

  Future<void> _remove() async {
    setState(() {
      _working = true;
      _failed = false;
    });
    try {
      await widget.model.remove(widget.peer.id);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    } catch (error) {
      debugPrint('Could not remove saved device: ${error.runtimeType}');
      if (mounted) {
        setState(() {
          _working = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = deskBridgePeerName(widget.peer);
    String text(String en, String zh) => deskBridgeText(context, en, zh);
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: DeskBridgeGlass(
          preferenceSurface: true,
          radius: 18,
          readability: .76,
          padding: const EdgeInsets.all(18),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(text('Remove device?', '移除这个设备？'),
                    style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(text(
                    'Remove “$name” from My devices. Recent connections will be kept.',
                    '将「$name」从我的设备中移除。最近连接记录会保留。')),
                if (_failed)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                        text('Could not remove the device. Try again.',
                            '无法移除设备，请重试。'),
                        style: TextStyle(color: theme.colorScheme.error)),
                  ),
                const SizedBox(height: 14),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  spacing: 6,
                  children: [
                    TextButton(
                      autofocus: true,
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(text('Cancel', '取消')),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                          backgroundColor: theme.colorScheme.error,
                          foregroundColor: theme.colorScheme.onError),
                      onPressed: _working ? null : _remove,
                      child: Text(text('Remove', '移除')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
