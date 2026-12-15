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

## Automatic flash (Flash tab)

1. **Scan ECU & Auto-Select Files** (also runs automatically after connect)
   reads VIN `F190` and SVK_IST `F101`. If `F101` isn't available, it falls back
   to `F189`/`F191`, but those can't give an exact match, so flashing stays locked.
2. The repository folder (chosen once, stored in SharedPreferences) is scanned
   recursively for `.bin`, `.swfl`, `.swe` and PSdZ-style `*.bin_NNN_NNN_NNN`.

```
EGS_Files/
  original/swfl_00003c4d_005_012_002.bin          exact backup, version required
  original/swfl_00003c4d_005_012_002.bin.crc32    optional reference CRC32 (8 hex)
  patched/hwel_00001a2b_swfl_00003c4d_005_012_002.bin
  patched/hwel_00001a2b_swfl_00003c4d_005_012_002.bin.flash.json
```

* Kind comes from folder/name tokens: `patched|patch|service|mod` or `original|orig|stock|backup`.
* `swfl_<id>` must equal the ECU's primary SWFL. A `hwel_`/`btld_` in the name must equal the ECU's.
  Originals must carry the exact version.
* Integrity: not empty, not blank, CRC32 equal to `.crc32`/`.sfv` if present,
  optional `headerMagic` from the descriptor.
* Exactly one candidate per kind. Otherwise the result is "ambiguous" and flashing is locked.

### Memory map (`<file>.flash.json` or the Flash profile)

The flash addresses are not in the file, so each file needs a descriptor.
Without one, flashing is locked.

```json
{
  "segments": [{"address": "0x00080000", "fileOffset": 0, "length": 0}],
  "dataFormatIdentifier": "0x00",
  "securityLevel": "0x11",
  "eraseRoutine": "0xFF00",
  "checkMemoryRoutine": "0x0202",
  "checkMemoryOption": "",
  "dependencyRoutine": "0xFF01",
  "fingerprintDid": "0xF15A",
  "fingerprintData": "",
  "headerMagic": "",
  "headerOffset": 0,
  "disableDtcAndComm": true
}
```

Sequence: `10 03 → 85 02 → 28 03 01 → 10 02 → 27 → [2E fingerprint] →
31 01 FF00 erase → 34 → 36… → 37 → 31 01 0202 → 31 01 FF01`. In 2-step mode, it then does
`11 01`, waits 10 s, flashes the original the same way, and ends with `11 02`.
Battery is checked (≥ 12.3 V via `F442`) before every step.
