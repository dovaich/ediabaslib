# TCU Diagnostics (Flutter)

Mobile app for transmission control unit (TCU / EGS) diagnostics over an
Ethernet gateway using UDS (ISO 14229).

## Transports

| Mode | Port | Framing | Default addresses |
|---|---|---|---|
| ENET / HSFZ (BMW ZGW, ENET cable, ENET Wi-Fi adapters) | 6801 | `len(4) ctrl(2)=0001 src tgt UDS…` | tester `F4`, TCU `18` |
| DoIP ISO 13400-2 | 13400 | `02 FD type(2) len(4)` + routing activation `0005` | tester `0EF3`, TCU `0018` |

Port 6801 is HSFZ, not ISO 13400 DoIP. The `02 FD` header belongs to DoIP on
port 13400. Both modes can be selected on the dashboard. On TCP the gateway
does the ISO-TP (ISO 15765-2) segmentation on the CAN side, so each UDS
message travels in one TCP frame.

## Layout

```
lib/
  core/hex.dart                    hex parse/format helpers
  transport/                       TCP socket, HSFZ + DoIP framing, frame logger
  uds/                             UDS client (0x10 0x11 0x19 0x22 0x27 0x2E 0x31 0x3E), NRCs
  uds/security/                    SecurityKeyAlgorithm plug-in point
  services/                        DID + routine catalogs (decoding, configuration)
  state/                           ChangeNotifier controllers (provider)
  ui/                              Dashboard, Routines, Terminal, Log, Settings
tool/tcu_simulator.dart            bench gateway + TCU simulator (HSFZ and DoIP)
test/                              framing, UDS, flow and widget tests
```

## Security access

Put your algorithm in `lib/uds/security/workshop_key_algorithm.dart`
(`computeKey(List<int> seed)`), then choose **Workshop algorithm** in Settings.
Until you do, it throws, so the ECU never receives a made-up key.
**Manual entry** (the default) shows the seed and asks for the key.

## OEM-specific identifiers

VIN/part/SW/HW (`F1xx`), control-module voltage (`F442`) and actual gear
(`F4A4`) are standardized. Oil temperature, adaptation values and all
routine IDs differ by supplier. They are marked **OEM** in Settings and must
be set from your TCU's ODX/SGBD before you run routines on a vehicle.

## Run

```
flutter pub get
flutter test
dart run tool/tcu_simulator.dart        # optional bench target
flutter run
```

With the simulator, enter the computer's IP on the dashboard. Its demo key is
`seed XOR A5` (use manual entry).
