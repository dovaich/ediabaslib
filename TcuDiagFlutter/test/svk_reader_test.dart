import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcu_diag/services/svk_reader.dart';
import 'package:tcu_diag/transport/frame_logger.dart';
import 'package:tcu_diag/transport/hsfz_transport.dart';
import 'package:tcu_diag/uds/uds_client.dart';

import '../tool/tcu_simulator.dart';

void main() {
  group('SvkInfo.parseSvk', () {
    test('parses header with programming date and 4 entries', () {
      final svk = SvkInfo.parseSvk(Uint8List.fromList(SimulatedTcu.svkIst));
      expect(svk.svkVersion, 1);
      expect(svk.programmingDependenciesChecked, 1);
      expect(svk.headerExtra, [0x26, 0x12, 0x15]);
      expect(svk.entries, hasLength(4));
      expect(svk.hwel!.full, 'HWEL_00001A2B_001_000_000');
      expect(svk.btld!.full, 'BTLD_00002B3C_003_001_000');
      expect(svk.swfl!.full, 'SWFL_00003C4D_005_012_002');
      expect(svk.swfl!.shortId, 'SWFL_00003C4D');
      expect(svk.swfl!.version, '005.012.002');
    });

    test('parses entries directly after the 4-byte header', () {
      final svk = SvkInfo.parseSvk(Uint8List.fromList(
          [0x01, 0x01, 0x00, 0x01, 0x08, 0x00, 0x00, 0x56, 0x78, 0x02, 0x00, 0x01]));
      expect(svk.swfl!.full, 'SWFL_00005678_002_000_001');
      expect(svk.headerExtra, isEmpty);
    });

    test('rejects unknown process classes and short records', () {
      expect(() => SvkInfo.parseSvk(Uint8List.fromList(
              [0x01, 0x01, 0x00, 0x01, 0x77, 0, 0, 0, 1, 1, 1, 1])),
          throwsFormatException);
      expect(() => SvkInfo.parseSvk(Uint8List.fromList([0x01, 0x01])), throwsFormatException);
      expect(() => SvkInfo.parseSvk(Uint8List.fromList([0x01, 0x01, 0x00, 0x02, 0x08, 0, 0, 0, 1, 1, 1, 1])),
          throwsFormatException);
    });
  });

  test('SgbmId.tryParse mirrors PsdzClient SgbmIdParser', () {
    final id = SgbmId.tryParse('SWFL_00005678_001_002_003')!;
    expect(id.processClass, ProcessClass.swfl);
    expect(id.id, 0x5678);
    expect(id.full, 'SWFL_00005678_001_002_003');
    expect(SgbmId.tryParse('HWEL_00001234')!.shortId, 'HWEL_00001234');
    expect(SgbmId.tryParse('XXXX_00001234'), isNull);
  });

  group('SvkReader against simulator', () {
    late TcuSimulator sim;
    late HsfzTransport t;
    late UdsClient c;
    setUp(() async {
      sim = TcuSimulator();
      await sim.start();
      final logger = FrameLogger();
      t = HsfzTransport(logger: logger, host: '127.0.0.1', port: sim.hsfzPort);
      await t.connect();
      c = UdsClient(transport: t, logger: logger, targetAddress: 0x18);
    });
    tearDown(() async {
      await c.dispose();
      await t.disconnect();
      await sim.stop();
    });

    test('reads VIN and SVK_IST', () async {
      final svk = await SvkReader(c).read();
      expect(svk.vin, 'WBA0SIMULATOR0001');
      expect(svk.hasSvk, isTrue);
      expect(svk.swfl!.full, 'SWFL_00003C4D_005_012_002');
    });

    test('falls back to 0xF189 / 0xF191 when 0xF101 is not supported', () async {
      sim.ecu.dids.remove(0xF101);
      final svk = await SvkReader(c).read();
      expect(svk.hasSvk, isFalse);
      expect(svk.svkError, contains('requestOutOfRange'));
      expect(svk.swVersionText, '8HP-SW-0451');
      expect(svk.hwNumberText, 'HW-0817-C');
    });
  });
}
