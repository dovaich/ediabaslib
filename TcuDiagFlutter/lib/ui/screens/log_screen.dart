import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../transport/frame_logger.dart';
import '../widgets/hex_log_view.dart';

/// Raw Tx/Rx frame console.
class LogScreen extends StatefulWidget {
  const LogScreen({super.key});

  @override
  State<LogScreen> createState() => _LogScreenState();
}

class _LogScreenState extends State<LogScreen> {
  static const _all = {'TCP', 'UDS', 'APP'};
  Set<String> _channels = {'TCP', 'UDS'};

  @override
  Widget build(BuildContext context) {
    final logger = context.read<FrameLogger>();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              for (final c in _all)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    label: Text(c),
                    selected: _channels.contains(c),
                    onSelected: (v) => setState(() {
                      _channels = {..._channels};
                      v ? _channels.add(c) : _channels.remove(c);
                    }),
                  ),
                ),
              const Spacer(),
              PopupMenuButton<String>(
                onSelected: (v) {
                  switch (v) {
                    case 'tp':
                      setState(() => logger.logTesterPresent = !logger.logTesterPresent);
                    case 'pause':
                      setState(() => logger.paused = !logger.paused);
                    case 'copy':
                      Clipboard.setData(ClipboardData(text: logger.export()));
                      ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('${logger.length} lines copied')));
                    case 'clear':
                      logger.clear();
                  }
                },
                itemBuilder: (_) => [
                  CheckedPopupMenuItem(
                      value: 'tp',
                      checked: logger.logTesterPresent,
                      child: const Text('Log TesterPresent')),
                  CheckedPopupMenuItem(
                      value: 'pause', checked: logger.paused, child: const Text('Pause')),
                  const PopupMenuItem(value: 'copy', child: Text('Copy all')),
                  const PopupMenuItem(value: 'clear', child: Text('Clear')),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ColoredBox(
            color: Theme.of(context).colorScheme.surfaceContainerLowest,
            child: HexLogView(logger: logger, channels: _channels),
          ),
        ),
      ],
    );
  }
}
