import 'dart:convert';

import '../core/hex.dart';

/// One contiguous memory region written with 0x34/0x36/0x37.
class FlashSegment {
  const FlashSegment({required this.address, this.fileOffset = 0, this.length = 0});

  final int address;
  final int fileOffset;

  /// 0 = up to the end of the file.
  final int length;

  int resolvedLength(int fileSize) => length == 0 ? fileSize - fileOffset : length;

  Map<String, Object> toJson() => {
        'address': '0x${Hex.word(address, 8)}',
        'fileOffset': fileOffset,
        'length': length,
      };

  factory FlashSegment.fromJson(Map<String, dynamic> j) => FlashSegment(
        address: _int(j['address'])!,
        fileOffset: _int(j['fileOffset']) ?? 0,
        length: _int(j['length']) ?? 0,
      );
}

int? _int(Object? v) {
  if (v == null) return null;
  if (v is num) return v.toInt();
  final s = v.toString().trim();
  if (s.isEmpty) return null;
  if (s.toLowerCase().startsWith('0x')) return int.tryParse(s.substring(2), radix: 16);
  return int.tryParse(s);
}

List<int> _bytes(Object? v) {
  if (v == null) return const [];
  return Hex.tryDecode(v.toString())?.toList() ?? const [];
}

/// How a firmware file is programmed: memory map, ISO 14229 routine IDs,
/// security level and optional header check.
///
/// Neither the file name nor the binary tells where in flash the data
/// belongs, so this must come from the ECU's flash description. It is read
/// from a sidecar `<file>.flash.json`; when absent, the global profile from
/// the Flash screen is used. A descriptor without segments cannot flash.
class FlashDescriptor {
  const FlashDescriptor({
    this.segments = const [],
    this.dataFormatIdentifier = 0x00,
    this.addressBytes = 4,
    this.sizeBytes = 4,
    this.securityLevel = 0x11,
    this.eraseRoutine = 0xFF00,
    this.checkMemoryRoutine = 0x0202,
    this.checkMemoryOption = const [],
    this.dependencyRoutine = 0xFF01,
    this.fingerprintDid,
    this.fingerprintData = const [],
    this.headerMagic = const [],
    this.headerOffset = 0,
    this.disableDtcAndComm = true,
  });

  final List<FlashSegment> segments;

  /// 0x34 dataFormatIdentifier (0x00 = uncompressed, unencrypted).
  final int dataFormatIdentifier;
  final int addressBytes;
  final int sizeBytes;

  /// Odd request-seed sub-function used in the programming session.
  final int securityLevel;

  /// ISO 14229-1 Annex F: 0xFF00 eraseMemory, 0xFF01 checkProgrammingDependencies.
  final int eraseRoutine;

  /// Integrity / signature check after download (0x0202 on most ECUs).
  final int checkMemoryRoutine;
  final List<int> checkMemoryOption;
  final int dependencyRoutine;

  /// Optional repair-shop fingerprint written before erase (e.g. 0xF15A).
  final int? fingerprintDid;
  final List<int> fingerprintData;

  /// Optional expected bytes at [headerOffset] of the file; when set the
  /// file is rejected if they differ.
  final List<int> headerMagic;
  final int headerOffset;

  /// Send 0x85 02 (DTC setting off) and 0x28 03 01 before programming.
  final bool disableDtcAndComm;

  bool get canFlash => segments.isNotEmpty;

  /// addressAndLengthFormatIdentifier.
  int get alfid => ((sizeBytes & 0x0F) << 4) | (addressBytes & 0x0F);

  FlashDescriptor copyWith({
    List<FlashSegment>? segments,
    int? dataFormatIdentifier,
    int? securityLevel,
    int? eraseRoutine,
    int? checkMemoryRoutine,
    List<int>? checkMemoryOption,
    int? dependencyRoutine,
    int? fingerprintDid,
    bool clearFingerprint = false,
    List<int>? fingerprintData,
    List<int>? headerMagic,
    int? headerOffset,
    bool? disableDtcAndComm,
  }) =>
      FlashDescriptor(
        segments: segments ?? this.segments,
        dataFormatIdentifier: dataFormatIdentifier ?? this.dataFormatIdentifier,
        addressBytes: addressBytes,
        sizeBytes: sizeBytes,
        securityLevel: securityLevel ?? this.securityLevel,
        eraseRoutine: eraseRoutine ?? this.eraseRoutine,
        checkMemoryRoutine: checkMemoryRoutine ?? this.checkMemoryRoutine,
        checkMemoryOption: checkMemoryOption ?? this.checkMemoryOption,
        dependencyRoutine: dependencyRoutine ?? this.dependencyRoutine,
        fingerprintDid: clearFingerprint ? null : (fingerprintDid ?? this.fingerprintDid),
        fingerprintData: fingerprintData ?? this.fingerprintData,
        headerMagic: headerMagic ?? this.headerMagic,
        headerOffset: headerOffset ?? this.headerOffset,
        disableDtcAndComm: disableDtcAndComm ?? this.disableDtcAndComm,
      );

  Map<String, Object?> toJson() => {
        'segments': segments.map((s) => s.toJson()).toList(),
        'dataFormatIdentifier': '0x${Hex.word(dataFormatIdentifier, 2)}',
        'addressBytes': addressBytes,
        'sizeBytes': sizeBytes,
        'securityLevel': '0x${Hex.word(securityLevel, 2)}',
        'eraseRoutine': '0x${Hex.word(eraseRoutine)}',
        'checkMemoryRoutine': '0x${Hex.word(checkMemoryRoutine)}',
        'checkMemoryOption': Hex.encode(checkMemoryOption, separator: ''),
        'dependencyRoutine': '0x${Hex.word(dependencyRoutine)}',
        'fingerprintDid': fingerprintDid == null ? null : '0x${Hex.word(fingerprintDid!)}',
        'fingerprintData': Hex.encode(fingerprintData, separator: ''),
        'headerMagic': Hex.encode(headerMagic, separator: ''),
        'headerOffset': headerOffset,
        'disableDtcAndComm': disableDtcAndComm,
      };

  factory FlashDescriptor.fromJson(Map<String, dynamic> j) {
    const d = FlashDescriptor();
    return FlashDescriptor(
      segments: (j['segments'] as List? ?? const [])
          .map((e) => FlashSegment.fromJson(e as Map<String, dynamic>))
          .toList(),
      dataFormatIdentifier: _int(j['dataFormatIdentifier']) ?? d.dataFormatIdentifier,
      addressBytes: _int(j['addressBytes']) ?? d.addressBytes,
      sizeBytes: _int(j['sizeBytes']) ?? d.sizeBytes,
      securityLevel: _int(j['securityLevel']) ?? d.securityLevel,
      eraseRoutine: _int(j['eraseRoutine']) ?? d.eraseRoutine,
      checkMemoryRoutine: _int(j['checkMemoryRoutine']) ?? d.checkMemoryRoutine,
      checkMemoryOption: _bytes(j['checkMemoryOption']),
      dependencyRoutine: _int(j['dependencyRoutine']) ?? d.dependencyRoutine,
      fingerprintDid: _int(j['fingerprintDid']),
      fingerprintData: _bytes(j['fingerprintData']),
      headerMagic: _bytes(j['headerMagic']),
      headerOffset: _int(j['headerOffset']) ?? 0,
      disableDtcAndComm: j['disableDtcAndComm'] as bool? ?? true,
    );
  }

  static FlashDescriptor parse(String json) =>
      FlashDescriptor.fromJson(jsonDecode(json) as Map<String, dynamic>);

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());
}
