import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tcu_diag/services/crc32.dart';
import 'package:tcu_diag/services/firmware_matcher.dart';
import 'package:tcu_diag/services/svk_reader.dart';

import '../tool/tcu_simulator.dart';

Uint8List payload(int seed, [int len = 4096]) =>
    Uint8List.fromList(List.generate(len, (i) => (i * 31 + seed) & 0xFF));

void main() {
  final ecu = SvkInfo.parseSvk(Uint8List.fromList(SimulatedTcu.svkIst));
  late Directory root;

  Future<File> put(String rel, List<int> data, {bool crc = true, int? wrongCrc}) async {
    final f = File(p.join(root.path, rel));
    await f.parent.create(recursive: true);
    await f.writeAsBytes(data);
    if (crc) {
      await File('${f.path}.crc32').writeAsString(Crc32.format(wrongCrc ?? Crc32.of(data)));
    }
    return f;
  }

  setUp(() async => root = await Directory.systemTemp.createTemp('egs_files'));
  tearDown(() => root.delete(recursive: true));

  test('CRC32 matches the standard check value', () {
    expect(Crc32.of('123456789'.codeUnits), 0xCBF43926);
  });

  test('file name parsing', () {
    final ids = FirmwareMatcher.idsFromName('hwel_00001a2b_swfl_00003c4d_005_012_002_patched.bin');
    expect(ids.map((e) => e.full), ['HWEL_00001A2B', 'SWFL_00003C4D_005_012_002']);
    expect(FirmwareMatcher.idsFromName('swfl_00003c4d.bin_005_012_002').single.full,
        'SWFL_00003C4D_005_012_002');
    expect(FirmwareMatcher.isFirmwareName('swfl_00003c4d.bin_005_012_002'), isTrue);
    expect(FirmwareMatcher.isFirmwareName('x.swe'), isTrue);
    expect(FirmwareMatcher.isFirmwareName('x.bin.crc32'), isFalse);
    expect(FirmwareMatcher.kindFromPath('patched/swfl_00003c4d.bin'), FirmwareKind.patched);
    expect(FirmwareMatcher.kindFromPath('original/swfl_00003c4d.bin'), FirmwareKind.original);
    expect(FirmwareMatcher.kindFromPath('swfl_00003c4d_orig_patch.bin'), FirmwareKind.unknown);
  });

  test('exact match selects service and original file', () async {
    await put('original/swfl_00003c4d_005_012_002.bin', payload(1));
    await put('patched/hwel_00001a2b_swfl_00003c4d_005_012_002.bin', payload(2));
    await put('original/swfl_00009999_001_000_000.bin', payload(3)); // other ECU
    final files = await FirmwareMatcher.scan(root.path);
    final m = matchFirmware(ecu, files);
    expect(m.isCompatible, isTrue, reason: m.reasons.join('; '));
    expect(m.matchedOriginalFile!.relativePath, 'original/swfl_00003c4d_005_012_002.bin');
    expect(m.matchedPatchedFile!.hwel!.shortId, 'HWEL_00001A2B');
    expect(m.matchedOriginalFile!.crcStatus, CrcStatus.verified);
    expect(m.reasons, isEmpty);
  });

  test('missing original is reported with the exact SWFL id', () async {
    await put('patched/swfl_00003c4d_005_012_002.bin', payload(2));
    final m = matchFirmware(ecu, await FirmwareMatcher.scan(root.path));
    expect(m.isCompatible, isFalse);
    expect(m.isCompatibleFor(FlashMode.serviceOnly), isTrue);
    expect(m.reasons, ['Missing SWFL_00003C4D (original 005.012.002) in repository folder']);
    expect(m.reasonsFor(FlashMode.serviceOnly), isEmpty);
  });

  test('mismatches are blocked', () async {
    await put('original/swfl_00003c4d_005_012_001.bin', payload(1)); // wrong version
    await put('patched/hwel_0000ffff_swfl_00003c4d_005_012_002.bin', payload(2)); // wrong HWEL
    await put('patched/btld_00000001_swfl_00003c4d.bin', payload(3)); // wrong BTLD
    final files = await FirmwareMatcher.scan(root.path);
    final m = matchFirmware(ecu, files);
    expect(m.isCompatible, isFalse);
    expect(m.matchedOriginalFile, isNull);
    expect(m.matchedPatchedFile, isNull);
    final why = m.rejected.values.join(' | ');
    expect(why, contains('original version 005.012.001 ≠ ECU 005.012.002'));
    expect(why, contains('HWEL mismatch'));
    expect(why, contains('BTLD mismatch'));
    expect(m.reasons, contains('Missing service file for SWFL_00003C4D in repository folder'));
  });

  test('corrupted, blank and ambiguous files are not selected', () async {
    await put('original/swfl_00003c4d_005_012_002.bin', payload(1), wrongCrc: 0x12345678);
    await put('patched/swfl_00003c4d_005_012_002_a.bin', payload(2));
    await put('patched/swfl_00003c4d_005_012_002_b.bin', payload(4));
    await put('patched/swfl_00003c4d_blank.bin', List.filled(512, 0xFF));
    final m = matchFirmware(ecu, await FirmwareMatcher.scan(root.path));
    expect(m.matchedOriginalFile, isNull);
    expect(m.matchedPatchedFile, isNull);
    final why = m.rejected.values.join(' | ');
    expect(why, contains('≠ reference 12345678'));
    expect(why, contains('blank'));
    expect(m.reasons.join(), contains('Ambiguous service'));
  });

  test('no SVK means no match', () {
    final m = matchFirmware(const SvkInfo(entries: [], svkError: 'NRC 0x31'), const []);
    expect(m.isCompatible, isFalse);
    expect(m.reasons.single, contains('SVK_IST (0xF101) not available'));
  });
}
