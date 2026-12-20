import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common/shared_state.dart';
import 'package:flutter_hbb/common/widgets/toolbar.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/mobile/widgets/floating_mouse.dart';
import 'package:flutter_hbb/mobile/widgets/floating_mouse_widgets.dart';
import 'package:flutter_hbb/mobile/widgets/gesture_help.dart';
import 'package:flutter_hbb/models/chat_model.dart';
import 'package:flutter_keyboard_visibility/flutter_keyboard_visibility.dart';
import 'package:flutter_svg/svg.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

import '../../common.dart';
import '../../common/deskbridge_appearance.dart';
import '../../common/formatter/id_formatter.dart';
import '../../common/widgets/overlay.dart';
import '../../common/widgets/dialog.dart';
import '../../common/widgets/remote_input.dart';
import '../../models/input_model.dart';
import '../../models/model.dart';
import '../../models/platform_model.dart';
import '../../models/shortcut_model.dart';
import '../../utils/image.dart';
import '../widgets/dialog.dart';
import '../widgets/deskbridge_session_controls.dart';
import '../widgets/custom_scale_widget.dart';

final initText = '1' * 1024;

const _deskBridgeKeyboardLayout = 'deskbridge-keyboard-layout';
const _deskBridgeVirtualMouse = 'deskbridge-session-virtual-mouse';

enum _DeskBridgePanel { keyboard, more }

enum _DeskBridgeMoreSection { display, input, safety, connection, system }

// Workaround for Android (default input method, Microsoft SwiftKey keyboard) when using physical keyboard.
// When connecting a physical keyboard, `KeyEvent.physicalKey.usbHidUsage` are wrong is using Microsoft SwiftKey keyboard.
// https://github.com/flutter/flutter/issues/159384
// https://github.com/flutter/flutter/issues/159383
void _disableAndroidSoftKeyboard({bool? isKeyboardVisible}) {
  if (isAndroid) {
    if (isKeyboardVisible != true) {
      // `enable_soft_keyboard` will be set to `true` when clicking the keyboard icon, in `openKeyboard()`.
      gFFI.invokeMethod("enable_soft_keyboard", false);
    }
  }
}

bool handleMobileLocalKeyEvent(KeyEvent event,
    {required bool remoteFocused, required InputModel inputModel}) {
  if (event is KeyUpEvent && inputModel.isViewOnly) {
    // View-only skips normal modifier cleanup; stale physical keys would
    // otherwise look like touch selections in the input helper.
    inputModel.handleKeyUpEventModifiers(event);
  }
  if (!remoteFocused &&
      event is KeyUpEvent &&
      const [
        PhysicalKeyboardKey.controlLeft,
        PhysicalKeyboardKey.controlRight,
        PhysicalKeyboardKey.altLeft,
        PhysicalKeyboardKey.altRight,
        PhysicalKeyboardKey.shiftLeft,
        PhysicalKeyboardKey.shiftRight,
        PhysicalKeyboardKey.metaLeft,
        PhysicalKeyboardKey.metaRight,
      ].contains(event.physicalKey)) {
    // Local UI may consume key-ups while the remote input path still owns
    // the modifiers pressed before focus moved.
    inputModel.handleKeyEvent(event);
  }
  return false;
}

class RemotePage extends StatefulWidget {
  RemotePage(
      {Key? key,
      required this.id,
      this.loginMethod = '',
      this.password,
      this.isSharedPassword,
      this.forceRelay})
      : super(key: key);

  final String id;
  final String loginMethod;
  final String? password;
  final bool? isSharedPassword;
  final bool? forceRelay;

  @override
  State<RemotePage> createState() => _RemotePageState(id);
}

class _RemotePageState extends State<RemotePage> with WidgetsBindingObserver {
  Timer? _timer;
  bool _showBar = !isWebDesktop;
  bool? _deskBridgeDockOpen;
  bool _changedOrientation = false;
  bool _confirmingDeskBridgeDisconnect = false;
  _DeskBridgePanel? _deskBridgePanel;
  _DeskBridgeMoreSection? _moreSection;
  bool _showDeskBridgeMouse = true;
  bool _swapDeskBridgeMouseButtons = false;
  bool _deskBridgeNineKey = false;
  String? _deskBridgeViewStyle;
  String? _deskBridgeQuality;

  bool get _usesDeskBridgeSession => !isWeb && isMobile;

  bool get _landscape =>
      MediaQuery.orientationOf(context) == Orientation.landscape;
  bool get _dockOpen => isWeb ? _showBar : _deskBridgeDockOpen ?? !_landscape;
  bool _showGestureHelp = false;
  String _value = '';
  Orientation? _currentOrientation;
  final _uniqueKey = UniqueKey();
  Timer? _iosKeyboardWorkaroundTimer;

  final _blockableOverlayState = BlockableOverlayState();

  final keyboardVisibilityController = KeyboardVisibilityController();
  late final StreamSubscription<bool> keyboardSubscription;
  final FocusNode _mobileFocusNode = FocusNode();
  final FocusNode _physicalFocusNode = FocusNode();
  var _showEdit = false; // use soft keyboard

  Worker? _waylandKeyboardGateWorker;
  bool _waylandKeyboardGateInitialized = false;

  InputModel get inputModel => gFFI.inputModel;
  SessionID get sessionId => gFFI.sessionId;

  final TextEditingController _textController =
      TextEditingController(text: initText);

  _RemotePageState(String id) {
    initSharedStates(id);
    gFFI.chatModel.voiceCallStatus.value = VoiceCallStatus.notStarted;
    gFFI.dialogManager.loadMobileActionsOverlayVisible();
  }

  @override
  void initState() {
    super.initState();
    if (_usesDeskBridgeSession) {
      _showDeskBridgeMouse =
          bind.mainGetLocalOption(key: _deskBridgeVirtualMouse) != 'N';
      _deskBridgeNineKey =
          bind.mainGetLocalOption(key: _deskBridgeKeyboardLayout) == '9';
    }
    gFFI.ffiModel.updateEventListener(sessionId, widget.id);
    gFFI.start(
      widget.id,
      loginMethod: widget.loginMethod,
      password: widget.password,
      isSharedPassword: widget.isSharedPassword,
      forceRelay: widget.forceRelay,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: []);
      gFFI.dialogManager
          .showLoading(translate('Connecting...'), onCancel: closeConnection);
    });
    WakelockManager.enable(_uniqueKey);
    _physicalFocusNode.requestFocus();
    HardwareKeyboard.instance.addHandler(_handleLocalKeyEvent);
    gFFI.inputModel.listenToMouse(true);
    gFFI.qualityMonitorModel.checkShowQualityMonitor(sessionId);
    keyboardSubscription =
        keyboardVisibilityController.onChange.listen(onSoftKeyboardChanged);
    gFFI.chatModel
        .changeCurrentKey(MessageKey(widget.id, ChatModel.clientModeID));
    _blockableOverlayState.applyFfi(gFFI);
    gFFI.imageModel.addCallbackOnFirstImage((String peerId) {
      gFFI.recordingModel
          .updateStatus(bind.sessionGetIsRecording(sessionId: gFFI.sessionId));
      if (gFFI.recordingModel.start) {
        showToast(translate('Automatically record outgoing sessions'));
      }
      _disableAndroidSoftKeyboard(
          isKeyboardVisible: keyboardVisibilityController.isVisible);
      // Seed shortcut action callbacks once the session is ready, so that
      // global keyboard shortcuts work even if the user never opens the
      // toolbar menu. The returned list is intentionally discarded — the
      // side effect of registering callbacks (inside toolbarControls) is
      // what we want here.
      if (mounted) {
        toolbarControls(context, widget.id, gFFI);
        // Mobile has no DesktopTabController, so tab-switch shortcuts will
        // log a no-handler debug line if a user binds one.
        registerSessionShortcutActions(gFFI);
        _registerMobileChatShortcut();
        registerToolbarShortcuts(context, widget.id, gFFI);
      }
    });
    WidgetsBinding.instance.addObserver(this);

    inputModel.keyboardInputAllowed = true;

    // Wayland sessions may use clipboard-based text input on the controlled side.
    // Require explicit user confirmation before allowing soft-keyboard and
    // clipboard-assisted text input. Physical keyboard events are not gated here.
    _waylandKeyboardGateWorker = ever(gFFI.ffiModel.pi.isSet, (bool isSet) {
      if (isSet) {
        _initWaylandKeyboardGateIfNeeded();
      }
    });
    if (gFFI.ffiModel.pi.isSet.value) {
      _initWaylandKeyboardGateIfNeeded();
    }
  }

  @override
  Future<void> dispose() async {
    HardwareKeyboard.instance.removeHandler(_handleLocalKeyEvent);
    WidgetsBinding.instance.removeObserver(this);
    // Close the session up-front. `gFFI.close()` below only calls `sessionClose`
    // after several awaits (canvas save, image update, the `enable_soft_keyboard`
    // platform call), so if the app is backgrounded while this page is disposing,
    // dispose can be suspended before reaching it and the connection is never torn
    // down. The reconnect then re-attaches to the leaked session and is stuck on
    // "Connecting...". Dispatching it here makes teardown happen synchronously on
    // pop; the `sessionClose` in `gFFI.close()` becomes a no-op once removed.
    unawaited(bind.sessionClose(sessionId: sessionId));
    // https://github.com/flutter/flutter/issues/64935
    super.dispose();
    gFFI.dialogManager.hideMobileActionsOverlay(store: false);
    gFFI.inputModel.listenToMouse(false);
    gFFI.imageModel.disposeImage();
    gFFI.cursorModel.disposeImages();
    await gFFI.invokeMethod("enable_soft_keyboard", true);
    _mobileFocusNode.dispose();
    _physicalFocusNode.dispose();
    clearWaylandKeyboardPromptSuppressedForConnection(sessionId.toString());
    _waylandKeyboardGateWorker?.dispose();
    inputModel.keyboardInputAllowed = true;
    await gFFI.close();
    _timer?.cancel();
    _iosKeyboardWorkaroundTimer?.cancel();
    gFFI.dialogManager.dismissAll();
    if (_changedOrientation) {
      await SystemChrome.setPreferredOrientations(const []);
    }
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual,
        overlays: SystemUiOverlay.values);
    WakelockManager.disable(_uniqueKey);
    await keyboardSubscription.cancel();
    removeSharedStates(widget.id);
    // `on_voice_call_closed` should be called when the connection is ended.
    // The inner logic of `on_voice_call_closed` will check if the voice call is active.
    // Only one client is considered here for now.
    gFFI.chatModel.onVoiceCallClosed("End connection");
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      trySyncClipboard();
    }
  }

  // For client side
  // When swithing from other app to this app, try to sync clipboard.
  void trySyncClipboard() {
    gFFI.invokeMethod("try_sync_clipboard");
  }

  bool _shouldGateKeyboardForWayland() {
    if (!(isAndroid || isIOS)) return false;
    final pi = gFFI.ffiModel.pi;
    return pi.platform == kPeerPlatformLinux && pi.isWayland;
  }

  void _initWaylandKeyboardGateIfNeeded() {
    if (!mounted) return;
    if (_waylandKeyboardGateInitialized) return;
    if (!_shouldGateKeyboardForWayland()) return;

    _waylandKeyboardGateInitialized = true;

    final allowWaylandKeyboard =
        mainGetPeerBoolOptionSync(widget.id, kPeerOptionAllowWaylandKeyboard);
    if (!shouldShowWaylandKeyboardPrompt(
      connectionId: sessionId.toString(),
      isWaylandPeer: _shouldGateKeyboardForWayland(),
      allowWaylandKeyboardRemembered: allowWaylandKeyboard,
    )) {
      inputModel.keyboardInputAllowed = true;
      return;
    }

    inputModel.keyboardInputAllowed = false;

    // Ensure soft keyboard is not active before user confirms.
    _showEdit = false;
    gFFI.invokeMethod("enable_soft_keyboard", false);
    _mobileFocusNode.unfocus();
    _physicalFocusNode.requestFocus();
    setState(() {});
  }

  // to-do: It should be better to use transparent color instead of the bgColor.
  // But for now, the transparent color will cause the canvas to be white.
  // I'm sure that the white color is caused by the Overlay widget in BlockableOverlay.
  // But I don't know why and how to fix it.
  Widget emptyOverlay(Color bgColor) => BlockableOverlay(
        /// the Overlay key will be set with _blockableOverlayState in BlockableOverlay
        /// see override build() in [BlockableOverlay]
        state: _blockableOverlayState,
        underlying: Container(
          color: bgColor,
        ),
      );

  void onSoftKeyboardChanged(bool visible) {
    if (!visible) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: []);
      // [pi.version.isNotEmpty] -> check ready or not, avoid login without soft-keyboard
      if (gFFI.chatModel.chatWindowOverlayEntry == null &&
          gFFI.ffiModel.pi.version.isNotEmpty) {
        gFFI.invokeMethod("enable_soft_keyboard", false);
      }

      // Workaround for iOS: physical keyboard input fails after virtual keyboard is hidden
      // https://github.com/flutter/flutter/issues/39900
      // https://github.com/rustdesk/rustdesk/discussions/11843#discussioncomment-13499698 - Virtual keyboard issue
      if (isIOS) {
        _iosKeyboardWorkaroundTimer?.cancel();
        _iosKeyboardWorkaroundTimer = Timer(Duration(milliseconds: 100), () {
          if (!mounted || gFFI.chatModel.inputNode.hasFocus) return;
          _physicalFocusNode.unfocus();
          _iosKeyboardWorkaroundTimer = Timer(Duration(milliseconds: 50), () {
            if (!mounted || gFFI.chatModel.inputNode.hasFocus) return;
            _physicalFocusNode.requestFocus();
          });
        });
      }
    } else {
      _iosKeyboardWorkaroundTimer?.cancel();
      _iosKeyboardWorkaroundTimer = null;
      _timer?.cancel();
      _timer = Timer(kMobileDelaySoftKeyboardFocus, () {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual,
            overlays: SystemUiOverlay.values);
        _mobileFocusNode.requestFocus();
      });
    }
    // update for Scaffold
    setState(() {});
  }

  void _handleIOSSoftKeyboardInput(String newValue) {
    var oldValue = _value;
    _value = newValue;
    var i = newValue.length - 1;
    for (; i >= 0 && newValue[i] != '1'; --i) {}
    var j = oldValue.length - 1;
    for (; j >= 0 && oldValue[j] != '1'; --j) {}
    if (i < j) j = i;
    var subNewValue = newValue.substring(j + 1);
    var subOldValue = oldValue.substring(j + 1);

    // get common prefix of subNewValue and subOldValue
    var common = 0;
    for (;
        common < subOldValue.length &&
            common < subNewValue.length &&
            subNewValue[common] == subOldValue[common];
        ++common) {}

    // get newStr from subNewValue
    var newStr = "";
    if (subNewValue.length > common) {
      newStr = subNewValue.substring(common);
    }

    // Set the value to the old value and early return if is still composing. (1 && 2)
    // 1. The composing range is valid
    // 2. The new string is shorter than the composing range.
    if (_textController.value.isComposingRangeValid) {
      final composingLength = _textController.value.composing.end -
          _textController.value.composing.start;
      if (composingLength > newStr.length) {
        _value = oldValue;
        return;
      }
    }

    // Delete the different part in the old value.
    for (i = 0; i < subOldValue.length - common; ++i) {
      inputModel.inputKey('VK_BACK');
    }

    // Input the new string.
    if (newStr.length > 1) {
      bind.sessionInputString(sessionId: sessionId, value: newStr);
    } else {
      inputChar(newStr);
    }
  }

  void _handleNonIOSSoftKeyboardInput(String newValue) {
    var oldValue = _value;
    _value = newValue;
    if (oldValue.isNotEmpty &&
        newValue.isNotEmpty &&
        oldValue[0] == '1' &&
        newValue[0] != '1') {
      // clipboard
      oldValue = '';
    }
    // This length-only diff assumes the IME appends at the end. If an IME
    // leaves the caret inside paired punctuation, later insertions can replay
    // the closing symbol: "()" -> "(a)" sends ")" instead of "a". This is a
    // client text-diff issue, independent of the host keyboard layout.
    if (newValue.length == oldValue.length) {
      // ?
    } else if (newValue.length < oldValue.length) {
      final char = 'VK_BACK';
      inputModel.inputKey(char);
    } else {
      final content = newValue.substring(oldValue.length);
      if (content.length > 1) {
        if (oldValue != '' &&
            content.length == 2 &&
            (content == '""' ||
                content == '()' ||
                content == '[]' ||
                content == '<>' ||
                content == "{}" ||
                content == '”“' ||
                content == '《》' ||
                content == '（）' ||
                content == '【】')) {
          // can not only input content[0], because when input ], [ are also auo insert, which cause ] never be input
          bind.sessionInputString(sessionId: sessionId, value: content);
          _openKeyboardUnlocked();
          return;
        }
        bind.sessionInputString(sessionId: sessionId, value: content);
      } else {
        inputChar(content);
      }
    }
  }

  // handle mobile virtual keyboard
  void handleSoftKeyboardInput(String newValue) {
    if (!inputModel.keyboardInputAllowed) {
      return;
    }
    if (isIOS) {
      _handleIOSSoftKeyboardInput(newValue);
    } else {
      _handleNonIOSSoftKeyboardInput(newValue);
    }
  }

  void inputChar(String char) {
    if (!inputModel.keyboardInputAllowed) {
      return;
    }
    if (char == '\n') {
      char = 'VK_RETURN';
    } else if (char == ' ') {
      char = 'VK_SPACE';
    }
    inputModel.inputKey(char);
  }

  void openKeyboard() {
    final allowWaylandKeyboard =
        mainGetPeerBoolOptionSync(widget.id, kPeerOptionAllowWaylandKeyboard);
    if (shouldShowWaylandKeyboardPrompt(
      connectionId: sessionId.toString(),
      isWaylandPeer: _shouldGateKeyboardForWayland(),
      allowWaylandKeyboardRemembered: allowWaylandKeyboard,
    )) {
      inputModel.keyboardInputAllowed = false;
      showWaylandKeyboardInputWarningDialog(
        id: widget.id,
        connectionId: sessionId.toString(),
        ffi: gFFI,
        onEnable: () async {
          _openKeyboardUnlocked();
        },
      );
      return;
    }
    _openKeyboardUnlocked();
  }

  void _openKeyboardUnlocked() {
    inputModel.keyboardInputAllowed = true;
    gFFI.invokeMethod("enable_soft_keyboard", true);
    // destroy first, so that our _value trick can work
    _value = initText;
    _textController.text = _value;
    setState(() => _showEdit = false);
    _timer?.cancel();
    _timer = Timer(kMobileDelaySoftKeyboard, () {
      // show now, and sleep a while to requestFocus to
      // make sure edit ready, so that keyboard won't show/hide/show/hide happen
      setState(() => _showEdit = true);
      _timer?.cancel();
      _timer = Timer(kMobileDelaySoftKeyboardFocus, () {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual,
            overlays: SystemUiOverlay.values);
        _mobileFocusNode.requestFocus();
      });
    });
  }

  Widget _bottomWidget() => _showGestureHelp
      ? getGestureHelp()
      : (_dockOpen && gFFI.ffiModel.pi.displays.isNotEmpty
          ? getBottomAppBar()
          : Offstage());

  @override
  Widget build(BuildContext context) {
    if (_usesDeskBridgeSession) return _buildDeskBridgeSession();
    final keyboardIsVisible =
        keyboardVisibilityController.isVisible && _showEdit;
    final showActionButton = !_dockOpen ||
        keyboardIsVisible ||
        _showGestureHelp ||
        (!isWeb && _landscape);

    return WillPopScope(
      onWillPop: () async {
        clientClose(sessionId, gFFI);
        return false;
      },
      child: Scaffold(
          // workaround for https://github.com/rustdesk/rustdesk/issues/3131
          floatingActionButtonLocation: keyboardIsVisible
              ? FABLocation(FloatingActionButtonLocation.endFloat, 0, -35)
              : !isWeb && _landscape
                  ? FloatingActionButtonLocation.endTop
                  : null,
          floatingActionButton: !showActionButton
              ? null
              : FloatingActionButton(
                  mini: !keyboardIsVisible,
                  child: Icon(
                    (keyboardIsVisible || _showGestureHelp)
                        ? Icons.expand_more
                        : !isWeb
                            ? Icons.space_dashboard_outlined
                            : Icons.expand_less,
                    color: Colors.white,
                  ),
                  backgroundColor: MyTheme.accent,
                  onPressed: () {
                    setState(() {
                      if (keyboardIsVisible) {
                        _showEdit = false;
                        gFFI.invokeMethod("enable_soft_keyboard", false);
                        _mobileFocusNode.unfocus();
                        _physicalFocusNode.requestFocus();
                      } else if (_showGestureHelp) {
                        _showGestureHelp = false;
                      } else if (isWeb) {
                        _showBar = !_showBar;
                      } else {
                        _deskBridgeDockOpen = !_dockOpen;
                      }
                    });
                  }),
          bottomNavigationBar: Obx(() => Stack(
                alignment: Alignment.bottomCenter,
                children: [
                  gFFI.ffiModel.pi.isSet.isTrue &&
                          gFFI.ffiModel.waitForFirstImage.isTrue
                      ? emptyOverlay(MyTheme.canvasColor)
                      : () {
                          gFFI.ffiModel.tryShowAndroidActionsOverlay();
                          return Offstage();
                        }(),
                  _bottomWidget(),
                  gFFI.ffiModel.pi.isSet.isFalse
                      ? emptyOverlay(MyTheme.canvasColor)
                      : Offstage(),
                ],
              )),
          body: Obx(
            () => getRawPointerAndKeyBody(Overlay(
              initialEntries: [
                OverlayEntry(builder: (context) {
                  return Container(
                    color: kColorCanvas,
                    child: isWebDesktop
                        ? getBodyForDesktopWithListener()
                        : SafeArea(
                            child:
                                OrientationBuilder(builder: (ctx, orientation) {
                              if (_currentOrientation != orientation) {
                                Timer(const Duration(milliseconds: 200), () {
                                  gFFI.dialogManager
                                      .resetMobileActionsOverlay(ffi: gFFI);
                                  _currentOrientation = orientation;
                                  gFFI.canvasModel.updateViewStyle();
                                });
                              }
                              return Container(
                                color: MyTheme.canvasColor,
                                child: inputModel.isPhysicalMouse.value
                                    ? getBodyForMobile()
                                    : RawTouchGestureDetectorRegion(
                                        child: getBodyForMobile(),
                                        ffi: gFFI,
                                      ),
                              );
                            }),
                          ),
                  );
                })
              ],
            )),
          )),
    );
  }

  bool _handleLocalKeyEvent(KeyEvent event) => handleMobileLocalKeyEvent(event,
      remoteFocused: _physicalFocusNode.hasPrimaryFocus,
      inputModel: inputModel);

  Widget getRawPointerAndKeyBody(Widget child) {
    final ffiModel = Provider.of<FfiModel>(context);
    return RawPointerMouseRegion(
      cursor: ffiModel.keyboard ? SystemMouseCursors.none : MouseCursor.defer,
      inputModel: inputModel,
      onPointerDown: _usesDeskBridgeSession
          ? (_) {
              if (!_showEdit) _physicalFocusNode.requestFocus();
            }
          : null,
      // Disable RawKeyFocusScope before the connecting is established.
      // The "Delete" key on the soft keyboard may be grabbed when inputting the password dialog.
      child: gFFI.ffiModel.pi.isSet.isTrue
          ? RawKeyFocusScope(
              focusNode: _physicalFocusNode,
              inputModel: inputModel,
              child: child)
          : child,
    );
  }

  Widget _buildDeskBridgeSession() {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_deskBridgePanel != null) {
          setState(() {
            _deskBridgePanel = null;
            _moreSection = null;
          });
        } else {
          _confirmDeskBridgeDisconnect();
        }
      },
      child: Scaffold(
        body: DeskBridgeBackdrop(child: Obx(() {
          final ffi = context.watch<FfiModel>();
          final ready = ffi.pi.isSet.value && !ffi.waitForFirstImage.value;
          final systemKeyboard =
              keyboardVisibilityController.isVisible && _showEdit;
          final canInput = _deskBridgeCanInput;
          final panel = _deskBridgePanel;
          return Stack(fit: StackFit.expand, children: [
            const ColoredBox(color: Color(0xa81b2330)),
            getRawPointerAndKeyBody(SafeArea(
              child: OrientationBuilder(builder: (context, orientation) {
                if (_currentOrientation != orientation) {
                  _currentOrientation = orientation;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted) return;
                    gFFI.canvasModel.updateViewStyle();
                  });
                }
                final canvas = getBodyForMobile();
                return inputModel.isPhysicalMouse.value
                    ? canvas
                    : RawTouchGestureDetectorRegion(child: canvas, ffi: gFFI);
              }),
            )),
            if (ready && !systemKeyboard)
              SafeArea(child: LayoutBuilder(
                builder: (context, box) {
                  final landscape = _landscape;
                  final width = box.maxWidth;
                  final wideMore = landscape && width >= 590;
                  final reserveDock = _dockOpen && !wideMore ? 66.0 : 0.0;
                  final dockBesideMore =
                      wideMore && panel == _DeskBridgePanel.more;
                  final panelHeight = (box.maxHeight - 65).clamp(80.0, 620.0);
                  return Stack(children: [
                    if (_showDeskBridgeMouse &&
                        canInput &&
                        panel != _DeskBridgePanel.keyboard &&
                        !ffi.isPeerAndroid)
                      Positioned.fill(
                          top: 55,
                          child: DeskBridgeVirtualMouse(
                            landscape: landscape,
                            dockOpen: _dockOpen,
                            onMove: (delta) {
                              if (_deskBridgeCanInput) {
                                if (inputModel.relativeMouseMode.value) {
                                  inputModel.sendMobileRelativeMouseMove(
                                      delta.dx, delta.dy);
                                } else {
                                  gFFI.cursorModel
                                      .updatePan(delta, Offset.zero, false);
                                }
                              }
                            },
                            onClick: (right) {
                              if (_deskBridgeCanInput) {
                                unawaited(inputModel.tap(
                                    right != _swapDeskBridgeMouseButtons
                                        ? MouseButtons.right
                                        : MouseButtons.left));
                              }
                            },
                          )),
                    Positioned(
                        top: 0,
                        right: 0,
                        left: 0,
                        child: _deskBridgeHeader(context, ffi)),
                    if (_dockOpen && panel != _DeskBridgePanel.keyboard)
                      Positioned(
                        bottom: 7,
                        left: 6,
                        right: dockBesideMore ? null : 6,
                        width: dockBesideMore ? 260 : null,
                        child: _deskBridgeDock(context, landscape: landscape),
                      ),
                    if (panel == _DeskBridgePanel.more) ...[
                      Positioned.fill(
                          top: 55,
                          bottom: _dockOpen ? 57 : 0,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => setState(() {
                              _deskBridgePanel = null;
                              _moreSection = null;
                            }),
                            child: const ColoredBox(color: Color(0x10080c16)),
                          )),
                      Positioned(
                        right: 8,
                        bottom: reserveDock + 7,
                        width:
                            (width - 16).clamp(1.0, landscape ? 366.0 : 460.0),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                              maxHeight: (panelHeight - reserveDock)
                                  .clamp(50.0, 553.0)),
                          child: _buildDeskBridgeMore(context, ffi,
                              compact: wideMore),
                        ),
                      ),
                    ],
                    if (panel == _DeskBridgePanel.keyboard && canInput)
                      Positioned(
                        bottom: 6,
                        left: 8,
                        right: 8,
                        child: Center(
                            child: ConstrainedBox(
                          constraints: BoxConstraints(
                              maxWidth: 580, maxHeight: panelHeight),
                          child: DeskBridgeSessionKeyboard(
                            nineKey: _deskBridgeNineKey,
                            onLayout: (nine) {
                              setState(() => _deskBridgeNineKey = nine);
                              bind.mainSetLocalOption(
                                  key: _deskBridgeKeyboardLayout,
                                  value: nine ? '9' : '26');
                            },
                            onKey: _sendDeskBridgeKeyboardKey,
                            onShortcut: _sendDeskBridgeShortcut,
                            onSystemKeyboard: () {
                              setState(() => _deskBridgePanel = null);
                              openKeyboard();
                            },
                            onClose: () =>
                                setState(() => _deskBridgePanel = null),
                          ),
                        )),
                      ),
                  ]);
                },
              )),
            if (systemKeyboard)
              Positioned(
                  right: 10,
                  bottom: 10,
                  child: FloatingActionButton.small(
                    tooltip:
                        deskBridgeText(context, 'Dismiss keyboard', '关闭键盘'),
                    onPressed: () {
                      setState(() => _showEdit = false);
                      gFFI.invokeMethod('enable_soft_keyboard', false);
                      _mobileFocusNode.unfocus();
                      _physicalFocusNode.requestFocus();
                    },
                    child: const Icon(Icons.keyboard_hide_outlined),
                  )),
          ]);
        })),
      ),
    );
  }

  bool get _deskBridgeCanInput {
    final ffi = gFFI.ffiModel;
    return ffi.keyboard && !ffi.viewOnly;
  }

  Widget _deskBridgeHeader(BuildContext context, FfiModel ffi) {
    final colors = Theme.of(context).colorScheme;
    final platform = ffi.pi.platform;
    final title =
        ffi.pi.hostname.trim().isEmpty ? formatID(widget.id) : ffi.pi.hostname;
    final label = ffi.viewOnly
        ? deskBridgeText(context, 'View only', '仅观看')
        : deskBridgeText(context, 'Connected', '已连接');
    final action = _landscape
        ? IconButton(
            isSelected: _dockOpen,
            tooltip: _dockOpen
                ? deskBridgeText(context, 'Hide Dock', '隐藏 Dock')
                : deskBridgeText(context, 'Show Dock', '显示 Dock'),
            onPressed: () => setState(() {
              _deskBridgeDockOpen = !_dockOpen;
              if (!_deskBridgeDockOpen!) {
                _deskBridgePanel = null;
                _moreSection = null;
              }
            }),
            selectedIcon: Icon(Icons.sms_outlined, color: colors.primary),
            icon: const Icon(Icons.sms_outlined),
          )
        : OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 9)),
            onPressed: _confirmDeskBridgeDisconnect,
            icon: const Icon(Icons.close, size: 14),
            label: Text(deskBridgeText(context, 'Disconnect', '断开')),
          );
    return DeskBridgeSessionGlass(
        radius: 13,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(7, 2, 5, 2),
          child: Row(children: [
            Container(
              width: 37,
              height: 33,
              decoration: BoxDecoration(
                  color: colors.primary.withOpacity(.12),
                  borderRadius: BorderRadius.circular(7)),
              child: Icon(
                  platform == kPeerPlatformMacOS
                      ? Icons.apple
                      : platform == kPeerPlatformWindows
                          ? Icons.window_outlined
                          : Icons.desktop_windows_outlined,
                  size: 19,
                  color: colors.primary),
            ),
            const SizedBox(width: 7),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600)),
                  Row(children: [
                    const Icon(Icons.circle, size: 6, color: Color(0xff38a869)),
                    const SizedBox(width: 4),
                    Expanded(
                        child: Text(
                            platform.isEmpty ? label : '$label · $platform',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 10, color: colors.onSurfaceVariant))),
                  ]),
                ])),
            action,
          ]),
        ));
  }

  Widget _deskBridgeDock(BuildContext context, {required bool landscape}) {
    final platform = gFFI.ffiModel.pi.platform;
    final supportsDesktop =
        platform == kPeerPlatformWindows || platform == kPeerPlatformMacOS;
    final canInput = _deskBridgeCanInput;
    final colors = Theme.of(context).colorScheme;
    Widget action(IconData icon, String label, VoidCallback? run,
            {bool selected = false}) =>
        Expanded(
          child: TextButton(
            style: TextButton.styleFrom(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
              foregroundColor: selected ? colors.primary : colors.onSurface,
              backgroundColor:
                  selected ? colors.primary.withOpacity(.13) : null,
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
            ),
            onPressed: run,
            child: Flex(
              direction: landscape ? Axis.horizontal : Axis.vertical,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16),
                SizedBox(width: landscape ? 4 : 0, height: landscape ? 0 : 3),
                Flexible(
                    child: Text(label,
                        style: const TextStyle(fontSize: 11),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis)),
              ],
            ),
          ),
        );
    return Center(
        child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: landscape ? 266 : 218),
      child: DeskBridgeSessionGlass(
          child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(children: [
          action(
              Icons.desktop_windows_outlined,
              deskBridgeText(context, 'Show desktop', '显示桌面'),
              canInput && supportsDesktop ? _deskBridgeShowDesktop : null),
          action(
              Icons.keyboard_outlined,
              deskBridgeText(context, 'Keyboard', '键盘'),
              canInput ? _toggleDeskBridgeKeyboard : null,
              selected: _deskBridgePanel == _DeskBridgePanel.keyboard),
          action(Icons.more_horiz, deskBridgeText(context, 'More', '更多'),
              _toggleDeskBridgeMore,
              selected: _deskBridgePanel == _DeskBridgePanel.more),
        ]),
      )),
    ));
  }

  void _deskBridgeShowDesktop() {
    if (!_deskBridgeCanInput) return;
    final platform = gFFI.ffiModel.pi.platform;
    if (platform == kPeerPlatformWindows) {
      sendPrompt(true, 'd');
    } else if (platform == kPeerPlatformMacOS) {
      inputModel.inputKey('VK_F11');
    }
  }

  void _confirmDeskBridgeDisconnect() {
    if (_confirmingDeskBridgeDisconnect) return;
    if (allowAskForNoteAtEndOfConnection(gFFI, true)) {
      clientClose(sessionId, gFFI);
      return;
    }
    _confirmingDeskBridgeDisconnect = true;
    showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
              title:
                  Text(deskBridgeText(context, 'End remote session?', '退出远控？')),
              actions: [
                TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: Text(translate('Cancel'))),
                TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                    child: Text(deskBridgeText(context, 'Disconnect', '断开'))),
              ],
            )).then((confirmed) {
      _confirmingDeskBridgeDisconnect = false;
      if (mounted && confirmed == true) closeConnection();
    });
  }

  void _toggleDeskBridgeKeyboard() => setState(() {
        _moreSection = null;
        _deskBridgePanel = _deskBridgePanel == _DeskBridgePanel.keyboard
            ? null
            : _DeskBridgePanel.keyboard;
      });

  void _toggleDeskBridgeMore() {
    setState(() {
      _moreSection = null;
      _deskBridgePanel = _deskBridgePanel == _DeskBridgePanel.more
          ? null
          : _DeskBridgePanel.more;
    });
    if (_deskBridgePanel == _DeskBridgePanel.more) {
      unawaited(_readDeskBridgeDisplayOptions());
    }
  }

  Future<void> _readDeskBridgeDisplayOptions() async {
    final options = await Future.wait([
      bind.sessionGetViewStyle(sessionId: sessionId),
      bind.sessionGetImageQuality(sessionId: sessionId),
    ]);
    if (!mounted) return;
    setState(() {
      _deskBridgeViewStyle = options[0];
      _deskBridgeQuality = options[1];
    });
  }

  void _sendDeskBridgeKeyboardKey(String value) {
    if (!_deskBridgeCanInput || !inputModel.keyboardInputAllowed) return;
    inputChar(value);
  }

  void _sendDeskBridgeShortcut(String value) {
    if (!_deskBridgeCanInput || !inputModel.keyboardInputAllowed) return;
    if (value == 'Esc') {
      inputModel.inputKey('VK_ESCAPE');
    } else if (value == 'Tab') {
      inputModel.inputKey('VK_TAB');
    } else {
      sendPrompt(gFFI.ffiModel.pi.platform == kPeerPlatformMacOS,
          value.split('+').last.toLowerCase());
    }
  }

  bool _deskBridgeOption(String option) =>
      bind.sessionGetToggleOptionSync(sessionId: sessionId, arg: option) ==
      true;

  Future<void> _toggleDeskBridgeOption(String option) async {
    await bind.sessionToggleOption(sessionId: sessionId, value: option);
    if (!mounted) return;
    setState(() {});
  }

  void _setDeskBridgeTouchMode(bool touch) {
    final ffi = gFFI.ffiModel;
    if (ffi.touchMode == touch) return;
    ffi.toggleTouchMode();
    bind.mainSetLocalOption(
        key: kOptionTouchMode, value: ffi.touchMode ? 'Y' : 'N');
    setState(() {});
  }

  void _rotateDeskBridgeSession() {
    final targetLandscape = !_landscape;
    _changedOrientation = true;
    setState(() {
      _deskBridgeDockOpen = null;
      _deskBridgePanel = null;
      _moreSection = null;
    });
    unawaited(SystemChrome.setPreferredOrientations(targetLandscape
        ? const [
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight
          ]
        : const [DeviceOrientation.portraitUp]));
  }

  Widget _buildDeskBridgeMore(BuildContext context, FfiModel ffi,
      {required bool compact}) {
    final colors = Theme.of(context).colorScheme;
    String txt(String en, String zh) => deskBridgeText(context, en, zh);
    final canInput = _deskBridgeCanInput;
    final muted = _deskBridgeOption('disable-audio');
    final section = _moreSection;
    final sectionNames = {
      _DeskBridgeMoreSection.display: txt('Display and quality', '显示与画质'),
      _DeskBridgeMoreSection.input: txt('Input and peripherals', '输入与外设'),
      _DeskBridgeMoreSection.safety: txt('Safety and permissions', '安全与权限'),
      _DeskBridgeMoreSection.connection: txt('Connection and tools', '连接与工具'),
      _DeskBridgeMoreSection.system: txt('System actions', '系统操作'),
    };
    final sectionIcons = {
      _DeskBridgeMoreSection.display: Icons.monitor_outlined,
      _DeskBridgeMoreSection.input: Icons.keyboard_outlined,
      _DeskBridgeMoreSection.safety: Icons.shield_outlined,
      _DeskBridgeMoreSection.connection: Icons.network_check_outlined,
      _DeskBridgeMoreSection.system: Icons.tune,
    };
    void dismiss() => setState(() {
          _deskBridgePanel = null;
          _moreSection = null;
        });
    Widget quick(IconData icon, String label, VoidCallback? onTap,
            {Color? ink, bool selected = false}) =>
        Expanded(
          child: TextButton(
            style: TextButton.styleFrom(
              foregroundColor: ink ?? colors.onSurface,
              backgroundColor: selected
                  ? colors.primary.withOpacity(.14)
                  : colors.surface.withOpacity(.2),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 7),
            ),
            onPressed: onTap,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 18),
              const SizedBox(height: 3),
              Text(label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  style: const TextStyle(fontSize: 10)),
            ]),
          ),
        );
    Widget item(IconData icon, String title, VoidCallback? onTap,
            {String? detail}) =>
        ListTile(
          leading: Icon(icon, size: 18),
          minLeadingWidth: 18,
          title: Text(title,
              style:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          subtitle: detail == null
              ? null
              : Text(detail, style: const TextStyle(fontSize: 11)),
          trailing: const Icon(Icons.chevron_right, size: 16),
          contentPadding: const EdgeInsets.symmetric(horizontal: 10),
          dense: true,
          onTap: onTap,
        );
    Widget toggle(String title, bool value, ValueChanged<bool>? change,
            {String? detail}) =>
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 10),
          title: Text(title, style: const TextStyle(fontSize: 13)),
          subtitle: detail == null
              ? null
              : Text(detail, style: const TextStyle(fontSize: 11)),
          dense: true,
          value: value,
          onChanged: change,
        );
    Widget group(List<Widget> rows) => Card(
          elevation: 0,
          margin: const EdgeInsets.only(bottom: 6),
          color: colors.surface.withOpacity(.22),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
              side: BorderSide(color: colors.outlineVariant.withOpacity(.38))),
          child: Column(mainAxisSize: MainAxisSize.min, children: rows),
        );
    Widget segments<T>(String label, Map<T, String> values, T? selected,
            ValueChanged<T>? onTap) =>
        Padding(
          padding: const EdgeInsets.fromLTRB(9, 7, 9, 4),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(label,
                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
            const SizedBox(height: 3),
            Row(children: [
              for (final entry in values.entries)
                Expanded(
                    child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1),
                  child: TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: selected == entry.key
                          ? colors.primary
                          : colors.onSurface,
                      backgroundColor: selected == entry.key
                          ? colors.primary.withOpacity(.16)
                          : colors.surface.withOpacity(.2),
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(7)),
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: onTap == null ? null : () => onTap(entry.key),
                    child: Text(entry.value,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 11)),
                  ),
                )),
            ]),
          ]),
        );
    final touch = txt('Screen touch', '屏幕触控');
    final pointer = txt('Mouse pointer', '鼠标指针');
    final control = segments<bool>(
        txt('Control mode', '控制方式'),
        {true: touch, false: pointer},
        ffi.touchMode,
        canInput && !ffi.isPeerAndroid ? _setDeskBridgeTouchMode : null);
    final mouse = toggle(
        txt('Virtual mouse', '虚拟鼠标'),
        _showDeskBridgeMouse,
        !canInput || ffi.isPeerAndroid
            ? null
            : (show) {
                setState(() => _showDeskBridgeMouse = show);
                bind.mainSetLocalOption(
                    key: _deskBridgeVirtualMouse, value: show ? 'Y' : 'N');
              });
    final displayKinds = {
      kRemoteViewStyleAdaptive: txt('Fit to screen', '适合屏幕'),
      kRemoteViewStyleOriginal: txt('Original size', '原始画面'),
    };
    final qualityKinds = {
      kRemoteImageQualityLow: txt('Smooth', '流畅'),
      kRemoteImageQualityBalanced: txt('Balanced', '均衡'),
      kRemoteImageQualityBest: txt('Clear', '清晰'),
    };
    final details = {
      _DeskBridgeMoreSection.display: [
        displayKinds[_deskBridgeViewStyle],
        qualityKinds[_deskBridgeQuality],
        if (ffi.viewOnly) txt('View only', '仅观看')
      ].whereType<String>().join(' · '),
      _DeskBridgeMoreSection.input: ffi.touchMode ? touch : pointer,
      _DeskBridgeMoreSection.safety: _deskBridgeOption('disable-clipboard')
          ? txt('Clipboard off', '剪贴板关闭')
          : txt('Clipboard on', '剪贴板开启'),
      _DeskBridgeMoreSection.connection:
          txt('Refresh · File transfer', '刷新画面 · 文件传输'),
      _DeskBridgeMoreSection.system: txt('Lock remote desktop', '锁定桌面'),
    };
    Widget category(_DeskBridgeMoreSection page) => item(sectionIcons[page]!,
        sectionNames[page]!, () => setState(() => _moreSection = page),
        detail: details[page]!.isEmpty ? null : details[page]);
    Widget compactCategory(_DeskBridgeMoreSection page) => Expanded(
            child: TextButton(
          style: TextButton.styleFrom(
              foregroundColor: colors.onSurface,
              padding: const EdgeInsets.symmetric(horizontal: 4)),
          onPressed: () => setState(() => _moreSection = page),
          child: Row(children: [
            Icon(sectionIcons[page], size: 13, color: colors.primary),
            const SizedBox(width: 3),
            Expanded(
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(sectionNames[page]!,
                        style: const TextStyle(fontSize: 11), maxLines: 1))),
            const Icon(Icons.chevron_right, size: 13),
          ]),
        ));
    final Widget content;
    switch (section) {
      case null:
        content = Column(children: [
          Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Row(children: [
                quick(Icons.screen_rotation_outlined,
                    txt('Rotate screen', '旋转屏幕'), _rotateDeskBridgeSession),
                const SizedBox(width: 5),
                quick(
                    muted
                        ? Icons.volume_off_outlined
                        : Icons.volume_up_outlined,
                    muted
                        ? txt('Sound muted', '声音静音')
                        : txt('Sound on', '声音开启'),
                    ffi.permissions['audio'] == false
                        ? null
                        : () => _toggleDeskBridgeOption('disable-audio'),
                    selected: !muted),
                const SizedBox(width: 5),
                quick(Icons.logout, txt('End session', '退出远控'),
                    _confirmDeskBridgeDisconnect,
                    ink: colors.error),
              ])),
          if (compact) ...[
            group([
              Row(children: [
                Expanded(flex: 2, child: control),
                Expanded(
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SizedBox(width: 145, child: mouse))),
              ])
            ]),
            group([
              Row(children: [
                for (final page in _DeskBridgeMoreSection.values.take(3))
                  compactCategory(page)
              ]),
              Row(children: [
                for (final page in _DeskBridgeMoreSection.values.skip(3))
                  compactCategory(page),
                const Spacer()
              ]),
            ]),
          ] else ...[
            group([control, mouse]),
            group([
              for (final page in _DeskBridgeMoreSection.values) category(page)
            ]),
          ],
        ]);
        break;
      case _DeskBridgeMoreSection.display:
        content = group([
          toggle(
              txt('View only', '仅观看'),
              ffi.viewOnly,
              versionCmp(ffi.pi.version, '1.2.0') < 0
                  ? null
                  : (viewOnly) async {
                      await _toggleDeskBridgeOption(kOptionToggleViewOnly);
                      if (!mounted) return;
                      ffi.setViewOnly(widget.id, viewOnly);
                    },
              detail: txt('Pause mouse and keyboard input', '暂停鼠标和键盘输入')),
          segments<String>(
              txt('Scaling', '画面比例'), displayKinds, _deskBridgeViewStyle,
              (value) async {
            await bind.sessionSetViewStyle(sessionId: sessionId, value: value);
            if (!mounted) return;
            setState(() => _deskBridgeViewStyle = value);
            gFFI.canvasModel.updateViewStyle();
          }),
          segments<String>(
              txt('Quality presets', '画质预设'), qualityKinds, _deskBridgeQuality,
              (value) async {
            await bind.sessionSetImageQuality(
                sessionId: sessionId, value: value);
            if (mounted) setState(() => _deskBridgeQuality = value);
          }),
          toggle(txt('Show quality monitor', '显示质量监测'),
              _deskBridgeOption('show-quality-monitor'), (_) async {
            await _toggleDeskBridgeOption('show-quality-monitor');
            if (mounted) {
              gFFI.qualityMonitorModel.checkShowQualityMonitor(sessionId);
            }
          }),
          if (showCursorPaint && !ffi.pi.isWayland)
            Obx(() => toggle(
                txt('Show remote pointer', '显示远程指针'),
                ShowRemoteCursorState.find(widget.id).value,
                canInput && !ShowRemoteCursorLockState.find(widget.id).value
                    ? (_) async {
                        await _toggleDeskBridgeOption('show-remote-cursor');
                        if (mounted) {
                          ShowRemoteCursorState.find(widget.id).value =
                              _deskBridgeOption('show-remote-cursor');
                        }
                      }
                    : null)),
          item(Icons.settings_outlined,
              txt('Advanced display settings', '高级显示设置'), () {
            dismiss();
            showOptions(context, widget.id, gFFI.dialogManager);
          }),
        ]);
        break;
      case _DeskBridgeMoreSection.input:
        content = group([
          control,
          mouse,
          toggle(
              txt('Swap virtual mouse buttons', '交换虚拟鼠标左右键'),
              _swapDeskBridgeMouseButtons,
              canInput && _showDeskBridgeMouse
                  ? (value) =>
                      setState(() => _swapDeskBridgeMouseButtons = value)
                  : null),
          item(
              Icons.keyboard_outlined,
              txt('Open keyboard and shortcuts', '打开键盘和快捷键'),
              canInput ? _toggleDeskBridgeKeyboard : null),
        ]);
        break;
      case _DeskBridgeMoreSection.safety:
        content = group([
          toggle(
              txt('Session clipboard', '会话剪贴板'),
              !ffi.viewOnly && !_deskBridgeOption('disable-clipboard'),
              canInput && ffi.permissions['clipboard'] != false
                  ? (_) => _toggleDeskBridgeOption('disable-clipboard')
                  : null),
          toggle(
              txt('Lock desktop after session', '会话结束后锁定桌面'),
              _deskBridgeOption('lock-after-session-end'),
              canInput && !ffi.isPeerAndroid
                  ? (_) => _toggleDeskBridgeOption('lock-after-session-end')
                  : null),
        ]);
        break;
      case _DeskBridgeMoreSection.connection:
        content = group([
          item(Icons.refresh, txt('Refresh video', '刷新画面'), () {
            dismiss();
            sessionRefreshVideo(sessionId, ffi.pi);
          }),
          if (!ffi.isPeerAndroid)
            item(Icons.swap_horiz, txt('File transfer', '文件传输'), () {
              dismiss();
              connect(
                context,
                widget.id,
                isFileTransfer: true,
                loginMethod: bind.sessionGetCommonSync(
                        sessionId: sessionId, key: 'login_method', param: '') ??
                    '',
              );
            }),
          item(Icons.chat_bubble_outline, translate('Chat'), () {
            dismiss();
            isAndroid
                ? showChatOptions(widget.id)
                : onPressedTextChat(widget.id);
          }),
          item(Icons.more_horiz, txt('Additional tools', '其他工具'), () {
            dismiss();
            showActions(widget.id);
          }),
        ]);
        break;
      case _DeskBridgeMoreSection.system:
        content = group([
          item(
              Icons.lock_outline,
              txt('Lock remote desktop', '锁定桌面'),
              canInput && !ffi.isPeerAndroid
                  ? () {
                      dismiss();
                      bind.sessionLockScreen(sessionId: sessionId);
                    }
                  : null),
        ]);
        break;
    }
    return DeskBridgeSessionGlass(
        radius: 18,
        child: SingleChildScrollView(
          key: ValueKey(section),
          padding: const EdgeInsets.fromLTRB(8, 3, 8, 2),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              if (section != null)
                IconButton(
                    tooltip: txt('Back', '返回'),
                    icon: const Icon(Icons.chevron_left),
                    onPressed: () => setState(() => _moreSection = null)),
              if (section == null) const SizedBox(width: 7),
              Expanded(
                  child: Text(sectionNames[section] ?? txt('More', '更多'),
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w600))),
              IconButton(
                  tooltip: txt('Close More', '关闭更多'),
                  onPressed: dismiss,
                  icon: const Icon(Icons.close, size: 17)),
            ]),
            content,
          ]),
        ));
  }

  Widget getBottomAppBar() {
    final ffiModel = Provider.of<FfiModel>(context);
    return BottomAppBar(
      elevation: 10,
      color: MyTheme.accent,
      child: Row(
        mainAxisSize: MainAxisSize.max,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Row(
              children: <Widget>[
                    IconButton(
                      color: Colors.white,
                      icon: Icon(Icons.clear),
                      onPressed: () {
                        clientClose(sessionId, gFFI);
                      },
                    ),
                    IconButton(
                      color: Colors.white,
                      icon: Icon(Icons.tv),
                      onPressed: () {
                        setState(() => _showEdit = false);
                        showOptions(context, widget.id, gFFI.dialogManager);
                      },
                    )
                  ] +
                  (isWebDesktop || ffiModel.viewOnly || !ffiModel.keyboard
                      ? []
                      : gFFI.ffiModel.isPeerAndroid
                          ? [
                              IconButton(
                                  color: Colors.white,
                                  icon: Icon(Icons.keyboard),
                                  onPressed: openKeyboard),
                              IconButton(
                                color: Colors.white,
                                icon: const Icon(Icons.build),
                                onPressed: () => gFFI.dialogManager
                                    .toggleMobileActionsOverlay(ffi: gFFI),
                              )
                            ]
                          : [
                              IconButton(
                                  color: Colors.white,
                                  icon: Icon(Icons.keyboard),
                                  onPressed: openKeyboard),
                              IconButton(
                                color: Colors.white,
                                icon: Icon(gFFI.ffiModel.touchMode
                                    ? Icons.touch_app
                                    : Icons.mouse),
                                onPressed: () => setState(
                                    () => _showGestureHelp = !_showGestureHelp),
                              ),
                            ]) +
                  (isWeb
                      ? []
                      : <Widget>[
                          futureBuilder(
                              future: gFFI.invokeMethod(
                                  "get_value", "KEY_IS_SUPPORT_VOICE_CALL"),
                              hasData: (isSupportVoiceCall) => IconButton(
                                    color: Colors.white,
                                    icon: isAndroid && isSupportVoiceCall
                                        ? SvgPicture.asset('assets/chat.svg',
                                            colorFilter: ColorFilter.mode(
                                                Colors.white, BlendMode.srcIn))
                                        : Icon(Icons.message),
                                    onPressed: () =>
                                        isAndroid && isSupportVoiceCall
                                            ? showChatOptions(widget.id)
                                            : onPressedTextChat(widget.id),
                                  ))
                        ]) +
                  [
                    IconButton(
                      color: Colors.white,
                      icon: Icon(Icons.more_vert),
                      onPressed: () {
                        setState(() => _showEdit = false);
                        showActions(widget.id);
                      },
                    ),
                  ]),
          Obx(() => IconButton(
                color: Colors.white,
                icon: Icon(Icons.expand_more),
                onPressed: gFFI.ffiModel.waitForFirstImage.isTrue
                    ? null
                    : () {
                        setState(() => _showBar = !_showBar);
                      },
              )),
        ],
      ),
    );
  }

  bool get showCursorPaint =>
      !gFFI.ffiModel.isPeerAndroid &&
      !gFFI.canvasModel.cursorEmbedded &&
      !gFFI.inputModel.relativeMouseMode.value;

  Widget getBodyForMobile() {
    return Container(
        color:
            _usesDeskBridgeSession ? Colors.transparent : MyTheme.canvasColor,
        child: Stack(children: () {
          final paints = [
            ImagePaint(ffiModel: gFFI.ffiModel),
            Positioned(
              top: _usesDeskBridgeSession ? 57 : 10,
              right: 10,
              child: QualityMonitor(gFFI.qualityMonitorModel),
            ),
            Obx(() {
              final chatKeyboardRequested =
                  gFFI.chatModel.softKeyboardRequested.value;
              return KeyHelpTools(
                  keyboardIsVisible: keyboardVisibilityController.isVisible &&
                      (_showEdit || chatKeyboardRequested),
                  showGestureHelp: _showGestureHelp);
            }),
            SizedBox(
              width: 0,
              height: 0,
              child: !_showEdit
                  ? Container()
                  : TextFormField(
                      textInputAction: TextInputAction.newline,
                      autocorrect: false,
                      // Flutter 3.16.9 Android.
                      // `enableSuggestions` causes secure keyboard to be shown.
                      // https://github.com/flutter/flutter/issues/139143
                      // https://github.com/flutter/flutter/issues/146540
                      // enableSuggestions: false,
                      autofocus: true,
                      focusNode: _mobileFocusNode,
                      maxLines: null,
                      controller: _textController,
                      // trick way to make backspace work always
                      keyboardType: TextInputType.multiline,
                      // `onChanged` may be called depending on the input method if this widget is wrapped in
                      // `Focus(onKeyEvent: ..., child: ...)`
                      // For `Backspace` button in the soft keyboard:
                      // en/fr input method:
                      //      1. The button will not trigger `onKeyEvent` if the text field is not empty.
                      //      2. The button will trigger `onKeyEvent` if the text field is empty.
                      // ko/zh/ja input method: the button will trigger `onKeyEvent`
                      //                     and the event will not popup if `KeyEventResult.handled` is returned.
                      onChanged: handleSoftKeyboardInput,
                    ).workaroundFreezeLinuxMint(),
            ),
          ];
          if (showCursorPaint) {
            paints.add(CursorPaint(widget.id));
          }
          if (!_usesDeskBridgeSession && gFFI.ffiModel.touchMode) {
            paints.add(FloatingMouse(
              ffi: gFFI,
            ));
          } else if (!_usesDeskBridgeSession) {
            paints.add(FloatingMouseWidgets(
              ffi: gFFI,
            ));
          }
          return paints;
        }()));
  }

  Widget getBodyForDesktopWithListener() {
    final ffiModel = Provider.of<FfiModel>(context);
    var paints = <Widget>[ImagePaint(ffiModel: ffiModel)];
    if (showCursorPaint) {
      final cursor = bind.sessionGetToggleOptionSync(
          sessionId: sessionId, arg: 'show-remote-cursor');
      if (ffiModel.keyboard || cursor) {
        paints.add(CursorPaint(widget.id));
      }
    }
    return Container(
        color: MyTheme.canvasColor, child: Stack(children: paints));
  }

  List<TTextMenu> _getMobileActionMenus() {
    if (gFFI.ffiModel.pi.platform != kPeerPlatformAndroid ||
        !gFFI.ffiModel.keyboard) {
      return [];
    }
    final enabled = versionCmp(gFFI.ffiModel.pi.version, '1.2.7') >= 0;
    if (!enabled) return [];
    return [
      TTextMenu(
        child: Text(translate('Back')),
        onPressed: () => gFFI.inputModel.onMobileBack(),
      ),
      TTextMenu(
        child: Text(translate('Home')),
        onPressed: () => gFFI.inputModel.onMobileHome(),
      ),
      TTextMenu(
        child: Text(translate('Apps')),
        onPressed: () => gFFI.inputModel.onMobileApps(),
      ),
      TTextMenu(
        child: Text(translate('Volume up')),
        onPressed: () => gFFI.inputModel.onMobileVolumeUp(),
      ),
      TTextMenu(
        child: Text(translate('Volume down')),
        onPressed: () => gFFI.inputModel.onMobileVolumeDown(),
      ),
      TTextMenu(
        child: Text(translate('Power')),
        onPressed: () => gFFI.inputModel.onMobilePower(),
      ),
    ];
  }

  void showActions(String id) async {
    final size = MediaQuery.of(context).size;
    final x = 120.0;
    final y = size.height;
    final mobileActionMenus = _getMobileActionMenus();
    final menus = toolbarControls(context, id, gFFI);

    final List<PopupMenuEntry<int>> more = [
      ...mobileActionMenus
          .asMap()
          .entries
          .map((e) =>
              PopupMenuItem<int>(child: e.value.getChild(), value: e.key))
          .toList(),
      if (mobileActionMenus.isNotEmpty) PopupMenuDivider(),
      ...menus
          .asMap()
          .entries
          .map((e) => PopupMenuItem<int>(
              child: e.value.getChild(),
              value: e.key + mobileActionMenus.length))
          .toList(),
    ];
    () async {
      var index = await showMenu(
        context: context,
        position: RelativeRect.fromLTRB(x, y, x, y),
        items: more,
        elevation: 8,
      );
      if (index != null) {
        if (index < mobileActionMenus.length) {
          mobileActionMenus[index].onPressed?.call();
        } else if (index < mobileActionMenus.length + more.length) {
          menus[index - mobileActionMenus.length].onPressed?.call();
        }
      }
    }();
  }

  void _registerMobileChatShortcut() {
    if (!isMobile) return;
    gFFI.shortcutModel.register(kShortcutActionToggleChat,
        () => onPressedTextChat(widget.id, requestSoftKeyboard: false));
  }

  onPressedTextChat(String id, {bool requestSoftKeyboard = true}) {
    if (gFFI.chatModel.chatWindowOverlayEntry == null) {
      setState(() => _showEdit = false);
    }
    gFFI.chatModel.changeCurrentKey(MessageKey(id, ChatModel.clientModeID));
    gFFI.chatModel.toggleChatOverlay(requestSoftKeyboard: requestSoftKeyboard);
  }

  showChatOptions(String id) async {
    onPressVoiceCall() => bind.sessionRequestVoiceCall(sessionId: sessionId);
    onPressEndVoiceCall() => bind.sessionCloseVoiceCall(sessionId: sessionId);

    makeTextMenu(String label, Widget icon, VoidCallback onPressed,
            {TextStyle? labelStyle}) =>
        TTextMenu(
          child: Text(translate(label), style: labelStyle),
          trailingIcon: Transform.scale(
            scale: (isDesktop || isWebDesktop) ? 0.8 : 1,
            child: IgnorePointer(
              child: IconButton(
                onPressed: null,
                icon: icon,
              ),
            ),
          ),
          onPressed: onPressed,
        );

    final isInVoice = [
      VoiceCallStatus.waitingForResponse,
      VoiceCallStatus.connected
    ].contains(gFFI.chatModel.voiceCallStatus.value);
    final menus = [
      makeTextMenu('Text chat', Icon(Icons.message, color: MyTheme.accent),
          () => onPressedTextChat(widget.id)),
      isInVoice
          ? makeTextMenu(
              'End voice call',
              SvgPicture.asset(
                'assets/call_wait.svg',
                colorFilter:
                    ColorFilter.mode(Colors.redAccent, BlendMode.srcIn),
              ),
              onPressEndVoiceCall,
              labelStyle: TextStyle(color: Colors.redAccent))
          : makeTextMenu(
              'Voice call',
              SvgPicture.asset(
                'assets/call_wait.svg',
                colorFilter: ColorFilter.mode(MyTheme.accent, BlendMode.srcIn),
              ),
              onPressVoiceCall),
    ];

    final menuItems = menus
        .asMap()
        .entries
        .map((e) => PopupMenuItem<int>(child: e.value.getChild(), value: e.key))
        .toList();
    Future.delayed(Duration.zero, () async {
      final size = MediaQuery.of(context).size;
      final x = 120.0;
      final y = size.height;
      var index = await showMenu(
        context: context,
        position: RelativeRect.fromLTRB(x, y, x, y),
        items: menuItems,
        elevation: 8,
      );
      if (index != null && index < menus.length) {
        menus[index].onPressed?.call();
      }
    });
  }

  /// aka changeTouchMode
  BottomAppBar getGestureHelp() {
    return BottomAppBar(
        child: SingleChildScrollView(
            controller: ScrollController(),
            padding: EdgeInsets.symmetric(vertical: 10),
            child: GestureHelp(
              touchMode: gFFI.ffiModel.touchMode,
              onTouchModeChange: (t) {
                gFFI.ffiModel.toggleTouchMode();
                final v = gFFI.ffiModel.touchMode ? 'Y' : 'N';
                bind.mainSetLocalOption(key: kOptionTouchMode, value: v);
              },
              virtualMouseMode: gFFI.ffiModel.virtualMouseMode,
              inputModel: gFFI.inputModel,
            )));
  }

  // * Currently mobile does not enable map mode
  // void changePhysicalKeyboardInputMode() async {
  //   var current = await bind.sessionGetKeyboardMode(id: widget.id) ?? "legacy";
  //   gFFI.dialogManager.show((setState, close) {
  //     void setMode(String? v) async {
  //       await bind.sessionSetKeyboardMode(id: widget.id, value: v ?? "");
  //       setState(() => current = v ?? '');
  //       Future.delayed(Duration(milliseconds: 300), close);
  //     }
  //
  //     return CustomAlertDialog(
  //         title: Text(translate('Physical Keyboard Input Mode')),
  //         content: Column(mainAxisSize: MainAxisSize.min, children: [
  //           getRadio('Legacy mode', 'legacy', current, setMode),
  //           getRadio('Map mode', 'map', current, setMode),
  //         ]));
  //   }, clickMaskDismiss: true);
  // }
}

class KeyHelpTools extends StatefulWidget {
  final bool keyboardIsVisible;
  final bool showGestureHelp;

  /// need to show by external request, etc [keyboardIsVisible] or [changeTouchMode]
  bool get requestShow => keyboardIsVisible || showGestureHelp;

  KeyHelpTools(
      {required this.keyboardIsVisible, required this.showGestureHelp});

  @override
  State<KeyHelpTools> createState() => _KeyHelpToolsState();
}

class _KeyHelpToolsState extends State<KeyHelpTools> {
  var _more = true;
  var _fn = false;
  var _pin = false;
  final _keyboardVisibilityController = KeyboardVisibilityController();
  final _key = GlobalKey();

  InputModel get inputModel => gFFI.inputModel;

  Widget wrap(String text, void Function() onPressed,
      {bool? active, IconData? icon}) {
    return TextButton(
        style: TextButton.styleFrom(
          minimumSize: Size(0, 0),
          padding: EdgeInsets.symmetric(vertical: 10, horizontal: 9.75),
          //adds padding inside the button
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          //limits the touch area to the button area
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(5.0),
          ),
          backgroundColor: active == true ? MyTheme.accent80 : null,
        ),
        child: icon != null
            ? Icon(icon, size: 14, color: Colors.white)
            : Text(translate(text),
                style: TextStyle(color: Colors.white, fontSize: 11)),
        onPressed: onPressed);
  }

  _updateRect() {
    RenderObject? renderObject = _key.currentContext?.findRenderObject();
    if (renderObject == null) {
      return;
    }
    if (renderObject is RenderBox) {
      final size = renderObject.size;
      Offset pos = renderObject.localToGlobal(Offset.zero);
      gFFI.cursorModel.keyHelpToolsVisibilityChanged(
          Rect.fromLTWH(pos.dx, pos.dy, size.width, size.height),
          widget.keyboardIsVisible);
    }
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = HardwareKeyboard.instance;
    // Keep touch selections visible without physical modifiers opening the bar.
    final hasTouchModifier = (inputModel.ctrl && !keyboard.isControlPressed) ||
        (inputModel.alt && !keyboard.isAltPressed) ||
        (inputModel.shift && !keyboard.isShiftPressed) ||
        (inputModel.command && !keyboard.isMetaPressed);
    if (!_pin && !hasTouchModifier && !widget.requestShow) {
      gFFI.cursorModel
          .keyHelpToolsVisibilityChanged(null, widget.keyboardIsVisible);
      return Offstage();
    }
    final size = MediaQuery.of(context).size;

    final pi = gFFI.ffiModel.pi;
    final isMac = pi.platform == kPeerPlatformMacOS;
    final isWin = pi.platform == kPeerPlatformWindows;
    final isLinux = pi.platform == kPeerPlatformLinux;
    final modifiers = <Widget>[
      wrap('Ctrl ', () {
        setState(() => inputModel.ctrl = !inputModel.ctrl);
      }, active: inputModel.ctrl),
      wrap(' Alt ', () {
        setState(() => inputModel.alt = !inputModel.alt);
      }, active: inputModel.alt),
      wrap('Shift', () {
        setState(() => inputModel.shift = !inputModel.shift);
      }, active: inputModel.shift),
      wrap(isMac ? ' Cmd ' : ' Win ', () {
        setState(() => inputModel.command = !inputModel.command);
      }, active: inputModel.command),
    ];
    final keys = <Widget>[
      wrap(
          ' Fn ',
          () => setState(
                () {
                  _fn = !_fn;
                  if (_fn) {
                    _more = false;
                  }
                },
              ),
          active: _fn),
      wrap(
          '',
          () => setState(
                () => _pin = !_pin,
              ),
          active: _pin,
          icon: Icons.push_pin),
      wrap(
          ' ... ',
          () => setState(
                () {
                  _more = !_more;
                  if (_more) {
                    _fn = false;
                  }
                },
              ),
          active: _more),
    ];
    final fn = <Widget>[
      SizedBox(width: 9999),
    ];
    for (var i = 1; i <= 12; ++i) {
      final name = 'F$i';
      fn.add(wrap(name, () {
        inputModel.inputKey('VK_$name');
      }));
    }
    final more = <Widget>[
      SizedBox(width: 9999),
      wrap('Esc', () {
        inputModel.inputKey('VK_ESCAPE');
      }),
      wrap('Tab', () {
        inputModel.inputKey('VK_TAB');
      }),
      wrap('Home', () {
        inputModel.inputKey('VK_HOME');
      }),
      wrap('End', () {
        inputModel.inputKey('VK_END');
      }),
      wrap('Ins', () {
        inputModel.inputKey('VK_INSERT');
      }),
      wrap('Del', () {
        inputModel.inputKey('VK_DELETE');
      }),
      wrap('PgUp', () {
        inputModel.inputKey('VK_PRIOR');
      }),
      wrap('PgDn', () {
        inputModel.inputKey('VK_NEXT');
      }),
      // to-do: support PrtScr on Mac
      if (isWin || isLinux)
        wrap('PrtScr', () {
          inputModel.inputKey('VK_SNAPSHOT');
        }),
      if (isWin || isLinux)
        wrap('ScrollLock', () {
          inputModel.inputKey('VK_SCROLL');
        }),
      if (isWin || isLinux)
        wrap('Pause', () {
          inputModel.inputKey('VK_PAUSE');
        }),
      if (isWin || isLinux)
        // Maybe it's better to call it "Menu"
        // https://en.wikipedia.org/wiki/Menu_key
        wrap('Menu', () {
          inputModel.inputKey('Apps');
        }),
      wrap('Enter', () {
        inputModel.inputKey('VK_ENTER');
      }),
      SizedBox(width: 9999),
      wrap('', () {
        inputModel.inputKey('VK_LEFT');
      }, icon: Icons.keyboard_arrow_left),
      wrap('', () {
        inputModel.inputKey('VK_UP');
      }, icon: Icons.keyboard_arrow_up),
      wrap('', () {
        inputModel.inputKey('VK_DOWN');
      }, icon: Icons.keyboard_arrow_down),
      wrap('', () {
        inputModel.inputKey('VK_RIGHT');
      }, icon: Icons.keyboard_arrow_right),
      wrap(isMac ? 'Cmd+C' : 'Ctrl+C', () {
        sendPrompt(isMac, 'VK_C');
      }),
      wrap(isMac ? 'Cmd+V' : 'Ctrl+V', () {
        sendPrompt(isMac, 'VK_V');
      }),
      wrap(isMac ? 'Cmd+S' : 'Ctrl+S', () {
        sendPrompt(isMac, 'VK_S');
      }),
    ];
    final space = size.width > 320 ? 4.0 : 2.0;
    // 500 ms is long enough for this widget to be built!
    Future.delayed(Duration(milliseconds: 500), () {
      _updateRect();
    });
    return Container(
        key: _key,
        color: Color(0xAA000000),
        padding: EdgeInsets.only(
            top: _keyboardVisibilityController.isVisible ? 24 : 4, bottom: 8),
        child: Wrap(
          spacing: space,
          runSpacing: space,
          children: <Widget>[SizedBox(width: 9999)] +
              modifiers +
              keys +
              (_fn ? fn : []) +
              (_more ? more : []),
        ));
  }
}

class ImagePaint extends StatelessWidget {
  final FfiModel ffiModel;
  ImagePaint({Key? key, required this.ffiModel}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final m = Provider.of<ImageModel>(context);
    final c = Provider.of<CanvasModel>(context);
    var s = c.scale;
    if (ffiModel.isPeerLinux) {
      final displays = ffiModel.pi.getCurDisplays();
      if (displays.isNotEmpty) {
        s = s / displays[0].scale;
      }
    }
    final adjust = c.getAdjustY();
    return CustomPaint(
      painter: ImagePainter(
          image: m.image, x: c.x / s, y: (c.y + adjust) / s, scale: s),
    );
  }
}

class CursorPaint extends StatelessWidget {
  late final String id;
  CursorPaint(this.id);

  @override
  Widget build(BuildContext context) {
    final m = Provider.of<CursorModel>(context);
    final c = Provider.of<CanvasModel>(context);
    final ffiModel = Provider.of<FfiModel>(context);
    final s = c.scale;
    double hotx = m.hotx;
    double hoty = m.hoty;
    var image = m.image;
    if (image == null) {
      if (preDefaultCursor.image != null) {
        image = preDefaultCursor.image;
        hotx = preDefaultCursor.image!.width / 2;
        hoty = preDefaultCursor.image!.height / 2;
      }
    }
    if (preForbiddenCursor.image != null &&
        !ffiModel.viewOnly &&
        !ffiModel.keyboard &&
        !ShowRemoteCursorState.find(id).value) {
      image = preForbiddenCursor.image;
      hotx = preForbiddenCursor.image!.width / 2;
      hoty = preForbiddenCursor.image!.height / 2;
    }
    if (image == null) {
      return Offstage();
    }

    final minSize = 12.0;
    double mins =
        minSize / (image.width > image.height ? image.width : image.height);
    double factor = 1.0;
    if (s < mins) {
      factor = s / mins;
    }
    final s2 = s < mins ? mins : s;
    final adjust = c.getAdjustY();
    return CustomPaint(
      painter: ImagePainter(
          image: image,
          x: (m.x - hotx) * factor + c.x / s2,
          y: (m.y - hoty) * factor + (c.y + adjust) / s2,
          scale: s2),
    );
  }
}

void showOptions(
    BuildContext context, String id, OverlayDialogManager dialogManager) async {
  var displays = <Widget>[];
  final pi = gFFI.ffiModel.pi;
  final image = gFFI.ffiModel.getConnectionImageText();
  if (image != null) {
    displays.add(Padding(padding: const EdgeInsets.only(top: 8), child: image));
  }
  final privacyModeState = PrivacyModeState.find(id);
  if (pi.displays.length > 1 &&
      pi.currentDisplay != kAllDisplayValue &&
      (privacyModeState.isEmpty ||
          allowDisplaySwitchInPrivacyMode(pi, privacyModeState.value))) {
    final cur = pi.currentDisplay;
    final children = <Widget>[];
    final isDarkTheme = MyTheme.currentThemeMode() == ThemeMode.dark;
    final numColorSelected = Colors.white;
    final numColorUnselected = isDarkTheme ? Colors.grey : Colors.black87;
    // We can't use `Theme.of(context).primaryColor` here, the color is:
    // - light theme: 0xff2196f3 (Colors.blue)
    // - dark theme: 0xff212121 (the canvas color?)
    final numBgSelected =
        Theme.of(context).colorScheme.primary.withOpacity(0.6);
    for (var i = 0; i < pi.displays.length; ++i) {
      children.add(InkWell(
          onTap: () {
            if (i == cur) return;
            openMonitorInTheSameTab(i, gFFI, pi);
            gFFI.dialogManager.dismissAll();
          },
          child: Ink(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).hintColor),
                  borderRadius: BorderRadius.circular(2),
                  color: i == cur ? numBgSelected : null),
              child: Center(
                  child: Text((i + 1).toString(),
                      style: TextStyle(
                          color:
                              i == cur ? numColorSelected : numColorUnselected,
                          fontWeight: FontWeight.bold))))));
    }
    displays.add(Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: children,
        )));
  }
  if (displays.isNotEmpty) {
    displays.add(const Divider(color: MyTheme.border));
  }

  List<TRadioMenu<String>> viewStyleRadios =
      await toolbarViewStyle(context, id, gFFI);
  List<TRadioMenu<String>> imageQualityRadios =
      await toolbarImageQuality(context, id, gFFI);
  List<TRadioMenu<String>> codecRadios = await toolbarCodec(context, id, gFFI);
  List<TToggleMenu> cursorToggles = await toolbarCursor(context, id, gFFI);
  List<TToggleMenu> displayToggles =
      await toolbarDisplayToggle(context, id, gFFI);
  if (isMobile) {
    displayToggles.insert(
        0,
        TToggleMenu(
            child: Text(translate('Lock canvas')),
            value: gFFI.canvasModel.locked,
            onChanged: (value) => gFFI.canvasModel.setLocked(value == true)));
  }

  List<TToggleMenu> privacyModeList = [];
  if ((gFFI.ffiModel.pi.features.privacyMode && gFFI.ffiModel.keyboard) ||
      privacyModeState.isNotEmpty) {
    privacyModeList = toolbarPrivacyMode(privacyModeState, context, id, gFFI);
    if (privacyModeList.length == 1) {
      displayToggles.add(privacyModeList[0]);
    }
  }

  dialogManager.show((setState, close, context) {
    var viewStyle =
        (viewStyleRadios.isNotEmpty ? viewStyleRadios[0].groupValue : '').obs;
    var imageQuality =
        (imageQualityRadios.isNotEmpty ? imageQualityRadios[0].groupValue : '')
            .obs;
    var codec = (codecRadios.isNotEmpty ? codecRadios[0].groupValue : '').obs;
    final radios = [
      for (var e in viewStyleRadios)
        Obx(() => getRadio<String>(
            e.child,
            e.value,
            viewStyle.value,
            e.onChanged != null
                ? (v) {
                    e.onChanged?.call(v);
                    if (v != null) viewStyle.value = v;
                  }
                : null)),
      // Show custom scale controls when custom view style is selected
      Obx(() => viewStyle.value == kRemoteViewStyleCustom
          ? MobileCustomScaleControls(ffi: gFFI)
          : const SizedBox.shrink()),
      const Divider(color: MyTheme.border),
      for (var e in imageQualityRadios)
        Obx(() => getRadio<String>(
            e.child,
            e.value,
            imageQuality.value,
            e.onChanged != null
                ? (v) {
                    e.onChanged?.call(v);
                    if (v != null) imageQuality.value = v;
                  }
                : null)),
      const Divider(color: MyTheme.border),
      for (var e in codecRadios)
        Obx(() => getRadio<String>(
            e.child,
            e.value,
            codec.value,
            e.onChanged != null
                ? (v) {
                    e.onChanged?.call(v);
                    if (v != null) codec.value = v;
                  }
                : null)),
      if (codecRadios.isNotEmpty) const Divider(color: MyTheme.border),
    ];
    final rxCursorToggleValues = cursorToggles.map((e) => e.value.obs).toList();
    final cursorTogglesList = cursorToggles
        .asMap()
        .entries
        .map((e) => Obx(() => CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            value: rxCursorToggleValues[e.key].value,
            onChanged: e.value.onChanged != null
                ? (v) {
                    e.value.onChanged?.call(v);
                    if (v != null) rxCursorToggleValues[e.key].value = v;
                  }
                : null,
            title: e.value.child)))
        .toList();

    final rxToggleValues = displayToggles.map((e) => e.value.obs).toList();
    final displayTogglesList = displayToggles
        .asMap()
        .entries
        .map((e) => Obx(() => CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            value: rxToggleValues[e.key].value,
            onChanged: e.value.onChanged != null
                ? (v) {
                    e.value.onChanged?.call(v);
                    if (v != null) rxToggleValues[e.key].value = v;
                  }
                : null,
            title: e.value.child)))
        .toList();
    final toggles = [
      ...cursorTogglesList,
      if (cursorToggles.isNotEmpty) const Divider(color: MyTheme.border),
      ...displayTogglesList,
    ];

    Widget privacyModeWidget = Offstage();
    if (privacyModeList.length > 1) {
      privacyModeWidget = ListTile(
        contentPadding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        title: Text(translate('Privacy mode')),
        onTap: () => setPrivacyModeDialog(
            dialogManager, privacyModeList, privacyModeState),
      );
    }

    var popupDialogMenus = List<Widget>.empty(growable: true);
    final resolution = getResolutionMenu(gFFI, id);
    if (resolution != null) {
      popupDialogMenus.add(ListTile(
        contentPadding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        title: resolution.child,
        onTap: () {
          close();
          resolution.onPressed?.call();
        },
      ));
    }
    final virtualDisplayMenu = getVirtualDisplayMenu(gFFI, id);
    if (virtualDisplayMenu != null) {
      popupDialogMenus.add(ListTile(
        contentPadding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        title: virtualDisplayMenu.child,
        onTap: () {
          close();
          virtualDisplayMenu.onPressed?.call();
        },
      ));
    }
    if (popupDialogMenus.isNotEmpty) {
      popupDialogMenus.add(const Divider(color: MyTheme.border));
    }

    return CustomAlertDialog(
      content: Column(
          mainAxisSize: MainAxisSize.min,
          children: displays +
              radios +
              popupDialogMenus +
              toggles +
              [privacyModeWidget]),
    );
  }, clickMaskDismiss: true, backDismiss: true).then((value) {
    _disableAndroidSoftKeyboard();
  });
}

TTextMenu? getVirtualDisplayMenu(FFI ffi, String id) {
  if (!showVirtualDisplayMenu(ffi)) {
    return null;
  }
  return TTextMenu(
    child: Text(translate("Virtual display")),
    onPressed: () {
      ffi.dialogManager.show((setState, close, context) {
        final children = getVirtualDisplayMenuChildren(ffi, id, close);
        return CustomAlertDialog(
          title: Text(translate('Virtual display')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: children,
          ),
        );
      }, clickMaskDismiss: true, backDismiss: true).then((value) {
        _disableAndroidSoftKeyboard();
      });
    },
  );
}

TTextMenu? getResolutionMenu(FFI ffi, String id) {
  final ffiModel = ffi.ffiModel;
  final pi = ffiModel.pi;
  final resolutions = pi.resolutions;
  final display = pi.tryGetDisplayIfNotAllDisplay(display: pi.currentDisplay);

  final visible =
      ffiModel.keyboard && (resolutions.length > 1) && display != null;
  if (!visible) return null;

  return TTextMenu(
    child: Text(translate("Resolution")),
    onPressed: () {
      ffi.dialogManager.show((setState, close, context) {
        final children = resolutions
            .map((e) => getRadio<String>(
                  Text('${e.width}x${e.height}'),
                  '${e.width}x${e.height}',
                  '${display.width}x${display.height}',
                  (value) {
                    close();
                    bind.sessionChangeResolution(
                      sessionId: ffi.sessionId,
                      display: pi.currentDisplay,
                      width: e.width,
                      height: e.height,
                    );
                  },
                ))
            .toList();
        return CustomAlertDialog(
          title: Text(translate('Resolution')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: children,
          ),
        );
      }, clickMaskDismiss: true, backDismiss: true).then((value) {
        _disableAndroidSoftKeyboard();
      });
    },
  );
}

void sendPrompt(bool isMac, String key) {
  final old = isMac ? gFFI.inputModel.command : gFFI.inputModel.ctrl;
  if (isMac) {
    gFFI.inputModel.command = true;
  } else {
    gFFI.inputModel.ctrl = true;
  }
  gFFI.inputModel.inputKey(key);
  if (isMac) {
    gFFI.inputModel.command = old;
  } else {
    gFFI.inputModel.ctrl = old;
  }
}

class FABLocation extends FloatingActionButtonLocation {
  FloatingActionButtonLocation location;
  double offsetX;
  double offsetY;
  FABLocation(this.location, this.offsetX, this.offsetY);

  @override
  Offset getOffset(ScaffoldPrelayoutGeometry scaffoldGeometry) {
    final offset = location.getOffset(scaffoldGeometry);
    return Offset(offset.dx + offsetX, offset.dy + offsetY);
  }
}
