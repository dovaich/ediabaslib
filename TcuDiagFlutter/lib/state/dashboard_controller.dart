import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../services/did_catalog.dart';
import '../uds/uds_response.dart';
import 'diag_controller.dart';
import 'settings_controller.dart';

class LiveValue {
  const LiveValue({this.text = '-', this.numeric, this.error, this.updated});
  final String text;
  final double? numeric;
  final String? error;
  final DateTime? updated;
}

/// Reads identification once after connect and polls live values.
class DashboardController extends ChangeNotifier {
  DashboardController({required this.diag, required this.settings}) {
    diag.addListener(_onDiagChanged);
  }

  final DiagController diag;
  final SettingsController settings;

  final Map<String, LiveValue> values = {};
  final ListQueue<double> oilTempHistory = ListQueue();
  static const historyLength = 120;

  Timer? _timer;
  bool _polling = false;
  bool _identRead = false;
  bool _wasConnected = false;
  bool liveEnabled = true;

  LiveValue value(String key) => values[key] ?? const LiveValue();

  void _onDiagChanged() {
    final connected = diag.isConnected;
    if (connected && !_wasConnected) {
      _identRead = false;
      _start();
    } else if (!connected && _wasConnected) {
      _stop();
    }
    _wasConnected = connected;
  }

  void setLiveEnabled(bool v) {
    liveEnabled = v;
    if (v && diag.isConnected) {
      _start();
    } else {
      _stop();
    }
    notifyListeners();
  }

  void _start() {
    _timer?.cancel();
    if (!liveEnabled) return;
    _timer = Timer.periodic(
        Duration(milliseconds: settings.connection.pollIntervalMs), (_) => _tick());
    _tick();
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> refreshIdentification() async {
    _identRead = false;
    await _tick();
  }

  Future<void> _read(String key) async {
    final def = settings.did(key);
    try {
      final data = await diag.readDidQuiet(def.did);
      values[key] = LiveValue(
        text: def.decode(data),
        numeric: def.numeric(data),
        updated: DateTime.now(),
      );
    } on UdsException catch (e) {
      values[key] = LiveValue(text: 'n/a', error: e.message, updated: DateTime.now());
    }
  }

  Future<void> _tick() async {
    if (_polling || !diag.isConnected || diag.busy) return;
    _polling = true;
    try {
      if (!_identRead) {
        for (final k in [DidKeys.vin, DidKeys.partNumber, DidKeys.swVersion]) {
          await _read(k);
        }
        _identRead = true;
        notifyListeners();
      }
      await _read(DidKeys.batteryVoltage);
      await _read(DidKeys.oilTemp);
      await _read(DidKeys.gear);
      final t = values[DidKeys.oilTemp]?.numeric;
      if (t != null) {
        oilTempHistory.addLast(t);
        while (oilTempHistory.length > historyLength) {
          oilTempHistory.removeFirst();
        }
      }
      notifyListeners();
    } catch (_) {
      // Connection loss is reported by DiagController.
    } finally {
      _polling = false;
    }
  }

  @override
  void dispose() {
    _stop();
    diag.removeListener(_onDiagChanged);
    super.dispose();
  }
}
