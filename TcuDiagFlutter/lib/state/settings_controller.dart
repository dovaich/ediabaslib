import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/did_catalog.dart';
import '../services/routine_catalog.dart';
import '../uds/security/key_algorithm_registry.dart';

enum TransportKind {
  hsfz('ENET / HSFZ', 6801),
  doip('DoIP ISO 13400', 13400);

  const TransportKind(this.label, this.defaultPort);
  final String label;
  final int defaultPort;
}

@immutable
class ConnectionSettings {
  const ConnectionSettings({
    this.host = '169.254.0.8',
    this.transport = TransportKind.hsfz,
    this.port = 6801,
    this.targetAddress = 0x18,
    this.hsfzTesterAddress = 0xF4,
    this.doipTesterAddress = 0x0EF3,
    this.doipProtocolVersion = 0x02,
    this.connectTimeoutMs = 5000,
    this.p2Ms = 1500,
    this.p2StarMs = 10000,
    this.testerPresentMs = 2000,
    this.pollIntervalMs = 1000,
  });

  final String host;
  final TransportKind transport;
  final int port;
  final int targetAddress;
  final int hsfzTesterAddress;
  final int doipTesterAddress;
  final int doipProtocolVersion;
  final int connectTimeoutMs;
  final int p2Ms;
  final int p2StarMs;
  final int testerPresentMs;
  final int pollIntervalMs;

  ConnectionSettings copyWith({
    String? host,
    TransportKind? transport,
    int? port,
    int? targetAddress,
    int? hsfzTesterAddress,
    int? doipTesterAddress,
    int? doipProtocolVersion,
    int? connectTimeoutMs,
    int? p2Ms,
    int? p2StarMs,
    int? testerPresentMs,
    int? pollIntervalMs,
  }) =>
      ConnectionSettings(
        host: host ?? this.host,
        transport: transport ?? this.transport,
        port: port ?? this.port,
        targetAddress: targetAddress ?? this.targetAddress,
        hsfzTesterAddress: hsfzTesterAddress ?? this.hsfzTesterAddress,
        doipTesterAddress: doipTesterAddress ?? this.doipTesterAddress,
        doipProtocolVersion: doipProtocolVersion ?? this.doipProtocolVersion,
        connectTimeoutMs: connectTimeoutMs ?? this.connectTimeoutMs,
        p2Ms: p2Ms ?? this.p2Ms,
        p2StarMs: p2StarMs ?? this.p2StarMs,
        testerPresentMs: testerPresentMs ?? this.testerPresentMs,
        pollIntervalMs: pollIntervalMs ?? this.pollIntervalMs,
      );

  Map<String, Object> toJson() => {
        'host': host,
        'transport': transport.name,
        'port': port,
        'targetAddress': targetAddress,
        'hsfzTesterAddress': hsfzTesterAddress,
        'doipTesterAddress': doipTesterAddress,
        'doipProtocolVersion': doipProtocolVersion,
        'connectTimeoutMs': connectTimeoutMs,
        'p2Ms': p2Ms,
        'p2StarMs': p2StarMs,
        'testerPresentMs': testerPresentMs,
        'pollIntervalMs': pollIntervalMs,
      };

  factory ConnectionSettings.fromJson(Map<String, dynamic> j) {
    const d = ConnectionSettings();
    int i(String k, int def) => (j[k] as num?)?.toInt() ?? def;
    return ConnectionSettings(
      host: j['host'] as String? ?? d.host,
      transport: TransportKind.values.asNameMap()[j['transport']] ?? d.transport,
      port: i('port', d.port),
      targetAddress: i('targetAddress', d.targetAddress),
      hsfzTesterAddress: i('hsfzTesterAddress', d.hsfzTesterAddress),
      doipTesterAddress: i('doipTesterAddress', d.doipTesterAddress),
      doipProtocolVersion: i('doipProtocolVersion', d.doipProtocolVersion),
      connectTimeoutMs: i('connectTimeoutMs', d.connectTimeoutMs),
      p2Ms: i('p2Ms', d.p2Ms),
      p2StarMs: i('p2StarMs', d.p2StarMs),
      testerPresentMs: i('testerPresentMs', d.testerPresentMs),
      pollIntervalMs: i('pollIntervalMs', d.pollIntervalMs),
    );
  }
}

/// Persists connection parameters, the DID / routine catalogs and the
/// "Initialize TCU parameters" write list in SharedPreferences.
class SettingsController extends ChangeNotifier {
  SettingsController(this._prefs) {
    _load();
  }

  static const _kConnection = 'connection.v1';
  static const _kDids = 'dids.v1';
  static const _kRoutines = 'routines.v1';
  static const _kInitWrites = 'initWrites.v1';
  static const _kKeySource = 'keySource.v1';

  final SharedPreferences _prefs;

  ConnectionSettings connection = const ConnectionSettings();
  List<DidDefinition> dids = List.of(defaultDidCatalog);
  List<RoutineDefinition> routines = List.of(defaultRoutineCatalog);
  List<InitWrite> initWrites = [];
  KeySource keySource = KeySource.manualEntry;

  void _load() {
    try {
      final c = _prefs.getString(_kConnection);
      if (c != null) {
        connection = ConnectionSettings.fromJson(jsonDecode(c) as Map<String, dynamic>);
      }
      final d = _prefs.getString(_kDids);
      if (d != null) {
        final stored = (jsonDecode(d) as List)
            .map((e) => DidDefinition.fromJson(e as Map<String, dynamic>))
            .toList();
        dids = _mergeByKey(defaultDidCatalog, stored, (x) => x.key);
      }
      final r = _prefs.getString(_kRoutines);
      if (r != null) {
        final stored = (jsonDecode(r) as List)
            .map((e) => RoutineDefinition.fromJson(e as Map<String, dynamic>))
            .toList();
        routines = _mergeByKey(defaultRoutineCatalog, stored, (x) => x.key);
      }
      final w = _prefs.getString(_kInitWrites);
      if (w != null) {
        initWrites = (jsonDecode(w) as List)
            .map((e) => InitWrite.fromJson(e as Map<String, dynamic>))
            .toList();
      }
      keySource =
          KeySource.values.asNameMap()[_prefs.getString(_kKeySource)] ?? keySource;
    } catch (e) {
      debugPrint('Settings load failed, using defaults: $e');
    }
  }

  /// Keeps stored overrides, adds any entries introduced by newer defaults.
  static List<T> _mergeByKey<T>(
      List<T> defaults, List<T> stored, String Function(T) key) {
    final byKey = {for (final s in stored) key(s): s};
    return [for (final d in defaults) byKey[key(d)] ?? d];
  }

  DidDefinition did(String key) => dids.firstWhere((d) => d.key == key);

  RoutineDefinition routine(String key) =>
      routines.firstWhere((r) => r.key == key);

  Future<void> updateConnection(ConnectionSettings c) async {
    connection = c;
    notifyListeners();
    await _prefs.setString(_kConnection, jsonEncode(c.toJson()));
  }

  Future<void> updateDid(DidDefinition d) async {
    dids = [for (final x in dids) x.key == d.key ? d : x];
    notifyListeners();
    await _prefs.setString(_kDids, jsonEncode(dids.map((e) => e.toJson()).toList()));
  }

  Future<void> updateRoutine(RoutineDefinition r) async {
    routines = [for (final x in routines) x.key == r.key ? r : x];
    notifyListeners();
    await _prefs.setString(
        _kRoutines, jsonEncode(routines.map((e) => e.toJson()).toList()));
  }

  Future<void> setInitWrites(List<InitWrite> writes) async {
    initWrites = List.of(writes);
    notifyListeners();
    await _prefs.setString(
        _kInitWrites, jsonEncode(initWrites.map((e) => e.toJson()).toList()));
  }

  Future<void> setKeySource(KeySource s) async {
    keySource = s;
    notifyListeners();
    await _prefs.setString(_kKeySource, s.name);
  }

  Future<void> resetCatalogs() async {
    dids = List.of(defaultDidCatalog);
    routines = List.of(defaultRoutineCatalog);
    initWrites = [];
    notifyListeners();
    await _prefs.remove(_kDids);
    await _prefs.remove(_kRoutines);
    await _prefs.remove(_kInitWrites);
  }
}
