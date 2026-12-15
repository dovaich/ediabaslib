import 'dart:typed_data';

/// Hex helpers used across the transport, UDS and UI layers.
class Hex {
  Hex._();

  /// Formats bytes as `"22 F1 90"`.
  static String encode(List<int> bytes, {String separator = ' '}) {
    final sb = StringBuffer();
    for (var i = 0; i < bytes.length; i++) {
      if (i > 0) sb.write(separator);
      sb.write((bytes[i] & 0xFF).toRadixString(16).padLeft(2, '0').toUpperCase());
    }
    return sb.toString();
  }

  /// Parses `"22F190"`, `"22 F1 90"`, `"0x22,0xF1,0x90"` and similar inputs.
  ///
  /// Throws [FormatException] on odd nibble count or non-hex characters.
  static Uint8List decode(String input) {
    var s = input.trim();
    s = s.replaceAll(RegExp(r'0[xX]'), '');
    s = s.replaceAll(RegExp(r'[\s,;:\-]'), '');
    if (s.isEmpty) return Uint8List(0);
    if (!RegExp(r'^[0-9a-fA-F]+$').hasMatch(s)) {
      throw FormatException('Invalid hex characters', input);
    }
    if (s.length.isOdd) {
      throw FormatException('Odd number of hex digits', input);
    }
    final out = Uint8List(s.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(s.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  /// Returns null instead of throwing.
  static Uint8List? tryDecode(String input) {
    try {
      return decode(input);
    } on FormatException {
      return null;
    }
  }

  /// Formats an integer as zero-padded hex, e.g. `word(0x18, 4) == "0018"`.
  static String word(int value, [int digits = 4]) =>
      value.toRadixString(16).padLeft(digits, '0').toUpperCase();

  /// Parses `"0x18"`, `"18"`, `"0018"` as a hex integer.
  static int? parseInt(String input) {
    final s = input.trim().replaceFirst(RegExp(r'^0[xX]'), '');
    if (s.isEmpty) return null;
    return int.tryParse(s, radix: 16);
  }

  static int u16(List<int> b, int offset) =>
      ((b[offset] & 0xFF) << 8) | (b[offset + 1] & 0xFF);

  static int u32(List<int> b, int offset) =>
      ((b[offset] & 0xFF) << 24) |
      ((b[offset + 1] & 0xFF) << 16) |
      ((b[offset + 2] & 0xFF) << 8) |
      (b[offset + 3] & 0xFF);

  static List<int> be16(int v) => [(v >> 8) & 0xFF, v & 0xFF];

  static List<int> be32(int v) =>
      [(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF];

  /// Printable ASCII rendering; non-printable bytes become '.'.
  static String ascii(List<int> bytes) => String.fromCharCodes(
      bytes.map((b) => (b >= 0x20 && b < 0x7F) ? b : 0x2E));
}
