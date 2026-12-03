import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Amplitude-driven waveform for the voice overlay, ported from Kuber's
/// `QuickAddWaveform`: one controller drives idle shimmer and live mic level
/// scales the center-weighted bars inside a RepaintBoundary.
class VoiceWaveform extends StatefulWidget {
  const VoiceWaveform({
    required this.amplitude,
    required this.color,
    this.frozen = false,
    this.reducedMotion = false,
    super.key,
  });

  final ValueListenable<double> amplitude;
  final Color color;
  final bool frozen;
  final bool reducedMotion;

  static const int _barCount = 30;

  @override
  State<VoiceWaveform> createState() => _VoiceWaveformState();
}

class _VoiceWaveformState extends State<VoiceWaveform>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    if (!widget.reducedMotion) _controller.repeat();
  }

  @override
  void didUpdateWidget(VoiceWaveform old) {
    super.didUpdateWidget(old);
    if (widget.frozen || widget.reducedMotion) {
      if (_controller.isAnimating) _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.reducedMotion) {
      return RepaintBoundary(
        child: CustomPaint(
          size: const Size(double.infinity, 88),
          painter: _WavePainter(
            phase: 0,
            amplitude: 0.5,
            frozen: widget.frozen,
            reducedMotion: true,
            color: widget.color,
            barCount: VoiceWaveform._barCount,
          ),
        ),
      );
    }
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: Listenable.merge(<Listenable>[_controller, widget.amplitude]),
        builder: (BuildContext context, _) => CustomPaint(
          size: const Size(double.infinity, 88),
          painter: _WavePainter(
            phase: _controller.value,
            amplitude: widget.frozen ? 0.35 : widget.amplitude.value,
            frozen: widget.frozen,
            reducedMotion: false,
            color: widget.color,
            barCount: VoiceWaveform._barCount,
          ),
        ),
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  const _WavePainter({
    required this.phase,
    required this.amplitude,
    required this.frozen,
    required this.reducedMotion,
    required this.color,
    required this.barCount,
  });

  final double phase;
  final double amplitude;
  final bool frozen;
  final bool reducedMotion;
  final Color color;
  final int barCount;

  @override
  void paint(Canvas canvas, Size size) {
    const double barWidth = 4.0;
    final double slot = size.width / barCount;
    final double centerY = size.height / 2;
    final Paint paint = Paint()
      ..color = frozen ? color.withValues(alpha: 0.6) : color
      ..style = PaintingStyle.fill;

    for (int i = 0; i < barCount; i++) {
      final double barPhase = phase * 2 * math.pi + i * 0.55;
      final double edge = 1 - (2 * i / (barCount - 1) - 1).abs();
      final double envelope = 0.35 + 0.65 * edge;

      double factor;
      if (reducedMotion) {
        factor = 0.25 + 0.55 * (0.5 + 0.5 * math.sin(i * 1.3));
      } else {
        final double shimmer = 0.5 + 0.5 * math.sin(barPhase);
        factor = (0.18 + shimmer * 0.32) + amplitude * 0.9 * envelope;
      }
      factor = factor.clamp(0.05, 1.0);

      final double barHeight = (size.height * 0.9) * factor;
      final double x = i * slot + (slot - barWidth) / 2;
      final RRect rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, centerY - barHeight / 2, barWidth, barHeight),
        const Radius.circular(barWidth / 2),
      );
      canvas.drawRRect(rect, paint);
    }

    if (reducedMotion) {
      final Paint dotPaint = Paint()..color = color;
      canvas.drawCircle(Offset(size.width / 2, size.height + 14), 4, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _WavePainter old) =>
      old.phase != phase ||
      old.amplitude != amplitude ||
      old.frozen != frozen ||
      old.color != color;
}
