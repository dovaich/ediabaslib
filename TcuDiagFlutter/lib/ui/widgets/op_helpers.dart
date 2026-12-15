import 'package:flutter/material.dart';

import '../../core/hex.dart';

/// Runs [action] and reports success / failure in a SnackBar.
Future<T?> runOp<T>(
  BuildContext context,
  Future<T> Function() action, {
  String? success,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final cs = Theme.of(context).colorScheme;
  try {
    final r = await action();
    if (success != null) {
      messenger.showSnackBar(SnackBar(content: Text(success)));
    }
    return r;
  } catch (e) {
    messenger.showSnackBar(SnackBar(
      backgroundColor: cs.errorContainer,
      content: Text('$e', style: TextStyle(color: cs.onErrorContainer)),
    ));
    return null;
  }
}

Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirm = 'Run',
  bool destructive = false,
}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error)
              : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirm),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// Seed/key dialog for [KeySource.manualEntry].
Future<List<int>?> showKeyEntryDialog(BuildContext context, List<int> seed) {
  final ctrl = TextEditingController();
  String? error;
  return showDialog<List<int>>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('Security access'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Seed received from TCU:'),
            const SizedBox(height: 4),
            SelectableText(Hex.encode(seed),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 16)),
            const SizedBox(height: 16),
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Key (hex)',
                errorText: error,
                border: const OutlineInputBorder(),
              ),
              style: const TextStyle(fontFamily: 'monospace'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final key = Hex.tryDecode(ctrl.text);
              if (key == null || key.isEmpty) {
                setState(() => error = 'Enter an even number of hex digits');
                return;
              }
              Navigator.pop(ctx, key.toList());
            },
            child: const Text('Send key'),
          ),
        ],
      ),
    ),
  );
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
        child: Row(
          children: [
            Expanded(
              child: Text(text,
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(color: Theme.of(context).colorScheme.primary)),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      );
}
