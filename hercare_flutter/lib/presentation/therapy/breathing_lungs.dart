import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

enum BreathingGuideStyle { triangle, box, sigh, belly, steady }

/// Shows one marker per phase and the current amount of air in the lungs.
class BreathingLungs extends StatelessWidget {
  const BreathingLungs({
    super.key,
    required this.style,
    required this.phaseIndex,
    required this.phaseSeconds,
    required this.progress,
  });

  final BreathingGuideStyle style;
  final int? phaseIndex;
  final List<int> phaseSeconds;
  final Animation<double> progress;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: AspectRatio(
            aspectRatio: 4 / 3,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(0, -.15),
                    radius: .78,
                    colors: [Color(0xFFDDECE2), Color(0xFFF9F6EF)],
                  ),
                ),
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _GuidePainter(
                      style: style,
                      phaseIndex: phaseIndex,
                      phaseSeconds: phaseSeconds,
                      progress: progress,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

const _inhale = Color(0xFF327C70);
const _hold = Color(0xFF92652E);
const _exhale = Color(0xFF397587);
const _rest = Color(0xFF69758A);

class _Segment {
  _Segment(this.path, this.color) : metric = path.computeMetrics().single;

  final Path path;
  final PathMetric metric;
  final Color color;
}

_Segment _line(Offset from, Offset to, Color color) => _Segment(
      Path()
        ..moveTo(from.dx, from.dy)
        ..lineTo(to.dx, to.dy),
      color,
    );

// Guide points are shared at phase boundaries to avoid a jump on pause/resume.
final _tracks = <BreathingGuideStyle, List<_Segment>>{
  BreathingGuideStyle.triangle: [
    _line(const Offset(200, 257), const Offset(70, 58), _inhale),
    _line(const Offset(70, 58), const Offset(330, 58), _hold),
    _line(const Offset(330, 58), const Offset(200, 257), _exhale),
  ],
  BreathingGuideStyle.box: [
    _line(const Offset(87, 243), const Offset(87, 61), _inhale),
    _line(const Offset(87, 61), const Offset(313, 61), _hold),
    _line(const Offset(313, 61), const Offset(313, 243), _exhale),
    _line(const Offset(313, 243), const Offset(87, 243), _rest),
  ],
  BreathingGuideStyle.steady: [
    _Segment(
      Path()
        ..addArc(const Rect.fromLTRB(65, 48, 335, 257), math.pi / 2, math.pi),
      _inhale,
    ),
    _Segment(
      Path()
        ..addArc(const Rect.fromLTRB(65, 48, 335, 257), -math.pi / 2, math.pi),
      _exhale,
    ),
  ],
  BreathingGuideStyle.sigh: [
    _Segment(
      Path()
        ..moveTo(200, 256)
        ..cubicTo(70, 256, 41, 103, 159, 70),
      _inhale,
    ),
    _Segment(
      Path()
        ..moveTo(159, 70)
        ..quadraticBezierTo(185, 39, 220, 55),
      const Color(0xFF628041),
    ),
    _Segment(
      Path()
        ..moveTo(220, 55)
        ..cubicTo(354, 53, 383, 256, 200, 256),
      _exhale,
    ),
  ],
  BreathingGuideStyle.belly: [
    _Segment(
      Path()
        ..moveTo(83, 240)
        ..quadraticBezierTo(200, 282, 317, 240),
      _inhale,
    ),
    _Segment(
      Path()
        ..moveTo(317, 240)
        ..quadraticBezierTo(200, 201, 83, 240),
      _exhale,
    ),
  ],
};

class _GuidePainter extends CustomPainter {
  _GuidePainter({
    required this.style,
    required this.phaseIndex,
    required this.phaseSeconds,
    required this.progress,
  }) : super(repaint: progress);

  final BreathingGuideStyle style;
  final int? phaseIndex;
  final List<int> phaseSeconds;
  final Animation<double> progress;

  double _airLevel(double phase) {
    final eased = Curves.easeInOut.transform(phase);
    return switch ((style, phaseIndex)) {
      (_, null) => 0,
      (BreathingGuideStyle.sigh, 0) => .76 * eased,
      (BreathingGuideStyle.sigh, 1) => .76 + .24 * eased,
      (BreathingGuideStyle.box || BreathingGuideStyle.triangle, 1) => 1,
      (BreathingGuideStyle.box, 3) => 0,
      (_, 0) => eased,
      _ => 1 - eased,
    };
  }

  @override
  void paint(Canvas canvas, Size size) {
    final phase = progress.value.clamp(0.0, 1.0);
    final depth = _airLevel(phase);
    final segments = _tracks[style]!;
    final index = phaseIndex;
    final color = segments[index ?? 0].color;
    canvas.save();
    canvas.scale(size.width / 400, size.height / 300);
    final rail = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    for (final (i, segment) in segments.indexed) {
      rail.color = segment.color.withValues(alpha: .23);
      canvas.drawPath(segment.path, rail);
      final count = phaseSeconds[i];
      for (var tick = 1; tick < count; tick++) {
        final tangent = segment.metric
            .getTangentForOffset(segment.metric.length * tick / count)!;
        final normal = Offset(-tangent.vector.dy, tangent.vector.dx);
        canvas.drawLine(
            tangent.position - normal * 3, tangent.position + normal * 3, rail);
      }
      if (index == null || i > index) continue;
      final portion = i == index ? phase : 1.0;
      final traveled =
          segment.metric.extractPath(0, segment.metric.length * portion);
      canvas.drawPath(
        traveled,
        Paint()
          ..color = segment.color.withValues(alpha: i == index ? .91 : .55)
          ..strokeCap = StrokeCap.round
          ..strokeWidth = i == index ? 4 : 3
          ..style = PaintingStyle.stroke,
      );
    }
    for (final segment in segments) {
      canvas.drawCircle(
        segment.metric.getTangentForOffset(0)!.position,
        3.4,
        Paint()..color = segment.color.withValues(alpha: .52),
      );
    }

    if (style == BreathingGuideStyle.belly) {
      final belly = Path()
        ..moveTo(142, 204)
        ..quadraticBezierTo(200, 177 + 22 * depth, 258, 204);
      canvas.drawPath(
        belly,
        Paint()
          ..color = const Color(0xFFAE7753)
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke,
      );
    }
    canvas.save();
    final (lungsY, lungScale) = switch (style) {
      BreathingGuideStyle.triangle => (123.0, .55),
      BreathingGuideStyle.belly => (137.0, .66),
      _ => (147.0, .73),
    };
    canvas.translate(200, lungsY);
    canvas.scale(lungScale);
    _lungs(canvas, depth);
    canvas.restore();

    final active = segments[index ?? 0];
    final marker = active.metric
        .getTangentForOffset(
            active.metric.length * (index == null ? 0 : phase))!
        .position;
    canvas.drawCircle(
        marker, 15, Paint()..color = color.withValues(alpha: .13));
    canvas.drawCircle(marker, 8.2, Paint()..color = color);
    canvas.drawCircle(marker, 4.4, Paint()..color = const Color(0xFFFFFDF6));
    canvas.restore();
  }

  void _lungs(Canvas canvas, double depth) {
    final airway = Paint()..color = const Color(0xFF78A698);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(-8, -93, 8, -15),
        const Radius.circular(8),
      ),
      airway,
    );
    final trachea = Paint()
      ..color = const Color(0xFFB1CEC0)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (var y = -79; y <= -34; y += 9) {
      canvas.drawLine(
          Offset(-4, y.toDouble()), Offset(4, y.toDouble()), trachea);
    }
    for (final side in [-1, 1]) {
      _lobe(canvas, side, depth);
    }
  }

  void _lobe(Canvas canvas, int side, double depth) {
    canvas.save();
    canvas.scale(side * (.92 + .07 * depth), .92 + .09 * depth);
    final silhouette = Path()
      ..moveTo(29, -58)
      ..cubicTo(39, -64, 66, -39, 84, -4)
      ..cubicTo(99, 25, 111, 65, 94, 86)
      ..cubicTo(80, 103, 57, 82, 40, 79)
      ..cubicTo(23, 75, 18, 65, 19, 45)
      ..cubicTo(20, 18, 7, -10, 12, -26)
      ..cubicTo(16, -39, 17, -57, 29, -58)
      ..close();
    final bounds = silhouette.getBounds();
    canvas.drawPath(silhouette, Paint()..color = const Color(0xFFD1E2D6));
    if (depth > 0) {
      final top = bounds.bottom - bounds.height * depth;
      final fill = Rect.fromLTRB(bounds.left, top, bounds.right, bounds.bottom);
      canvas.save();
      canvas.clipPath(silhouette);
      canvas.drawRect(
        fill,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF88BAA4), Color(0xFF47887D)],
          ).createShader(fill),
      );
      canvas.restore();
    }
    canvas.drawPath(
      silhouette,
      Paint()
        ..color = const Color(0xFF638C7E)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    final vessels = Path()
      ..moveTo(0, -24)
      ..cubicTo(9, -6, 35, -1, 49, 20)
      ..cubicTo(56, 33, 61, 49, 67, 61)
      ..moveTo(33, 4)
      ..cubicTo(32, -11, 40, -26, 44, -36)
      ..moveTo(48, 20)
      ..cubicTo(62, 10, 72, 17, 79, 28)
      ..moveTo(59, 40)
      ..cubicTo(53, 45, 47, 54, 46, 64);
    canvas.drawPath(
      vessels,
      Paint()
        ..color = const Color(0xA9F4FAED)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.8
        ..strokeCap = StrokeCap.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _GuidePainter oldDelegate) =>
      style != oldDelegate.style ||
      phaseIndex != oldDelegate.phaseIndex ||
      progress != oldDelegate.progress ||
      !listEquals(phaseSeconds, oldDelegate.phaseSeconds);
}
