import 'dart:typed_data';

import '../core/hex.dart';
import 'diag_transport.dart';

/// BMW HSFZ ("High Speed Fahrzeugzugang") as spoken by ENET cables and the
/// ZGW gateway on TCP port 6801.
///
/// Frame layout:
/// ```
///   [0..3] payload length (big endian, counts bytes from offset 6)
///   [4..5] control word
///   [6]    source address  (tester, default 0xF4)
///   [7]    target address  (TCU / EGS = 0x18)
///   [8..]  UDS payload
/// ```
/// Control words: 0x0001 diagnostic data, 0x0002 ack (echo of the request
/// header + first bytes), 0x00FF nack, 0x0010 KL15, 0x0011 vehicle ident,
/// 0x0012 alive check (answered with 0x0013), 0x0040..0x004F gateway errors.
class HsfzTransport extends TcpTransportBase {
  HsfzTransport({
    required super.logger,
    required super.host,
    super.port = 6801,
    this.testerAddress = 0xF4,
    super.connectTimeout = const Duration(seconds: 5),
    super.ackTimeout = const Duration(seconds: 5),
  });

  static const int ctrlDiag = 0x0001;
  static const int ctrlAck = 0x0002;
  static const int ctrlKl15 = 0x0010;
  static const int ctrlVehicleIdent = 0x0011;
  static const int ctrlAliveCheck = 0x0012;
  static const int ctrlAliveCheckResponse = 0x0013;
  static const int ctrlNack = 0x00FF;

  static const int maxPayload = 0x10000;

  /// Longest acknowledge frame a gateway sends (EdInterfaceEnet.MaxAckLength).
  static const int maxAckLength = 13;

  @override
  final int testerAddress;

  @override
  String get name => 'HSFZ / ENET';

  @override
  int get headerLength => 6;

  @override
  int frameLength(Uint8List b) {
    final len = Hex.u32(b, 0);
    if (len > maxPayload) {
      throw TransportException('HSFZ length $len exceeds limit');
    }
    return len + 6;
  }

  static String controlName(int ctrl) => switch (ctrl) {
        ctrlDiag => 'diag',
        ctrlAck => 'ack',
        ctrlNack => 'nack',
        ctrlKl15 => 'KL15',
        ctrlVehicleIdent => 'vehicle ident',
        ctrlAliveCheck => 'alive check',
        ctrlAliveCheckResponse => 'alive check response',
        0x40 => 'incorrect tester address',
        0x41 => 'incorrect control word',
        0x42 => 'incorrect format',
        0x43 => 'incorrect target address',
        0x44 => 'message too large',
        0x45 => 'diag application not ready',
        _ => 'control 0x${Hex.word(ctrl)}',
      };

  @override
  Uint8List buildDiagFrame(int target, Uint8List uds) {
    final b = BytesBuilder();
    b.add(Hex.be32(uds.length + 2));
    b.add(Hex.be16(ctrlDiag));
    b.addByte(testerAddress & 0xFF);
    b.addByte(target & 0xFF);
    b.add(uds);
    return b.toBytes();
  }

  /// The gateway echoes the request (possibly truncated to [maxAckLength]
  /// bytes) with control word 0x0002. Like EdiabasLib, everything after the
  /// control word must match the request.
  void _checkAck(Uint8List ack) {
    final sent = pendingFrame;
    if (sent == null) return;
    if (ack.length < 6 || ack.length > sent.length || ack.length > maxAckLength) {
      completeAck(TransportException('HSFZ ack frame invalid'));
      return;
    }
    for (var i = 6; i < ack.length; i++) {
      if (ack[i] != sent[i]) {
        completeAck(TransportException('HSFZ ack data does not match request'));
        return;
      }
    }
    completeAck();
  }

  @override
  void handleFrame(Uint8List frame) {
    final ctrl = Hex.u16(frame, 4);
    switch (ctrl) {
      case ctrlDiag:
        if (frame.length < 9) {
          logger.error('TCP', 'HSFZ diag frame too short');
          return;
        }
        emitFrame(UdsFrame(
          source: frame[6],
          target: frame[7],
          payload: Uint8List.sublistView(frame, 8),
        ));
      case ctrlAck:
        _checkAck(frame);
      case ctrlNack:
        if (resendPending('resend after NACK')) {
          logger.info('TCP', 'HSFZ NACK received, resending');
        } else {
          completeAck(TransportException('HSFZ gateway: nack'));
        }
      case ctrlAliveCheck:
        final resp = Uint8List.fromList(
            [0, 0, 0, 2, 0, ctrlAliveCheckResponse, 0, testerAddress & 0xFF]);
        writeRaw(resp, 'alive check response');
      case ctrlKl15:
      case ctrlVehicleIdent:
        logger.info('TCP', 'Ignoring HSFZ ${controlName(ctrl)}');
      default:
        final reason = controlName(ctrl);
        logger.error('TCP', 'Gateway rejected request: $reason');
        completeAck(TransportException('HSFZ gateway: $reason'));
    }
  }
}
