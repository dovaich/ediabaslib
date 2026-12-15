import '../uds/uds_constants.dart';

/// Configuration of a RoutineControl (0x31) maintenance routine.
class RoutineDefinition {
  const RoutineDefinition({
    required this.key,
    required this.name,
    required this.routineId,
    required this.description,
    this.startOption = const [],
    this.session = DiagSession.extended,
    this.securityLevel,
    this.pollResults = true,
    this.resultPollInterval = const Duration(milliseconds: 500),
    this.resultTimeout = const Duration(seconds: 60),
    this.oemSpecific = true,
    this.runningStatusByte = 0x01,
  });

  final String key;
  final String name;
  final int routineId;
  final String description;

  /// routineControlOptionRecord sent with Start.
  final List<int> startOption;
  final DiagSession session;

  /// Odd request-seed sub-function, or null when no unlock is required.
  final int? securityLevel;

  /// Poll 31 03 (requestRoutineResults) until the routine reports a final
  /// state or [resultTimeout] expires.
  final bool pollResults;
  final Duration resultPollInterval;
  final Duration resultTimeout;
  final bool oemSpecific;

  /// First byte of the routineStatusRecord that means "still running".
  /// Polling of 31 03 stops when any other value is returned.
  final int runningStatusByte;

  RoutineDefinition copyWith({
    int? routineId,
    List<int>? startOption,
    DiagSession? session,
    int? securityLevel,
    bool clearSecurity = false,
    bool? pollResults,
  }) =>
      RoutineDefinition(
        key: key,
        name: name,
        routineId: routineId ?? this.routineId,
        description: description,
        startOption: startOption ?? this.startOption,
        session: session ?? this.session,
        securityLevel: clearSecurity ? null : (securityLevel ?? this.securityLevel),
        pollResults: pollResults ?? this.pollResults,
        resultPollInterval: resultPollInterval,
        resultTimeout: resultTimeout,
        oemSpecific: oemSpecific,
        runningStatusByte: runningStatusByte,
      );

  Map<String, Object?> toJson() => {
        'key': key,
        'name': name,
        'routineId': routineId,
        'description': description,
        'startOption': startOption,
        'session': session.name,
        'securityLevel': securityLevel,
        'pollResults': pollResults,
        'resultPollMs': resultPollInterval.inMilliseconds,
        'resultTimeoutMs': resultTimeout.inMilliseconds,
        'oemSpecific': oemSpecific,
        'runningStatusByte': runningStatusByte,
      };

  factory RoutineDefinition.fromJson(Map<String, dynamic> j) => RoutineDefinition(
        key: j['key'] as String,
        name: j['name'] as String,
        routineId: j['routineId'] as int,
        description: j['description'] as String? ?? '',
        startOption: (j['startOption'] as List?)?.cast<int>() ?? const [],
        session: DiagSession.values.byName(j['session'] as String? ?? 'extended'),
        securityLevel: j['securityLevel'] as int?,
        pollResults: j['pollResults'] as bool? ?? true,
        resultPollInterval:
            Duration(milliseconds: (j['resultPollMs'] as int?) ?? 500),
        resultTimeout:
            Duration(milliseconds: (j['resultTimeoutMs'] as int?) ?? 60000),
        oemSpecific: j['oemSpecific'] as bool? ?? true,
        runningStatusByte: j['runningStatusByte'] as int? ?? 0x01,
      );
}

class RoutineKeys {
  RoutineKeys._();
  static const oilLevelCheck = 'oilLevelCheck';
  static const adaptationReset = 'adaptationReset';
  static const nvramInit = 'nvramInit';
}

/// Routine identifiers are supplier-specific (the ISO range 0x0200-0xDFFF is
/// "vehicle manufacturer specific"). Defaults below must be set from the
/// TCU's diagnostic description in Settings before running them on a car.
const List<RoutineDefinition> defaultRoutineCatalog = [
  RoutineDefinition(
    key: RoutineKeys.oilLevelCheck,
    name: 'Oil level check',
    routineId: 0x0F01,
    description:
        'Engine idling, selector in P, oil temperature in the specified window. '
        'Reports whether the fluid level is within tolerance.',
    securityLevel: null,
  ),
  RoutineDefinition(
    key: RoutineKeys.adaptationReset,
    name: 'Reset transmission adaptations',
    routineId: 0x0F02,
    description:
        'Clears learned clutch fill pressures and shift adaptations. Requires '
        'ignition on, engine off, selector in P. A drive cycle is needed afterwards.',
    securityLevel: 0x01,
    pollResults: true,
  ),
  RoutineDefinition(
    key: RoutineKeys.nvramInit,
    name: 'Initialize NVRAM parameters',
    routineId: 0x0F03,
    description:
        'Re-initializes non-volatile TCU parameters to factory defaults. '
        'Follow with "Initialize TCU parameters" writes and an ECU reset.',
    securityLevel: 0x11,
  ),
];

/// One 0x2E write executed by "Initialize TCU parameters".
class InitWrite {
  const InitWrite({required this.did, required this.data, this.label = ''});
  final int did;
  final List<int> data;
  final String label;

  Map<String, Object> toJson() => {'did': did, 'data': data, 'label': label};

  factory InitWrite.fromJson(Map<String, dynamic> j) => InitWrite(
        did: j['did'] as int,
        data: (j['data'] as List).cast<int>(),
        label: j['label'] as String? ?? '',
      );
}
