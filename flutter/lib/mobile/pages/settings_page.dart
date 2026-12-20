import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/widgets/setting_widgets.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:settings_ui/settings_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../../common.dart';
import '../../common/deskbridge_appearance.dart';
import '../../common/widgets/dialog.dart';
import '../../common/widgets/login.dart';
import '../../consts.dart';
import '../../models/model.dart';
import '../../models/platform_model.dart';
import '../widgets/deploy_dialog.dart';
import '../../models/shortcut_model.dart';
import '../widgets/dialog.dart';
import 'home_page.dart';
import 'mobile_keyboard_shortcuts_page.dart';
import 'scan_page.dart';

class SettingsPage extends StatefulWidget implements PageShape {
  SettingsPage({super.key, this.openAppearance = false, this.onOpenDevices});

  final bool openAppearance;
  final VoidCallback? onOpenDevices;

  @override
  final title = translate("Settings");

  @override
  final icon = Icon(Icons.settings);

  @override
  final appBarActions = bind.isDisableSettings() ? [] : [ScanButton()];

  @override
  State<SettingsPage> createState() => _SettingsState();
}

const url = 'https://rustdesk.com/';
// Read by the Android remote session when choosing the virtual keyboard.
const _keyboardLayoutKey = 'deskbridge-keyboard-layout';

enum KeepScreenOn {
  never,
  duringControlled,
  serviceOn,
}

String _keepScreenOnToOption(KeepScreenOn value) {
  switch (value) {
    case KeepScreenOn.never:
      return 'never';
    case KeepScreenOn.duringControlled:
      return 'during-controlled';
    case KeepScreenOn.serviceOn:
      return 'service-on';
  }
}

KeepScreenOn optionToKeepScreenOn(String value) {
  switch (value) {
    case 'never':
      return KeepScreenOn.never;
    case 'service-on':
      return KeepScreenOn.serviceOn;
    default:
      return KeepScreenOn.duringControlled;
  }
}

class _SettingsState extends State<SettingsPage> with WidgetsBindingObserver {
  String? _selectedMobileCategory;
  final _hasIgnoreBattery =
      false; //androidVersion >= 26; // remove because not work on every device
  var _ignoreBatteryOpt = false;
  var _enableStartOnBoot = false;
  var _checkUpdateOnStartup = false;
  var _showTerminalExtraKeys = false;
  var _floatingWindowDisabled = false;
  var _keepScreenOn = KeepScreenOn.duringControlled; // relay on floating window
  var _enableAbr = false;
  var _denyLANDiscovery = false;
  var _onlyWhiteList = false;
  var _onlyIdWhiteList = false;
  var _enableDirectIPAccess = false;
  var _enableRecordSession = false;
  var _enableHardwareCodec = false;
  var _allowWebSocket = false;
  var _autoRecordIncomingSession = false;
  var _autoRecordOutgoingSession = false;
  var _allowAutoDisconnect = false;
  var _localIP = "";
  var _directAccessPort = "";
  var _fingerprint = "";
  var _buildDate = "";
  var _myId = "";
  var _autoDisconnectTimeout = "";
  var _hideServer = false;
  var _hideProxy = false;
  var _hideNetwork = false;
  var _hideWebSocket = false;
  var _enableTrustedDevices = false;
  var _enableTcpPunch = false;
  var _enableUdpPunch = false;
  var _allowInsecureTlsFallback = false;
  var _disableUdp = false;
  var _enableIpv6Punch = false;
  var _enableWebrtc = false;
  var _isUsingPublicServer = false;
  var _allowAskForNoteAtEndOfConnection = false;
  var _preventSleepWhileConnected = true;

  _SettingsState() {
    _enableAbr = option2bool(
        kOptionEnableAbr, bind.mainGetOptionSync(key: kOptionEnableAbr));
    _denyLANDiscovery = !option2bool(kOptionEnableLanDiscovery,
        bind.mainGetOptionSync(key: kOptionEnableLanDiscovery));
    _onlyWhiteList = whitelistNotEmpty();
    _onlyIdWhiteList = idWhitelistNotEmpty();
    _enableDirectIPAccess = option2bool(
        kOptionDirectServer, bind.mainGetOptionSync(key: kOptionDirectServer));
    _enableRecordSession = option2bool(kOptionEnableRecordSession,
        bind.mainGetOptionSync(key: kOptionEnableRecordSession));
    _enableHardwareCodec = option2bool(kOptionEnableHwcodec,
        bind.mainGetOptionSync(key: kOptionEnableHwcodec));
    _allowWebSocket = mainGetBoolOptionSync(kOptionAllowWebSocket);
    _allowInsecureTlsFallback =
        mainGetBoolOptionSync(kOptionAllowInsecureTLSFallback);
    _disableUdp = bind.mainGetOptionSync(key: kOptionDisableUdp) == 'Y';
    _autoRecordIncomingSession = option2bool(kOptionAllowAutoRecordIncoming,
        bind.mainGetOptionSync(key: kOptionAllowAutoRecordIncoming));
    _autoRecordOutgoingSession = option2bool(kOptionAllowAutoRecordOutgoing,
        bind.mainGetLocalOption(key: kOptionAllowAutoRecordOutgoing));
    _localIP = bind.mainGetOptionSync(key: 'local-ip-addr');
    _directAccessPort = bind.mainGetOptionSync(key: kOptionDirectAccessPort);
    _allowAutoDisconnect = option2bool(kOptionAllowAutoDisconnect,
        bind.mainGetOptionSync(key: kOptionAllowAutoDisconnect));
    _autoDisconnectTimeout =
        bind.mainGetOptionSync(key: kOptionAutoDisconnectTimeout);
    _hideServer =
        bind.mainGetBuildinOption(key: kOptionHideServerSetting) == 'Y';
    _hideProxy = bind.mainGetBuildinOption(key: kOptionHideProxySetting) == 'Y';
    _hideNetwork =
        bind.mainGetBuildinOption(key: kOptionHideNetworkSetting) == 'Y';
    _hideWebSocket =
        bind.mainGetBuildinOption(key: kOptionHideWebSocketSetting) == 'Y' ||
            isWeb;
    _enableTrustedDevices = mainGetBoolOptionSync(kOptionEnableTrustedDevices);
    _enableTcpPunch = mainGetLocalBoolOptionSync(kOptionEnableTcpPunch);
    _enableUdpPunch = mainGetLocalBoolOptionSync(kOptionEnableUdpPunch);
    _enableIpv6Punch = mainGetLocalBoolOptionSync(kOptionEnableIpv6Punch);
    _enableWebrtc = mainGetLocalBoolOptionSync(kOptionEnableWebrtc);
    _allowAskForNoteAtEndOfConnection =
        mainGetLocalBoolOptionSync(kOptionAllowAskForNoteAtEndOfConnection);
    _preventSleepWhileConnected =
        mainGetLocalBoolOptionSync(kOptionKeepAwakeDuringOutgoingSessions);
    _showTerminalExtraKeys =
        mainGetLocalBoolOptionSync(kOptionEnableShowTerminalExtraKeys);
  }

  @override
  void initState() {
    super.initState();
    if (widget.openAppearance) _selectedMobileCategory = 'appearance';
    WidgetsBinding.instance.addObserver(this);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      var update = false;

      if (_hasIgnoreBattery) {
        if (await checkAndUpdateIgnoreBatteryStatus()) {
          update = true;
        }
      }

      if (await checkAndUpdateStartOnBoot()) {
        update = true;
      }

      // start on boot depends on ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS and SYSTEM_ALERT_WINDOW
      var enableStartOnBoot =
          await gFFI.invokeMethod(AndroidChannel.kGetStartOnBootOpt);
      if (enableStartOnBoot) {
        if (!await canStartOnBoot()) {
          enableStartOnBoot = false;
          gFFI.invokeMethod(AndroidChannel.kSetStartOnBootOpt, false);
        }
      }

      if (enableStartOnBoot != _enableStartOnBoot) {
        update = true;
        _enableStartOnBoot = enableStartOnBoot;
      }

      var checkUpdateOnStartup =
          mainGetLocalBoolOptionSync(kOptionEnableCheckUpdate);
      if (checkUpdateOnStartup != _checkUpdateOnStartup) {
        update = true;
        _checkUpdateOnStartup = checkUpdateOnStartup;
      }

      var floatingWindowDisabled =
          bind.mainGetLocalOption(key: kOptionDisableFloatingWindow) == "Y" ||
              !await AndroidPermissionManager.check(kSystemAlertWindow);
      if (floatingWindowDisabled != _floatingWindowDisabled) {
        update = true;
        _floatingWindowDisabled = floatingWindowDisabled;
      }

      final keepScreenOn = _floatingWindowDisabled
          ? KeepScreenOn.never
          : optionToKeepScreenOn(
              bind.mainGetLocalOption(key: kOptionKeepScreenOn));
      if (keepScreenOn != _keepScreenOn) {
        update = true;
        _keepScreenOn = keepScreenOn;
      }

      final fingerprint = await bind.mainGetFingerprint();
      if (_fingerprint != fingerprint) {
        update = true;
        _fingerprint = fingerprint;
      }

      final buildDate = await bind.mainGetBuildDate();
      if (_buildDate != buildDate) {
        update = true;
        _buildDate = buildDate;
      }

      final myId = await bind.mainGetMyId();
      if (_myId != myId) {
        update = true;
        _myId = myId;
      }

      final isUsingPublicServer = await bind.mainIsUsingPublicServer();
      if (_isUsingPublicServer != isUsingPublicServer) {
        update = true;
        _isUsingPublicServer = isUsingPublicServer;
      }

      if (mounted && update) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      () async {
        final ibs = await checkAndUpdateIgnoreBatteryStatus();
        final sob = await checkAndUpdateStartOnBoot();
        if (mounted && (ibs || sob)) {
          setState(() {});
        }
      }();
    }
  }

  Future<bool> checkAndUpdateIgnoreBatteryStatus() async {
    final res = await AndroidPermissionManager.check(
        kRequestIgnoreBatteryOptimizations);
    if (_ignoreBatteryOpt != res) {
      _ignoreBatteryOpt = res;
      return true;
    } else {
      return false;
    }
  }

  Future<bool> checkAndUpdateStartOnBoot() async {
    if (!await canStartOnBoot() && _enableStartOnBoot) {
      _enableStartOnBoot = false;
      debugPrint(
          "checkAndUpdateStartOnBoot and set _enableStartOnBoot -> false");
      gFFI.invokeMethod(AndroidChannel.kSetStartOnBootOpt, false);
      return true;
    } else {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    Provider.of<FfiModel>(context);
    final outgoingOnly = bind.isOutgoingOnly();
    final incomingOnly = bind.isIncomingOnly();
    final customClientSection = CustomSettingsSection(
        child: Column(
      children: [
        if (bind.isCustomClient())
          Align(
            alignment: Alignment.center,
            child: loadPowered(context),
          ),
        Align(
          alignment: Alignment.center,
          child: loadLogo(),
        )
      ],
    ));
    final List<AbstractSettingsTile> enhancementsTiles = [];
    final enable2fa = bind.mainHasValid2FaSync();
    final List<AbstractSettingsTile> tfaTiles = [
      SettingsTile.switchTile(
        title: Text(translate('enable-2fa-title')),
        initialValue: enable2fa,
        onToggle: (v) async {
          update() async {
            setState(() {});
          }

          if (v == false) {
            CommonConfirmDialog(
                gFFI.dialogManager, translate('cancel-2fa-confirm-tip'), () {
              change2fa(callback: update);
            });
          } else {
            change2fa(callback: update);
          }
        },
      ),
      if (enable2fa)
        SettingsTile.switchTile(
          title: Text(translate('Telegram bot')),
          initialValue: bind.mainHasValidBotSync(),
          onToggle: (v) async {
            update() async {
              setState(() {});
            }

            if (v == false) {
              CommonConfirmDialog(
                  gFFI.dialogManager, translate('cancel-bot-confirm-tip'), () {
                changeBot(callback: update);
              });
            } else {
              changeBot(callback: update);
            }
          },
        ),
      if (enable2fa)
        SettingsTile.switchTile(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(translate('Enable trusted devices')),
              Text('* ${translate('enable-trusted-devices-tip')}',
                  style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
          initialValue: _enableTrustedDevices,
          onToggle: isOptionFixed(kOptionEnableTrustedDevices)
              ? null
              : (v) async {
                  try {
                    await mainSetBoolOption(kOptionEnableTrustedDevices, v);
                    if (!mounted) return;
                    setState(() {
                      _enableTrustedDevices = v;
                    });
                  } catch (error) {
                    showToast(error.toString());
                  }
                },
        ),
      if (enable2fa && _enableTrustedDevices)
        SettingsTile(
          title: Text(translate('Trust duration (days)')),
          trailing: trustedDeviceExpiration(
            enabled: true,
            showLabel: false,
            onChanged: () {
              if (mounted) setState(() {});
            },
          ),
        ),
      if (enable2fa && _enableTrustedDevices)
        SettingsTile(
            title: Text(translate('Manage trusted devices')),
            trailing: Icon(Icons.arrow_forward_ios),
            onPressed: (context) {
              Navigator.push(context, MaterialPageRoute(builder: (context) {
                return _ManageTrustedDevices();
              }));
            })
    ];
    final List<AbstractSettingsTile> shareScreenTiles = [
      SettingsTile.switchTile(
        title: Text(translate('Deny LAN discovery')),
        initialValue: _denyLANDiscovery,
        onToggle: isOptionFixed(kOptionEnableLanDiscovery)
            ? null
            : (v) async {
                await bind.mainSetOption(
                    key: kOptionEnableLanDiscovery,
                    value: bool2option(kOptionEnableLanDiscovery, !v));
                final newValue = !option2bool(kOptionEnableLanDiscovery,
                    await bind.mainGetOption(key: kOptionEnableLanDiscovery));
                setState(() {
                  _denyLANDiscovery = newValue;
                });
              },
      ),
      SettingsTile.switchTile(
        title: Row(children: [
          Expanded(child: Text(translate('Use IP Whitelisting'))),
          Offstage(
                  offstage: !_onlyWhiteList,
                  child: const Icon(Icons.warning_amber_rounded,
                      color: Color.fromARGB(255, 255, 204, 0)))
              .marginOnly(left: 5)
        ]),
        initialValue: _onlyWhiteList,
        onToggle: (_) async {
          update() async {
            final onlyWhiteList = whitelistNotEmpty();
            if (onlyWhiteList != _onlyWhiteList) {
              setState(() {
                _onlyWhiteList = onlyWhiteList;
              });
            }
          }

          changeWhiteList(callback: update);
        },
      ),
      SettingsTile.switchTile(
        title: Row(children: [
          Expanded(child: Text(translate('Use ID whitelisting'))),
          Offstage(
                  offstage: !_onlyIdWhiteList,
                  child: const Icon(Icons.warning_amber_rounded,
                      color: Color.fromARGB(255, 255, 204, 0)))
              .marginOnly(left: 5)
        ]),
        initialValue: _onlyIdWhiteList,
        onToggle: (_) async {
          update() async {
            final onlyIdWhiteList = idWhitelistNotEmpty();
            if (onlyIdWhiteList != _onlyIdWhiteList) {
              setState(() {
                _onlyIdWhiteList = onlyIdWhiteList;
              });
            }
          }

          changeIdWhiteList(callback: update);
        },
      ),
      SettingsTile.switchTile(
        title: Text(translate('Adaptive bitrate')),
        initialValue: _enableAbr,
        onToggle: isOptionFixed(kOptionEnableAbr)
            ? null
            : (v) async {
                await mainSetBoolOption(kOptionEnableAbr, v);
                final newValue = await mainGetBoolOption(kOptionEnableAbr);
                setState(() {
                  _enableAbr = newValue;
                });
              },
      ),
      SettingsTile.switchTile(
        title: Text(translate('Enable recording session')),
        initialValue: _enableRecordSession,
        onToggle: isOptionFixed(kOptionEnableRecordSession)
            ? null
            : (v) async {
                await mainSetBoolOption(kOptionEnableRecordSession, v);
                final newValue =
                    await mainGetBoolOption(kOptionEnableRecordSession);
                setState(() {
                  _enableRecordSession = newValue;
                });
              },
      ),
      SettingsTile.switchTile(
        title: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(translate("Direct IP Access")),
                    Offstage(
                        offstage: !_enableDirectIPAccess,
                        child: Text(
                          '${translate("Local Address")}: $_localIP${_directAccessPort.isEmpty ? "" : ":$_directAccessPort"}',
                          style: Theme.of(context).textTheme.bodySmall,
                        )),
                  ])),
              Offstage(
                  offstage: !_enableDirectIPAccess,
                  child: IconButton(
                      padding: EdgeInsets.zero,
                      icon: Icon(
                        Icons.edit,
                        size: 20,
                      ),
                      onPressed: isOptionFixed(kOptionDirectAccessPort)
                          ? null
                          : () async {
                              final port = await changeDirectAccessPort(
                                  _localIP, _directAccessPort);
                              setState(() {
                                _directAccessPort = port;
                              });
                            }))
            ]),
        initialValue: _enableDirectIPAccess,
        onToggle: isOptionFixed(kOptionDirectServer)
            ? null
            : (_) async {
                _enableDirectIPAccess = !_enableDirectIPAccess;
                String value =
                    bool2option(kOptionDirectServer, _enableDirectIPAccess);
                await bind.mainSetOption(
                    key: kOptionDirectServer, value: value);
                setState(() {});
              },
      ),
      SettingsTile.switchTile(
        title: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(translate("auto_disconnect_option_tip")),
                    Offstage(
                        offstage: !_allowAutoDisconnect,
                        child: Text(
                          '${_autoDisconnectTimeout.isEmpty ? '10' : _autoDisconnectTimeout} min',
                          style: Theme.of(context).textTheme.bodySmall,
                        )),
                  ])),
              Offstage(
                  offstage: !_allowAutoDisconnect,
                  child: IconButton(
                      padding: EdgeInsets.zero,
                      icon: Icon(
                        Icons.edit,
                        size: 20,
                      ),
                      onPressed: isOptionFixed(kOptionAutoDisconnectTimeout)
                          ? null
                          : () async {
                              final timeout = await changeAutoDisconnectTimeout(
                                  _autoDisconnectTimeout);
                              setState(() {
                                _autoDisconnectTimeout = timeout;
                              });
                            }))
            ]),
        initialValue: _allowAutoDisconnect,
        onToggle: isOptionFixed(kOptionAllowAutoDisconnect)
            ? null
            : (_) async {
                _allowAutoDisconnect = !_allowAutoDisconnect;
                String value = bool2option(
                    kOptionAllowAutoDisconnect, _allowAutoDisconnect);
                await bind.mainSetOption(
                    key: kOptionAllowAutoDisconnect, value: value);
                setState(() {});
              },
      )
    ];
    if (_hasIgnoreBattery) {
      enhancementsTiles.insert(
          0,
          SettingsTile.switchTile(
              initialValue: _ignoreBatteryOpt,
              title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(translate('Keep RustDesk background service')),
                    Text('* ${translate('Ignore Battery Optimizations')}',
                        style: Theme.of(context).textTheme.bodySmall),
                  ]),
              onToggle: (v) async {
                if (v) {
                  await AndroidPermissionManager.request(
                      kRequestIgnoreBatteryOptimizations);
                } else {
                  final res = await gFFI.dialogManager.show<bool>(
                      (setState, close, context) => CustomAlertDialog(
                            title: Text(translate("Open System Setting")),
                            content: Text(translate(
                                "android_open_battery_optimizations_tip")),
                            actions: [
                              dialogButton("Cancel",
                                  onPressed: () => close(), isOutline: true),
                              dialogButton(
                                "Open System Setting",
                                onPressed: () => close(true),
                              ),
                            ],
                          ));
                  if (res == true) {
                    AndroidPermissionManager.startAction(
                        kActionApplicationDetailsSettings);
                  }
                }
              }));
    }
    enhancementsTiles.add(SettingsTile.switchTile(
        initialValue: _enableStartOnBoot,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(translate('Start on boot')),
          Text(
              '* ${translate('Start the screen sharing service on boot, requires special permissions')}',
              style: Theme.of(context).textTheme.bodySmall),
        ]),
        onToggle: (toValue) async {
          if (toValue) {
            // 1. request kIgnoreBatteryOptimizations
            if (!await AndroidPermissionManager.check(
                kRequestIgnoreBatteryOptimizations)) {
              if (!await AndroidPermissionManager.request(
                  kRequestIgnoreBatteryOptimizations)) {
                return;
              }
            }

            // 2. request kSystemAlertWindow
            if (!await AndroidPermissionManager.check(kSystemAlertWindow)) {
              if (!await AndroidPermissionManager.request(kSystemAlertWindow)) {
                return;
              }
            }

            // (Optional) 3. request input permission
          }
          setState(() => _enableStartOnBoot = toValue);

          gFFI.invokeMethod(AndroidChannel.kSetStartOnBootOpt, toValue);
        }));

    if (!bind.isCustomClient()) {
      enhancementsTiles.add(
        SettingsTile.switchTile(
          initialValue: _checkUpdateOnStartup,
          title:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(translate('Check for software update on startup')),
          ]),
          onToggle: (bool toValue) async {
            await mainSetLocalBoolOption(kOptionEnableCheckUpdate, toValue);
            setState(() => _checkUpdateOnStartup = toValue);
          },
        ),
      );
    }

    enhancementsTiles.add(
      SettingsTile.switchTile(
        initialValue: _showTerminalExtraKeys,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(translate('Show terminal extra keys')),
        ]),
        onToggle: (bool v) async {
          await mainSetLocalBoolOption(kOptionEnableShowTerminalExtraKeys, v);
          final newValue =
              mainGetLocalBoolOptionSync(kOptionEnableShowTerminalExtraKeys);
          setState(() {
            _showTerminalExtraKeys = newValue;
          });
        },
      ),
    );

    onFloatingWindowChanged(bool toValue) async {
      if (toValue) {
        if (!await AndroidPermissionManager.check(kSystemAlertWindow)) {
          if (!await AndroidPermissionManager.request(kSystemAlertWindow)) {
            return;
          }
        }
      }
      final disable = !toValue;
      bind.mainSetLocalOption(
          key: kOptionDisableFloatingWindow,
          value: disable ? 'Y' : defaultOptionNo);
      setState(() => _floatingWindowDisabled = disable);
      gFFI.serverModel.androidUpdatekeepScreenOn();
    }

    enhancementsTiles.add(SettingsTile.switchTile(
        initialValue: !_floatingWindowDisabled,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(translate('Floating window')),
          Text('* ${translate('floating_window_tip')}',
              style: Theme.of(context).textTheme.bodySmall),
        ]),
        onToggle: bind.mainIsOptionFixed(key: kOptionDisableFloatingWindow)
            ? null
            : onFloatingWindowChanged));

    enhancementsTiles.add(_getPopupDialogRadioEntry(
      title: 'Keep screen on',
      list: [
        _RadioEntry('Never', _keepScreenOnToOption(KeepScreenOn.never)),
        _RadioEntry('During controlled',
            _keepScreenOnToOption(KeepScreenOn.duringControlled)),
        _RadioEntry('During service is on',
            _keepScreenOnToOption(KeepScreenOn.serviceOn)),
      ],
      getter: () => _keepScreenOnToOption(_floatingWindowDisabled
          ? KeepScreenOn.never
          : optionToKeepScreenOn(
              bind.mainGetLocalOption(key: kOptionKeepScreenOn))),
      asyncSetter: isOptionFixed(kOptionKeepScreenOn) || _floatingWindowDisabled
          ? null
          : (value) async {
              await bind.mainSetLocalOption(
                  key: kOptionKeepScreenOn, value: value);
              setState(() => _keepScreenOn = optionToKeepScreenOn(value));
              gFFI.serverModel.androidUpdatekeepScreenOn();
            },
    ));

    final disabledSettings = bind.isDisableSettings();
    final hideSecuritySettings =
        bind.mainGetBuildinOption(key: kOptionHideSecuritySetting) == 'Y';
    final sections = <AbstractSettingsSection>[
      customClientSection,
      if (!bind.isDisableAccount())
        SettingsSection(
          title: Text(translate('Account')),
          tiles: [
            SettingsTile(
              title: Obx(() => Text(gFFI.userModel.userName.value.isEmpty
                  ? translate('Login')
                  : '${translate('Logout')} (${gFFI.userModel.accountLabelWithHandle})')),
              leading: Obx(() {
                final avatar = bind.mainResolveAvatarUrl(
                    avatar: gFFI.userModel.avatar.value);
                return buildAvatarWidget(
                      avatar: avatar,
                      size: 28,
                      borderRadius: null,
                      fallback: Icon(Icons.person),
                    ) ??
                    Icon(Icons.person);
              }),
              onPressed: (context) {
                if (gFFI.userModel.userName.value.isEmpty) {
                  loginDialog();
                } else {
                  logOutConfirmDialog();
                }
              },
            ),
          ],
        ),
      SettingsSection(title: Text(translate("Settings")), tiles: [
        if (!disabledSettings && !_hideNetwork && !_hideServer)
          SettingsTile(
              title: Text(translate('ID/Relay Server')),
              leading: Icon(Icons.cloud),
              onPressed: (context) {
                showServerSettings(gFFI.dialogManager, (callback) async {
                  _isUsingPublicServer = await bind.mainIsUsingPublicServer();
                  setState(callback);
                });
              }),
        if (!_hideNetwork && !_hideProxy)
          SettingsTile(
              title: Text(translate('Socks5/Http(s) Proxy')),
              leading: Icon(Icons.network_ping),
              onPressed: (context) {
                changeSocks5Proxy();
              }),
        if (isAndroid && !bind.isOutgoingOnly())
          SettingsTile(
              title: Text(translate('Deploy')),
              leading: Icon(Icons.cloud_upload),
              onPressed: (context) {
                showDeployDialog();
              }),
        if (!disabledSettings && !_hideNetwork && !_hideWebSocket)
          SettingsTile.switchTile(
            title: Text(translate('Use WebSocket')),
            initialValue: _allowWebSocket,
            onToggle: isOptionFixed(kOptionAllowWebSocket)
                ? null
                : (v) async {
                    await mainSetBoolOption(kOptionAllowWebSocket, v);
                    final newValue =
                        await mainGetBoolOption(kOptionAllowWebSocket);
                    setState(() {
                      _allowWebSocket = newValue;
                    });
                  },
          ),
        if (!_isUsingPublicServer)
          SettingsTile.switchTile(
            title: Text(translate('Allow insecure TLS fallback')),
            initialValue: _allowInsecureTlsFallback,
            onToggle: isOptionFixed(kOptionAllowInsecureTLSFallback)
                ? null
                : (v) async {
                    await mainSetBoolOption(kOptionAllowInsecureTLSFallback, v);
                    final newValue =
                        mainGetBoolOptionSync(kOptionAllowInsecureTLSFallback);
                    setState(() {
                      _allowInsecureTlsFallback = newValue;
                    });
                  },
          ),
        if (isAndroid && !outgoingOnly && !_isUsingPublicServer)
          SettingsTile.switchTile(
            title: Text(translate('Disable UDP')),
            initialValue: _disableUdp,
            onToggle: isOptionFixed(kOptionDisableUdp)
                ? null
                : (v) async {
                    await bind.mainSetOption(
                        key: kOptionDisableUdp, value: v ? 'Y' : 'N');
                    final newValue =
                        bind.mainGetOptionSync(key: kOptionDisableUdp) == 'Y';
                    setState(() {
                      _disableUdp = newValue;
                    });
                  },
          ),
        if (!incomingOnly)
          SettingsTile.switchTile(
            title: Text(translate('Enable TCP hole punching')),
            initialValue: _enableTcpPunch,
            onToggle: isOptionFixed(kOptionEnableTcpPunch)
                ? null
                : (v) async {
                    await mainSetLocalBoolOption(kOptionEnableTcpPunch, v);
                    final newValue =
                        mainGetLocalBoolOptionSync(kOptionEnableTcpPunch);
                    setState(() {
                      _enableTcpPunch = newValue;
                    });
                  },
          ),
        if (!incomingOnly)
          SettingsTile.switchTile(
            title: Text(translate('Enable UDP hole punching')),
            initialValue: _enableUdpPunch,
            onToggle: isOptionFixed(kOptionEnableUdpPunch)
                ? null
                : (v) async {
                    await mainSetLocalBoolOption(kOptionEnableUdpPunch, v);
                    final newValue =
                        mainGetLocalBoolOptionSync(kOptionEnableUdpPunch);
                    setState(() {
                      _enableUdpPunch = newValue;
                    });
                  },
          ),
        if (!incomingOnly)
          SettingsTile.switchTile(
            title: Text(translate('Enable IPv6 P2P connection')),
            initialValue: _enableIpv6Punch,
            onToggle: isOptionFixed(kOptionEnableIpv6Punch)
                ? null
                : (v) async {
                    await mainSetLocalBoolOption(kOptionEnableIpv6Punch, v);
                    final newValue =
                        mainGetLocalBoolOptionSync(kOptionEnableIpv6Punch);
                    setState(() {
                      _enableIpv6Punch = newValue;
                    });
                  },
          ),
        if (!incomingOnly)
          SettingsTile.switchTile(
            title: Text(translate('Enable WebRTC P2P connection')),
            initialValue: _enableWebrtc,
            onToggle: isOptionFixed(kOptionEnableWebrtc)
                ? null
                : (v) async {
                    await mainSetLocalBoolOption(kOptionEnableWebrtc, v);
                    final newValue =
                        mainGetLocalBoolOptionSync(kOptionEnableWebrtc);
                    setState(() {
                      _enableWebrtc = newValue;
                    });
                  },
          ),
        SettingsTile(
            title: Text(translate('Language')),
            leading: Icon(Icons.translate),
            onPressed: (context) {
              showLanguageSettings(gFFI.dialogManager);
            }),
        SettingsTile(
          title: Text(translate(Theme.of(context).brightness == Brightness.light
              ? 'Light Theme'
              : 'Dark Theme')),
          leading: Icon(Theme.of(context).brightness == Brightness.light
              ? Icons.dark_mode
              : Icons.light_mode),
          onPressed: (context) {
            showThemeSettings(gFFI.dialogManager);
          },
        ),
        if (!disabledSettings)
          SettingsTile.navigation(
            leading: Icon(Icons.keyboard_outlined),
            title: Text(translate('Keyboard shortcuts')),
            description: Text(
                ShortcutModel.isEnabled() ? translate('On') : translate('Off')),
            trailing: Icon(Icons.arrow_forward_ios),
            onPressed: (context) {
              Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const MobileKeyboardShortcutsPage(),
                  )).then((_) {
                if (mounted) setState(() {});
              });
            },
          ),
        if (!bind.isDisableAccount())
          SettingsTile.switchTile(
            title: Text(translate('note-at-conn-end-tip')),
            initialValue: _allowAskForNoteAtEndOfConnection,
            onToggle: (v) async {
              if (v && !gFFI.userModel.isLogin) {
                final res = await loginDialog();
                if (res != true) return;
              }
              await mainSetLocalBoolOption(
                  kOptionAllowAskForNoteAtEndOfConnection, v);
              final newValue = mainGetLocalBoolOptionSync(
                  kOptionAllowAskForNoteAtEndOfConnection);
              setState(() {
                _allowAskForNoteAtEndOfConnection = newValue;
              });
            },
          ),
        if (!incomingOnly)
          SettingsTile.switchTile(
            title: Text(translate('keep-awake-during-outgoing-sessions-label')),
            initialValue: _preventSleepWhileConnected,
            onToggle: (v) async {
              await mainSetLocalBoolOption(
                  kOptionKeepAwakeDuringOutgoingSessions, v);
              setState(() {
                _preventSleepWhileConnected = v;
              });
            },
          ),
      ]),
      if (isAndroid)
        SettingsSection(title: Text(translate('Hardware Codec')), tiles: [
          SettingsTile.switchTile(
            title: Text(translate('Enable hardware codec')),
            initialValue: _enableHardwareCodec,
            onToggle: isOptionFixed(kOptionEnableHwcodec)
                ? null
                : (v) async {
                    await mainSetBoolOption(kOptionEnableHwcodec, v);
                    final newValue =
                        await mainGetBoolOption(kOptionEnableHwcodec);
                    setState(() {
                      _enableHardwareCodec = newValue;
                    });
                  },
          ),
        ]),
      if (isAndroid)
        SettingsSection(
          title: Text(translate("Recording")),
          tiles: [
            if (!outgoingOnly)
              SettingsTile.switchTile(
                title:
                    Text(translate('Automatically record incoming sessions')),
                initialValue: _autoRecordIncomingSession,
                onToggle: isOptionFixed(kOptionAllowAutoRecordIncoming)
                    ? null
                    : (v) async {
                        await bind.mainSetOption(
                            key: kOptionAllowAutoRecordIncoming,
                            value:
                                bool2option(kOptionAllowAutoRecordIncoming, v));
                        final newValue = option2bool(
                            kOptionAllowAutoRecordIncoming,
                            await bind.mainGetOption(
                                key: kOptionAllowAutoRecordIncoming));
                        setState(() {
                          _autoRecordIncomingSession = newValue;
                        });
                      },
              ),
            if (!incomingOnly)
              SettingsTile.switchTile(
                title:
                    Text(translate('Automatically record outgoing sessions')),
                initialValue: _autoRecordOutgoingSession,
                onToggle: isOptionFixed(kOptionAllowAutoRecordOutgoing)
                    ? null
                    : (v) async {
                        await bind.mainSetLocalOption(
                            key: kOptionAllowAutoRecordOutgoing,
                            value:
                                bool2option(kOptionAllowAutoRecordOutgoing, v));
                        final newValue = option2bool(
                            kOptionAllowAutoRecordOutgoing,
                            bind.mainGetLocalOption(
                                key: kOptionAllowAutoRecordOutgoing));
                        setState(() {
                          _autoRecordOutgoingSession = newValue;
                        });
                      },
              ),
            SettingsTile(
              title: Text(translate("Directory")),
              description: Text(bind.mainVideoSaveDirectory(root: false)),
            ),
          ],
        ),
      if (isAndroid &&
          !disabledSettings &&
          !outgoingOnly &&
          !hideSecuritySettings)
        SettingsSection(title: Text('2FA'), tiles: tfaTiles),
      if (isAndroid &&
          !disabledSettings &&
          !outgoingOnly &&
          !hideSecuritySettings)
        SettingsSection(
          title: Text(translate("Share screen")),
          tiles: shareScreenTiles,
        ),
      if (!bind.isIncomingOnly()) defaultDisplaySection(),
      if (isAndroid &&
          !disabledSettings &&
          !outgoingOnly &&
          !hideSecuritySettings)
        SettingsSection(
          title: Text(translate("Enhancements")),
          tiles: enhancementsTiles,
        ),
      SettingsSection(
        title: Text(translate("About")),
        tiles: [
          SettingsTile(
              onPressed: (context) async {
                await launchUrl(Uri.parse(url));
              },
              title: Text(translate("Version: ") + version),
              value: Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('rustdesk.com',
                    style: TextStyle(
                      decoration: TextDecoration.underline,
                    )),
              ),
              leading: Icon(Icons.info)),
          SettingsTile(
              title: Text(translate("Build Date")),
              value: Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(_buildDate),
              ),
              leading: Icon(Icons.query_builder)),
          if (isAndroid)
            SettingsTile(
                onPressed: (context) => onCopyFingerprint(_fingerprint),
                title: Text(translate("Fingerprint")),
                value: Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(_fingerprint),
                ),
                leading: Icon(Icons.fingerprint)),
          SettingsTile(
              onPressed: (context) => onCopyId(_myId),
              title: Text(translate("ID")),
              value: Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(_myId),
              ),
              leading: Icon(Icons.perm_identity)),
          SettingsTile(
            title: Text(translate("Privacy Statement")),
            onPressed: (context) =>
                launchUrlString('https://rustdesk.com/privacy.html'),
            leading: Icon(Icons.privacy_tip),
          )
        ],
      ),
    ];
    if (!isAndroid && !isIOS) {
      return SettingsList(sections: sections);
    }
    return LayoutBuilder(
      builder: (context, constraints) => _buildMobileSettings(
        sections,
        wide: constraints.maxWidth >= 720,
      ),
    );
  }

  Widget _buildMobileSettings(List<AbstractSettingsSection> sections,
      {required bool wide}) {
    List<SettingsSection> findSections(Set<String> names) => sections
        .whereType<SettingsSection>()
        .where((section) {
          final title = section.title;
          return title is Text &&
              names.any((name) => title.data == translate(name));
        })
        .where((section) => section.tiles.isNotEmpty)
        .toList();

    final legacySettings = findSections({'Settings'});
    final network = _settingsTileSection(legacySettings, networkOnly: true)
        .whereType<SettingsSection>()
        .expand((s) => s.tiles)
        .toList();
    final general = _settingsTileSection(legacySettings, networkOnly: false)
        .whereType<SettingsSection>()
        .expand((s) => s.tiles)
        .toList();
    final canEditDefaults = !bind.isIncomingOnly() && !bind.isDisableSettings();
    final showOutgoingDefaults = !bind.isIncomingOnly();
    final security = findSections({'2FA', 'Share screen', 'Enhancements'});
    final account = findSections({'Account'});
    final categories = <(String, IconData, String, String, String, String)>[
      (
        'appearance',
        Icons.image_outlined,
        'Appearance',
        '外观',
        'Theme, transparency and wallpaper',
        '主题、透明度、应用壁纸'
      ),
      (
        'general',
        Icons.settings_outlined,
        'General',
        '常规',
        'Controls, keyboard and sound',
        '控制方式、键盘、声音'
      ),
      if (showOutgoingDefaults || findSections({'Hardware Codec'}).isNotEmpty)
        (
          'display',
          Icons.monitor_outlined,
          'Display & quality',
          '显示与画质',
          'Picture scaling, quality and view mode',
          '画面比例、画质和观看模式'
        ),
      if (showOutgoingDefaults || security.isNotEmpty)
        (
          'security',
          Icons.shield_outlined,
          'Security & permissions',
          '安全与权限',
          'Session clipboard and authentication',
          '会话剪贴板、身份验证'
        ),
      if (network.isNotEmpty)
        (
          'network',
          Icons.wifi_rounded,
          'Network',
          '网络',
          'Relay, proxy and connection options',
          '中继、代理和连接方式'
        ),
      if (account.isNotEmpty || widget.onOpenDevices != null)
        (
          'account',
          Icons.person_outline_rounded,
          'Account & devices',
          '账户与设备',
          'Saved devices and account status',
          '已保存设备、账户状态'
        ),
      (
        'about',
        Icons.info_outline_rounded,
        'About',
        '关于',
        'Version and supported use',
        '版本和适用范围'
      ),
    ];
    final selected = categories
            .firstWhereOrNull((entry) => entry.$1 == _selectedMobileCategory) ??
        (wide ? categories.first : null);
    String text(String en, String zh) => deskBridgeText(context, en, zh);
    final bottom = MediaQuery.paddingOf(context).bottom;
    final bottomPadding = (bottom + 16).clamp(26, double.infinity).toDouble();
    final heading = Semantics(
      header: true,
      child: Text(text('Settings', '设置'),
          style: Theme.of(context)
              .textTheme
              .headlineSmall
              ?.copyWith(fontWeight: FontWeight.w700)),
    );

    Widget scroll(String key, List<Widget> children) => ListView(
          key: ValueKey(key),
          primary: false,
          padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPadding),
          children: children,
        );

    final directory = DeskBridgeGlass(
      key: const ValueKey('deskbridge-settings-directory'),
      radius: 15,
      padding: const EdgeInsets.all(5),
      child: Column(
        children: [
          for (final (key, icon, en, zh, descEn, descZh) in categories)
            _settingsNavRow(icon, text(en, zh), text(descEn, descZh),
                () => setState(() => _selectedMobileCategory = key),
                selected: wide && selected?.$1 == key),
        ],
      ),
    );
    if (selected == null) {
      return scroll('deskbridge-settings', [
        heading,
        const SizedBox(height: 14),
        directory,
      ]);
    }

    final (key, icon, en, zh, _, _) = selected;
    final groups = <Widget>[];
    void native(String name, List<AbstractSettingsTile> items) {
      if (items.isNotEmpty) {
        groups.add(_settingsGroup(name, items.map(_settingsRow).toList()));
      }
    }

    void nativeSections(List<SettingsSection> sections) {
      for (final section in sections) {
        final title = section.title;
        if (title is Text) native(title.data ?? '', section.tiles);
      }
    }

    switch (key) {
      case 'appearance':
        groups.add(const DeskBridgeGlass(
          radius: 13,
          child: Padding(
            padding: EdgeInsets.all(10),
            child: DeskBridgeAppearanceSettings(),
          ),
        ));
      case 'general':
        if (showOutgoingDefaults) {
          native(text('Input & audio', '输入与音频'), [
            _getPopupDialogRadioEntry(
              title: text('Default control mode', '默认控制方式'),
              list: [
                _RadioEntry(text('Touchscreen', '屏幕触控'), 'Y'),
                _RadioEntry(text('Mouse pointer', '鼠标指针'), 'N'),
              ],
              getter: () =>
                  bind.mainGetLocalOption(key: kOptionTouchMode) == 'Y'
                      ? 'Y'
                      : 'N',
              asyncSetter: !canEditDefaults || isOptionFixed(kOptionTouchMode)
                  ? null
                  : (value) => bind.mainSetLocalOption(
                      key: kOptionTouchMode, value: value),
            ),
            if (isAndroid)
              _getPopupDialogRadioEntry(
                title: text('Virtual keyboard layout', '虚拟键盘布局'),
                list: [
                  _RadioEntry(text('26 keys', '26 键'), '26'),
                  _RadioEntry(text('9 keys', '九键'), '9'),
                ],
                getter: () =>
                    bind.mainGetLocalOption(key: _keyboardLayoutKey) == '9'
                        ? '9'
                        : '26',
                asyncSetter: canEditDefaults
                    ? (value) => bind.mainSetLocalOption(
                        key: _keyboardLayoutKey, value: value)
                    : null,
              ),
            _defaultSwitch(text('Enable sound on connection', '连接时开启声音'),
                kOptionDisableAudio,
                inverted: true,
                canEdit: canEditDefaults,
                description: text(
                    'You can still mute a session at any time', '会话内仍可随时静音')),
          ]);
        }
        native(text('Client features', '客户端功能'), [
          ...general.where((tile) =>
              tile is! SettingsTile ||
              tile.title is! Text ||
              (tile.title as Text).data != translate('Theme')),
          ...findSections({'Recording', 'Hardware Codec'})
              .expand((section) => section.tiles),
        ]);
      case 'display':
        if (showOutgoingDefaults) {
          native(text('Picture', '画面'), [
            _getPopupDialogRadioEntry(
              title: text('Default scaling', '默认画面比例'),
              list: [
                _RadioEntry(
                    text('Fit screen', '适合屏幕'), kRemoteViewStyleAdaptive),
                _RadioEntry(
                    text('Original size', '原始大小'), kRemoteViewStyleOriginal),
              ],
              getter: () =>
                  bind.mainGetUserDefaultOption(key: kOptionViewStyle),
              asyncSetter: !canEditDefaults || isOptionFixed(kOptionViewStyle)
                  ? null
                  : (value) => bind.mainSetUserDefaultOption(
                      key: kOptionViewStyle, value: value),
            ),
            _getPopupDialogRadioEntry(
              title: text('Default quality preset', '默认画质预设'),
              list: [
                _RadioEntry(text('Smooth', '流畅'), kRemoteImageQualityLow),
                _RadioEntry(
                    text('Balanced', '均衡'), kRemoteImageQualityBalanced),
                _RadioEntry(text('Sharp', '清晰'), kRemoteImageQualityBest),
                _RadioEntry(text('Custom', '自定义'), kRemoteImageQualityCustom),
              ],
              getter: () =>
                  bind.mainGetUserDefaultOption(key: kOptionImageQuality),
              asyncSetter:
                  !canEditDefaults || isOptionFixed(kOptionImageQuality)
                      ? null
                      : (value) => bind.mainSetUserDefaultOption(
                          key: kOptionImageQuality, value: value),
            ),
          ]);
          native(text('Viewing & pointer', '观看与指针'), [
            _defaultSwitch(
                text('View only by default', '默认仅观看'), kOptionViewOnly,
                canEdit: canEditDefaults,
                description: text(
                    'Pause mouse and keyboard input on connection',
                    '连接后暂停鼠标和键盘输入')),
            _defaultSwitch(
                text('Show remote cursor', '显示远程指针'), kOptionShowRemoteCursor,
                canEdit: canEditDefaults),
            _defaultSwitch(text('Show quality monitor', '显示质量监测'),
                kOptionShowQualityMonitor,
                canEdit: canEditDefaults),
          ]);
          native(text('Advanced', '进阶'), [
            SettingsTile.navigation(
              title: Text(text(
                  'Codec, custom quality and other options', '编解码、自定义画质及其他选项')),
              onPressed: (context) => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => const _DisplayPage()))
                  .then((_) {
                if (mounted) setState(() {});
              }),
            )
          ]);
        } else {
          nativeSections(findSections({'Hardware Codec'}));
        }
      case 'security':
        if (showOutgoingDefaults) {
          native(text('Remote session', '远控会话'), [
            _defaultSwitch(text('Allow session clipboard', '允许会话剪贴板'),
                kOptionDisableClipboard,
                inverted: true, canEdit: canEditDefaults),
            SettingsTile(
              title: Text(text('Connection verification', '连接验证')),
              description: Text(text(
                  'The remote device sets how connections are verified.',
                  '连接验证方式由被控设备设置。')),
            ),
          ]);
        }
        nativeSections(security);
      case 'network':
        native(text('Connection services', '连接服务'), network);
      case 'account':
        native(text('Devices & account', '设备与账户'), [
          if (widget.onOpenDevices != null)
            SettingsTile.navigation(
              title: Text(text('My devices', '我的设备')),
              description:
                  Text(text('Find and manage saved devices', '查看和管理已保存的设备')),
              onPressed: (_) => widget.onOpenDevices!(),
            ),
          ...account.expand((section) => section.tiles),
        ]);
      case 'about':
        native(
            'DeskBridge',
            findSections({'About'})
                .expand((section) => section.tiles)
                .toList());
        if (sections.isNotEmpty && (bind.isCustomClient() || !isAndroid)) {
          groups.add(sections.first);
        }
    }

    final detailHeading = Semantics(
      header: true,
      child: Row(children: [
        _settingsSymbol(icon),
        const SizedBox(width: 8),
        Expanded(
            child: Text(text(en, zh),
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w700))),
      ]),
    );
    final detail = [
      detailHeading,
      const SizedBox(height: 14),
      for (var index = 0; index < groups.length; index++) ...[
        if (index != 0) const SizedBox(height: 15),
        groups[index],
      ],
    ];
    if (wide) {
      return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1050),
          child: Padding(
            padding: EdgeInsets.fromLTRB(30, 18, 30, bottomPadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                heading,
                const SizedBox(height: 14),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                          width: 214,
                          child: SingleChildScrollView(
                              primary: false, child: directory)),
                      const SizedBox(width: 14),
                      Expanded(
                        child: DeskBridgeGlass(
                          radius: 16,
                          child: ListView(
                            key: ValueKey('deskbridge-settings-$key'),
                            primary: false,
                            padding: const EdgeInsets.all(14),
                            shrinkWrap: true,
                            children: detail,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    void back() => setState(() => _selectedMobileCategory = null);
    // Matches HomePage's route-level back handler until it migrates to PopScope.
    // ignore: deprecated_member_use
    return WillPopScope(
      onWillPop: () async {
        back();
        return false;
      },
      child: scroll('deskbridge-settings-$key', [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            style: TextButton.styleFrom(
                padding: const EdgeInsetsDirectional.only(end: 8)),
            onPressed: back,
            icon: const Icon(Icons.chevron_left_rounded, size: 19),
            label: Text(text('Settings', '设置')),
          ),
        ),
        ...detail,
      ]),
    );
  }

  Widget _settingsSymbol(IconData icon) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 31,
      height: 31,
      decoration: BoxDecoration(
        color: colors.primary.withOpacity(.08),
        border: Border.all(color: colors.primary.withOpacity(.14)),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Icon(icon, color: colors.primary, size: 17),
    );
  }

  Widget _settingsNavRow(
      IconData icon, String title, String description, VoidCallback open,
      {required bool selected}) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected
            ? theme.colorScheme.primary.withOpacity(.14)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: open,
          borderRadius: BorderRadius.circular(10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 55),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(children: [
                _settingsSymbol(icon),
                const SizedBox(width: 9),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(title,
                          style: theme.textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(description,
                          style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant)),
                    ])),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded,
                    size: 17, color: theme.colorScheme.onSurfaceVariant),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _settingsGroup(String title, List<Widget> rows) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(3, 0, 3, 6),
            child: Semantics(
                header: true,
                child: Text(title,
                    style: Theme.of(context)
                        .textTheme
                        .titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700))),
          ),
          DeskBridgeGlass(
            radius: 13,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Material(
              type: MaterialType.transparency,
              child: Column(children: [
                for (var i = 0; i < rows.length; i++) ...[
                  if (i != 0)
                    Divider(
                        height: 1,
                        color: Theme.of(context)
                            .colorScheme
                            .outlineVariant
                            .withOpacity(.55)),
                  rows[i],
                ],
              ]),
            ),
          ),
        ],
      );

  Widget _settingsRow(AbstractSettingsTile item) {
    if (item is! SettingsTile) return item;
    final theme = Theme.of(context);
    final label = DefaultTextStyle.merge(
      style: theme.textTheme.titleSmall,
      child: item.title,
    );
    final subtitle = item.description;
    final toggle = item.onToggle;
    if (item.tileType == SettingsTileType.switchTile) {
      return SwitchListTile.adaptive(
        contentPadding: const EdgeInsets.symmetric(horizontal: 2),
        title: label,
        subtitle: subtitle,
        value: item.initialValue ?? false,
        onChanged:
            !item.enabled || toggle == null ? null : (value) => toggle(value),
      );
    }
    final value = item.value;
    return Builder(builder: (context) {
      final onPressed = item.onPressed;
      return ListTile(
        enabled: item.enabled,
        contentPadding: const EdgeInsets.symmetric(horizontal: 2),
        title: label,
        subtitle: subtitle,
        trailing: value == null
            ? (onPressed != null
                ? const Icon(Icons.chevron_right_rounded, size: 18)
                : null)
            : ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 132),
                child: DefaultTextStyle.merge(
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  child: value,
                ),
              ),
        onTap: onPressed == null ? null : () => onPressed(context),
      );
    });
  }

  SettingsTile _defaultSwitch(String label, String key,
      {required bool canEdit, bool inverted = false, String? description}) {
    final isEnabled = getOtherDefaultSettingOption(key) == 'Y';
    return SettingsTile.switchTile(
      title: Text(label),
      description: description == null ? null : Text(description),
      initialValue: inverted ? !isEnabled : isEnabled,
      onToggle: !canEdit || isOtherDefaultSettingReadOnly(key)
          ? null
          : (value) async {
              final enabled = inverted ? !value : value;
              await setOtherDefaultSettingOption(
                  key, enabled ? 'Y' : defaultOptionNo);
              if (mounted) setState(() {});
            },
    );
  }

  List<AbstractSettingsSection> _settingsTileSection(
    List<SettingsSection> sections, {
    required bool networkOnly,
  }) {
    const networkLabels = {
      'ID/Relay Server',
      'Socks5/Http(s) Proxy',
      'Use WebSocket',
      'Allow insecure TLS fallback',
      'Disable UDP',
      'Enable TCP hole punching',
      'Enable UDP hole punching',
      'Enable IPv6 P2P connection',
      'Enable WebRTC P2P connection',
    };
    final translatedNetworkLabels = networkLabels.map(translate).toSet();
    return [
      for (final section in sections)
        SettingsSection(
          title: null,
          tiles: [
            for (final tile in section.tiles)
              if (tile is! SettingsTile ||
                  tile.title is! Text ||
                  (translatedNetworkLabels
                          .contains((tile.title as Text).data) ==
                      networkOnly))
                tile,
          ],
        ),
    ];
  }

  Future<bool> canStartOnBoot() async {
    // start on boot depends on ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS and SYSTEM_ALERT_WINDOW
    if (_hasIgnoreBattery && !_ignoreBatteryOpt) {
      return false;
    }
    if (!await AndroidPermissionManager.check(kSystemAlertWindow)) {
      return false;
    }
    return true;
  }

  defaultDisplaySection() {
    return SettingsSection(
      title: Text(translate("Display Settings")),
      tiles: [
        SettingsTile(
            title: Text(translate('Display Settings')),
            leading: Icon(Icons.desktop_windows_outlined),
            trailing: Icon(Icons.arrow_forward_ios),
            onPressed: (context) {
              Navigator.push(context, MaterialPageRoute(builder: (context) {
                return _DisplayPage();
              }));
            })
      ],
    );
  }
}

void showLanguageSettings(OverlayDialogManager dialogManager) async {
  try {
    final langs = json.decode(await bind.mainGetLangs()) as List<dynamic>;
    var lang = bind.mainGetLocalOption(key: kCommConfKeyLang);
    dialogManager.show((setState, close, context) {
      setLang(v) async {
        if (lang != v) {
          setState(() {
            lang = v;
          });
          await bind.mainSetLocalOption(key: kCommConfKeyLang, value: v);
          HomePage.homeKey.currentState?.refreshPages();
          Future.delayed(Duration(milliseconds: 200), close);
        }
      }

      final isOptFixed = isOptionFixed(kCommConfKeyLang);
      return CustomAlertDialog(
        content: Column(
          children: [
                getRadio(Text(translate('Default')), defaultOptionLang, lang,
                    isOptFixed ? null : setLang),
                Divider(color: MyTheme.border),
              ] +
              langs.map((e) {
                final key = e[0] as String;
                final name = e[1] as String;
                return getRadio(Text(translate(name)), key, lang,
                    isOptFixed ? null : setLang);
              }).toList(),
        ),
      );
    }, backDismiss: true, clickMaskDismiss: true);
  } catch (e) {
    //
  }
}

void showThemeSettings(OverlayDialogManager dialogManager) async {
  var themeMode = MyTheme.getThemeModePreference();

  dialogManager.show((setState, close, context) {
    setTheme(v) {
      if (themeMode != v) {
        setState(() {
          themeMode = v;
        });
        MyTheme.changeDarkMode(themeMode);
        Future.delayed(Duration(milliseconds: 200), close);
      }
    }

    final isOptFixed = isOptionFixed(kCommConfKeyTheme);
    return CustomAlertDialog(
      content: Column(children: [
        getRadio(Text(translate('Light')), ThemeMode.light, themeMode,
            isOptFixed ? null : setTheme),
        getRadio(Text(translate('Dark')), ThemeMode.dark, themeMode,
            isOptFixed ? null : setTheme),
        getRadio(Text(translate('Follow System')), ThemeMode.system, themeMode,
            isOptFixed ? null : setTheme)
      ]),
    );
  }, backDismiss: true, clickMaskDismiss: true);
}

void showAbout(OverlayDialogManager dialogManager) {
  dialogManager.show((setState, close, context) {
    return CustomAlertDialog(
      title: Text(translate('About RustDesk')),
      content: Wrap(direction: Axis.vertical, spacing: 12, children: [
        Text('Version: $version'),
        InkWell(
            onTap: () async {
              const url = 'https://rustdesk.com/';
              await launchUrl(Uri.parse(url));
            },
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('rustdesk.com',
                  style: TextStyle(
                    decoration: TextDecoration.underline,
                  )),
            )),
      ]),
      actions: [],
    );
  }, clickMaskDismiss: true, backDismiss: true);
}

class ScanButton extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(Icons.qr_code_scanner),
      onPressed: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (BuildContext context) => ScanPage(),
          ),
        );
      },
    );
  }
}

class _DisplayPage extends StatefulWidget {
  const _DisplayPage();

  @override
  State<_DisplayPage> createState() => __DisplayPageState();
}

class __DisplayPageState extends State<_DisplayPage> {
  @override
  Widget build(BuildContext context) {
    final Map codecsJson = jsonDecode(bind.mainSupportedHwdecodings());
    final h264 = codecsJson['h264'] ?? false;
    final h265 = codecsJson['h265'] ?? false;
    var codecList = [
      _RadioEntry('Auto', 'auto'),
      _RadioEntry('VP8', 'vp8'),
      _RadioEntry('VP9', 'vp9'),
      _RadioEntry('AV1', 'av1'),
      if (h264) _RadioEntry('H264', 'h264'),
      if (h265) _RadioEntry('H265', 'h265')
    ];
    RxBool showCustomImageQuality = false.obs;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
            onPressed: () => Navigator.pop(context),
            icon: Icon(Icons.arrow_back_ios)),
        title: Text(translate('Display Settings')),
        centerTitle: true,
      ),
      body: SettingsList(sections: [
        SettingsSection(
          tiles: [
            _getPopupDialogRadioEntry(
              title: 'Default View Style',
              list: [
                _RadioEntry('Scale original', kRemoteViewStyleOriginal),
                _RadioEntry('Scale adaptive', kRemoteViewStyleAdaptive)
              ],
              getter: () =>
                  bind.mainGetUserDefaultOption(key: kOptionViewStyle),
              asyncSetter: isOptionFixed(kOptionViewStyle)
                  ? null
                  : (value) async {
                      await bind.mainSetUserDefaultOption(
                          key: kOptionViewStyle, value: value);
                    },
            ),
            _getPopupDialogRadioEntry(
              title: 'Default Image Quality',
              list: [
                _RadioEntry('Good image quality', kRemoteImageQualityBest),
                _RadioEntry('Balanced', kRemoteImageQualityBalanced),
                _RadioEntry('Optimize reaction time', kRemoteImageQualityLow),
                _RadioEntry('Custom', kRemoteImageQualityCustom),
              ],
              getter: () {
                final v =
                    bind.mainGetUserDefaultOption(key: kOptionImageQuality);
                showCustomImageQuality.value = v == kRemoteImageQualityCustom;
                return v;
              },
              asyncSetter: isOptionFixed(kOptionImageQuality)
                  ? null
                  : (value) async {
                      await bind.mainSetUserDefaultOption(
                          key: kOptionImageQuality, value: value);
                      showCustomImageQuality.value =
                          value == kRemoteImageQualityCustom;
                    },
              tail: customImageQualitySetting(),
              showTail: showCustomImageQuality,
              notCloseValue: kRemoteImageQualityCustom,
            ),
            _getPopupDialogRadioEntry(
              title: 'Default Codec',
              list: codecList,
              getter: () =>
                  bind.mainGetUserDefaultOption(key: kOptionCodecPreference),
              asyncSetter: isOptionFixed(kOptionCodecPreference)
                  ? null
                  : (value) async {
                      await bind.mainSetUserDefaultOption(
                          key: kOptionCodecPreference, value: value);
                    },
            ),
          ],
        ),
        SettingsSection(
          title: Text(translate('Other Default Options')),
          tiles:
              otherDefaultSettings().map((e) => otherRow(e.$1, e.$2)).toList(),
        ),
      ]),
    );
  }

  SettingsTile otherRow(String label, String key) {
    final value = getOtherDefaultSettingOption(key) == 'Y';
    final isOptFixed = isOtherDefaultSettingReadOnly(key);
    return SettingsTile.switchTile(
      initialValue: value,
      title: Text(translate(label)),
      onToggle: isOptFixed
          ? null
          : (b) async {
              await setOtherDefaultSettingOption(
                key,
                b ? 'Y' : defaultOptionNo,
              );
              setState(() {});
            },
    );
  }
}

class _ManageTrustedDevices extends StatefulWidget {
  const _ManageTrustedDevices();

  @override
  State<_ManageTrustedDevices> createState() => __ManageTrustedDevicesState();
}

class __ManageTrustedDevicesState extends State<_ManageTrustedDevices> {
  RxList<TrustedDevice> trustedDevices = RxList.empty(growable: true);
  RxList<Uint8List> selectedDevices = RxList.empty();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(translate('Manage trusted devices')),
        centerTitle: true,
        actions: [
          Obx(() => IconButton(
              icon: Icon(Icons.delete, color: Colors.white),
              onPressed: selectedDevices.isEmpty
                  ? null
                  : () {
                      confrimDeleteTrustedDevicesDialog(
                          trustedDevices, selectedDevices);
                    }))
        ],
      ),
      body: FutureBuilder(
          future: TrustedDevice.get(),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(child: Text('Error: ${snapshot.error}'));
            }
            final devices = snapshot.data as List<TrustedDevice>;
            trustedDevices = devices.obs;
            return trustedDevicesTable(trustedDevices, selectedDevices);
          }),
    );
  }
}

class _RadioEntry {
  final String label;
  final String value;
  _RadioEntry(this.label, this.value);
}

typedef _RadioEntryGetter = String Function();
typedef _RadioEntrySetter = Future<void> Function(String);

SettingsTile _getPopupDialogRadioEntry({
  required String title,
  required List<_RadioEntry> list,
  required _RadioEntryGetter getter,
  required _RadioEntrySetter? asyncSetter,
  Widget? tail,
  RxBool? showTail,
  String? notCloseValue,
}) {
  RxString groupValue = ''.obs;
  RxString valueText = ''.obs;

  init() {
    groupValue.value = getter();
    final e = list.firstWhereOrNull((e) => e.value == groupValue.value);
    if (e != null) {
      valueText.value = e.label;
    }
  }

  init();

  void showDialog() async {
    gFFI.dialogManager.show((setState, close, context) {
      final onChanged = asyncSetter == null
          ? null
          : (String? value) async {
              if (value == null) return;
              await asyncSetter(value);
              init();
              if (value != notCloseValue) {
                close();
              }
            };

      return CustomAlertDialog(
          content: Obx(
        () => Column(children: [
          ...list
              .map((e) => getRadio(Text(translate(e.label)), e.value,
                  groupValue.value, onChanged))
              .toList(),
          Offstage(
            offstage:
                !(tail != null && showTail != null && showTail.value == true),
            child: tail,
          ),
        ]),
      ));
    }, backDismiss: true, clickMaskDismiss: true);
  }

  return SettingsTile(
    title: Text(translate(title)),
    onPressed: asyncSetter == null ? null : (context) => showDialog(),
    value: Padding(
      padding: EdgeInsets.symmetric(vertical: 8),
      child: Obx(() => Text(translate(valueText.value))),
    ),
  );
}
