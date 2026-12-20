import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../common.dart' show gFFI, isAndroid, isWeb;
import '../common/formatter/id_formatter.dart';
import '../consts.dart';
import 'peer_model.dart';
import 'platform_model.dart';
import 'state_model.dart';

enum DeskBridgePresence { unknown, online, offline }

class DeskBridgeSavedDevice {
  const DeskBridgeSavedDevice({required this.peer, required this.presence});

  final Peer peer;
  final DeskBridgePresence presence;
}

final _rendezvousId = RegExp(r'^[a-zA-Z0-9_-]+$');
final _deviceAddress = RegExp(r'^[a-zA-Z0-9.:_\[\]/\\%?@=+&-]+$');

/// Normalize IDs as the native connection field does (including pasted spaces).
/// Addresses the local rendezvous server cannot check are still valid entries.
String? normalizeDeskBridgeDeviceId(String input) {
  final id = trimID(input);
  if (id.isEmpty || id.length > 512 || !_deviceAddress.hasMatch(id)) {
    return null;
  }
  final parts = id.split('@');
  if (parts.length == 2) {
    return deskBridgePresenceQueryId(parts.first) != null &&
            parts.last.split('?').first.isNotEmpty
        ? id
        : null;
  }
  if (parts.length != 1 || id.contains('://')) return null;
  if (deskBridgePresenceQueryId(id) != null) return id;
  return (id.contains('.') || id.contains(':')) &&
          RegExp(r'^[A-Fa-f0-9:.\[\]]+$|^[A-Za-z0-9.-]+:\d+$').hasMatch(id)
      ? id
      : null;
}

/// The online query only knows peers registered with this client's ID server.
String? deskBridgePresenceQueryId(String id) {
  if (id.endsWith('/r') || id.endsWith(r'\r')) {
    id = id.substring(0, id.length - 2);
  }
  return id.length <= 64 && _rendezvousId.hasMatch(id) ? id : null;
}

/// Shared local directory, backed by RustDesk favorites and local preferences.
/// A favorite ID can exist before a successful connection saves peer metadata.
class DeskBridgeSavedDevices extends ChangeNotifier {
  DeskBridgeSavedDevices() : _suppliedSources = null;

  @visibleForTesting
  DeskBridgeSavedDevices.withTestSources(this._suppliedSources);

  static const _aliasesKey = 'deskbridge-saved-device-aliases';
  static const _presenceEvent = 'callback_query_onlines';
  static const _pollInterval = Duration(seconds: 15);
  static const _presenceLifetime = Duration(seconds: 60);
  static const _queryBatchSize = 100;
  static final _changes = ValueNotifier<DeskBridgeSavedDevices?>(null);
  static Future<void>? _pendingWrite;
  static int _nextHandler = 0;

  final List<Peers>? _suppliedSources;
  bool get _canPoll => _suppliedSources != null || stateGlobal.isInMainPage;
  final String _handler = 'deskbridge-saved-devices-${_nextHandler++}';
  final _presence = <String, (DeskBridgePresence, DateTime)>{};
  List<Peers> _sources = const [];
  List<String> _ids = const [];
  Map<String, String> _aliases = const {};
  List<DeskBridgeSavedDevice> _devices = const [];
  String? _idServer;
  Timer? _timer;
  int _queryOffset = 0;
  int _loadVersion = 0;
  bool _started = false;
  bool _disposed = false;

  List<DeskBridgeSavedDevice> get devices => _devices;

  void start() {
    if (_started || _disposed || isWeb) return;
    _started = true;
    _sources = _suppliedSources ??
        [gFFI.favoritePeersModel, gFFI.recentPeersModel, gFFI.lanPeersModel];
    for (final source in _sources) {
      source.addListener(_updateDevices);
    }
    _changes.addListener(_onOtherDirectoryChanged);
    platformFFI.registerEventHandler(_presenceEvent, _handler, (event) async {
      _applyPresence(event);
    });
    reload();
    _timer = Timer.periodic(_pollInterval, (_) {
      if (_canPoll) unawaited(_queryPresence());
    });
  }

  Future<void> refresh() async {
    if (_disposed || isWeb) return;
    final loadVersion = ++_loadVersion;
    await _pendingWrite;
    if (_disposed || loadVersion != _loadVersion) return;
    final ids = (await bind.mainGetFav()).where((id) => id.isNotEmpty).toSet();
    if (_disposed || loadVersion != _loadVersion) return;
    final changed = !listEquals(_ids, ids.toList());
    _ids = ids.toList();
    _aliases = _loadAliases();
    if (changed) _queryOffset = 0;
    _updateDevices();
    await _queryPresence();
    if (_disposed || loadVersion != _loadVersion) return;
    await bind.mainLoadFavPeers();
    if (_disposed || loadVersion != _loadVersion || _suppliedSources != null) {
      return;
    }
    // The existing recent model refreshes after a connection; also hydrate it
    // on the first visit so it can enrich saved devices from earlier sessions.
    if (gFFI.recentPeersModel.peers.isEmpty) await bind.mainLoadRecentPeers();
    if (!_disposed && gFFI.lanPeersModel.peers.isEmpty) {
      await bind.mainLoadLanPeers();
    }
  }

  Future<void> save(String id, String alias) async {
    final normalized = normalizeDeskBridgeDeviceId(id);
    if (normalized == null) throw const FormatException('Invalid device ID');
    await _write((ids, aliases) {
      ids.add(normalized);
      aliases[normalized] = alias.trim();
    });
  }

  Future<void> remove(String id) => _write((ids, aliases) {
        ids.remove(id);
        aliases.remove(id);
      });

  void _onOtherDirectoryChanged() {
    final source = _changes.value;
    if (source != null && source != this) reload();
  }

  void reload() {
    unawaited(refresh().catchError((Object error) {
      debugPrint('Could not load saved devices: ${error.runtimeType}');
    }));
  }

  Future<void> _write(
      void Function(Set<String>, Map<String, String>) apply) async {
    if (_disposed || isWeb) return;
    // Update the native favorite list under one Dart queue so simultaneous
    // saves from multiple views do not overwrite each other's additions.
    final operation = (_pendingWrite ?? Future<void>.value()).then((_) async {
      final ids = (await bind.mainGetFav()).toSet();
      final aliases = _loadAliases();
      apply(ids, aliases);
      await bind.mainSetLocalOption(
          key: _aliasesKey, value: jsonEncode(aliases));
      await bind.mainStoreFav(favs: ids.toList());
    });
    final pending = operation.catchError((Object _) {});
    _pendingWrite = pending;
    try {
      await operation;
    } finally {
      if (identical(_pendingWrite, pending)) _pendingWrite = null;
    }
    if (_started) {
      _changes.value = this;
      _changes.value = null;
    }
    if (!_disposed) await refresh();
  }

  Map<String, String> _loadAliases() {
    final saved = bind.mainGetLocalOption(key: _aliasesKey);
    if (saved.isEmpty) return {};
    try {
      final decoded = jsonDecode(saved);
      if (decoded is Map<String, dynamic>) {
        return {
          for (final entry in decoded.entries)
            if (entry.value is String) entry.key: entry.value as String,
        };
      }
    } on FormatException {
      debugPrint('Ignored malformed saved-device labels');
    }
    return {};
  }

  void _updateDevices() {
    if (_disposed) return;
    final metadata = <String, Peer>{};
    for (final source in _sources) {
      for (final peer in source.peers) {
        final previous = metadata[peer.id];
        if (previous == null) {
          metadata[peer.id] = Peer.copy(peer);
        } else {
          if (previous.hostname.isEmpty) previous.hostname = peer.hostname;
          if (previous.platform.isEmpty) previous.platform = peer.platform;
          if (previous.alias.isEmpty) previous.alias = peer.alias;
          previous.sameServer ??= peer.sameServer;
        }
      }
    }
    final next = <DeskBridgeSavedDevice>[];
    for (final id in _ids) {
      final queryId = deskBridgePresenceQueryId(id);
      final known = metadata[id] ?? metadata[queryId];
      final peer = Peer.fromJson({
        if (known != null) ...known.toJson(),
        'id': id,
        if (_aliases.containsKey(id)) 'alias': _aliases[id],
      });
      if (isAndroid && peer.platform == kPeerPlatformAndroid) continue;
      final status = peer.sameServer != false ? _presence[queryId]?.$1 : null;
      final presence = status ?? DeskBridgePresence.unknown;
      peer.online = presence == DeskBridgePresence.online;
      next.add(DeskBridgeSavedDevice(peer: peer, presence: presence));
    }
    if (listEquals(_devices, next)) return;
    if (next.length == _devices.length &&
        Iterable<int>.generate(next.length).every((i) =>
            next[i].presence == _devices[i].presence &&
            next[i].peer.sameServer == _devices[i].peer.sameServer &&
            next[i].peer.equal(_devices[i].peer))) {
      return;
    }
    _devices = List.unmodifiable(next);
    notifyListeners();
  }

  Future<void> _queryPresence() async {
    if (_disposed || !_canPoll) return;
    try {
      final idServer = bind.mainGetOptionSync(key: 'custom-rendezvous-server');
      if (_idServer != idServer) _presence.clear();
      _idServer = idServer;
      final now = DateTime.now();
      final ids = _queryIds();
      _presence.removeWhere((id, result) =>
          !ids.contains(id) || now.difference(result.$2) >= _presenceLifetime);
      _updateDevices();
      if (ids.isEmpty) return;
      final offset = _queryOffset >= ids.length ? 0 : _queryOffset;
      final batch = ids.skip(offset).take(_queryBatchSize).toList();
      _queryOffset = offset + batch.length;
      await bind.queryOnlines(ids: batch);
    } catch (error) {
      debugPrint('Could not refresh device status: ${error.runtimeType}');
    }
  }

  Set<String> _queryIds() => {
        for (final item in _devices)
          if (item.peer.sameServer != false)
            if (deskBridgePresenceQueryId(item.peer.id) case final String id)
              id,
      };

  void _applyPresence(Map<String, dynamic> event) {
    if (_disposed) return;
    final now = DateTime.now();
    final queryIds = _queryIds();
    for (final (key, status) in [
      ('offlines', DeskBridgePresence.offline),
      ('onlines', DeskBridgePresence.online),
    ]) {
      final ids = event[key];
      if (ids is! String) continue;
      for (final id in ids.split(',')) {
        if (queryIds.contains(id)) _presence[id] = (status, now);
      }
    }
    _updateDevices();
  }

  @visibleForTesting
  void applyPresenceForTesting(Map<String, dynamic> event) =>
      _applyPresence(event);

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    if (_started) {
      _changes.removeListener(_onOtherDirectoryChanged);
      platformFFI.unregisterEventHandler(_presenceEvent, _handler);
      for (final source in _sources) {
        source.removeListener(_updateDevices);
      }
    }
    super.dispose();
  }
}
