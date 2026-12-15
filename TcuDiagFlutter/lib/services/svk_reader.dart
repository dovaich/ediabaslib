import 'dart:typed_data';

import '../core/hex.dart';
import '../uds/uds_client.dart';
import '../uds/uds_response.dart';

/// BMW SVK process classes ("Prozessklasse"), values from
/// PsdzClientLibrary `BMW/Authoring/Vehicle/SvkProzessklasse.cs`.
enum ProcessClass {
  hwel(1, 'HWEL'),
  hwap(2, 'HWAP'),
  hwfr(3, 'HWFR'),
  gwtb(4, 'GWTB'),
  cafd(5, 'CAFD'),
  btld(6, 'BTLD'),
  flsl(7, 'FLSL'),
  swfl(8, 'SWFL'),
  swff(9, 'SWFF'),
  swpf(10, 'SWPF'),
  onps(11, 'ONPS'),
  ibad(12, 'IBAD'),
  swfk(13, 'SWFK'),
  fafp(15, 'FAFP'),
  fcfa(16, 'FCFA'),
  tlrt(26, 'TLRT'),
  tprg(27, 'TPRG'),
  blup(28, 'BLUP'),
  flup(29, 'FLUP'),
  entd(160, 'ENTD'),
  navd(161, 'NAVD'),
  fcfn(162, 'FCFN'),
  swup(192, 'SWUP'),
  swip(193, 'SWIP');

  const ProcessClass(this.code, this.label);
  final int code;
  final String label;

  static ProcessClass? fromCode(int code) {
    for (final p in values) {
      if (p.code == code) return p;
    }
    return null;
  }

  static ProcessClass? fromLabel(String label) {
    final l = label.toUpperCase();
    for (final p in values) {
      if (p.label == l) return p;
    }
    return null;
  }
}

/// One SGBM identifier: process class, 32-bit id, main.sub.patch version.
class SgbmId {
  const SgbmId({
    required this.processClass,
    required this.id,
    this.main,
    this.sub,
    this.patch,
  });

  final ProcessClass processClass;
  final int id;
  final int? main;
  final int? sub;
  final int? patch;

  bool get hasVersion => main != null && sub != null && patch != null;

  /// `SWFL_00005678`
  String get shortId => '${processClass.label}_${Hex.word(id, 8)}';

  /// `001.002.003`, or empty when unknown.
  String get version => hasVersion
      ? '${_d3(main!)}.${_d3(sub!)}.${_d3(patch!)}'
      : '';

  /// PSdZ decimal notation `SWFL_00005678_001_002_003`.
  String get full => hasVersion
      ? '${shortId}_${_d3(main!)}_${_d3(sub!)}_${_d3(patch!)}'
      : shortId;

  static String _d3(int v) => v.toString().padLeft(3, '0');

  bool sameId(SgbmId o) => processClass == o.processClass && id == o.id;

  bool sameVersion(SgbmId o) =>
      hasVersion && o.hasVersion && main == o.main && sub == o.sub && patch == o.patch;

  /// Parses `SWFL_00005678_001_002_003` (decimal, PSdZ), the hex variant
  /// `SWFL-00005678-01-02-03` and the short form `SWFL_00005678`.
  /// Mirrors PsdzClient `SgbmIdParser`.
  static SgbmId? tryParse(String text) {
    final m = RegExp(
      r'^(\w{4})[_\-]([0-9a-fA-F]{8})(?:[_\-]([0-9]{1,3})[_\-.]([0-9]{1,3})[_\-.]([0-9]{1,3}))?$',
    ).firstMatch(text.trim());
    if (m == null) return null;
    final pc = ProcessClass.fromLabel(m.group(1)!);
    if (pc == null) return null;
    return SgbmId(
      processClass: pc,
      id: int.parse(m.group(2)!, radix: 16),
      main: m.group(3) == null ? null : int.parse(m.group(3)!),
      sub: m.group(4) == null ? null : int.parse(m.group(4)!),
      patch: m.group(5) == null ? null : int.parse(m.group(5)!),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SgbmId &&
      other.processClass == processClass &&
      other.id == id &&
      other.main == main &&
      other.sub == sub &&
      other.patch == patch;

  @override
  int get hashCode => Object.hash(processClass, id, main, sub, patch);

  @override
  String toString() => full;
}

/// Parsed SVK_IST (DID 0xF101) plus fallback identification.
class SvkInfo {
  const SvkInfo({
    required this.entries,
    this.svkVersion,
    this.programmingDependenciesChecked,
    this.headerExtra = const [],
    this.vin,
    this.swVersionText,
    this.hwNumberText,
    this.raw,
    this.svkError,
  });

  final List<SgbmId> entries;
  final int? svkVersion;

  /// Byte 1 of the SVK: 0x01 = programming dependencies fulfilled.
  final int? programmingDependenciesChecked;

  /// Bytes between the 4-byte header and the entry list (programming
  /// date / fingerprint on most ECUs), kept verbatim for display.
  final List<int> headerExtra;
  final String? vin;

  /// Fallbacks (0xF189 / 0xF191) when the SVK cannot be read.
  final String? swVersionText;
  final String? hwNumberText;
  final Uint8List? raw;
  final String? svkError;

  bool get hasSvk => entries.isNotEmpty;

  List<SgbmId> of(ProcessClass pc) =>
      entries.where((e) => e.processClass == pc).toList();

  SgbmId? get hwel => _first(ProcessClass.hwel);
  SgbmId? get btld => _first(ProcessClass.btld);

  /// First (primary) SWFL. TCUs may carry several; see [swfls].
  SgbmId? get swfl => _first(ProcessClass.swfl);
  List<SgbmId> get swfls => of(ProcessClass.swfl);
  List<SgbmId> get hwels => of(ProcessClass.hwel);

  SgbmId? _first(ProcessClass pc) {
    for (final e in entries) {
      if (e.processClass == pc) return e;
    }
    return null;
  }

  /// Parses the data record of 0xF101 (bytes after `62 F1 01`).
  ///
  /// Layout: `[0] SVK version, [1] programming-dependencies flag,
  /// [2..3] number of entries N`, header data, then N entries of 8 bytes
  /// `processClass(1) id(4) main(1) sub(1) patch(1)`.
  ///
  /// The length of the header data differs between ECU generations, so the
  /// entry table is located at the end of the record first, then directly
  /// after the 4-byte or 7-byte header. A candidate is accepted only if
  /// every entry has a known process class; otherwise [FormatException].
  static SvkInfo parseSvk(Uint8List data, {String? vin}) {
    if (data.length < 4) {
      throw const FormatException('SVK record shorter than 4 bytes');
    }
    final n = Hex.u16(data, 2);
    if (n == 0 || n > 64) {
      throw FormatException('Implausible SVK entry count $n');
    }
    final tableLen = n * 8;
    final candidates = <int>{data.length - tableLen, 4, 7};
    for (final start in candidates) {
      if (start < 4 || start + tableLen > data.length) continue;
      final entries = <SgbmId>[];
      var ok = true;
      for (var i = 0; i < n; i++) {
        final o = start + i * 8;
        final pc = ProcessClass.fromCode(data[o]);
        if (pc == null) {
          ok = false;
          break;
        }
        entries.add(SgbmId(
          processClass: pc,
          id: Hex.u32(data, o + 1),
          main: data[o + 5],
          sub: data[o + 6],
          patch: data[o + 7],
        ));
      }
      if (ok) {
        return SvkInfo(
          entries: entries,
          svkVersion: data[0],
          programmingDependenciesChecked: data[1],
          headerExtra: data.sublist(4, start),
          vin: vin,
          raw: data,
        );
      }
    }
    throw FormatException(
        'SVK entry table not found (N=$n, ${data.length} bytes): ${Hex.encode(data)}');
  }
}

/// Reads VIN, SVK_IST and the fallback identification DIDs.
class SvkReader {
  SvkReader(this.client);

  final UdsClient client;

  static const int didSvkIst = 0xF101;
  static const int didVin = 0xF190;
  static const int didSwVersion = 0xF189;
  static const int didHwNumber = 0xF191;

  static String _ascii(Uint8List b) =>
      String.fromCharCodes(b.where((c) => c >= 0x20 && c < 0x7F)).trim();

  Future<String?> _readText(int did) async {
    try {
      return _ascii(await client.readDataByIdentifier(did));
    } on UdsException {
      return null;
    }
  }

  Future<SvkInfo> read() async {
    final vin = await _readText(didVin);
    try {
      final data = await client.readDataByIdentifier(didSvkIst);
      final svk = SvkInfo.parseSvk(data, vin: vin);
      return svk;
    } on Exception catch (e) {
      // SVK not available or not parseable: keep fallbacks, no entries.
      return SvkInfo(
        entries: const [],
        vin: vin,
        swVersionText: await _readText(didSwVersion),
        hwNumberText: await _readText(didHwNumber),
        svkError: e is UdsException ? e.message : e.toString(),
      );
    }
  }
}
