import 'package:flutter_test/flutter_test.dart';
import 'package:tcu_diag/core/hex.dart';
import 'package:tcu_diag/services/did_catalog.dart';

void main() {
  test('hex encode/decode round trip', () {
    expect(Hex.encode([0x22, 0xF1, 0x90]), '22 F1 90');
    expect(Hex.decode('22F190'), [0x22, 0xF1, 0x90]);
    expect(Hex.decode('0x22, 0xf1 90'), [0x22, 0xF1, 0x90]);
    expect(() => Hex.decode('2'), throwsFormatException);
    expect(Hex.tryDecode('zz'), isNull);
    expect(Hex.parseInt('0x0018'), 0x18);
  });

  test('DID decoding', () {
    const volt = DidDefinition(
        key: 'v', name: 'v', did: 0xF442, format: DidFormat.unsigned,
        byteLength: 2, scale: 0.001, unit: 'V');
    final d = Hex.decode('319C');
    expect(volt.numeric(d), closeTo(12.7, 1e-9));
    expect(volt.decode(d), '12.700 V');

    const temp = DidDefinition(
        key: 't', name: 't', did: 0x4810, format: DidFormat.unsigned,
        byteLength: 1, offset: -40, unit: '°C');
    expect(temp.decode(Hex.decode('70')), '72 °C');

    const s = DidDefinition(key: 's', name: 's', did: 1, format: DidFormat.signed);
    expect(s.numeric(Hex.decode('FFFE')), -2);

    const gear = DidDefinition(key: 'g', name: 'g', did: 0xF4A4, format: DidFormat.gearNibble);
    expect(gear.decode(Hex.decode('01300C80')), 'D3');
  });
}
