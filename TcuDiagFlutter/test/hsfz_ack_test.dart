import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcu_diag/transport/diag_transport.dart';
import 'package:tcu_diag/transport/frame_logger.dart';
import 'package:tcu_diag/transport/hsfz_transport.dart';

/// Gateway that answers each request with [reply] (given the request frame).
Future<ServerSocket> gateway(List<List<int>> Function(List<int> req, int n) reply) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((s) {
    var n = 0;
    s.listen((d) {
      for (final out in reply(d, n++)) {
        s.add(out);
      }
    });
  });
  return server;
}

List<int> ack(List<int> req) {
  final body = req.sublist(6, req.length < 13 ? req.length : 13);
  return [0, 0, 0, body.length, 0, 2, ...body];
}

void main() {
  final req = Uint8List.fromList([0x22, 0xF1, 0x90]);

  Future<HsfzTransport> connect(ServerSocket s) async {
    final t = HsfzTransport(
        logger: FrameLogger(), host: '127.0.0.1', port: s.port,
        ackTimeout: const Duration(milliseconds: 500));
    await t.connect();
    return t;
  }

  test('matching (truncated) ack completes the send', () async {
    final s = await gateway((r, _) => [ack(r)]);
    final t = await connect(s);
    await t.send(0x18, Uint8List.fromList(List.filled(20, 0x22)));
    await t.disconnect();
    await s.close();
  });

  test('ack that does not echo the request is rejected', () async {
    final s = await gateway((r, _) {
      final a = ack(r);
      a[a.length - 1] ^= 0xFF;
      return [a];
    });
    final t = await connect(s);
    await expectLater(t.send(0x18, req), throwsA(isA<TransportException>()));
    await t.disconnect();
    await s.close();
  });

  test('NACK triggers exactly one resend', () async {
    var requests = 0;
    final s = await gateway((r, n) {
      requests++;
      return n == 0 ? [[0, 0, 0, 2, 0, 0xFF, 0xF4, 0x18]] : [ack(r)];
    });
    final t = await connect(s);
    await t.send(0x18, req);
    expect(requests, 2);
    await t.disconnect();
    await s.close();
  });

  test('second NACK fails the send', () async {
    final s = await gateway((r, n) => [[0, 0, 0, 2, 0, 0xFF, 0xF4, 0x18]]);
    final t = await connect(s);
    await expectLater(t.send(0x18, req), throwsA(isA<TransportException>()));
    await t.disconnect();
    await s.close();
  });
}
