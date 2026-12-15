import 'dart:async';
import 'dart:typed_data';

import '../core/hex.dart';
import '../transport/diag_transport.dart';
import '../transport/frame_logger.dart';
import 'security/security_key_algorithm.dart';
import 'uds_constants.dart';
import 'uds_response.dart';

/// ISO 14229-1 client bound to one physical target address.
///
/// * Requests are strictly serialized (one outstanding request per ECU).
/// * NRC 0x78 responsePending extends the wait to [p2Star].
/// * A periodic TesterPresent (3E 80) keeps non-default sessions alive.
class UdsClient {
  UdsClient({
    required this.transport,
    required this.logger,
    required this.targetAddress,
    this.p2 = const Duration(milliseconds: 2200),
    this.p2Star = const Duration(milliseconds: 6000),
    this.testerPresentInterval = const Duration(seconds: 2),
  }) {
    _frameSub = transport.frames.listen(_onFrame);
  }

  final DiagTransport transport;
  final FrameLogger logger;
  int targetAddress;
  Duration p2;
  Duration p2Star;
  Duration testerPresentInterval;

  late final StreamSubscription<UdsFrame> _frameSub;
  final StreamController<Uint8List> _responses = StreamController.broadcast();

  /// Unsolicited / unmatched responses are reported here as well so the
  /// terminal can display them.
  Stream<Uint8List> get responses => _responses.stream;

  Future<void> _queue = Future.value();
  Timer? _testerPresentTimer;
  bool _busy = false;

  DiagSession currentSession = DiagSession.defaultSession;
  int? unlockedLevel;

  void _onFrame(UdsFrame f) {
    if (f.source != targetAddress) {
      logger.info('UDS',
          'Ignoring frame from 0x${Hex.word(f.source)} (expecting 0x${Hex.word(targetAddress)})');
      return;
    }
    if (!_responses.isClosed) _responses.add(f.payload);
  }

  /// Serializes [action] behind any in-flight request.
  Future<T> _exclusive<T>(Future<T> Function() action) {
    final result = _queue.then((_) async {
      _busy = true;
      try {
        return await action();
      } finally {
        _busy = false;
      }
    });
    _queue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  /// Sends a raw UDS request and returns the final response (positive or
  /// negative). Throws [UdsTimeoutException] if nothing arrives in time.
  ///
  /// With [suppressResponse] the request is sent and no response is awaited
  /// (used for 3E 80 and other suppressPosRspMsgIndicationBit requests).
  Future<UdsResponse> request(
    List<int> request, {
    bool suppressResponse = false,
    bool quiet = false,
  }) {
    final req = Uint8List.fromList(request);
    if (req.isEmpty) {
      return Future.error(UdsException('Empty request'));
    }
    return _exclusive(() => _doRequest(req, suppressResponse, quiet));
  }

  Future<UdsResponse> _doRequest(
      Uint8List req, bool suppressResponse, bool quiet) async {
    if (!transport.isConnected) {
      throw UdsException('Not connected');
    }
    final sw = Stopwatch()..start();
    final sid = req[0];
    final logEnabled = !quiet || logger.logTesterPresent;
    if (logEnabled) logger.tx('UDS', req, Sid.name(sid));

    if (suppressResponse) {
      await transport.send(targetAddress, req);
      return UdsResponse(request: req, raw: Uint8List(0), elapsed: sw.elapsed);
    }

    final inbox = StreamController<Uint8List>();
    final sub = _responses.stream.listen(inbox.add);
    final iterator = StreamIterator(inbox.stream);
    var pending = 0;
    try {
      await transport.send(targetAddress, req);
      var deadline = p2;
      while (true) {
        final hasNext = await iterator.moveNext().timeout(deadline,
            onTimeout: () => throw UdsTimeoutException(
                'No response to ${Sid.name(sid)} within ${deadline.inMilliseconds} ms'));
        if (!hasNext) throw UdsException('Response stream closed');
        final rsp = iterator.current;
        if (rsp.isEmpty) continue;

        final isNeg = rsp.length >= 3 && rsp[0] == Sid.negativeResponse;
        if (isNeg && rsp[1] != sid) continue; // belongs to another request
        if (!isNeg && rsp[0] != ((sid + Sid.positiveOffset) & 0xFF)) continue;

        if (isNeg && rsp[2] == Nrc.responsePending) {
          pending++;
          if (logEnabled) logger.rx('UDS', rsp, 'responsePending #$pending');
          deadline = p2Star;
          continue;
        }

        final response = UdsResponse(
            request: req, raw: rsp, elapsed: sw.elapsed, pendingCount: pending);
        if (logEnabled) logger.rx('UDS', rsp, response.describe());
        return response;
      }
    } on UdsException catch (e) {
      logger.error('UDS', e.message);
      rethrow;
    } on TransportException catch (e) {
      logger.error('UDS', e.message);
      throw UdsException(e.message);
    } finally {
      await sub.cancel();
      await iterator.cancel();
      await inbox.close();
    }
  }

  /// Like [request] but throws [UdsException] on a negative response.
  Future<UdsResponse> requestPositive(List<int> req) async {
    final rsp = await request(req);
    if (!rsp.isPositive) {
      throw UdsException(rsp.describe(), response: rsp);
    }
    return rsp;
  }

  // ---------------------------------------------------------------------
  // 0x10 DiagnosticSessionControl
  // ---------------------------------------------------------------------

  /// Returns the session parameter record (P2 / P2* server timing).
  Future<UdsResponse> diagnosticSessionControl(DiagSession session) async {
    final rsp =
        await requestPositive([Sid.diagnosticSessionControl, session.value]);
    currentSession = session;
    unlockedLevel = null; // a session change re-locks the ECU
    // Optional timing record: 50 <type> P2(2 bytes, 1 ms) P2*(2 bytes, 10 ms)
    final d = rsp.data;
    if (d.length >= 5) {
      final p2Server = Hex.u16(d, 1);
      final p2StarServer = Hex.u16(d, 3) * 10;
      p2 = Duration(milliseconds: (p2Server + 1000).clamp(1000, 5000));
      p2Star = Duration(milliseconds: (p2StarServer + 2000).clamp(5000, 30000));
      logger.info('UDS',
          'Session ${session.label}: P2server=$p2Server ms, P2*server=$p2StarServer ms');
    }
    if (session == DiagSession.defaultSession) {
      stopTesterPresent();
    } else {
      startTesterPresent();
    }
    return rsp;
  }

  // ---------------------------------------------------------------------
  // 0x11 ECUReset
  // ---------------------------------------------------------------------

  Future<UdsResponse> ecuReset(ResetType type) async {
    final rsp = await requestPositive([Sid.ecuReset, type.value]);
    currentSession = DiagSession.defaultSession;
    unlockedLevel = null;
    stopTesterPresent();
    return rsp;
  }

  // ---------------------------------------------------------------------
  // 0x22 ReadDataByIdentifier
  // ---------------------------------------------------------------------

  /// Returns the data record of [did] (without the echoed identifier).
  Future<Uint8List> readDataByIdentifier(int did) async {
    final rsp = await requestPositive(
        [Sid.readDataByIdentifier, (did >> 8) & 0xFF, did & 0xFF]);
    final d = rsp.data;
    if (d.length < 2 || Hex.u16(d, 0) != did) {
      throw UdsException(
          'DID echo mismatch: expected ${Hex.word(did)}, got ${Hex.encode(d)}',
          response: rsp);
    }
    return Uint8List.sublistView(d, 2);
  }

  // ---------------------------------------------------------------------
  // 0x2E WriteDataByIdentifier
  // ---------------------------------------------------------------------

  Future<UdsResponse> writeDataByIdentifier(int did, List<int> data) async {
    final rsp = await requestPositive([
      Sid.writeDataByIdentifier,
      (did >> 8) & 0xFF,
      did & 0xFF,
      ...data,
    ]);
    if (rsp.data.length < 2 || Hex.u16(rsp.data, 0) != did) {
      throw UdsException('WDBI echo mismatch', response: rsp);
    }
    return rsp;
  }

  // ---------------------------------------------------------------------
  // 0x27 SecurityAccess
  // ---------------------------------------------------------------------

  Future<Uint8List> requestSeed(int level) async {
    if (level.isEven) {
      throw UdsException('Seed sub-function must be odd (got 0x${Hex.word(level, 2)})');
    }
    final rsp = await requestPositive([Sid.securityAccess, level]);
    final d = rsp.data;
    if (d.isEmpty || d[0] != level) {
      throw UdsException('Seed echo mismatch', response: rsp);
    }
    return Uint8List.sublistView(d, 1);
  }

  Future<UdsResponse> sendKey(int level, List<int> key) =>
      requestPositive([Sid.securityAccess, level + 1, ...key]);

  /// Full unlock sequence: request seed, compute key via [algorithm], send
  /// key. A seed of all zeros means the level is already unlocked.
  Future<void> unlock(int level, SecurityKeyAlgorithm algorithm) async {
    final seed = await requestSeed(level);
    logger.info('UDS', 'Seed (level 0x${Hex.word(level, 2)}): ${Hex.encode(seed)}');
    if (seed.every((b) => b == 0)) {
      logger.info('UDS', 'Zero seed: already unlocked');
      unlockedLevel = level;
      return;
    }
    final key = await algorithm.computeKey(seed);
    if (key.isEmpty) {
      throw SecurityAlgorithmException('${algorithm.name} returned an empty key');
    }
    await sendKey(level, key);
    unlockedLevel = level;
    logger.info('UDS', 'Security level 0x${Hex.word(level, 2)} unlocked');
  }

  // ---------------------------------------------------------------------
  // 0x31 RoutineControl
  // ---------------------------------------------------------------------

  /// Returns the routineStatusRecord (bytes after `71 <type> <rid hi> <rid lo>`).
  Future<Uint8List> routineControl(
    RoutineControlType type,
    int routineId, [
    List<int> optionRecord = const [],
  ]) async {
    final rsp = await requestPositive([
      Sid.routineControl,
      type.value,
      (routineId >> 8) & 0xFF,
      routineId & 0xFF,
      ...optionRecord,
    ]);
    final d = rsp.data;
    if (d.length < 3 || d[0] != type.value || Hex.u16(d, 1) != routineId) {
      throw UdsException('RoutineControl echo mismatch', response: rsp);
    }
    return Uint8List.sublistView(d, 3);
  }

  // ---------------------------------------------------------------------
  // Programming services (0x28, 0x85, 0x34, 0x36, 0x37)
  // ---------------------------------------------------------------------

  /// 0x28 CommunicationControl, e.g. (0x03, 0x01) = disable Rx/Tx of
  /// normal communication messages.
  Future<UdsResponse> communicationControl(int controlType, int communicationType) =>
      requestPositive([Sid.communicationControl, controlType, communicationType]);

  /// 0x85 ControlDTCSetting: 0x01 on, 0x02 off.
  Future<UdsResponse> controlDtcSetting(int type) =>
      requestPositive([Sid.controlDtcSetting, type]);

  /// 0x34 RequestDownload. Returns maxNumberOfBlockLength, i.e. the largest
  /// complete 0x36 request (SID + counter + data) the ECU accepts.
  Future<int> requestDownload({
    required int dataFormatIdentifier,
    required int addressBytes,
    required int sizeBytes,
    required int address,
    required int size,
  }) async {
    final rsp = await requestPositive([
      Sid.requestDownload,
      dataFormatIdentifier,
      ((sizeBytes & 0x0F) << 4) | (addressBytes & 0x0F),
      ...bigEndian(address, addressBytes),
      ...bigEndian(size, sizeBytes),
    ]);
    final d = rsp.data;
    if (d.isEmpty) throw UdsException('Empty RequestDownload response', response: rsp);
    final n = d[0] >> 4;
    if (n == 0 || d.length < 1 + n) {
      throw UdsException('Invalid lengthFormatIdentifier', response: rsp);
    }
    var max = 0;
    for (var i = 0; i < n; i++) {
      max = (max << 8) | d[1 + i];
    }
    if (max < 3) throw UdsException('maxNumberOfBlockLength $max too small', response: rsp);
    return max;
  }

  /// 0x36 TransferData with blockSequenceCounter [counter] (wraps at 0xFF).
  Future<UdsResponse> transferData(int counter, List<int> block) async {
    final rsp = await requestPositive([Sid.transferData, counter & 0xFF, ...block]);
    if (rsp.data.isEmpty || rsp.data[0] != (counter & 0xFF)) {
      throw UdsException('TransferData block counter mismatch', response: rsp);
    }
    return rsp;
  }

  /// 0x37 RequestTransferExit.
  Future<UdsResponse> requestTransferExit([List<int> parameter = const []]) =>
      requestPositive([Sid.requestTransferExit, ...parameter]);

  static List<int> bigEndian(int value, int bytes) =>
      [for (var i = bytes - 1; i >= 0; i--) (value >> (8 * i)) & 0xFF];

  // ---------------------------------------------------------------------
  // 0x19 ReadDTCInformation (used by "Read TCU status")
  // ---------------------------------------------------------------------

  /// reportNumberOfDTCByStatusMask (19 01 mask). Returns the DTC count.
  Future<int> readDtcCount([int statusMask = 0xFF]) async {
    final rsp = await requestPositive([Sid.readDtcInformation, 0x01, statusMask]);
    final d = rsp.data; // 01 availMask format countHi countLo
    if (d.length < 5) throw UdsException('Short DTC count response', response: rsp);
    return Hex.u16(d, 3);
  }

  /// reportDTCByStatusMask (19 02 mask). Returns (dtc, status) pairs.
  Future<List<(int dtc, int status)>> readDtcs([int statusMask = 0xFF]) async {
    final rsp = await requestPositive([Sid.readDtcInformation, 0x02, statusMask]);
    final d = rsp.data; // 02 availMask [dtc(3) status(1)]*
    final out = <(int, int)>[];
    for (var i = 2; i + 3 < d.length; i += 4) {
      out.add(((d[i] << 16) | (d[i + 1] << 8) | d[i + 2], d[i + 3]));
    }
    return out;
  }

  // ---------------------------------------------------------------------
  // 0x3E TesterPresent
  // ---------------------------------------------------------------------

  bool get testerPresentActive => _testerPresentTimer != null;

  void startTesterPresent() {
    _testerPresentTimer?.cancel();
    _testerPresentTimer = Timer.periodic(testerPresentInterval, (_) {
      if (!transport.isConnected) {
        stopTesterPresent();
        return;
      }
      if (_busy) return; // traffic already keeps the session alive
      request([Sid.testerPresent, 0x80], suppressResponse: true, quiet: true)
          .catchError((Object e) {
        logger.error('UDS', 'TesterPresent failed: $e');
        return UdsResponse(request: Uint8List(0), raw: Uint8List(0), elapsed: Duration.zero);
      });
    });
  }

  void stopTesterPresent() {
    _testerPresentTimer?.cancel();
    _testerPresentTimer = null;
  }

  void resetState() {
    stopTesterPresent();
    currentSession = DiagSession.defaultSession;
    unlockedLevel = null;
  }

  Future<void> dispose() async {
    stopTesterPresent();
    await _frameSub.cancel();
    await _responses.close();
  }
}
