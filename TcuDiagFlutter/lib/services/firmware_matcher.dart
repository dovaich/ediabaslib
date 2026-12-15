import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'crc32.dart';
import 'flash_descriptor.dart';
import 'svk_reader.dart';

enum FirmwareKind { patched, original, unknown }

enum CrcStatus { verified, mismatch, noReference }

/// What the automatic sequence will do.
enum FlashMode {
  serviceThenOriginal('Service file → original (2-step)'),
  serviceOnly('Service file only'),
  originalOnly('Restore original only');

  const FlashMode(this.label);
  final String label;
}

/// One firmware file found in the repository folder.
class FirmwareFile {
  FirmwareFile({
    required this.path,
    required this.relativePath,
    required this.size,
    required this.kind,
    required this.ids,
    required this.crc32,
    required this.crcStatus,
    this.expectedCrc,
    this.integrityError,
    this.descriptor,
    this.descriptorError,
  });

  final String path;
  final String relativePath;
  final int size;
  final FirmwareKind kind;

  /// SGBM IDs encoded in the file name (swfl_…, hwel_…, btld_…).
  final List<SgbmId> ids;
  final int crc32;
  final CrcStatus crcStatus;
  final int? expectedCrc;

  /// Null when the file passed the integrity checks.
  final String? integrityError;

  /// From `<file>.flash.json`, if present.
  final FlashDescriptor? descriptor;
  final String? descriptorError;

  String get name => p.basename(path);

  SgbmId? id(ProcessClass pc) {
    for (final i in ids) {
      if (i.processClass == pc) return i;
    }
    return null;
  }

  SgbmId? get swfl => id(ProcessClass.swfl);
  SgbmId? get hwel => id(ProcessClass.hwel);
  SgbmId? get btld => id(ProcessClass.btld);

  bool get intact =>
      integrityError == null && crcStatus != CrcStatus.mismatch && descriptorError == null;

  String get crcText => Crc32.format(crc32);
}

/// Outcome of [matchFirmware].
class MatchResult {
  const MatchResult({
    required this.target,
    this.matchedPatchedFile,
    this.matchedOriginalFile,
    this.reasons = const [],
    this.warnings = const [],
    this.rejected = const {},
  });

  /// The ECU SWFL the files must belong to.
  final SgbmId? target;
  final FirmwareFile? matchedPatchedFile;
  final FirmwareFile? matchedOriginalFile;

  /// Blocking problems (each names the missing / conflicting item).
  final List<String> reasons;
  final List<String> warnings;

  /// Files considered and why each one was not selected.
  final Map<FirmwareFile, String> rejected;

  /// Both files of the 2-step sequence found and verified.
  bool get isCompatible => matchedPatchedFile != null && matchedOriginalFile != null;

  bool isCompatibleFor(FlashMode mode) => switch (mode) {
        FlashMode.serviceThenOriginal => isCompatible,
        FlashMode.serviceOnly => matchedPatchedFile != null,
        FlashMode.originalOnly => matchedOriginalFile != null,
      };

  /// Blocking reasons relevant for [mode].
  List<String> reasonsFor(FlashMode mode) => reasons.where((r) {
        final service = r.contains('service');
        final original = r.contains('original');
        return switch (mode) {
          FlashMode.serviceThenOriginal => true,
          FlashMode.serviceOnly => !original || service,
          FlashMode.originalOnly => !service || original,
        };
      }).toList();
}

/// Scans the repository folder and matches files against the ECU SVK.
class FirmwareMatcher {
  FirmwareMatcher._();

  static const extensions = {'.bin', '.swfl', '.swe'};

  static final _psdzBin = RegExp(r'\.bin_\d{3}_\d{3}_\d{3}$', caseSensitive: false);

  static bool isFirmwareName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.flash.json') || lower.endsWith('.crc32') || lower.endsWith('.sfv')) {
      return false;
    }
    return extensions.contains(p.extension(lower)) || _psdzBin.hasMatch(lower);
  }

  static final _idPattern = RegExp(
    r'(?<![0-9a-z])(hwel|hwap|btld|swfl|swfk|cafd|flsl|swff|swpf|ibad)[_\-]?([0-9a-f]{8})(?![0-9a-f])'
    r'(?:(?:\.bin)?[_\-.](\d{1,3})[_\-.](\d{1,3})[_\-.](\d{1,3})(?!\d))?',
    caseSensitive: false,
  );

  /// Extracts SGBM IDs from a file name such as
  /// `swfl_00005678_001_002_003_patched.bin` or `swfl_00005678.bin_001_002_003`.
  static List<SgbmId> idsFromName(String name) {
    final out = <SgbmId>[];
    for (final m in _idPattern.allMatches(name)) {
      final pc = ProcessClass.fromLabel(m.group(1)!);
      if (pc == null) continue;
      out.add(SgbmId(
        processClass: pc,
        id: int.parse(m.group(2)!, radix: 16),
        main: m.group(3) == null ? null : int.parse(m.group(3)!),
        sub: m.group(4) == null ? null : int.parse(m.group(4)!),
        patch: m.group(5) == null ? null : int.parse(m.group(5)!),
      ));
    }
    return out;
  }

  static const _patchTokens = {'patched', 'patch', 'service', 'mod', 'modified'};
  static const _origTokens = {'original', 'orig', 'stock', 'backup'};

  /// Classifies by folder and file name tokens (`patched/`, `_orig`, …).
  static FirmwareKind kindFromPath(String relativePath) {
    final tokens = relativePath.toLowerCase().split(RegExp(r'[^a-z0-9]+')).toSet();
    final patched = tokens.any(_patchTokens.contains);
    final original = tokens.any(_origTokens.contains);
    if (patched == original) return FirmwareKind.unknown;
    return patched ? FirmwareKind.patched : FirmwareKind.original;
  }

  /// Content checks: not empty, not blank (all 0x00 / all 0xFF), optional
  /// header magic from the descriptor.
  static String? checkContent(Uint8List data, FlashDescriptor? d) {
    if (data.isEmpty) return 'file is empty';
    final first = data[0];
    if ((first == 0x00 || first == 0xFF) && data.every((b) => b == first)) {
      return 'file is blank (all 0x${first.toRadixString(16).padLeft(2, '0').toUpperCase()})';
    }
    if (d != null && d.headerMagic.isNotEmpty) {
      final end = d.headerOffset + d.headerMagic.length;
      if (end > data.length) return 'file shorter than header';
      for (var i = 0; i < d.headerMagic.length; i++) {
        if (data[d.headerOffset + i] != d.headerMagic[i]) {
          return 'header magic mismatch at offset ${d.headerOffset}';
        }
      }
    }
    if (d != null) {
      for (final s in d.segments) {
        if (s.fileOffset + s.resolvedLength(data.length) > data.length || s.resolvedLength(data.length) <= 0) {
          return 'descriptor segment at 0x${s.address.toRadixString(16)} exceeds file size';
        }
      }
    }
    return null;
  }

  /// Reference CRC from `<file>.crc32` (8 hex digits) or an `.sfv` file in
  /// the same folder (`name CRC` per line).
  static Future<int?> referenceCrc(File f) async {
    final side = File('${f.path}.crc32');
    if (await side.exists()) {
      final m = RegExp(r'[0-9a-fA-F]{8}').firstMatch(await side.readAsString());
      if (m != null) return int.parse(m.group(0)!, radix: 16);
    }
    final dir = f.parent;
    final name = p.basename(f.path).toLowerCase();
    await for (final e in dir.list(followLinks: false)) {
      if (e is! File || !e.path.toLowerCase().endsWith('.sfv')) continue;
      for (final line in await e.readAsLines()) {
        final t = line.trim();
        if (t.isEmpty || t.startsWith(';')) continue;
        final sp = t.lastIndexOf(RegExp(r'\s'));
        if (sp < 0) continue;
        if (t.substring(0, sp).trim().toLowerCase() == name) {
          return int.tryParse(t.substring(sp + 1), radix: 16);
        }
      }
    }
    return null;
  }

  /// Loads and checks one file.
  static Future<FirmwareFile> inspect(File f, String root) async {
    final rel = p.relative(f.path, from: root);
    FlashDescriptor? desc;
    String? descErr;
    final descFile = File('${f.path}.flash.json');
    if (await descFile.exists()) {
      try {
        desc = FlashDescriptor.parse(await descFile.readAsString());
      } catch (e) {
        descErr = 'invalid ${p.basename(descFile.path)}: $e';
      }
    }
    Uint8List data;
    try {
      data = await f.readAsBytes();
    } catch (e) {
      return FirmwareFile(
        path: f.path,
        relativePath: rel,
        size: 0,
        kind: kindFromPath(rel),
        ids: idsFromName(p.basename(f.path)),
        crc32: 0,
        crcStatus: CrcStatus.noReference,
        integrityError: 'unreadable: $e',
      );
    }
    final crc = Crc32.of(data);
    final ref = await referenceCrc(f);
    return FirmwareFile(
      path: f.path,
      relativePath: rel,
      size: data.length,
      kind: kindFromPath(rel),
      ids: idsFromName(p.basename(f.path)),
      crc32: crc,
      expectedCrc: ref,
      crcStatus: ref == null
          ? CrcStatus.noReference
          : (ref == crc ? CrcStatus.verified : CrcStatus.mismatch),
      integrityError: checkContent(data, desc),
      descriptor: desc,
      descriptorError: descErr,
    );
  }

  /// Recursively scans [root] (e.g. `EGS_Files/` with `original/` and
  /// `patched/` sub-folders).
  static Future<List<FirmwareFile>> scan(String root) async {
    final dir = Directory(root);
    if (!await dir.exists()) {
      throw FileSystemException('Folder does not exist', root);
    }
    final out = <FirmwareFile>[];
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is File && isFirmwareName(p.basename(e.path))) {
        out.add(await inspect(e, root));
      }
    }
    out.sort((a, b) => a.relativePath.compareTo(b.relativePath));
    return out;
  }
}

/// Selects the service (patched) and original file for the ECU's SWFL.
///
/// Rules (any violation excludes the file):
/// * integrity: readable, not blank, CRC equals the reference if one exists,
///   header magic matches if the descriptor defines one;
/// * file name must carry `swfl_<id>` equal to the ECU's primary SWFL;
/// * a `hwel_<id>` / `btld_<id>` in the name must equal the ECU's;
/// * original files must carry the exact SWFL version of the ECU;
/// * patched files must carry the same version if they carry one;
/// * exactly one candidate per kind, otherwise the match is ambiguous.
MatchResult matchFirmware(SvkInfo ecuSvk, List<FirmwareFile> repoFiles) {
  final target = ecuSvk.swfl;
  if (!ecuSvk.hasSvk || target == null) {
    return MatchResult(
      target: null,
      reasons: [
        'SVK_IST (0xF101) not available'
            '${ecuSvk.svkError == null ? '' : ': ${ecuSvk.svkError}'} '
            '– exact SWFL match impossible',
      ],
    );
  }

  final warnings = <String>[];
  if (ecuSvk.swfls.length > 1) {
    warnings.add('ECU reports ${ecuSvk.swfls.length} SWFL entries; '
        'matching primary ${target.full}');
  }
  final rejected = <FirmwareFile, String>{};
  final patched = <FirmwareFile>[];
  final original = <FirmwareFile>[];

  for (final f in repoFiles) {
    final swfl = f.swfl;
    if (f.integrityError != null) {
      rejected[f] = f.integrityError!;
      continue;
    }
    if (f.descriptorError != null) {
      rejected[f] = f.descriptorError!;
      continue;
    }
    if (f.crcStatus == CrcStatus.mismatch) {
      rejected[f] = 'CRC32 ${f.crcText} ≠ reference ${Crc32.format(f.expectedCrc!)}';
      continue;
    }
    if (swfl == null) {
      rejected[f] = 'no swfl_<id> in file name';
      continue;
    }
    if (!swfl.sameId(target)) {
      rejected[f] = 'different software (${swfl.shortId})';
      continue;
    }
    final hw = f.hwel;
    if (hw != null && !ecuSvk.hwels.any((e) => e.sameId(hw))) {
      rejected[f] = 'HWEL mismatch: file ${hw.shortId}, ECU '
          '${ecuSvk.hwels.map((e) => e.shortId).join('/')}';
      continue;
    }
    final bt = f.btld;
    if (bt != null && !(ecuSvk.btld?.sameId(bt) ?? false)) {
      rejected[f] = 'BTLD mismatch: file ${bt.shortId}, ECU ${ecuSvk.btld?.shortId ?? '-'}';
      continue;
    }
    switch (f.kind) {
      case FirmwareKind.unknown:
        rejected[f] = 'not tagged as original/ or patched/';
      case FirmwareKind.original:
        if (!swfl.hasVersion) {
          rejected[f] = 'original without version in file name (need ${target.full})';
        } else if (!swfl.sameVersion(target)) {
          rejected[f] = 'original version ${swfl.version} ≠ ECU ${target.version}';
        } else {
          original.add(f);
        }
      case FirmwareKind.patched:
        if (swfl.hasVersion && !swfl.sameVersion(target)) {
          rejected[f] = 'service file built for ${swfl.version}, ECU has ${target.version}';
        } else {
          if (!swfl.hasVersion) {
            warnings.add('${f.name}: no version in name, matched by SWFL id only');
          }
          patched.add(f);
        }
    }
  }

  for (final f in [...patched, ...original]) {
    if (f.crcStatus == CrcStatus.noReference) {
      warnings.add('${f.name}: no .crc32/.sfv reference, CRC32 ${f.crcText} not verified');
    }
  }

  final reasons = <String>[];
  FirmwareFile? pick(List<FirmwareFile> list, String what) {
    if (list.length == 1) return list.single;
    if (list.isEmpty) {
      reasons.add(what == 'original'
          ? 'Missing ${target.shortId} (original ${target.version}) in repository folder'
          : 'Missing service file for ${target.shortId} in repository folder');
    } else {
      reasons.add('Ambiguous $what: ${list.map((f) => f.relativePath).join(', ')} '
          '– keep exactly one');
      for (final f in list) {
        rejected[f] = 'ambiguous $what candidate';
      }
    }
    return null;
  }

  return MatchResult(
    target: target,
    matchedPatchedFile: pick(patched, 'service'),
    matchedOriginalFile: pick(original, 'original'),
    reasons: reasons,
    warnings: warnings,
    rejected: rejected,
  );
}
