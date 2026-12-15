import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Radial gauge for transmission fluid temperature with colored bands
/// (cold / normal / hot).
class TempGauge extends StatelessWidget {
  const TempGauge({
    super.key,
    required this.value,
    this.min = -40,
    this.max = 160,
    this.normalFrom = 60,
    this.hotFrom = 120,
    this.label = 'ATF temp',
    this.unit = '°C',
  });

  final double? value;
  final double min;
  final double max;
  final double normalFrom;
  final double hotFrom;
  final String label;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AspectRatio(
      aspectRatio: 1.4,
      child: CustomPaint(
        painter: _GaugePainter(
          value: value,
          min: min,
          max: max,
          normalFrom: normalFrom,
          hotFrom: hotFrom,
          track: theme.colorScheme.surfaceContainerHighest,
          needle: theme.colorScheme.onSurface,
          tick: theme.colorScheme.onSurfaceVariant,
        ),
        child: Align(
          alignment: const Alignment(0, 0.55),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                value == null ? '--' : '${value!.toStringAsFixed(0)} $unit',
                style: theme.textTheme.headlineMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              Text(label, style: theme.textTheme.labelMedium),
            ],
          ),
        ),
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  _GaugePainter({
    required this.value,
    required this.min,
    required this.max,
    required this.normalFrom,
    required this.hotFrom,
    required this.track,
    required this.needle,
    required this.tick,
  });

  final double? value;
  final double min, max, normalFrom, hotFrom;
  final Color track, needle, tick;

  static const _start = math.pi * 0.75;
  static const _sweep = math.pi * 1.5;

  double _angle(double v) =>
      _start + _sweep * ((v.clamp(min, max) - min) / (max - min));

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.58);
    final radius = math.min(size.width / 2, size.height * 0.58) - 12;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final stroke = radius * 0.13;

    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.butt
      ..color = track;
    canvas.drawArc(rect, _start, _sweep, false, base);

    void band(double from, double to, Color c) {
      final a0 = _angle(from);
      canvas.drawArc(rect, a0, _angle(to) - a0, false, base..color = c);
    }

    band(min, normalFrom, const Color(0xFF4C8DF6));
    band(normalFrom, hotFrom, const Color(0xFF3BB273));
    band(hotFrom, max, const Color(0xFFE5484D));

    final tickPaint = Paint()
      ..color = tick
      ..strokeWidth = 1.5;
    final textStyle = TextStyle(color: tick, fontSize: radius * 0.1);
    for (var v = min; v <= max + 0.01; v += 20) {
      final a = _angle(v);
      final dir = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(center + dir * (radius - stroke / 2 - 4),
          center + dir * (radius - stroke / 2 - 12), tickPaint);
      final tp = TextPainter(
        text: TextSpan(text: v.toStringAsFixed(0), style: textStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      final p = center + dir * (radius - stroke / 2 - 24);
      tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
    }

    if (value != null) {
      final a = _angle(value!);
      final dir = Offset(math.cos(a), math.sin(a));
      final np = Paint()
        ..color = needle
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(center, center + dir * (radius - stroke), np);
      canvas.drawCircle(center, 6, np..style = PaintingStyle.fill);
    }
  }

  @override
  bool shouldRepaint(covariant _GaugePainter old) =>
      old.value != value || old.track != track || old.needle != needle;
}
