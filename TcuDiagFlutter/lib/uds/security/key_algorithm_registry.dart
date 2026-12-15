import 'security_key_algorithm.dart';
import 'workshop_key_algorithm.dart';

enum KeySource { workshopAlgorithm, manualEntry }

/// Resolves which [SecurityKeyAlgorithm] handles a given security level.
///
/// To add another algorithm (e.g. a different one per level), extend
/// [workshopAlgorithmFor].
class KeyAlgorithmRegistry {
  KeyAlgorithmRegistry({required this.manualPrompt});

  final Future<List<int>?> Function(List<int> seed) manualPrompt;

  KeySource source = KeySource.manualEntry;

  SecurityKeyAlgorithm workshopAlgorithmFor(int level) =>
      WorkshopKeyAlgorithm(level: level);

  SecurityKeyAlgorithm resolve(int level) => switch (source) {
        KeySource.workshopAlgorithm => workshopAlgorithmFor(level),
        KeySource.manualEntry => ManualKeyEntryAlgorithm(manualPrompt),
      };
}
