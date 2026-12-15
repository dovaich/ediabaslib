import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../core/hex.dart';
import '../uds/security/security_key_algorithm.dart';
import '../uds/uds_client.dart';
import '../uds/uds_constants.dart';
import '../uds/uds_response.dart';
import 'crc32.dart';
import 'firmware_matcher.dart';
import 'flash_descriptor.dart';

typedef FlashLog = void Function(String message, {bool error});

class FlashProgress {
  const FlashProgress({
    required this.step,
    required this.totalSteps,
    required this.phase,
    this.bytesDone = 0,
    this.bytesTotal = 0,
  });

  final int step;
  final int totalSteps;
  final String phase;
  final int bytesDone;
  final int bytesTotal;

  double? get fraction => bytesTotal == 0 ? null : bytesDone / bytesTotal;
}

class FlashException implements Exception {
  FlashException(this.message, {this.ecuMayBeInBootloader = false});
  final String message;

  /// True once erase has started: the ECU has no valid application until a
  /// complete file has been programmed (normally the original).
  final bool ecuMayBeInBootloader;
  @override
  String toString() => message;
}

/// Executes the ISO 14229 programming sequence:
///
/// ```
/// 10 03 → [85 02, 28 03 01] → 10 02 → 27 level/level+1 → [2E fingerprint]
/// per segment: 31 01 erase(ALFID addr size) → 34 → 36… → 37
/// 31 01 checkMemory → 31 01 checkProgrammingDependencies
/// ```
/// 2-step mode: service file, verify, ECU reset, wait, original file,
/// verify, final 11 02.
class FlashEngine {
  FlashEngine({
    required this.client,
    required this.algorithmFor,
    required this.readBatteryVoltage,
    required this.log,
    this.onProgress,
    this.minVoltage = 12.3,
    this.resetBetweenSteps = true,
    this.serviceRunTime = const Duration(seconds: 10),
    this.programmingSessionDelay = const Duration(milliseconds: 500),
  });

  final UdsClient client;
  final SecurityKeyAlgorithm Function(int level) algorithmFor;
  final Future<double?> Function() readBatteryVoltage;
  final FlashLog log;
  final void Function(FlashProgress)? onProgress;
  final double minVoltage;

  /// Reset and wait after the service file so it can run before the
  /// original is restored.
  final bool resetBetweenSteps;
  final Duration serviceRunTime;
  final Duration programmingSessionDelay;

  bool _cancelRequested = false;
  bool _erased = false;

  /// Takes effect between blocks before erase of the next segment; once a
  /// segment is erased the transfer is finished to avoid a half-written block.
  void cancel() => _cancelRequested = true;

  Future<void> run({
    required FlashMode mode,
    FirmwareFile? service,
    FirmwareFile? original,
    required FlashDescriptor Function(FirmwareFile) descriptorFor,
  }) async {
    _cancelRequested = false;
    _erased = false;
    final plan = <FirmwareFile>[
      if (mode != FlashMode.originalOnly) service ?? (throw FlashException('No service file selected')),
      if (mode != FlashMode.serviceOnly) original ?? (throw FlashException('No original file selected')),
    ];
    for (final f in plan) {
      if (!descriptorFor(f).canFlash) {
        throw FlashException('No flash memory map for ${f.name} '
            '(add ${f.name}.flash.json or set the flash profile)');
      }
    }

    try {
      for (var i = 0; i < plan.length; i++) {
        final f = plan[i];
        final d = descriptorFor(f);
        final step = i + 1;
        log('━━ Step $step/${plan.length}: ${f.relativePath}');
        if (i > 0 && resetBetweenSteps) {
          _progress(step, plan.length, 'ECU reset after service file');
          log('ECUReset 0x01 (hard reset) to start the service file');
          await client.ecuReset(ResetType.hardReset);
          log('Waiting ${serviceRunTime.inSeconds}s');
          await Future<void>.delayed(serviceRunTime);
        }
        await _checkVoltage(step, plan.length);
        if (i == 0 || resetBetweenSteps) {
          await _enterProgramming(d, step, plan.length);
        }
        await _flashFile(f, d, step, plan.length);
        await _verify(d, step, plan.length);
      }
      _progress(plan.length, plan.length, 'ECU reset');
      log('ECUReset 0x02 (key off/on)');
      await client.ecuReset(ResetType.keyOffOnReset);
      log('✔ Flash sequence completed');
      _progress(plan.length, plan.length, 'Done');
    } on FlashException {
      rethrow;
    } catch (e) {
      throw FlashException('$e', ecuMayBeInBootloader: _erased);
    }
  }

  void _progress(int step, int total, String phase, [int done = 0, int all = 0]) =>
      onProgress?.call(FlashProgress(
          step: step, totalSteps: total, phase: phase, bytesDone: done, bytesTotal: all));

  Future<void> _checkVoltage(int step, int total) async {
    _progress(step, total, 'Checking battery voltage');
    final v = await readBatteryVoltage();
    if (v == null) {
      throw FlashException('Battery voltage not readable – flash blocked',
          ecuMayBeInBootloader: _erased);
    }
    log('Battery ${v.toStringAsFixed(2)} V');
    if (v < minVoltage) {
      throw FlashException(
          'Battery ${v.toStringAsFixed(2)} V < ${minVoltage.toStringAsFixed(1)} V – connect a charger',
          ecuMayBeInBootloader: _erased);
    }
  }

  Future<void> _optional(String what, Future<void> Function() fn) async {
    try {
      await fn();
    } on UdsException catch (e) {
      log('$what not accepted (${e.message}), continuing');
    }
  }

  Future<void> _enterProgramming(FlashDescriptor d, int step, int total) async {
    _progress(step, total, 'Entering programming session');
    // A TCU left in its bootloader after an interrupted flash may only
    // accept the programming session, so the extended session is optional.
    await _optional('Extended session', () async {
      await client.diagnosticSessionControl(DiagSession.extended);
      log('DiagnosticSessionControl 0x03 (extended)');
    });
    if (d.disableDtcAndComm) {
      await _optional('ControlDTCSetting off', () async {
        await client.controlDtcSetting(0x02);
        log('ControlDTCSetting 0x02 (off)');
      });
      await _optional('CommunicationControl', () async {
        await client.communicationControl(0x03, 0x01);
        log('CommunicationControl 0x03 0x01');
      });
    }
    log('DiagnosticSessionControl 0x02 (programming)');
    await client.diagnosticSessionControl(DiagSession.programming);
    await Future<void>.delayed(programmingSessionDelay);

    _progress(step, total, 'Security access');
    log('SecurityAccess level 0x${Hex.word(d.securityLevel, 2)}');
    await client.unlock(d.securityLevel, algorithmFor(d.securityLevel));

    final fp = d.fingerprintDid;
    if (fp != null && d.fingerprintData.isNotEmpty) {
      log('Write fingerprint 0x${Hex.word(fp)} = ${Hex.encode(d.fingerprintData)}');
      await client.writeDataByIdentifier(fp, d.fingerprintData);
    }
  }

  static void _expectOk(String what, Uint8List status) {
    if (status.isNotEmpty && status[0] != 0x00) {
      throw FlashException('$what failed, routine status ${Hex.encode(status)}',
          ecuMayBeInBootloader: true);
    }
  }

  Future<void> _flashFile(FirmwareFile f, FlashDescriptor d, int step, int total) async {
    final data = await File(f.path).readAsBytes();
    final crc = Crc32.of(data);
    if (crc != f.crc32 || data.length != f.size) {
      throw FlashException('${f.name} changed since the scan '
          '(CRC32 ${Crc32.format(crc)} ≠ ${f.crcText}) – rescan', ecuMayBeInBootloader: _erased);
    }
    final total2 = d.segments.fold<int>(0, (a, s) => a + s.resolvedLength(data.length));
    var done = 0;

    for (final seg in d.segments) {
      if (_cancelRequested) {
        throw FlashException('Cancelled before erasing 0x${Hex.word(seg.address, 8)}',
            ecuMayBeInBootloader: _erased);
      }
      final len = seg.resolvedLength(data.length);
      final addr = UdsClient.bigEndian(seg.address, d.addressBytes);
      final size = UdsClient.bigEndian(len, d.sizeBytes);

      _progress(step, total, 'Erasing 0x${Hex.word(seg.address, 8)}', done, total2);
      log('Erase 0x${Hex.word(seg.address, 8)} +0x${len.toRadixString(16).toUpperCase()} '
          '(routine 0x${Hex.word(d.eraseRoutine)})');
      _erased = true;
      final eraseStatus = await client.routineControl(
          RoutineControlType.start, d.eraseRoutine, [d.alfid, ...addr, ...size]);
      _expectOk('Erase', eraseStatus);

      final maxBlock = await client.requestDownload(
        dataFormatIdentifier: d.dataFormatIdentifier,
        addressBytes: d.addressBytes,
        sizeBytes: d.sizeBytes,
        address: seg.address,
        size: len,
      );
      final chunk = math.max(1, maxBlock - 2);
      log('RequestDownload accepted, block payload $chunk bytes');

      var counter = 1;
      final end = seg.fileOffset + len;
      for (var o = seg.fileOffset; o < end; o += chunk) {
        final block = Uint8List.sublistView(data, o, math.min(o + chunk, end));
        await client.transferData(counter, block);
        counter = (counter + 1) & 0xFF;
        done += block.length;
        _progress(step, total, 'Transferring', done, total2);
      }
      await client.requestTransferExit();
      log('RequestTransferExit – segment done');
    }
  }

  Future<void> _verify(FlashDescriptor d, int step, int total) async {
    _progress(step, total, 'Verifying');
    log('Check memory (routine 0x${Hex.word(d.checkMemoryRoutine)})');
    _expectOk('Check memory',
        await client.routineControl(RoutineControlType.start, d.checkMemoryRoutine, d.checkMemoryOption));
    log('Check programming dependencies (routine 0x${Hex.word(d.dependencyRoutine)})');
    _expectOk('Programming dependencies',
        await client.routineControl(RoutineControlType.start, d.dependencyRoutine));
    log('Verified');
  }
}
