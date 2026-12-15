import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/hex.dart';
import '../services/did_catalog.dart';
import '../services/routine_catalog.dart';
import '../transport/diag_transport.dart';
import '../transport/doip_transport.dart';
import '../transport/frame_logger.dart';
import '../transport/hsfz_transport.dart';
import '../uds/security/key_algorithm_registry.dart';
import '../uds/uds_client.dart';
import '../uds/uds_constants.dart';
import '../uds/uds_response.dart';
import 'settings_controller.dart';

typedef StepLogger = void Function(String message, {bool error});

/// Owns the transport + UDS client and exposes diagnostic operations to the
/// UI. All ECU traffic from the app goes through this controller.
class DiagController extends ChangeNotifier {
  DiagController({required this.settings, required this.logger}) {
    keyRegistry = KeyAlgorithmRegistry(manualPrompt: _promptKey);
  }

  final SettingsController settings;
  final FrameLogger logger;
  late final KeyAlgorithmRegistry keyRegistry;

  /// Set by the UI to show a seed/key dialog for manual key entry.
  Future<List<int>?> Function(List<int> seed)? keyPromptHandler;

  TcpTransportBase? _transport;
  UdsClient? _client;
  StreamSubscription<TransportState>? _stateSub;

  TransportState connectionState = TransportState.disconnected;
  String? lastError;
  int _busyCount = 0;

  bool get isConnected => connectionState == TransportState.connected;
  bool get busy => _busyCount > 0;
  UdsClient? get client => _client;
  DiagSession get session => _client?.currentSession ?? DiagSession.defaultSession;
  int? get unlockedLevel => _client?.unlockedLevel;
  String get transportName => _transport?.name ?? settings.connection.transport.label;

  Future<List<int>?> _promptKey(List<int> seed) async {
    final h = keyPromptHandler;
    if (h == null) return null;
    return h(seed);
  }

  Future<T> _track<T>(Future<T> Function() fn) async {
    _busyCount++;
    notifyListeners();
    try {
      final r = await fn();
      lastError = null;
      return r;
    } catch (e) {
      lastError = e.toString();
      rethrow;
    } finally {
      _busyCount--;
      notifyListeners();
    }
  }

  UdsClient _requireClient() {
    final c = _client;
    if (c == null || !isConnected) throw UdsException('Not connected');
    return c;
  }

  // ------------------------------------------------------------------
  // Connection
  // ------------------------------------------------------------------

  Future<void> connect() => _track(() async {
        await _disposeLink();
        final c = settings.connection;
        final timeout = Duration(milliseconds: c.connectTimeoutMs);
        final TcpTransportBase t = switch (c.transport) {
          TransportKind.hsfz => HsfzTransport(
              logger: logger,
              host: c.host,
              port: c.port,
              testerAddress: c.hsfzTesterAddress,
              connectTimeout: timeout,
            ),
          TransportKind.doip => DoIpTransport(
              logger: logger,
              host: c.host,
              port: c.port,
              testerAddress: c.doipTesterAddress,
              protocolVersion: c.doipProtocolVersion,
              connectTimeout: timeout,
            ),
        };
        _transport = t;
        _stateSub = t.stateChanges.listen(_onTransportState);
        _client = UdsClient(
          transport: t,
          logger: logger,
          targetAddress: c.targetAddress,
          p2: Duration(milliseconds: c.p2Ms),
          p2Star: Duration(milliseconds: c.p2StarMs),
          testerPresentInterval: Duration(milliseconds: c.testerPresentMs),
        );
        connectionState = TransportState.connecting;
        notifyListeners();
        await t.connect();
        connectionState = t.state;
      });

  void _onTransportState(TransportState s) {
    connectionState = s;
    if (s != TransportState.connected) {
      _client?.resetState();
    }
    notifyListeners();
  }

  Future<void> disconnect() => _track(_disposeLink);

  Future<void> _disposeLink() async {
    await _stateSub?.cancel();
    _stateSub = null;
    final client = _client;
    final transport = _transport;
    _client = null;
    _transport = null;
    await client?.dispose();
    await transport?.dispose();
    connectionState = TransportState.disconnected;
  }

  // ------------------------------------------------------------------
  // UDS services
  // ------------------------------------------------------------------

  Future<UdsResponse> setSession(DiagSession s) =>
      _track(() => _requireClient().diagnosticSessionControl(s));

  Future<UdsResponse> ecuReset(ResetType t) =>
      _track(() => _requireClient().ecuReset(t));

  Future<void> unlock(int level) => _track(() async {
        keyRegistry.source = settings.keySource;
        await _requireClient().unlock(level, keyRegistry.resolve(level));
      });

  Future<Uint8List> readDidRaw(int did) =>
      _track(() => _requireClient().readDataByIdentifier(did));

  /// Reads without touching the busy indicator (dashboard polling).
  Future<Uint8List> readDidQuiet(int did) =>
      _requireClient().readDataByIdentifier(did);

  Future<String> readDid(DidDefinition def) async {
    final data = await readDidRaw(def.did);
    return def.decode(data);
  }

  Future<UdsResponse> writeDid(int did, List<int> data) =>
      _track(() => _requireClient().writeDataByIdentifier(did, data));

  Future<Uint8List> routineControl(
          RoutineControlType type, int rid, List<int> option) =>
      _track(() => _requireClient().routineControl(type, rid, option));

  /// Runs [fn] with the UDS client while the controller reports busy, so
  /// dashboard polling pauses (used by the flash engine).
  Future<T> runExclusive<T>(Future<T> Function(UdsClient client) fn) =>
      _track(() => fn(_requireClient()));

  Future<UdsResponse> sendRaw(List<int> request) =>
      _track(() => _requireClient().request(request));

  // ------------------------------------------------------------------
  // Composite maintenance flows
  // ------------------------------------------------------------------

  Future<void> _prepare(DiagSession session, int? securityLevel, StepLogger log) async {
    final c = _requireClient();
    if (c.currentSession != session) {
      log('DiagnosticSessionControl → ${session.label}');
      await c.diagnosticSessionControl(session);
    }
    if (securityLevel != null && c.unlockedLevel != securityLevel) {
      log('SecurityAccess level 0x${Hex.word(securityLevel, 2)}');
      keyRegistry.source = settings.keySource;
      await c.unlock(securityLevel, keyRegistry.resolve(securityLevel));
      log('Security access granted');
    }
  }

  /// Start → optional result polling. Returns the final status record.
  Future<Uint8List> runRoutine(RoutineDefinition r, StepLogger log) => _track(() async {
        final c = _requireClient();
        await _prepare(r.session, r.securityLevel, log);
        log('Start routine 0x${Hex.word(r.routineId)} ${r.name}');
        var status = await c.routineControl(
            RoutineControlType.start, r.routineId, r.startOption);
        log('Start status: ${status.isEmpty ? '(none)' : Hex.encode(status)}');
        if (!r.pollResults) return status;

        final sw = Stopwatch()..start();
        while (sw.elapsed < r.resultTimeout) {
          await Future<void>.delayed(r.resultPollInterval);
          try {
            status = await c.routineControl(
                RoutineControlType.requestResults, r.routineId);
          } on UdsException catch (e) {
            // 0x24 / 0x22 while the routine is still running on many ECUs.
            if (e.nrc == 0x24 || e.nrc == 0x22 || e.nrc == 0x21) continue;
            rethrow;
          }
          if (status.isEmpty || status[0] != r.runningStatusByte) {
            log('Result: ${status.isEmpty ? '(empty)' : Hex.encode(status)}');
            return status;
          }
          log('Running… (${sw.elapsed.inSeconds}s)');
        }
        log('Result polling timed out, sending Stop', error: true);
        try {
          await c.routineControl(RoutineControlType.stop, r.routineId);
        } on UdsException catch (e) {
          log('Stop failed: $e', error: true);
        }
        throw UdsException('Routine ${r.name} did not finish in time');
      });

  /// Identification + DTC count + active session.
  Future<Map<String, String>> readTcuStatus(StepLogger log) => _track(() async {
        final c = _requireClient();
        final out = <String, String>{};
        for (final key in [
          DidKeys.vin,
          DidKeys.partNumber,
          DidKeys.hwNumber,
          DidKeys.swVersion,
          DidKeys.serial,
          DidKeys.activeSession,
          DidKeys.batteryVoltage,
          DidKeys.oilTemp,
          DidKeys.gear,
        ]) {
          final def = settings.did(key);
          try {
            final v = def.decode(await c.readDataByIdentifier(def.did));
            out[def.name] = v;
            log('${def.name}: $v');
          } on UdsException catch (e) {
            out[def.name] = 'n/a (${e.message})';
            log('${def.name}: ${e.message}', error: true);
          }
        }
        try {
          final n = await c.readDtcCount(0x09); // testFailed | confirmed
          out['Stored DTCs'] = '$n';
          log('DTC count (mask 0x09): $n');
          if (n > 0) {
            final dtcs = await c.readDtcs(0x09);
            out['DTC list'] = dtcs
                .map((d) => '${Hex.word(d.$1, 6)} st=${Hex.word(d.$2, 2)}')
                .join(', ');
            log('DTCs: ${out['DTC list']}');
          }
        } on UdsException catch (e) {
          out['Stored DTCs'] = 'n/a (${e.message})';
          log('DTC read: ${e.message}', error: true);
        }
        return out;
      });

  /// NVRAM init routine, configured 0x2E writes, then key-off/on reset.
  Future<void> initializeTcuParameters(StepLogger log, {bool resetAfter = true}) =>
      _track(() async {
        final c = _requireClient();
        final nvram = settings.routine(RoutineKeys.nvramInit);
        await _prepare(nvram.session, nvram.securityLevel, log);

        log('Start ${nvram.name} (0x${Hex.word(nvram.routineId)})');
        final st = await c.routineControl(
            RoutineControlType.start, nvram.routineId, nvram.startOption);
        log('Status: ${st.isEmpty ? '(none)' : Hex.encode(st)}');

        for (final w in settings.initWrites) {
          log('WriteDataByIdentifier 0x${Hex.word(w.did)} '
              '${w.label.isEmpty ? '' : '(${w.label}) '}= ${Hex.encode(w.data)}');
          await c.writeDataByIdentifier(w.did, w.data);
          final back = await c.readDataByIdentifier(w.did);
          final ok = listEquals(back, w.data);
          log(ok ? 'Verified' : 'Read-back differs: ${Hex.encode(back)}', error: !ok);
        }
        if (settings.initWrites.isEmpty) {
          log('No parameter writes configured (Settings → Init writes)');
        }

        if (resetAfter) {
          log('ECUReset: key off/on');
          await c.ecuReset(ResetType.keyOffOnReset);
        }
        log('Initialization complete');
      });

  @override
  void dispose() {
    _disposeLink();
    super.dispose();
  }
}
