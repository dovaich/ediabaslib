import 'security_key_algorithm.dart';

/// Your proprietary workshop seed/key algorithm goes here.
///
/// Replace the body of [computeKey] with your implementation. Until then it
/// refuses to produce a key, so the ECU never receives a made-up key (which
/// would burn an attempt and may trigger NRC 0x36 / 0x37 lockout).
///
/// Example of a finished implementation:
/// ```dart
/// @override
/// List<int> computeKey(List<int> seed) {
///   final key = List<int>.filled(seed.length, 0);
///   for (var i = 0; i < seed.length; i++) {
///     key[i] = myTransform(seed[i], i);
///   }
///   return key;
/// }
/// ```
class WorkshopKeyAlgorithm extends SecurityKeyAlgorithm {
  const WorkshopKeyAlgorithm({required this.level});

  /// The request-seed sub-function this instance is registered for
  /// (0x01, 0x11, ...). Lets one class serve several levels.
  final int level;

  @override
  String get name => 'Workshop algorithm (level 0x${level.toRadixString(16)})';

  @override
  List<int> computeKey(List<int> seed) {
    throw SecurityAlgorithmException(
        'WorkshopKeyAlgorithm is not implemented. Add your algorithm in '
        'lib/uds/security/workshop_key_algorithm.dart or choose '
        '"Manual key entry" in Settings.');
  }
}
