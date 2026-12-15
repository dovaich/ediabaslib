// Bench simulator of a gateway + TCU for testing the app without a vehicle.
//
//   dart run tool/tcu_simulator.dart            # HSFZ on 6801 and DoIP on 13400
//   dart run tool/tcu_simulator.dart 16801 13401
//
// Point the app at the computer's IP. The simulator answers the default
// DID / routine catalog of the app, simulates NRC 0x78 responsePending on
// routines and implements SecurityAccess with key = seed XOR 0xA5 per byte
// (a demo algorithm for bench testing only).
import 'dart:async';
import 'dart:io';
import 'dart:math';

Future<void> main(List<String> args) async {
  final hsfzPort = args.isNotEmpty ? int.parse(args[0]) : 6801;
  final doipPort = args.length > 1 ? int.parse(args[1]) : 13400;
  final sim = TcuSimulator(verbose: true);
  await sim.start(hsfzPort: hsfzPort, doipPort: doipPort);
  stdout.writeln('TCU simulator: HSFZ on ${sim.hsfzPort}, DoIP on ${sim.doipPort}');
}

class TcuSimulator {
  TcuSimulator({this.tcuAddress = 0x18, this.verbose = false});

  final int tcuAddress;
  final bool verbose;

  ServerSocket? _hsfz;
  ServerSocket? _doip;
  int get hsfzPort => _hsfz!.port;
  int get doipPort => _doip!.port;

  final ecu = SimulatedTcu();

  Future<void> start({int hsfzPort = 0, int doipPort = 0}) async {
    _hsfz = await ServerSocket.bind(InternetAddress.anyIPv4, hsfzPort);
    _doip = await ServerSocket.bind(InternetAddress.anyIPv4, doipPort);
    _hsfz!.listen(_serveHsfz);
    _doip!.listen(_serveDoip);
  }

  Future<void> stop() async {
    await _hsfz?.close();
    await _doip?.close();
  }

  void _log(String s) {
    if (verbose) stdout.writeln(s);
  }

  static String hex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0').toUpperCase()).join(' ');

  void _serveHsfz(Socket s) {
    _log('HSFZ client ${s.remoteAddress.address}');
    var buf = <int>[];
    s.listen((data) async {
      buf.addAll(data);
      while (buf.length >= 6) {
        final len = (buf[0] << 24) | (buf[1] << 16) | (buf[2] << 8) | buf[3];
        if (buf.length < len + 6) break;
        final frame = buf.sublist(0, len + 6);
        buf = buf.sublist(len + 6);
        final ctrl = (frame[4] << 8) | frame[5];
        if (ctrl != 0x0001) continue;
        final src = frame[6], tgt = frame[7];
        final uds = frame.sublist(8);
        _log('HSFZ RX ${hex(frame)}');
        // ack: echo header with control 0x0002
        // Real gateways echo at most 13 bytes (EdInterfaceEnet.MaxAckLength).
        final ackLen = frame.length < 13 ? frame.length : 13;
        final ackBody = frame.sublist(6, ackLen);
        final ack = [..._be32(ackBody.length), 0x00, 0x02, ...ackBody];
        s.add(ack);
        if (tgt != tcuAddress) continue;
        await for (final rsp in ecu.handle(uds)) {
          final out = [..._be32(rsp.length + 2), 0x00, 0x01, tgt, src, ...rsp];
          _log('HSFZ TX ${hex(out)}');
          s.add(out);
        }
      }
    }, onError: (_) {}, onDone: () => s.destroy());
  }

  void _serveDoip(Socket s) {
    _log('DoIP client ${s.remoteAddress.address}');
    var buf = <int>[];
    s.listen((data) async {
      buf.addAll(data);
      while (buf.length >= 8) {
        final len = (buf[4] << 24) | (buf[5] << 16) | (buf[6] << 8) | buf[7];
        if (buf.length < len + 8) break;
        final frame = buf.sublist(0, len + 8);
        buf = buf.sublist(len + 8);
        final ver = frame[0];
        final type = (frame[2] << 8) | frame[3];
        final p = frame.sublist(8);
        _log('DoIP RX ${hex(frame)}');
        List<int> hdr(int t, int l) => [ver, (~ver) & 0xFF, t >> 8, t & 0xFF, ..._be32(l)];
        if (type == 0x0005) {
          s.add([...hdr(0x0006, 9), p[0], p[1], 0x00, 0x10, 0x10, 0, 0, 0, 0]);
        } else if (type == 0x8001) {
          final sa = [p[0], p[1]], ta = [p[2], p[3]];
          final uds = p.sublist(4);
          s.add([...hdr(0x8002, 5 + uds.length), ...ta, ...sa, 0x00, ...uds]);
          if (((ta[0] << 8) | ta[1]) != tcuAddress) {
            continue;
          }
          await for (final rsp in ecu.handle(uds)) {
            final out = [...hdr(0x8001, 4 + rsp.length), ...ta, ...sa, ...rsp];
            _log('DoIP TX ${hex(out)}');
            s.add(out);
          }
        }
      }
    }, onError: (_) {}, onDone: () => s.destroy());
  }

  static List<int> _be32(int v) => [(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF];
}

/// Minimal UDS server state machine.
class SimulatedTcu {
  int session = 0x01;
  int? unlocked;
  List<int>? _seed;
  int _seedLevel = 0;
  final _rnd = Random(42);
  final Map<int, List<int>> dids = {
    0xF190: 'WBA0SIMULATOR0001'.codeUnits,
    0xF189: '8HP-SW-0451'.codeUnits,
    0xF191: 'HW-0817-C'.codeUnits,
    0xF187: '8697310'.codeUnits,
    0xF18C: 'SN123456'.codeUnits,
    0xF442: [0x31, 0x9C], // 12.700 V
    0xF4A4: [0x01, 0x30, 0x0C, 0x80], // gear 3
    0x4810: [40 + 72], // 72 °C
    0x4820: [0x11, 0x22, 0x33, 0x44],
  };
  final Map<int, int> _routineState = {};
  double _temp = 72;

  static List<int> neg(int sid, int nrc) => [0x7F, sid, nrc];

  Stream<List<int>> handle(List<int> r) async* {
    if (r.isEmpty) return;
    final sid = r[0];
    switch (sid) {
      case 0x10:
        session = r[1] & 0x7F;
        unlocked = null;
        if ((r[1] & 0x80) == 0) yield [0x50, session, 0x00, 0x32, 0x01, 0xF4];
      case 0x11:
        session = 0x01;
        unlocked = null;
        yield [0x51, r[1]];
      case 0x3E:
        if ((r[1] & 0x80) == 0) yield [0x7E, 0x00];
      case 0x22:
        final did = (r[1] << 8) | r[2];
        if (did == 0xF186) {
          yield [0x62, 0xF1, 0x86, session];
          return;
        }
        if (did == 0x4810) {
          _temp += (_rnd.nextDouble() - 0.45) * 1.5;
          dids[did] = [(_temp + 40).round().clamp(0, 255)];
        }
        final v = dids[did];
        yield v == null ? neg(sid, 0x31) : [0x62, r[1], r[2], ...v];
      case 0x2E:
        if (session == 0x01) {
          yield neg(sid, 0x7F);
          return;
        }
        if (unlocked == null) {
          yield neg(sid, 0x33);
          return;
        }
        final did = (r[1] << 8) | r[2];
        dids[did] = r.sublist(3);
        yield [0x6E, r[1], r[2]];
      case 0x27:
        final sub = r[1];
        if (session == 0x01) {
          yield neg(sid, 0x7F);
        } else if (sub.isOdd) {
          _seedLevel = sub;
          _seed = unlocked == sub ? [0, 0, 0, 0] : List.generate(4, (_) => _rnd.nextInt(256));
          yield [0x67, sub, ..._seed!];
        } else {
          final seed = _seed;
          if (seed == null || sub != _seedLevel + 1) {
            yield neg(sid, 0x24);
            return;
          }
          final key = r.sublist(2);
          final expected = seed.map((b) => b ^ 0xA5).toList();
          if (key.length == expected.length &&
              List.generate(key.length, (i) => key[i] == expected[i]).every((x) => x)) {
            unlocked = _seedLevel;
            yield [0x67, sub];
          } else {
            yield neg(sid, 0x35);
          }
          _seed = null;
        }
      case 0x31:
        final type = r[1];
        final rid = (r[2] << 8) | r[3];
        if (session == 0x01) {
          yield neg(sid, 0x7F);
          return;
        }
        if (rid != 0x0F01 && unlocked == null) {
          yield neg(sid, 0x33);
          return;
        }
        if (type == 0x01) {
          yield neg(sid, 0x78);
          await Future<void>.delayed(const Duration(milliseconds: 300));
          _routineState[rid] = 2;
          yield [0x71, 0x01, r[2], r[3], 0x01];
        } else if (type == 0x03) {
          final left = _routineState[rid];
          if (left == null) {
            yield neg(sid, 0x24);
          } else if (left > 0) {
            _routineState[rid] = left - 1;
            yield [0x71, 0x03, r[2], r[3], 0x01];
          } else {
            yield [0x71, 0x03, r[2], r[3], 0x02, 0x00];
          }
        } else {
          _routineState.remove(rid);
          yield [0x71, 0x02, r[2], r[3], 0x03];
        }
      case 0x19:
        if (r[1] == 0x01) {
          yield [0x59, 0x01, 0xFF, 0x01, 0x00, 0x01];
        } else if (r[1] == 0x02) {
          yield [0x59, 0x02, 0xFF, 0x50, 0x6A, 0x00, 0x09];
        } else {
          yield neg(sid, 0x12);
        }
      default:
        yield neg(sid, 0x11);
    }
  }
}
