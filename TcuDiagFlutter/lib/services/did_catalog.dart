import 'dart:typed_data';

import '../core/hex.dart';
import '../uds/uds_constants.dart';

enum DidFormat { ascii, hex, unsigned, signed, gearNibble }

/// Describes how to read and decode one data identifier.
///
/// Numeric value = raw * [scale] + [offset], where raw is taken from
/// [byteOffset] with [byteLength] bytes (big endian).
class DidDefinition {
  const DidDefinition({
    required this.key,
    required this.name,
    required this.did,
    required this.format,
    this.byteOffset = 0,
    this.byteLength = 0,
    this.scale = 1,
    this.offset = 0,
    this.unit = '',
    this.oemSpecific = false,
  });

  /// Stable identifier used by the dashboard (e.g. `oilTemp`).
  final String key;
  final String name;
  final int did;
  final DidFormat format;
  final int byteOffset;

  /// 0 means "to the end of the record".
  final int byteLength;
  final double scale;
  final double offset;
  final String unit;

  /// True when the identifier is manufacturer-specific and must be verified
  /// against the TCU's diagnostic description before use.
  final bool oemSpecific;

  DidDefinition copyWith({
    String? name,
    int? did,
    DidFormat? format,
    int? byteOffset,
    int? byteLength,
    double? scale,
    double? offset,
    String? unit,
  }) =>
      DidDefinition(
        key: key,
        name: name ?? this.name,
        did: did ?? this.did,
        format: format ?? this.format,
        byteOffset: byteOffset ?? this.byteOffset,
        byteLength: byteLength ?? this.byteLength,
        scale: scale ?? this.scale,
        offset: offset ?? this.offset,
        unit: unit ?? this.unit,
        oemSpecific: oemSpecific,
      );

  Uint8List slice(Uint8List data) {
    if (byteOffset >= data.length) return Uint8List(0);
    final end = byteLength == 0
        ? data.length
        : (byteOffset + byteLength).clamp(0, data.length);
    return Uint8List.sublistView(data, byteOffset, end);
  }

  /// Numeric value, or null for text formats / empty data.
  double? numeric(Uint8List data) {
    final b = slice(data);
    if (b.isEmpty) return null;
    switch (format) {
      case DidFormat.unsigned:
        var v = 0;
        for (final x in b) {
          v = (v << 8) | x;
        }
        return v * scale + offset;
      case DidFormat.signed:
        var v = 0;
        for (final x in b) {
          v = (v << 8) | x;
        }
        final bits = b.length * 8;
        if (v & (1 << (bits - 1)) != 0) v -= 1 << bits;
        return v * scale + offset;
      case DidFormat.gearNibble:
        // SAE J1979 PID 0xA4: byte A bit0 = supported, byte B high nibble =
        // actual gear. Without byteOffset configured, use the upper nibble
        // of the first sliced byte.
        return ((b.length >= 2 ? b[1] : b[0]) >> 4).toDouble();
      case DidFormat.ascii:
      case DidFormat.hex:
        return null;
    }
  }

  String decode(Uint8List data) {
    final b = slice(data);
    switch (format) {
      case DidFormat.ascii:
        return String.fromCharCodes(b.where((c) => c >= 0x20 && c < 0x7F))
            .trim();
      case DidFormat.hex:
        return Hex.encode(b);
      case DidFormat.gearNibble:
        final g = numeric(data);
        if (g == null) return '-';
        return switch (g.toInt()) { 0 => 'N/P', 15 => 'R', final x => 'D$x' };
      case DidFormat.unsigned:
      case DidFormat.signed:
        final v = numeric(data);
        if (v == null) return '-';
        final digits = scale >= 1 ? 0 : (scale >= 0.1 ? 1 : (scale >= 0.01 ? 2 : 3));
        return '${v.toStringAsFixed(digits)}${unit.isEmpty ? '' : ' $unit'}';
    }
  }

  Map<String, Object> toJson() => {
        'key': key,
        'name': name,
        'did': did,
        'format': format.name,
        'byteOffset': byteOffset,
        'byteLength': byteLength,
        'scale': scale,
        'offset': offset,
        'unit': unit,
        'oemSpecific': oemSpecific,
      };

  factory DidDefinition.fromJson(Map<String, dynamic> j) => DidDefinition(
        key: j['key'] as String,
        name: j['name'] as String,
        did: j['did'] as int,
        format: DidFormat.values.byName(j['format'] as String),
        byteOffset: (j['byteOffset'] as num?)?.toInt() ?? 0,
        byteLength: (j['byteLength'] as num?)?.toInt() ?? 0,
        scale: (j['scale'] as num?)?.toDouble() ?? 1,
        offset: (j['offset'] as num?)?.toDouble() ?? 0,
        unit: j['unit'] as String? ?? '',
        oemSpecific: j['oemSpecific'] as bool? ?? false,
      );
}

/// Keys the dashboard and status screens look up.
class DidKeys {
  DidKeys._();
  static const vin = 'vin';
  static const swVersion = 'swVersion';
  static const hwNumber = 'hwNumber';
  static const partNumber = 'partNumber';
  static const serial = 'serial';
  static const activeSession = 'activeSession';
  static const batteryVoltage = 'batteryVoltage';
  static const oilTemp = 'oilTemp';
  static const gear = 'gear';
  static const adaptation = 'adaptation';
}

/// Default catalog. Entries in the 0xF1xx / 0xF4xx ranges are standardized
/// (ISO 14229-1 Annex C, SAE J1979 mapping). Entries flagged [oemSpecific]
/// differ between transmission suppliers and model years: set the values
/// from your TCU's ODX/SGBD description in Settings.
const List<DidDefinition> defaultDidCatalog = [
  DidDefinition(
      key: DidKeys.vin, name: 'VIN', did: StandardDid.vin, format: DidFormat.ascii),
  DidDefinition(
      key: DidKeys.swVersion,
      name: 'Software version',
      did: StandardDid.ecuSoftwareVersion,
      format: DidFormat.ascii),
  DidDefinition(
      key: DidKeys.hwNumber,
      name: 'Hardware number',
      did: StandardDid.ecuHardwareNumber,
      format: DidFormat.ascii),
  DidDefinition(
      key: DidKeys.partNumber,
      name: 'Spare part number',
      did: StandardDid.sparePartNumber,
      format: DidFormat.ascii),
  DidDefinition(
      key: DidKeys.serial,
      name: 'ECU serial number',
      did: StandardDid.ecuSerialNumber,
      format: DidFormat.ascii),
  DidDefinition(
      key: DidKeys.activeSession,
      name: 'Active diagnostic session',
      did: StandardDid.activeDiagnosticSession,
      format: DidFormat.hex),
  DidDefinition(
      key: DidKeys.batteryVoltage,
      name: 'Control module voltage',
      did: StandardDid.obdControlModuleVoltage,
      format: DidFormat.unsigned,
      byteLength: 2,
      scale: 0.001,
      unit: 'V'),
  DidDefinition(
      key: DidKeys.gear,
      name: 'Actual gear',
      did: StandardDid.obdTransmissionActualGear,
      format: DidFormat.gearNibble),
  DidDefinition(
      key: DidKeys.oilTemp,
      name: 'Transmission oil temperature',
      did: 0x4810,
      format: DidFormat.unsigned,
      byteLength: 1,
      offset: -40,
      unit: '°C',
      oemSpecific: true),
  DidDefinition(
      key: DidKeys.adaptation,
      name: 'Adaptation values',
      did: 0x4820,
      format: DidFormat.hex,
      oemSpecific: true),
];
