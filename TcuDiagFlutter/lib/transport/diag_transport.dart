import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'frame_logger.dart';

/// A UDS payload received from (or sent to) an ECU, with the logical
/// addresses taken from the transport header.
class UdsFrame {
  UdsFrame({required this.source, required this.target, required this.payload});

  final int source;
  final int target;
  final Uint8List payload;
}

enum TransportState { disconnected, connecting, connected, error }

class TransportException implements Exception {
  TransportException(this.message);
  final String message;
  @override
  String toString() => 'TransportException: $message';
}

/// Common contract for the HSFZ (BMW ENET, port 6801) and the ISO 13400-2
/// DoIP (port 13400) transports.
///
/// Segmentation (ISO 15765-2 / ISO-TP) is performed by the vehicle gateway on
/// the CAN side; on TCP the full UDS payload travels in a single frame.
abstract class DiagTransport {
  DiagTransport({required this.logger});

  final FrameLogger logger;

  String get name;

  /// Tester logical address used as source of requests.
  int get testerAddress;

  TransportState get state;

  bool get isConnected => state == TransportState.connected;

  /// UDS payloads arriving from any ECU behind the gateway.
  Stream<UdsFrame> get frames;

  /// Emits whenever [state] changes (e.g. remote closed the socket).
  Stream<TransportState> get stateChanges;

  Future<void> connect();

  Future<void> disconnect();

  /// Sends one UDS request to [target]. Completes once the gateway has
  /// acknowledged the frame (HSFZ ack / DoIP 0x8002 diagnostic ack).
  Future<void> send(int target, Uint8List udsPayload);

  /// Optional battery voltage measured by the adapter itself (KL30), if the
  /// adapter provides it out of band. Neither HSFZ nor DoIP do, so the
  /// dashboard falls back to a UDS DID.
  double? get adapterBatteryVoltage => null;
}

/// Shared TCP plumbing: socket lifecycle, a growable receive buffer, frame
/// extraction and a single outstanding gateway-ack slot.
abstract class TcpTransportBase extends DiagTransport {
  TcpTransportBase({
    required super.logger,
    required this.host,
    required this.port,
    required this.connectTimeout,
    required this.ackTimeout,
  });

  final String host;
  final int port;
  final Duration connectTimeout;
  final Duration ackTimeout;

  Socket? _socket;
  StreamSubscription<Uint8List>? _sub;
  final BytesBuilder _rx = BytesBuilder(copy: false);
  Uint8List _pending = Uint8List(0);

  final StreamController<UdsFrame> _framesCtrl = StreamController.broadcast();
  final StreamController<TransportState> _stateCtrl =
      StreamController.broadcast();
  TransportState _state = TransportState.disconnected;

  Completer<void>? _ackCompleter;
  Future<void> _sendChain = Future.value();
  Uint8List? _lastSent;
  int _resends = 0;

  /// The frame awaiting a gateway acknowledge (null when none is pending).
  Uint8List? get pendingFrame => _ackCompleter == null ? null : _lastSent;

  /// Re-sends the pending frame once (HSFZ NACK handling, as EdiabasLib's
  /// SendEnetData does). Returns false if the single resend was used up.
  bool resendPending(String note) {
    final f = pendingFrame;
    if (f == null || _resends >= 1) return false;
    _resends++;
    writeRaw(f, note);
    return true;
  }

  @override
  TransportState get state => _state;

  @override
  Stream<UdsFrame> get frames => _framesCtrl.stream;

  @override
  Stream<TransportState> get stateChanges => _stateCtrl.stream;

  void setState(TransportState s) {
    if (_state == s) return;
    _state = s;
    if (!_stateCtrl.isClosed) _stateCtrl.add(s);
  }

  /// Number of bytes needed to know a frame's total length.
  int get headerLength;

  /// Total frame length given at least [headerLength] buffered bytes, or
  /// throws [TransportException] if the header is malformed.
  int frameLength(Uint8List buffer);

  /// Handle one complete frame from the wire.
  void handleFrame(Uint8List frame);

  /// Called after the TCP socket is open (e.g. DoIP routing activation).
  Future<void> onConnected() async {}

  /// Builds the on-wire bytes of a diagnostic request.
  Uint8List buildDiagFrame(int target, Uint8List uds);

  @override
  Future<void> connect() async {
    if (_state == TransportState.connected ||
        _state == TransportState.connecting) {
      return;
    }
    setState(TransportState.connecting);
    logger.info('TCP', 'Connecting to $host:$port ($name)');
    try {
      final socket = await Socket.connect(host, port, timeout: connectTimeout);
      socket.setOption(SocketOption.tcpNoDelay, true);
      _socket = socket;
      _pending = Uint8List(0);
      _sub = socket.listen(
        _onData,
        onError: (Object e) {
          logger.error('TCP', 'Socket error: $e');
          _teardown(TransportState.error);
        },
        onDone: () {
          if (_state != TransportState.disconnected) {
            logger.error('TCP', 'Connection closed by remote');
            _teardown(TransportState.disconnected);
          }
        },
        cancelOnError: true,
      );
      await onConnected();
      setState(TransportState.connected);
      logger.info('TCP', 'Connected to $host:$port');
    } catch (e) {
      logger.error('TCP', 'Connect failed: $e');
      await _teardown(TransportState.error);
      if (e is TransportException) rethrow;
      throw TransportException('Connect to $host:$port failed: $e');
    }
  }

  @override
  Future<void> disconnect() async {
    if (_state == TransportState.disconnected) return;
    logger.info('TCP', 'Disconnecting');
    await _teardown(TransportState.disconnected);
  }

  Future<void> _teardown(TransportState newState) async {
    final ack = _ackCompleter;
    _ackCompleter = null;
    if (ack != null && !ack.isCompleted) {
      ack.completeError(TransportException('Connection lost'));
    }
    final sub = _sub;
    final socket = _socket;
    _sub = null;
    _socket = null;
    _pending = Uint8List(0);
    setState(newState);
    await sub?.cancel();
    try {
      await socket?.close();
    } catch (_) {}
    socket?.destroy();
  }

  void _onData(Uint8List data) {
    _rx.add(_pending);
    _rx.add(data);
    var buf = _rx.takeBytes();
    var offset = 0;
    try {
      while (buf.length - offset >= headerLength) {
        final view = Uint8List.sublistView(buf, offset);
        final len = frameLength(view);
        if (view.length < len) break;
        final frame = Uint8List.fromList(Uint8List.sublistView(view, 0, len));
        offset += len;
        logger.rx('TCP', frame);
        handleFrame(frame);
      }
    } on TransportException catch (e) {
      logger.error('TCP', 'Framing error, dropping buffer: ${e.message}');
      buf = Uint8List(0);
      offset = 0;
    }
    _pending = Uint8List.fromList(Uint8List.sublistView(buf, offset));
  }

  /// Raw write with logging. Not serialized; prefer [send] / [sendAndAwaitAck].
  void writeRaw(Uint8List bytes, [String note = '']) {
    final s = _socket;
    if (s == null) throw TransportException('Not connected');
    logger.tx('TCP', bytes, note);
    s.add(bytes);
  }

  void emitFrame(UdsFrame f) {
    if (!_framesCtrl.isClosed) _framesCtrl.add(f);
  }

  /// Resolves the outstanding gateway ack (if any).
  void completeAck([Object? error]) {
    final c = _ackCompleter;
    if (c == null || c.isCompleted) return;
    _ackCompleter = null;
    if (error == null) {
      c.complete();
    } else {
      c.completeError(error);
    }
  }

  bool get awaitingAck => _ackCompleter != null;

  /// Writes [bytes] and waits for the gateway acknowledgement. Calls are
  /// serialized so that acks can never be attributed to the wrong request.
  Future<void> sendAndAwaitAck(Uint8List bytes, {String note = ''}) {
    final result = _sendChain.then((_) async {
      if (_socket == null) throw TransportException('Not connected');
      final completer = Completer<void>();
      _ackCompleter = completer;
      _lastSent = bytes;
      _resends = 0;
      writeRaw(bytes, note);
      try {
        await completer.future.timeout(ackTimeout);
      } on TimeoutException {
        _ackCompleter = null;
        throw TransportException(
            'No gateway acknowledge within ${ackTimeout.inMilliseconds} ms');
      }
    });
    _sendChain = result.catchError((_) {});
    return result;
  }

  @override
  Future<void> send(int target, Uint8List udsPayload) {
    if (!isConnected) {
      return Future.error(TransportException('Not connected'));
    }
    return sendAndAwaitAck(buildDiagFrame(target, udsPayload));
  }

  Future<void> dispose() async {
    await disconnect();
    await _framesCtrl.close();
    await _stateCtrl.close();
  }
}
