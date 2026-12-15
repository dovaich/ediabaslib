import 'dart:async';
import 'dart:typed_data';

import '../core/hex.dart';
import 'diag_transport.dart';

/// ISO 13400-2 Diagnostics over IP (TCP data channel, default port 13400).
///
/// Generic header:
/// ```
///   [0]    protocol version (0x02 = ISO 13400-2:2012, 0x03 = :2019)
///   [1]    inverse protocol version (0xFD for 0x02)
///   [2..3] payload type
///   [4..7] payload length
/// ```
/// Payload types used here: 0x0005/0x0006 routing activation request /
/// response, 0x0007/0x0008 alive check, 0x8001 diagnostic message,
/// 0x8002 diagnostic ack, 0x8003 diagnostic nack, 0x0000 generic nack.
class DoIpTransport extends TcpTransportBase {
  DoIpTransport({
    required super.logger,
    required super.host,
    super.port = 13400,
    this.testerAddress = 0x0EF3,
    this.protocolVersion = 0x02,
    this.activationType = 0x00,
    super.connectTimeout = const Duration(seconds: 5),
    super.ackTimeout = const Duration(seconds: 2),
    this.routingTimeout = const Duration(seconds: 2),
  });

  static const int ptGenericNack = 0x0000;
  static const int ptRoutingRequest = 0x0005;
  static const int ptRoutingResponse = 0x0006;
  static const int ptAliveCheckRequest = 0x0007;
  static const int ptAliveCheckResponse = 0x0008;
  static const int ptDiagMessage = 0x8001;
  static const int ptDiagAck = 0x8002;
  static const int ptDiagNack = 0x8003;

  static const int maxPayload = 0x40000;

  @override
  final int testerAddress;
  final int protocolVersion;
  final int activationType;
  final Duration routingTimeout;

  /// Logical address of the DoIP entity (gateway) reported in routing
  /// activation response.
  int? entityAddress;

  Completer<void>? _routing;

  @override
  String get name => 'DoIP ISO 13400';

  @override
  int get headerLength => 8;

  @override
  int frameLength(Uint8List b) {
    if (b[0] != ((~b[1]) & 0xFF)) {
      throw TransportException(
          'Bad DoIP version bytes ${Hex.encode(b.sublist(0, 2))}');
    }
    final len = Hex.u32(b, 4);
    if (len > maxPayload) {
      throw TransportException('DoIP payload $len exceeds limit');
    }
    return len + 8;
  }

  Uint8List header(int payloadType, int payloadLength) => Uint8List.fromList([
        protocolVersion & 0xFF,
        (~protocolVersion) & 0xFF,
        ...Hex.be16(payloadType),
        ...Hex.be32(payloadLength),
      ]);

  Uint8List buildRoutingActivation() {
    final payload = <int>[
      ...Hex.be16(testerAddress),
      activationType & 0xFF,
      0, 0, 0, 0, // ISO reserved
    ];
    return Uint8List.fromList(
        [...header(ptRoutingRequest, payload.length), ...payload]);
  }

  @override
  Uint8List buildDiagFrame(int target, Uint8List uds) {
    final b = BytesBuilder();
    b.add(header(ptDiagMessage, uds.length + 4));
    b.add(Hex.be16(testerAddress));
    b.add(Hex.be16(target));
    b.add(uds);
    return b.toBytes();
  }

  @override
  Future<void> onConnected() async {
    final c = Completer<void>();
    _routing = c;
    writeRaw(buildRoutingActivation(), 'routing activation request');
    try {
      await c.future.timeout(routingTimeout);
    } on TimeoutException {
      throw TransportException('No DoIP routing activation response');
    } finally {
      _routing = null;
    }
  }

  static String routingCodeName(int code) => switch (code) {
        0x00 => 'unknown source address',
        0x01 => 'all sockets registered',
        0x02 => 'source address differs from registered',
        0x03 => 'source address already active on other socket',
        0x04 => 'missing authentication',
        0x05 => 'rejected confirmation',
        0x06 => 'unsupported activation type',
        0x07 => 'TLS required',
        0x10 => 'routing activated',
        0x11 => 'confirmation required',
        _ => 'code 0x${Hex.word(code, 2)}',
      };

  static String diagNackName(int code) => switch (code) {
        0x02 => 'invalid source address',
        0x03 => 'unknown target address',
        0x04 => 'diagnostic message too large',
        0x05 => 'out of memory',
        0x06 => 'target unreachable',
        0x07 => 'unknown network',
        0x08 => 'transport protocol error',
        _ => 'nack 0x${Hex.word(code, 2)}',
      };

  static String genericNackName(int code) => switch (code) {
        0x00 => 'incorrect pattern format',
        0x01 => 'unknown payload type',
        0x02 => 'message too large',
        0x03 => 'out of memory',
        0x04 => 'invalid payload length',
        _ => 'generic nack 0x${Hex.word(code, 2)}',
      };

  @override
  void handleFrame(Uint8List frame) {
    final type = Hex.u16(frame, 2);
    final payload = Uint8List.sublistView(frame, 8);
    switch (type) {
      case ptRoutingResponse:
        if (payload.length < 5) {
          _routing?.completeError(
              TransportException('Routing response too short'));
          return;
        }
        entityAddress = Hex.u16(payload, 2);
        final code = payload[4];
        if (code == 0x10) {
          logger.info('TCP',
              'Routing activated, entity 0x${Hex.word(entityAddress!)}');
          if (_routing?.isCompleted == false) _routing!.complete();
        } else {
          final msg = 'Routing activation refused: ${routingCodeName(code)}';
          logger.error('TCP', msg);
          if (_routing?.isCompleted == false) {
            _routing!.completeError(TransportException(msg));
          }
        }
      case ptAliveCheckRequest:
        writeRaw(
            Uint8List.fromList([
              ...header(ptAliveCheckResponse, 2),
              ...Hex.be16(testerAddress),
            ]),
            'alive check response');
      case ptDiagMessage:
        if (payload.length < 5) return;
        emitFrame(UdsFrame(
          source: Hex.u16(payload, 0),
          target: Hex.u16(payload, 2),
          payload: Uint8List.sublistView(payload, 4),
        ));
      case ptDiagAck:
        completeAck();
      case ptDiagNack:
        final code = payload.length >= 5 ? payload[4] : -1;
        completeAck(TransportException('DoIP: ${diagNackName(code)}'));
      case ptGenericNack:
        final code = payload.isNotEmpty ? payload[0] : -1;
        final msg = 'DoIP: ${genericNackName(code)}';
        logger.error('TCP', msg);
        completeAck(TransportException(msg));
        _routing?.completeError(TransportException(msg));
      default:
        logger.info('TCP', 'Ignoring DoIP payload type 0x${Hex.word(type)}');
    }
  }
}
