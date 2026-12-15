import 'dart:typed_data';

import '../core/hex.dart';
import 'uds_constants.dart';

class UdsResponse {
  UdsResponse({
    required this.request,
    required this.raw,
    required this.elapsed,
    this.pendingCount = 0,
  });

  final Uint8List request;

  /// Full UDS response including SID (positive) or 0x7F SID NRC (negative).
  final Uint8List raw;
  final Duration elapsed;

  /// How many 0x78 responsePending messages preceded the final answer.
  final int pendingCount;

  int get requestSid => request.isEmpty ? 0 : request[0];

  bool get isNegative => raw.length >= 3 && raw[0] == Sid.negativeResponse;

  bool get isPositive =>
      raw.isNotEmpty && raw[0] == ((requestSid + Sid.positiveOffset) & 0xFF);

  int? get nrc => isNegative ? raw[2] : null;

  String? get nrcName => isNegative ? Nrc.name(raw[2]) : null;

  /// Response bytes after the positive response SID.
  Uint8List get data =>
      raw.length > 1 ? Uint8List.sublistView(raw, 1) : Uint8List(0);

  String describe() {
    if (isNegative) {
      return 'NEGATIVE ${Sid.name(raw[1])}: ${Nrc.name(raw[2])} (0x${Hex.word(raw[2], 2)})';
    }
    if (isPositive) {
      return 'POSITIVE ${Sid.name(requestSid)} [${raw.length} bytes, ${elapsed.inMilliseconds} ms]';
    }
    return 'UNEXPECTED response ${Hex.encode(raw)}';
  }
}

class UdsException implements Exception {
  UdsException(this.message, {this.response});

  final String message;
  final UdsResponse? response;

  int? get nrc => response?.nrc;

  @override
  String toString() => message;
}

class UdsTimeoutException extends UdsException {
  UdsTimeoutException(super.message);
}
