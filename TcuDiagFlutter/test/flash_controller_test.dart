import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tcu_diag/services/crc32.dart';
import 'package:tcu_diag/services/flash_descriptor.dart';
import 'package:tcu_diag/state/diag_controller.dart';
import 'package:tcu_diag/state/flash_controller.dart';
import 'package:tcu_diag/state/settings_controller.dart';
import 'package:tcu_diag/transport/frame_logger.dart';

import '../tool/tcu_simulator.dart';

void main() {
  test('connect → auto scan → auto select → safety lock → 2-step flash', () async {
    final sim = TcuSimulator();
    await sim.start();
    addTearDown(sim.stop);
    final root = await Directory.systemTemp.createTemp('EGS_Files');
    addTearDown(() => root.delete(recursive: true));

    Future<void> put(String rel, int seed) async {
      final f = File(p.join(root.path, rel));
      await f.parent.create(recursive: true);
      final data = List.generate(2500, (i) => (i * 13 + seed) & 0xFF);
      await f.writeAsBytes(data);
      await File('${f.path}.crc32').writeAsString(Crc32.format(Crc32.of(data)));
    }

    await put('patched/swfl_00003c4d_005_012_002.bin', 1);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsController(prefs);
    await settings.updateConnection(
        settings.connection.copyWith(host: '127.0.0.1', port: sim.hsfzPort));
    final diag = DiagController(settings: settings, logger: FrameLogger())
      ..keyPromptHandler = (seed) async => [for (final b in seed) b ^ 0xA5];
    final fc = FlashController(prefs: prefs, diag: diag, settings: settings);
    await fc.setFolder(root.path);

    await diag.connect();
    // auto-trigger on connect
    for (var i = 0; i < 50 && fc.match == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    while (fc.scanning) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(fc.svk!.swfl!.full, 'SWFL_00003C4D_005_012_002');
    expect(fc.batteryVoltage, closeTo(12.7, 1e-9));
    expect(fc.match!.matchedPatchedFile, isNotNull);
    expect(fc.canStart, isFalse);
    expect(fc.lockReasons,
        contains('Missing SWFL_00003C4D (original 005.012.002) in repository folder'));

    await put('original/swfl_00003c4d_005_012_002.bin', 2);
    await fc.scanEcuAndRepository();
    expect(fc.match!.isCompatible, isTrue);
    expect(fc.lockReasons, [contains('No flash memory map'), contains('No flash memory map')]);

    await fc.setProfile(const FlashDescriptor(segments: [FlashSegment(address: 0x00100000)]));
    expect(fc.lockReasons, isEmpty);
    expect(fc.canStart, isTrue);

    sim.ecu.dids[0xF442] = [0x2F, 0xA8]; // 12.200 V
    await fc.scanEcuAndRepository();
    expect(fc.canStart, isFalse);
    expect(fc.lockReasons, [contains('12.20 V < 12.3 V')]);

    sim.ecu.dids[0xF442] = [0x31, 0x9C];
    await fc.scanEcuAndRepository();
    expect(fc.canStart, isTrue);
    // shorten the post-service wait for the test via the 2-step default run
    await fc.startFlash();
    expect(fc.lastResult, 'Flash completed', reason: fc.log.map((l) => l.text).join('\n'));
    expect(sim.ecu.completedDownloads, 2);
    await diag.disconnect();
  }, timeout: const Timeout(Duration(seconds: 60)));
}
