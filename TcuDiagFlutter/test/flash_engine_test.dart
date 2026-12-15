import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tcu_diag/services/firmware_matcher.dart';
import 'package:tcu_diag/services/flash_descriptor.dart';
import 'package:tcu_diag/services/flash_engine.dart';
import 'package:tcu_diag/services/svk_reader.dart';
import 'package:tcu_diag/transport/frame_logger.dart';
import 'package:tcu_diag/transport/hsfz_transport.dart';
import 'package:tcu_diag/uds/security/security_key_algorithm.dart';
import 'package:tcu_diag/uds/uds_client.dart';

import '../tool/tcu_simulator.dart';

class XorA5 extends SecurityKeyAlgorithm {
  @override
  String get name => 'sim';
  @override
  List<int> computeKey(List<int> seed) => [for (final b in seed) b ^ 0xA5];
}

void main() {
  late TcuSimulator sim;
  late HsfzTransport t;
  late UdsClient c;
  late Directory root;
  final log = <String>[];

  const desc = FlashDescriptor(segments: [
    FlashSegment(address: 0x00080000, length: 3000),
    FlashSegment(address: 0x000A0000, fileOffset: 3000),
  ]);

  setUp(() async {
    sim = TcuSimulator();
    await sim.start();
    final logger = FrameLogger();
    t = HsfzTransport(logger: logger, host: '127.0.0.1', port: sim.hsfzPort);
    await t.connect();
    c = UdsClient(transport: t, logger: logger, targetAddress: 0x18);
    root = await Directory.systemTemp.createTemp('flash');
    log.clear();
  });
  tearDown(() async {
    await c.dispose();
    await t.disconnect();
    await sim.stop();
    await root.delete(recursive: true);
  });

  Future<FirmwareFile> file(String rel, int seed) async {
    final f = File(p.join(root.path, rel));
    await f.parent.create(recursive: true);
    await f.writeAsBytes(List.generate(5000, (i) => (i * 7 + seed) & 0xFF));
    return FirmwareMatcher.inspect(f, root.path);
  }

  FlashEngine engine(double? volts) => FlashEngine(
        client: c,
        algorithmFor: (_) => XorA5(),
        readBatteryVoltage: () async => volts,
        log: (m, {bool error = false}) => log.add(m),
        serviceRunTime: Duration.zero,
      );

  test('2-step: service file, verify, original, reset', () async {
    final svc = await file('patched/swfl_00003c4d_005_012_002.bin', 1);
    final orig = await file('original/swfl_00003c4d_005_012_002.bin', 2);
    final progress = <FlashProgress>[];
    final e = FlashEngine(
      client: c,
      algorithmFor: (_) => XorA5(),
      readBatteryVoltage: () async => 12.7,
      log: (m, {bool error = false}) => log.add(m),
      onProgress: progress.add,
      serviceRunTime: Duration.zero,
    );
    await e.run(
        mode: FlashMode.serviceThenOriginal, service: svc, original: orig,
        descriptorFor: (_) => desc);

    expect(sim.ecu.completedDownloads, 4);
    final origBytes = await File(orig.path).readAsBytes();
    expect(sim.ecu.flashed[0x00080000], origBytes.sublist(0, 3000));
    expect(sim.ecu.flashed[0x000A0000], origBytes.sublist(3000));
    expect(sim.ecu.session, 0x01); // final 11 02
    expect(log, contains('Verified'));
    expect(log.last, '✔ Flash sequence completed');
    expect(progress.last.phase, 'Done');
  });

  test('low battery blocks before anything is erased', () async {
    final orig = await file('original/swfl_00003c4d_005_012_002.bin', 2);
    await expectLater(
      engine(12.1).run(mode: FlashMode.originalOnly, original: orig, descriptorFor: (_) => desc),
      throwsA(isA<FlashException>()
          .having((e) => e.ecuMayBeInBootloader, 'bootloader', isFalse)
          .having((e) => e.message, 'message', contains('< 12.3 V'))),
    );
    expect(sim.ecu.completedDownloads, 0);
  });

  test('file modified after scan is refused before erase', () async {
    final orig = await file('original/swfl_00003c4d_005_012_002.bin', 2);
    await File(orig.path).writeAsBytes([1, 2, 3], mode: FileMode.append);
    await expectLater(
      engine(12.7).run(mode: FlashMode.originalOnly, original: orig, descriptorFor: (_) => desc),
      throwsA(isA<FlashException>()
          .having((e) => e.message, 'message', contains('changed since the scan'))
          .having((e) => e.ecuMayBeInBootloader, 'bootloader', isFalse)),
    );
  });

  test('missing memory map is refused', () async {
    final orig = await file('original/swfl_00003c4d_005_012_002.bin', 2);
    await expectLater(
      engine(12.7).run(
          mode: FlashMode.originalOnly, original: orig,
          descriptorFor: (_) => const FlashDescriptor()),
      throwsA(isA<FlashException>().having((e) => e.message, 'm', contains('No flash memory map'))),
    );
  });

  test('descriptor JSON round trip', () {
    final d = FlashDescriptor.parse(desc.copyWith(fingerprintDid: 0xF15A, fingerprintData: [1, 2]).encode());
    expect(d.segments.length, 2);
    expect(d.segments[1].fileOffset, 3000);
    expect(d.fingerprintDid, 0xF15A);
    expect(d.alfid, 0x44);
  });

  test('SVK read during flash workflow is unchanged', () async {
    final svk = await SvkReader(c).read();
    expect(svk.btld!.shortId, 'BTLD_00002B3C');
  });
}
