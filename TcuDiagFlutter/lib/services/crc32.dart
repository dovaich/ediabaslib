import 'dart:typed_data';

/// CRC-32 (IEEE 802.3, reflected polynomial 0xEDB88320), as used by zip,
/// SFV files and `crc32` command line tools.
class Crc32 {
  Crc32();

  static final Uint32List _table = _build();

  static Uint32List _build() {
    final t = Uint32List(256);
    for (var n = 0; n < 256; n++) {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
      }
      t[n] = c;
    }
    return t;
  }

  int _crc = 0xFFFFFFFF;

  void add(List<int> data) {
    var c = _crc;
    for (final b in data) {
      c = _table[(c ^ b) & 0xFF] ^ (c >> 8);
    }
    _crc = c;
  }

  int get value => (_crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;

  static int of(List<int> data) => (Crc32()..add(data)).value;

  static String format(int crc) => crc.toRadixString(16).padLeft(8, '0').toUpperCase();
}
