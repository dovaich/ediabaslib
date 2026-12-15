import 'package:flutter/material.dart';

import '../../transport/frame_logger.dart';

/// Monospace, auto-scrolling view of [FrameLogger] entries.
class HexLogView extends StatefulWidget {
  const HexLogView({super.key, required this.logger, this.channels});

  final FrameLogger logger;

  /// Only show these channels (null = all).
  final Set<String>? channels;

  @override
  State<HexLogView> createState() => _HexLogViewState();
}

class _HexLogViewState extends State<HexLogView> {
  final _scroll = ScrollController();
  bool _follow = true;

  @override
  void initState() {
    super.initState();
    widget.logger.addListener(_onLog);
    _scroll.addListener(() {
      if (!_scroll.hasClients) return;
      final atEnd = _scroll.position.pixels >= _scroll.position.maxScrollExtent - 24;
      if (atEnd != _follow) setState(() => _follow = atEnd);
    });
  }

  @override
  void didUpdateWidget(HexLogView old) {
    super.didUpdateWidget(old);
    if (old.logger != widget.logger) {
      old.logger.removeListener(_onLog);
      widget.logger.addListener(_onLog);
    }
  }

  void _onLog() {
    if (!mounted) return;
    setState(() {});
    if (_follow) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });
    }
  }

  @override
  void dispose() {
    widget.logger.removeListener(_onLog);
    _scroll.dispose();
    super.dispose();
  }

  Color _color(LogEntry e, ColorScheme cs) => switch (e.direction) {
        LogDirection.tx => const Color(0xFF4C8DF6),
        LogDirection.rx => const Color(0xFF3BB273),
        LogDirection.error => cs.error,
        LogDirection.info => cs.onSurfaceVariant,
      };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ch = widget.channels;
    final entries = ch == null
        ? widget.logger.entries.toList()
        : widget.logger.entries.where((e) => ch.contains(e.channel)).toList();
    return Stack(
      children: [
        ListView.builder(
          controller: _scroll,
          padding: const EdgeInsets.all(8),
          itemCount: entries.length,
          itemBuilder: (context, i) {
            final e = entries[i];
            return SelectableText(
              e.format(),
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                height: 1.35,
                color: _color(e, cs),
              ),
            );
          },
        ),
        if (!_follow)
          Positioned(
            right: 12,
            bottom: 12,
            child: FloatingActionButton.small(
              heroTag: null,
              onPressed: () {
                setState(() => _follow = true);
                _scroll.jumpTo(_scroll.position.maxScrollExtent);
              },
              child: const Icon(Icons.arrow_downward),
            ),
          ),
      ],
    );
  }
}
