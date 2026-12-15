import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../core/hex.dart';

enum LogDirection { tx, rx, info, error }

@immutable
class LogEntry {
  const LogEntry({
    required this.time,
    required this.direction,
    required this.channel,
    this.bytes = const [],
    this.message = '',
  });

  final DateTime time;
  final LogDirection direction;

  /// Which layer produced the entry: `TCP` (raw wire bytes), `UDS`, `APP`.
  final String channel;
  final List<int> bytes;
  final String message;

  String get directionLabel => switch (direction) {
        LogDirection.tx => 'TX',
        LogDirection.rx => 'RX',
        LogDirection.info => '--',
        LogDirection.error => '!!',
      };

  String get timestamp {
    String two(int v) => v.toString().padLeft(2, '0');
    final ms = time.millisecond.toString().padLeft(3, '0');
    return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}.$ms';
  }

  String format() {
    final hex = bytes.isEmpty ? '' : Hex.encode(bytes);
    final sep = (hex.isNotEmpty && message.isNotEmpty) ? '  | ' : '';
    return '$timestamp [$channel] $directionLabel $hex$sep$message';
  }
}

/// Ring buffer of every frame on the wire plus UDS / application events.
///
/// Listeners are notified at most once per frame batch so the console stays
/// smooth even when tester-present and polling traffic run concurrently.
class FrameLogger extends ChangeNotifier {
  FrameLogger({this.capacity = 5000});

  final int capacity;
  final ListQueue<LogEntry> _entries = ListQueue<LogEntry>();
  bool _notifyScheduled = false;
  bool paused = false;

  /// When false, raw TCP frames are not recorded (UDS-level only).
  bool logRawFrames = true;

  /// When false, periodic tester-present traffic is not recorded.
  bool logTesterPresent = false;

  UnmodifiableListView<LogEntry> get entries => UnmodifiableListView(_entries);

  int get length => _entries.length;

  void tx(String channel, List<int> bytes, [String message = '']) =>
      _add(LogDirection.tx, channel, bytes, message);

  void rx(String channel, List<int> bytes, [String message = '']) =>
      _add(LogDirection.rx, channel, bytes, message);

  void info(String channel, String message) =>
      _add(LogDirection.info, channel, const [], message);

  void error(String channel, String message) =>
      _add(LogDirection.error, channel, const [], message);

  void _add(LogDirection dir, String channel, List<int> bytes, String message) {
    if (paused) return;
    if (!logRawFrames && channel == 'TCP') return;
    _entries.addLast(LogEntry(
      time: DateTime.now(),
      direction: dir,
      channel: channel,
      bytes: List<int>.unmodifiable(bytes),
      message: message,
    ));
    while (_entries.length > capacity) {
      _entries.removeFirst();
    }
    if (!_notifyScheduled) {
      _notifyScheduled = true;
      scheduleMicrotask(() {
        _notifyScheduled = false;
        notifyListeners();
      });
    }
  }

  void clear() {
    _entries.clear();
    notifyListeners();
  }

  String export() => _entries.map((e) => e.format()).join('\n');
}
