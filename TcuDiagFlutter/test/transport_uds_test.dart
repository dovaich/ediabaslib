import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcu_diag/core/hex.dart';
import 'package:tcu_diag/transport/diag_transport.dart';
import 'package:tcu_diag/transport/doip_transport.dart';
import 'package:tcu_diag/transport/frame_logger.dart';
import 'package:tcu_diag/transport/hsfz_transport.dart';
import 'package:tcu_diag/uds/security/security_key_algorithm.dart';
import 'package:tcu_diag/uds/uds_client.dart';
import 'package:tcu_diag/uds/uds_constants.dart';
import 'package:tcu_diag/uds/uds_response.dart';

import '../tool/tcu_simulator.dart';

class XorA5 extends SecurityKeyAlgorithm {
  @override
  String get name => 'xor';
  @override
  List<int> computeKey(List<int> seed) => [for (final b in seed) b ^ 0xA5];
}

class WrongKey extends SecurityKeyAlgorithm {
  @override
  String get name => 'wrong';
  @override
  List<int> computeKey(List<int> seed) => [0, 0, 0, 1];
}

void main() {
  late TcuSimulator sim;

  setUp(() async {
    sim = TcuSimulator();
    await sim.start();
  });
  tearDown(() => sim.stop());

  test('HSFZ frame layout', () {
    final t = HsfzTransport(logger: FrameLogger(), host: 'x');
    expect(Hex.encode(t.buildDiagFrame(0x18, Uint8List.fromList([0x22, 0xF1, 0x90]))),
        '00 00 00 05 00 01 F4 18 22 F1 90');
  });

  test('DoIP frame layout (0x02 0xFD)', () {
    final t = DoIpTransport(logger: FrameLogger(), host: 'x');
    expect(Hex.encode(t.buildDiagFrame(0x18, Uint8List.fromList([0x10, 0x03]))),
        '02 FD 80 01 00 00 00 06 0E F3 00 18 10 03');
    expect(Hex.encode(t.buildRoutingActivation()),
        '02 FD 00 05 00 00 00 07 0E F3 00 00 00 00 00');
  });

  for (final kind in ['hsfz', 'doip']) {
    group(kind, () {
      late DiagTransport transport;
      late UdsClient uds;

      setUp(() async {
        final logger = FrameLogger();
        transport = kind == 'hsfz'
            ? HsfzTransport(logger: logger, host: '127.0.0.1', port: sim.hsfzPort)
            : DoIpTransport(logger: logger, host: '127.0.0.1', port: sim.doipPort);
        await transport.connect();
        uds = UdsClient(transport: transport, logger: logger, targetAddress: 0x18);
      });

      tearDown(() async {
        await uds.dispose();
        await transport.disconnect();
      });

      test('read VIN', () async {
        final vin = await uds.readDataByIdentifier(StandardDid.vin);
        expect(String.fromCharCodes(vin), 'WBA0SIMULATOR0001');
      });

      test('negative response surfaces NRC', () async {
        final rsp = await uds.request([0x22, 0x12, 0x34]);
        expect(rsp.isNegative, isTrue);
        expect(rsp.nrc, 0x31);
        await expectLater(uds.readDataByIdentifier(0x1234),
            throwsA(isA<UdsException>().having((e) => e.nrc, 'nrc', 0x31)));
      });

      test('session, security, routine with 0x78 pending, write, reset', () async {
        await uds.diagnosticSessionControl(DiagSession.extended);
        expect(uds.testerPresentActive, isTrue);
        await expectLater(uds.unlock(0x01, WrongKey()),
            throwsA(isA<UdsException>().having((e) => e.nrc, 'nrc', 0x35)));
        await uds.unlock(0x01, XorA5());
        expect(uds.unlockedLevel, 0x01);

        final rsp = await uds.request([0x31, 0x01, 0x0F, 0x02]);
        expect(rsp.isPositive, isTrue);
        expect(rsp.pendingCount, 1);

        await uds.writeDataByIdentifier(0x4820, [1, 2, 3]);
        expect(await uds.readDataByIdentifier(0x4820), [1, 2, 3]);

        expect(await uds.readDtcCount(), 1);
        expect((await uds.readDtcs()).single.$1, 0x506A00);

        await uds.ecuReset(ResetType.keyOffOnReset);
        expect(uds.currentSession, DiagSession.defaultSession);
        expect(uds.testerPresentActive, isFalse);
      });

      test('concurrent requests are serialized', () async {
        final results = await Future.wait([
          uds.readDataByIdentifier(StandardDid.vin),
          uds.readDataByIdentifier(StandardDid.ecuSoftwareVersion),
          uds.readDataByIdentifier(StandardDid.ecuHardwareNumber),
        ]);
        expect(String.fromCharCodes(results[1]), '8HP-SW-0451');
        expect(String.fromCharCodes(results[2]), 'HW-0817-C');
      });
    });
  }

  test('connect failure is reported', () async {
    final t = HsfzTransport(
        logger: FrameLogger(), host: '127.0.0.1', port: 1,
        connectTimeout: const Duration(seconds: 1));
    await expectLater(t.connect(), throwsA(isA<TransportException>()));
    expect(t.state, TransportState.error);
  });
}
