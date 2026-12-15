import 'dart:async';

/// Plug-in point for the SecurityAccess (0x27) seed/key calculation.
///
/// Implement this class with your workshop algorithm and register it in
/// `lib/uds/security/key_algorithm_registry.dart`. The UDS client never
/// contains algorithm details itself; it only requests the seed, calls
/// [computeKey] and sends the returned key.
abstract class SecurityKeyAlgorithm {
  const SecurityKeyAlgorithm();

  /// Human readable name shown in the UI.
  String get name;

  /// Computes the key for [seed] (the bytes following `67 <level>` in the
  /// positive response to the request-seed sub-function).
  ///
  /// May be asynchronous so implementations can call a hardware dongle, a
  /// platform channel or a remote signing service.
  FutureOr<List<int>> computeKey(List<int> seed);
}

/// Thrown by an algorithm that cannot produce a key (not configured,
/// cancelled by the user, dongle missing, ...).
class SecurityAlgorithmException implements Exception {
  SecurityAlgorithmException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Asks the operator for the key, e.g. computed with an external tool.
/// The UI supplies [prompt]; returning null cancels the unlock.
class ManualKeyEntryAlgorithm extends SecurityKeyAlgorithm {
  const ManualKeyEntryAlgorithm(this.prompt);

  final Future<List<int>?> Function(List<int> seed) prompt;

  @override
  String get name => 'Manual key entry';

  @override
  Future<List<int>> computeKey(List<int> seed) async {
    final key = await prompt(seed);
    if (key == null) {
      throw SecurityAlgorithmException('Key entry cancelled');
    }
    return key;
  }
}
