import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/diag_controller.dart';
import '../../transport/diag_transport.dart';

class ConnectionBadge extends StatelessWidget {
  const ConnectionBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final diag = context.watch<DiagController>();
    final (color, text) = switch (diag.connectionState) {
      TransportState.connected => (const Color(0xFF3BB273), 'Connected'),
      TransportState.connecting => (const Color(0xFFF5A524), 'Connecting'),
      TransportState.error => (const Color(0xFFE5484D), 'Error'),
      TransportState.disconnected => (Colors.grey, 'Offline'),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(text, style: Theme.of(context).textTheme.labelLarge),
          if (diag.busy) ...[
            const SizedBox(width: 8),
            const SizedBox(
                width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
          ],
        ],
      ),
    );
  }
}
