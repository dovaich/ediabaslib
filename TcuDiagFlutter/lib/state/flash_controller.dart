import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/did_catalog.dart';
import '../services/firmware_matcher.dart';
import '../services/flash_descriptor.dart';
import '../services/flash_engine.dart';
import '../services/svk_reader.dart';
import 'diag_controller.dart';
import 'settings_controller.dart';

class FlashLogLine {
  FlashLogLine(this.text, this.error);
  final String text;
  final bool error;
}

/// State of the automatic flash workflow: repository folder, ECU identity,
/// file match, safety lock and sequence execution.
class FlashController extends ChangeNotifier {
  FlashController({
    required SharedPreferences prefs,
    required this.diag,
    required this.settings,
  }) : _prefs = prefs {
    folder = _prefs.getString(_kFolder);
    final p = _prefs.getString(_kProfile);
    if (p != null) {
      try {
        profile = FlashDescriptor.parse(p);
      } catch (_) {}
    }
    mode = FlashMode.values.asNameMap()[_prefs.getString(_kMode)] ?? mode;
    diag.addListener(_onDiag);
  }

  static const _kFolder = 'flash.folder.v1';
  static const _kProfile = 'flash.profile.v1';
  static const _kMode = 'flash.mode.v1';
  static const double minVoltage = 12.3;

  final SharedPreferences _prefs;
  final DiagController diag;
  final SettingsController settings;

  String? folder;
  FlashDescriptor profile = const FlashDescriptor();
  FlashMode mode = FlashMode.serviceThenOriginal;

  SvkInfo? svk;
  List<FirmwareFile> files = const [];
  MatchResult? match;
  double? batteryVoltage;
  String? scanError;
  bool scanning = false;

  bool running = false;
  FlashProgress? progress;
  final List<FlashLogLine> log = [];
  bool ecuMayBeInBootloader = false;
  String? lastResult;

  FlashEngine? _engine;
  bool _autoScanned = false;

  void _onDiag() {
    if (!diag.isConnected) {
      _autoScanned = false;
      return;
    }
    if (!_autoScanned && !diag.busy && !running && !scanning) {
      _autoScanned = true;
      Future.microtask(scanEcuAndRepository);
    }
  }

  void _log(String m, {bool error = false}) {
    log.add(FlashLogLine(m, error));
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Repository folder
  // ------------------------------------------------------------------

  /// Android 11+: reading arbitrary folders with dart:io needs
  /// "All files access"; older versions need READ_EXTERNAL_STORAGE.
  Future<bool> ensureStoragePermission() async {
    if (!Platform.isAndroid) return true;
    if (await Permission.manageExternalStorage.isGranted) return true;
    if (await Permission.storage.isGranted) return true;
    if ((await Permission.manageExternalStorage.request()).isGranted) return true;
    return (await Permission.storage.request()).isGranted;
  }

  Future<void> pickFolder() async {
    if (!await ensureStoragePermission()) {
      scanError = 'Storage permission denied – allow "All files access" for TCU Diagnostics';
      notifyListeners();
      return;
    }
    // getDirectoryPath returns a file system path that dart:io can scan
    // once all-files access is granted.
    // ignore: deprecated_member_use
    final path = await FilePicker.getDirectoryPath(dialogTitle: 'Firmware repository (e.g. EGS_Files)');
    if (path == null) return;
    await setFolder(path);
    await scanRepository();
  }

  Future<void> setFolder(String path) async {
    folder = path;
    await _prefs.setString(_kFolder, path);
    notifyListeners();
  }

  Future<void> setProfile(FlashDescriptor d) async {
    profile = d;
    await _prefs.setString(_kProfile, d.encode());
    notifyListeners();
  }

  Future<void> setMode(FlashMode m) async {
    mode = m;
    await _prefs.setString(_kMode, m.name);
    notifyListeners();
  }

  FlashDescriptor descriptorFor(FirmwareFile f) => f.descriptor ?? profile;

  // ------------------------------------------------------------------
  // Scan
  // ------------------------------------------------------------------

  Future<void> scanRepository() async {
    final dir = folder;
    if (dir == null) return;
    scanning = true;
    scanError = null;
    notifyListeners();
    try {
      if (!await ensureStoragePermission()) {
        throw const FileSystemException('Storage permission denied');
      }
      files = await FirmwareMatcher.scan(dir);
    } catch (e) {
      files = const [];
      scanError = 'Repository scan failed: $e';
    }
    _rematch();
    scanning = false;
    notifyListeners();
  }

  Future<double?> readBattery() async {
    try {
      final def = settings.did(DidKeys.batteryVoltage);
      final data = await diag.readDidQuiet(def.did);
      return def.numeric(data);
    } catch (_) {
      return null;
    }
  }

  /// "Scan ECU & Auto-Select Files".
  Future<void> scanEcuAndRepository() async {
    if (running || scanning) return;
    scanning = true;
    scanError = null;
    notifyListeners();
    try {
      if (diag.isConnected) {
        svk = await diag.runExclusive((c) => SvkReader(c).read());
        batteryVoltage = await readBattery();
      }
    } catch (e) {
      scanError = 'ECU identification failed: $e';
    }
    scanning = false;
    if (folder != null) {
      await scanRepository();
    } else {
      _rematch();
      notifyListeners();
    }
  }

  void _rematch() {
    final s = svk;
    match = s == null ? null : matchFirmware(s, files);
  }

  // ------------------------------------------------------------------
  // Safety lock
  // ------------------------------------------------------------------

  /// Everything that currently prevents "Start Automatic Flash".
  List<String> get lockReasons {
    final r = <String>[];
    if (!diag.isConnected) r.add('Not connected to the vehicle');
    if (folder == null) r.add('No firmware repository folder selected');
    if (svk == null) r.add('ECU not identified yet – tap "Scan ECU & Auto-Select Files"');
    final m = match;
    if (m != null) r.addAll(m.reasonsFor(mode));
    final v = batteryVoltage;
    if (v == null) {
      r.add('Battery voltage unknown (DID 0xF442 not readable)');
    } else if (v < minVoltage) {
      r.add('Battery ${v.toStringAsFixed(2)} V < ${minVoltage.toStringAsFixed(1)} V – connect a charger');
    }
    if (m != null) {
      for (final f in [
        if (mode != FlashMode.originalOnly) m.matchedPatchedFile,
        if (mode != FlashMode.serviceOnly) m.matchedOriginalFile,
      ]) {
        if (f != null && !descriptorFor(f).canFlash) {
          r.add('No flash memory map for ${f.name} – add ${f.name}.flash.json or set the flash profile');
        }
      }
    }
    return r;
  }

  bool get canStart => !running && lockReasons.isEmpty && (match?.isCompatibleFor(mode) ?? false);

  // ------------------------------------------------------------------
  // Execute
  // ------------------------------------------------------------------

  Future<void> startFlash() async {
    if (!canStart) return;
    final m = match!;
    running = true;
    ecuMayBeInBootloader = false;
    lastResult = null;
    log.clear();
    notifyListeners();
    try {
      await diag.runExclusive((client) async {
        diag.keyRegistry.source = settings.keySource;
        final engine = FlashEngine(
          client: client,
          algorithmFor: diag.keyRegistry.resolve,
          readBatteryVoltage: () async {
            try {
              final def = settings.did(DidKeys.batteryVoltage);
              return def.numeric(await client.readDataByIdentifier(def.did));
            } catch (_) {
              return null;
            }
          },
          log: _log,
          minVoltage: minVoltage,
          onProgress: (p) {
            progress = p;
            notifyListeners();
          },
        );
        _engine = engine;
        await engine.run(
          mode: mode,
          service: m.matchedPatchedFile,
          original: m.matchedOriginalFile,
          descriptorFor: descriptorFor,
        );
      });
      lastResult = 'Flash completed';
    } on FlashException catch (e) {
      ecuMayBeInBootloader = e.ecuMayBeInBootloader;
      lastResult = 'Flash failed: ${e.message}';
      _log('✖ ${e.message}', error: true);
      if (e.ecuMayBeInBootloader) {
        _log('ECU may have no valid application. Keep ignition ON, '
            'keep the charger connected and run "Restore original only".', error: true);
      }
    } catch (e) {
      lastResult = 'Flash failed: $e';
      _log('✖ $e', error: true);
    } finally {
      _engine = null;
      running = false;
      notifyListeners();
    }
  }

  void cancel() => _engine?.cancel();

  @override
  void dispose() {
    diag.removeListener(_onDiag);
    super.dispose();
  }
}
