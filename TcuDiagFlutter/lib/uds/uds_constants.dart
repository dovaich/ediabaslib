/// ISO 14229-1 service identifiers, sub-functions and negative response codes.
class Sid {
  Sid._();
  static const int diagnosticSessionControl = 0x10;
  static const int ecuReset = 0x11;
  static const int clearDiagnosticInformation = 0x14;
  static const int readDtcInformation = 0x19;
  static const int readDataByIdentifier = 0x22;
  static const int securityAccess = 0x27;
  static const int writeDataByIdentifier = 0x2E;
  static const int communicationControl = 0x28;
  static const int routineControl = 0x31;
  static const int requestDownload = 0x34;
  static const int transferData = 0x36;
  static const int requestTransferExit = 0x37;
  static const int testerPresent = 0x3E;
  static const int controlDtcSetting = 0x85;
  static const int negativeResponse = 0x7F;

  static const int positiveOffset = 0x40;

  static String name(int sid) => switch (sid) {
        0x10 => 'DiagnosticSessionControl',
        0x11 => 'ECUReset',
        0x14 => 'ClearDiagnosticInformation',
        0x19 => 'ReadDTCInformation',
        0x22 => 'ReadDataByIdentifier',
        0x23 => 'ReadMemoryByAddress',
        0x27 => 'SecurityAccess',
        0x28 => 'CommunicationControl',
        0x2E => 'WriteDataByIdentifier',
        0x2F => 'InputOutputControlByIdentifier',
        0x31 => 'RoutineControl',
        0x34 => 'RequestDownload',
        0x36 => 'TransferData',
        0x37 => 'RequestTransferExit',
        0x3E => 'TesterPresent',
        0x85 => 'ControlDTCSetting',
        _ => 'SID 0x${sid.toRadixString(16).padLeft(2, '0').toUpperCase()}',
      };
}

enum DiagSession {
  defaultSession(0x01, 'Default'),
  programming(0x02, 'Programming'),
  extended(0x03, 'Extended');

  const DiagSession(this.value, this.label);
  final int value;
  final String label;

  static DiagSession? fromValue(int v) {
    for (final s in values) {
      if (s.value == v) return s;
    }
    return null;
  }
}

enum ResetType {
  hardReset(0x01, 'Hard reset'),
  keyOffOnReset(0x02, 'Key off/on reset'),
  softReset(0x03, 'Soft reset');

  const ResetType(this.value, this.label);
  final int value;
  final String label;
}

enum RoutineControlType {
  start(0x01, 'Start'),
  stop(0x02, 'Stop'),
  requestResults(0x03, 'Results');

  const RoutineControlType(this.value, this.label);
  final int value;
  final String label;
}

class Nrc {
  Nrc._();
  static const int responsePending = 0x78;

  static String name(int nrc) => switch (nrc) {
        0x10 => 'generalReject',
        0x11 => 'serviceNotSupported',
        0x12 => 'subFunctionNotSupported',
        0x13 => 'incorrectMessageLengthOrInvalidFormat',
        0x14 => 'responseTooLong',
        0x21 => 'busyRepeatRequest',
        0x22 => 'conditionsNotCorrect',
        0x24 => 'requestSequenceError',
        0x25 => 'noResponseFromSubnetComponent',
        0x26 => 'failurePreventsExecutionOfRequestedAction',
        0x31 => 'requestOutOfRange',
        0x33 => 'securityAccessDenied',
        0x35 => 'invalidKey',
        0x36 => 'exceededNumberOfAttempts',
        0x37 => 'requiredTimeDelayNotExpired',
        0x70 => 'uploadDownloadNotAccepted',
        0x71 => 'transferDataSuspended',
        0x72 => 'generalProgrammingFailure',
        0x73 => 'wrongBlockSequenceCounter',
        0x78 => 'requestCorrectlyReceived-ResponsePending',
        0x7E => 'subFunctionNotSupportedInActiveSession',
        0x7F => 'serviceNotSupportedInActiveSession',
        0x81 => 'rpmTooHigh',
        0x82 => 'rpmTooLow',
        0x83 => 'engineIsRunning',
        0x84 => 'engineIsNotRunning',
        0x85 => 'engineRunTimeTooLow',
        0x86 => 'temperatureTooHigh',
        0x87 => 'temperatureTooLow',
        0x88 => 'vehicleSpeedTooHigh',
        0x89 => 'vehicleSpeedTooLow',
        0x8A => 'throttlePedalTooHigh',
        0x8B => 'throttlePedalTooLow',
        0x8C => 'transmissionRangeNotInNeutral',
        0x8D => 'transmissionRangeNotInGear',
        0x8F => 'brakeSwitchesNotClosed',
        0x90 => 'shifterLeverNotInPark',
        0x91 => 'torqueConverterClutchLocked',
        0x92 => 'voltageTooHigh',
        0x93 => 'voltageTooLow',
        _ => 'NRC 0x${nrc.toRadixString(16).padLeft(2, '0').toUpperCase()}',
      };
}

/// Standard identifiers from ISO 14229-1 Annex C and ISO 15031 / SAE J1979
/// mapped OBD PIDs (0xF4xx).
class StandardDid {
  StandardDid._();
  static const int activeDiagnosticSession = 0xF186;
  static const int sparePartNumber = 0xF187;
  static const int ecuSoftwareNumber = 0xF188;
  static const int ecuSoftwareVersion = 0xF189;
  static const int systemSupplierId = 0xF18A;
  static const int ecuManufacturingDate = 0xF18B;
  static const int ecuSerialNumber = 0xF18C;
  static const int vin = 0xF190;
  static const int ecuHardwareNumber = 0xF191;
  static const int supplierHardwareNumber = 0xF192;
  static const int supplierHardwareVersion = 0xF193;
  static const int supplierSoftwareNumber = 0xF194;
  static const int supplierSoftwareVersion = 0xF195;

  /// OBD PID 0x42 "Control module voltage", 2 bytes, 0.001 V/bit.
  static const int obdControlModuleVoltage = 0xF442;

  /// OBD PID 0xA4 "Transmission actual gear".
  static const int obdTransmissionActualGear = 0xF4A4;
}
