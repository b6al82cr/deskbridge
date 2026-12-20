import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/common/deskbridge_appearance.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';

const double _kColumn1Width = 30;
const double _kRowHeight = 60;
const double _kTextLeftMargin = 20;

class _PortForward {
  int localPort;
  String remoteHost;
  int remotePort;

  _PortForward.fromJson(List<dynamic> json)
      : localPort = json[0] as int,
        remoteHost = json[1] as String,
        remotePort = json[2] as int;
}

class PortForwardPage extends StatefulWidget {
  PortForwardPage({
    Key? key,
    required this.id,
    required this.password,
    this.loginMethod = '',
    required this.tabController,
    required this.isRDP,
    required this.isSharedPassword,
    this.forceRelay,
    this.connToken,
  }) : super(key: key);
  final String id;
  final String? password;
  final String loginMethod;
  final DesktopTabController tabController;
  final bool isRDP;
  final bool? forceRelay;
  final bool? isSharedPassword;
  final String? connToken;
  final SimpleWrapper<State<PortForwardPage>?> _lastState = SimpleWrapper(null);

  FFI get ffi => (_lastState.value! as _PortForwardPageState)._ffi;

  @override
  State<PortForwardPage> createState() {
    final state = _PortForwardPageState();
    _lastState.value = state;
    return state;
  }
}

class _PortForwardPageState extends State<PortForwardPage>
    with AutomaticKeepAliveClientMixin {
  final TextEditingController localPortController = TextEditingController();
  final TextEditingController remoteHostController = TextEditingController();
  final TextEditingController remotePortController = TextEditingController();
  final TextEditingController sshUserController = TextEditingController();
  RxList<_PortForward> pfs = RxList.empty(growable: true);
  late FFI _ffi;
  String _sshUser = '';

  String get _sshUserOptionKey => 'deskbridge-ssh-user-${widget.id}';

  String get _winSshHintOptionKey => 'deskbridge-ssh-win-hint-${widget.id}';

  @override
  void initState() {
    super.initState();
    _sshUser = bind.mainGetLocalOption(key: _sshUserOptionKey).trim();
    sshUserController.text = _sshUser;
    _ffi = FFI(null);
    _ffi.start(widget.id,
        isPortForward: true,
        password: widget.password,
        loginMethod: widget.loginMethod,
        isSharedPassword: widget.isSharedPassword,
        forceRelay: widget.forceRelay,
        connToken: widget.connToken,
        isRdp: widget.isRDP);
    Get.put<FFI>(_ffi, tag: 'pf_${widget.id}');
    debugPrint("Port forward page init success with id ${widget.id}");
    // Call onSelected in post frame callback, since we cannot guarantee that the callback will not call setState.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.tabController.onSelected?.call(widget.id);
    });
  }

  @override
  void dispose() {
    _ffi.close();
    _ffi.dialogManager.dismissAll();
    Get.delete<FFI>(tag: 'pf_${widget.id}');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (!widget.isRDP) {
      return DeskBridgeBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: FutureBuilder<void>(
            future: refreshTunnelConfig(),
            builder: (context, snapshot) =>
                snapshot.connectionState == ConnectionState.done
                    ? _buildTunnel(context)
                    : const SizedBox.shrink(),
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: Container(
        decoration: BoxDecoration(
          border: Border.all(
            width: 20,
            color: Theme.of(context).scaffoldBackgroundColor,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            buildPrompt(context),
            Flexible(
              child: Container(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.background,
                  border: Border.all(color: MyTheme.border),
                ),
                child: buildRdp(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  buildPrompt(BuildContext context) {
    return Obx(() => Offstage(
          offstage: pfs.isEmpty && !widget.isRDP,
          child: Container(
              height: 45,
              color: const Color(0xFF007F00),
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      translate('Listening ...'),
                      style: const TextStyle(fontSize: 16, color: Colors.white),
                    ),
                    Text(
                      translate('not_close_tcp_tip'),
                      style: const TextStyle(
                          fontSize: 10, color: Color(0xFFDDDDDD), height: 1.2),
                    )
                  ])).marginOnly(bottom: 8),
        ));
  }

  Widget _buildTunnel(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        DeskBridgeGlass(
          radius: 16,
          preferenceSurface: true,
          readability: .26,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Icon(Icons.alt_route_rounded, size: 22, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(translate('TCP tunneling'),
                      style: theme.textTheme.titleMedium),
                ),
              ]),
              const SizedBox(height: 14),
              _buildTunnelAddRow(context),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.terminal_rounded),
                    label: Text(deskBridgeText(
                        context, 'Open SSH terminal', '一键打开 SSH')),
                    onPressed: _openSshTerminal,
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.person_outline_rounded, size: 16),
                    label: Text(
                      _sshUser.isEmpty
                          ? deskBridgeText(context, 'Set SSH user', '设置 SSH 用户')
                          : '${deskBridgeText(context, 'SSH user', 'SSH 用户')}: $_sshUser',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: _editSshUser,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                deskBridgeText(
                    context,
                    'Requires SSH service on the controlled device (Windows: OpenSSH Server; macOS: Remote Login; Linux: sshd).',
                    '需要被控端已开启 SSH 服务（Windows：OpenSSH 服务器；macOS：系统设置 → 通用 → 共享 → 远程登录；Linux：sshd）。'),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Obx(() {
          final tunnels = pfs.toList(growable: false);
          if (tunnels.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                deskBridgeText(context, 'No active tunnels', '暂无活动隧道'),
                style: theme.textTheme.bodySmall,
              ),
            );
          }
          return DeskBridgeGlass(
            radius: 16,
            preferenceSurface: true,
            readability: .26,
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(5, 1, 5, 6),
                  child: Row(children: [
                    const Icon(Icons.circle, size: 8, color: Color(0xff26a980)),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(deskBridgeText(
                            context, 'Tunnel connected', '隧道已连接'))),
                  ]),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: Text(translate('not_close_tcp_tip'),
                      style: theme.textTheme.bodySmall),
                ),
                const Divider(),
                for (final tunnel in tunnels)
                  _buildTunnelDataRow(context, tunnel),
              ],
            ),
          );
        }),
      ],
    );
  }

  bool _isValidSshUser(String user) =>
      RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(user);

  Future<void> _saveSshUser(String user) async {
    _sshUser = user;
    sshUserController.text = user;
    await bind.mainSetLocalOption(key: _sshUserOptionKey, value: user);
    if (mounted) setState(() {});
  }

  Future<void> _editSshUser() async {
    final value = await _askSshUser(initial: _sshUser);
    if (value == null) return;
    final user = value.trim();
    if (user.isNotEmpty && !_isValidSshUser(user)) {
      showToast(deskBridgeText(context, 'Invalid SSH username', 'SSH 用户名无效'));
      return;
    }
    // An empty value clears the saved username.
    await _saveSshUser(user);
  }

  Future<bool> _confirmRemoteSshReady() async {
    if (_ffi.ffiModel.pi.platform != kPeerPlatformWindows) return true;
    if (bind.mainGetLocalOption(key: _winSshHintOptionKey) == 'Y') return true;
    const wuCommand = r'''$ErrorActionPreference = 'Stop'
$cap = Get-WindowsCapability -Online -Name OpenSSH.Server* | Select-Object -First 1
if ($cap.State -ne 'Installed') { Add-WindowsCapability -Online -Name $cap.Name | Out-Null }
$sshd = Join-Path $env:WINDIR 'System32\OpenSSH\sshd.exe'
if (-not (Test-Path $sshd)) {
  Remove-WindowsCapability -Online -Name $cap.Name | Out-Null
  Add-WindowsCapability -Online -Name $cap.Name | Out-Null
}
if (-not (Get-Service sshd -ErrorAction SilentlyContinue)) {
  New-Service -Name sshd -BinaryPathName $sshd -StartupType Automatic | Out-Null
}
Start-Service sshd
Set-Service -Name sshd -StartupType Automatic
Get-Service sshd''';
    const offlineCommand = r'''$ProgressPreference = 'SilentlyContinue'
$rel = Invoke-RestMethod 'https://api.github.com/repos/PowerShell/Win32-OpenSSH/releases/latest' -TimeoutSec 15
$msi = ($rel.assets | Where-Object name -like 'OpenSSH-Win64*.msi' | Select-Object -First 1).browser_download_url
Invoke-WebRequest $msi -OutFile "$env:TEMP\OpenSSH.msi" -TimeoutSec 120
Start-Process msiexec -ArgumentList "/i `"$env:TEMP\OpenSSH.msi`" /qn" -Wait
Start-Service sshd
Set-Service -Name sshd -StartupType Automatic''';
    var dontAskAgain = false;
    Widget commandBox(BuildContext context, String text, String label) =>
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.onSurface.withOpacity(.06),
              borderRadius: BorderRadius.circular(8),
            ),
            child: SelectableText(
              text,
              style: const TextStyle(
                  fontFamily: 'monospace', fontSize: 12, height: 1.4),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              icon: const Icon(Icons.copy_rounded, size: 15),
              label: Text(label),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: text));
                showToast(deskBridgeText(context, 'Copied', '已复制'));
              },
            ),
          ),
        ]);
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(deskBridgeText(
              context, 'SSH server on the controlled device', '被控端 SSH 服务')),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(deskBridgeText(
                      context,
                      'Windows does not enable OpenSSH Server by default, so localhost:22 is unreachable. Run one of the following options in PowerShell as administrator on the controlled computer:',
                      'Windows 默认未启用 OpenSSH 服务器，直接连接 localhost:22 会失败。请在被控端以管理员身份打开 PowerShell 执行下面任一方式：')),
                  const SizedBox(height: 8),
                  Text(
                      deskBridgeText(
                          context,
                          'Option 1: repair and enable the built-in OpenSSH Server (if the capability says Installed but sshd service is missing, this repairs it or creates the service; the Windows Update download may take minutes):',
                          '方式一：修复并启用系统 OpenSSH 服务器（若能力显示已安装但缺少 sshd 服务，会自动修复文件或注册 sshd 服务；首次下载组件可能等待数分钟，需 Windows Update 可用）：'),
                      style: Theme.of(context).textTheme.bodySmall),
                  commandBox(context, wuCommand,
                      deskBridgeText(context, 'Copy option 1', '复制方式一')),
                  const SizedBox(height: 4),
                  Text(
                      deskBridgeText(
                          context,
                          'Option 2: Win32-OpenSSH installer from GitHub (now fails within 15s instead of hanging if GitHub is unreachable; in that case download the MSI on this computer, send it to the controlled device via file transfer, run msiexec /i as administrator, then Start-Service sshd):',
                          '方式二：从 GitHub 安装 Win32-OpenSSH（已加超时，连不上 GitHub 会在 15 秒内报错而不是卡死；若被控端无法访问 GitHub，请在本机下载 OpenSSH-Win64 MSI，通过 DeskBridge 文件传输拷到被控端，以管理员运行 msiexec /i OpenSSH-Win64.msi 后再执行 Start-Service sshd）：'),
                      style: Theme.of(context).textTheme.bodySmall),
                  commandBox(context, offlineCommand,
                      deskBridgeText(context, 'Copy option 2', '复制方式二')),
                  Row(children: [
                    Checkbox(
                      value: dontAskAgain,
                      onChanged: (v) =>
                          setDialogState(() => dontAskAgain = v ?? false),
                    ),
                    Expanded(
                      child: Text(
                        deskBridgeText(context,
                            'Do not show again for this device', '该设备不再提示'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ]),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(translate('Cancel'))),
            FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(
                    deskBridgeText(context, 'Enabled, continue', '已启用，继续'))),
          ],
        ),
      ),
    );
    if (result != true) return false;
    if (dontAskAgain) {
      await bind.mainSetLocalOption(key: _winSshHintOptionKey, value: 'Y');
    }
    return true;
  }

  Future<void> _openSshTerminal() async {
    if (!await _confirmRemoteSshReady()) return;
    var user = _sshUser;
    if (user.isEmpty) {
      final value = await _askSshUser();
      if (value == null || value.trim().isEmpty) return;
      user = value.trim();
    }
    if (!_isValidSshUser(user)) {
      showToast(deskBridgeText(context, 'Invalid SSH username', 'SSH 用户名无效'));
      return;
    }
    if (user != _sshUser) {
      await _saveSshUser(user);
    }
    const localPort = 22022;
    try {
      await bind.sessionAddPortForward(
        sessionId: _ffi.sessionId,
        localPort: localPort,
        remoteHost: 'localhost',
        remotePort: 22,
      );
      await refreshTunnelConfig();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      await _launchSystemSsh(localPort, '$user@127.0.0.1');
    } catch (e) {
      debugPrint('SSH tunnel start failed: $e');
      if (mounted) {
        showToast(deskBridgeText(context, 'Unable to open SSH', '无法打开 SSH'));
      }
    }
  }

  Future<void> _launchSystemSsh(int port, String target) async {
    final args = <String>['-p', '$port', target];
    if (Platform.isWindows) {
      // `start` gives ssh.exe its own visible console window.
      await Process.start(
        'cmd.exe',
        ['/c', 'start', '', 'ssh.exe', ...args],
        mode: ProcessStartMode.detached,
      );
    } else if (Platform.isMacOS) {
      await Process.start(
        'osascript',
        [
          '-e',
          'tell application "Terminal" to do script "ssh -p $port $target"',
          '-e',
          'tell application "Terminal" to activate',
        ],
        mode: ProcessStartMode.detached,
      );
    } else {
      final terminals = <List<String>>[
        ['x-terminal-emulator', '-e'],
        ['gnome-terminal', '--'],
        ['konsole', '-e'],
        ['xfce4-terminal', '-x'],
        ['xterm', '-e'],
      ];
      for (final terminal in terminals) {
        try {
          await Process.start(
            terminal.first,
            [...terminal.skip(1), 'ssh', ...args],
            mode: ProcessStartMode.detached,
          );
          return;
        } on ProcessException {
          continue;
        }
      }
      throw ProcessException('ssh', args, 'No terminal emulator found');
    }
  }

  Future<String?> _askSshUser({String initial = ''}) async {
    final controller = TextEditingController(text: initial);
    try {
      return await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(deskBridgeText(context, 'SSH account', 'SSH 账号')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                decoration: InputDecoration(
                  labelText:
                      deskBridgeText(context, 'Remote username', '远端用户名'),
                  hintText: deskBridgeText(
                      context, 'Remote login username', '被控端登录用户名'),
                ),
                onSubmitted: (_) => Navigator.of(context).pop(controller.text),
              ),
              const SizedBox(height: 8),
              Text(
                deskBridgeText(
                    context,
                    'Enter the controlled device\'s login username. Remembered for this device.',
                    '请输入被控端的登录用户名，会记住该设备的用户名'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(translate('Cancel'))),
            FilledButton(
                onPressed: () => Navigator.of(context).pop(controller.text),
                child: Text(translate('OK'))),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  Widget _buildTunnelAddRow(BuildContext context) {
    final portInputFormatter = [
      FilteringTextInputFormatter.allow(RegExp(
          r'^([0-9]|[1-9]\d|[1-9]\d{2}|[1-9]\d{3}|[1-5]\d{4}|6[0-4]\d{3}|65[0-4]\d{2}|655[0-2]\d|6553[0-5])$'))
    ];
    return LayoutBuilder(builder: (context, constraints) {
      final narrow = constraints.maxWidth < 520;
      final fieldWidth =
          narrow ? constraints.maxWidth : (constraints.maxWidth - 156) / 3;
      return Wrap(
        spacing: 10,
        runSpacing: 9,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: fieldWidth,
            child: _buildTunnelInputCell(
              context,
              label: 'Local Port',
              controller: localPortController,
              inputFormatters: portInputFormatter,
            ),
          ),
          if (!narrow) const Icon(Icons.arrow_forward_rounded, size: 18),
          SizedBox(
            width: fieldWidth,
            child: _buildTunnelInputCell(context,
                label: 'Remote Host',
                controller: remoteHostController,
                hint: 'localhost'),
          ),
          SizedBox(
            width: fieldWidth,
            child: _buildTunnelInputCell(
              context,
              label: 'Remote Port',
              controller: remotePortController,
              inputFormatters: portInputFormatter,
            ),
          ),
          SizedBox(
            width: 94,
            child: FilledButton(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () async {
                final localPort = int.tryParse(localPortController.text);
                final remotePort = int.tryParse(remotePortController.text);
                final host = remoteHostController.text;
                if (localPort != null &&
                    remotePort != null &&
                    (host.isEmpty || host.trim().isNotEmpty)) {
                  await bind.sessionAddPortForward(
                    sessionId: _ffi.sessionId,
                    localPort: localPort,
                    remoteHost: host.trim().isEmpty ? 'localhost' : host.trim(),
                    remotePort: remotePort,
                  );
                  localPortController.clear();
                  remoteHostController.clear();
                  remotePortController.clear();
                  refreshTunnelConfig();
                }
              },
              child: Text(translate('Add'),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
      );
    });
  }

  Widget _buildTunnelInputCell(BuildContext context,
      {required String label,
      required TextEditingController controller,
      List<TextInputFormatter>? inputFormatters,
      String? hint}) {
    final colors = Theme.of(context).colorScheme;
    OutlineInputBorder border(Color color) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: color),
        );
    return TextField(
      controller: controller,
      inputFormatters: inputFormatters,
      decoration: InputDecoration(
        labelText: translate(label),
        hintText: hint,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        isDense: true,
        filled: true,
        fillColor: colors.onSurface.withOpacity(.055),
        enabledBorder: border(colors.onSurface.withOpacity(.22)),
        focusedBorder: border(colors.primary),
      ),
    ).workaroundFreezeLinuxMint();
  }

  Widget _buildTunnelDataRow(BuildContext context, _PortForward pf) {
    final host = pf.remoteHost.contains(':') && !pf.remoteHost.startsWith('[')
        ? '[${pf.remoteHost}]'
        : pf.remoteHost;
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 5),
      leading: const Icon(Icons.compare_arrows_rounded),
      title: Text('${pf.localPort}  →  $host:${pf.remotePort}',
          maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: IconButton(
        icon: const Icon(Icons.close, size: 19),
        tooltip: translate('Remove'),
        onPressed: () async {
          await bind.sessionRemovePortForward(
              sessionId: _ffi.sessionId, localPort: pf.localPort);
          refreshTunnelConfig();
        },
      ),
    );
  }

  Future<void> refreshTunnelConfig() async {
    final peer = bind.mainGetPeerSync(id: widget.id);
    final config = jsonDecode(peer) as Map<String, dynamic>;
    final infos = config['port_forwards'] as List;
    pfs.value = infos.map((entry) => _PortForward.fromJson(entry)).toList();
  }

  buildRdp(BuildContext context) {
    text1(String label) => Expanded(
        child: Text(translate(label)).marginOnly(left: _kTextLeftMargin));
    text2(String label) => Expanded(
            child: Text(
          label,
          style: const TextStyle(fontSize: 20),
        ).marginOnly(left: _kTextLeftMargin));
    return Theme(
      data: Theme.of(context)
          .copyWith(colorScheme: Theme.of(context).colorScheme),
      child: ListView.builder(
          controller: ScrollController(),
          itemCount: 2,
          itemBuilder: ((context, index) {
            if (index == 0) {
              return Container(
                height: 25,
                color: Theme.of(context).scaffoldBackgroundColor,
                child: Row(children: [
                  text1('Local Port'),
                  const SizedBox(width: _kColumn1Width),
                  text1('Remote Host'),
                  text1('Remote Port'),
                ]),
              );
            } else {
              return Container(
                height: _kRowHeight,
                decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.background),
                child: Row(children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: 120,
                        child: ElevatedButton(
                          onPressed: () =>
                              bind.sessionNewRdp(sessionId: _ffi.sessionId),
                          child: Text(
                            translate('New RDP'),
                          ),
                        ).marginSymmetric(vertical: 10),
                      ).marginOnly(left: 20),
                    ),
                  ),
                  const SizedBox(
                      width: _kColumn1Width,
                      child: Icon(Icons.arrow_forward_sharp)),
                  text2('localhost'),
                  text2('RDP'),
                ]),
              );
            }
          })),
    );
  }

  @override
  bool get wantKeepAlive => true;
}
