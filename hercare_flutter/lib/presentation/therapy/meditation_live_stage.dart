import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_text_styles.dart';

/// Draws the current instruction from the same session cue as the narration.
class MeditationLiveStage extends StatelessWidget {
  const MeditationLiveStage({
    super.key,
    required this.activityId,
    required this.cue,
    required this.precedingCue,
    required this.motion,
    required this.remaining,
    required this.total,
    required this.reducedMotion,
  });

  final String activityId;
  final String? cue;
  final String? precedingCue;
  final Animation<double> motion;
  final int remaining;
  final int total;
  final bool reducedMotion;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final minutes = (remaining ~/ 60).toString().padLeft(2, '0');
    final seconds = (remaining % 60).toString().padLeft(2, '0');
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: const RadialGradient(
          center: Alignment(0, -.40),
          radius: 1.05,
          colors: [Color(0xFFDCE9DC), Color(0xFFFAF6EB)],
        ),
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        children: [
          ExcludeSemantics(
            child: RepaintBoundary(
              child: AspectRatio(
                aspectRatio: 320 / 155,
                child: CustomPaint(
                  key: ValueKey('meditationCue:${cue ?? 'ready'}'),
                  painter: _MeditationPainter(
                    activityId: activityId,
                    cue: cue,
                    precedingCue: precedingCue,
                    motion: motion,
                    reducedMotion: reducedMotion,
                  ),
                ),
              ),
            ),
          ),
          Text(
            '$minutes:$seconds',
            style: AppTextStyles.titleLarge.copyWith(
              color: const Color(0xFF285B50),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 10, 24, 20),
            child: LinearProgressIndicator(
              value: 1 - remaining / total,
              borderRadius: BorderRadius.circular(8),
              color: const Color(0xFF4E8C79),
              backgroundColor: const Color(0xFFD7E1D5),
            ),
          ),
        ],
      ),
    );
  }
}

class _MeditationPainter extends CustomPainter {
  _MeditationPainter({
    required this.activityId,
    required this.cue,
    required this.precedingCue,
    required this.motion,
    required this.reducedMotion,
  }) : super(repaint: motion);

  final String activityId;
  final String? cue;
  final String? precedingCue;
  final Animation<double> motion;
  final bool reducedMotion;

  static const _forest = Color(0xFF37695D);
  static const _sage = Color(0xFF79A795);
  static const _skin = Color(0xFFC78E72);
  static const _dark = Color(0xFF49445B);
  static const _ground = Color(0xFFBBCDC2);

  Paint _fill(Color color) => Paint()..color = color;

  void _stroke(Canvas canvas, Path path, Color color, double width) {
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = width,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 320, size.height / 155);
    final progress = motion.value;
    final relaxing = cue == 'muscle_release';
    final focus = relaxing ? precedingCue : cue;
    final engaged = switch (focus) {
      'muscle_hands' || 'muscle_shoulders' || 'muscle_feet' => true,
      _ => false,
    };
    final transition = reducedMotion ? 1.0 : Curves.easeOut.transform(progress);
    final effort = engaged ? (relaxing ? 1 - transition : transition) : 0.0;
    if (focus == 'muscle_hands') {
      _drawHand(canvas, effort);
      return;
    }
    _drawPerson(
      canvas,
      shoulderLift: focus == 'muscle_shoulders' ? effort * 6 : 0,
      footPress: focus == 'muscle_feet' ? effort * 3 : 0,
    );
    final anchors = switch (focus) {
      'scan_feet' || 'muscle_feet' => [
          Offset(145, 130 + effort * 3),
          Offset(175, 130 + effort * 3)
        ],
      'scan_legs' => [const Offset(132, 112), const Offset(188, 112)],
      'scan_hands' => [const Offset(134, 101), const Offset(186, 101)],
      'scan_shoulders' || 'muscle_shoulders' => [
          Offset(138, 62 - effort * 6),
          Offset(182, 62 - effort * 6)
        ],
      'scan_face' => [const Offset(160, 37)],
      'pause_focus' => [const Offset(160, 83)],
      'pause_widen' => [const Offset(160, 121)],
      'pause_notice' => [const Offset(160, 63)],
      _ => const <Offset>[],
    };
    for (final anchor in anchors) {
      final radius =
          focus == 'pause_widen' ? 17 + 15 * transition : 12 + 3 * transition;
      canvas.drawCircle(anchor, radius + (relaxing ? transition * 4 : 0),
          _fill(_sage.withValues(alpha: .21)));
      canvas.drawCircle(
          anchor,
          radius,
          Paint()
            ..color = _forest.withValues(alpha: .58)
            ..strokeWidth = 1.5
            ..style = PaintingStyle.stroke);
    }
    if (activityId == 'mindfulness' && cue == 'pause_widen') {
      // These marks indicate the room around the person without pacing breath.
      for (final x in [77.0, 243.0]) {
        final sceneColor = _sage.withValues(alpha: .65);
        canvas.drawCircle(Offset(x, 75), 2.5, _fill(sceneColor));
        canvas.drawCircle(
            Offset(x + (x < 160 ? -9 : 9), 87), 1.5, _fill(sceneColor));
      }
    }
  }

  void _drawPerson(
    Canvas canvas, {
    required double shoulderLift,
    required double footPress,
  }) {
    canvas.drawOval(const Rect.fromLTWH(86, 129, 148, 13), _fill(_ground));
    final shirt = Path()
      ..moveTo(160, 51)
      ..quadraticBezierTo(139, 52 - shoulderLift, 135, 65 - shoulderLift)
      ..quadraticBezierTo(131, 84, 143, 109)
      ..quadraticBezierTo(160, 122, 177, 109)
      ..quadraticBezierTo(189, 84, 185, 65 - shoulderLift)
      ..quadraticBezierTo(181, 52 - shoulderLift, 160, 51)
      ..close();
    canvas.drawPath(shirt, _fill(_sage));
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTRB(153, 43, 167, 59), const Radius.circular(4)),
      _fill(_skin),
    );
    canvas.drawOval(const Rect.fromLTRB(145, 18, 175, 51), _fill(_dark));
    canvas.drawOval(const Rect.fromLTRB(148, 24, 172, 51), _fill(_skin));
    canvas.drawCircle(const Offset(146, 23), 6, _fill(_dark));
    for (final side in [-1.0, 1.0]) {
      canvas.save();
      canvas.translate(160, 0);
      canvas.scale(side, 1);
      _stroke(
        canvas,
        Path()
          ..moveTo(14, 108)
          ..quadraticBezierTo(32, 105, 47, 117)
          ..quadraticBezierTo(49, 125 + footPress, 15, 130 + footPress),
        _dark,
        15,
      );
      _stroke(
        canvas,
        Path()
          ..moveTo(21, 67 - shoulderLift)
          ..quadraticBezierTo(28, 88, 27, 99),
        _forest,
        11,
      );
      canvas.drawOval(const Rect.fromLTRB(21, 96, 35, 105), _fill(_skin));
      canvas.restore();
    }
  }

  void _drawHand(Canvas canvas, double effort) {
    // Bending the fingers changes their path while the palm stays anchored.
    canvas.drawOval(const Rect.fromLTWH(107, 130, 106, 12), _fill(_ground));
    final palm = Path()
      ..moveTo(142, 130)
      ..quadraticBezierTo(143, 110, 131, 99)
      ..quadraticBezierTo(119, 87, 133, 79)
      ..quadraticBezierTo(153, 69, 174, 78)
      ..quadraticBezierTo(193, 85, 181, 110)
      ..quadraticBezierTo(176, 119, 179, 132)
      ..close();
    canvas.drawPath(palm, _fill(_skin));
    for (var finger = 0; finger < 4; finger++) {
      final x = 139.0 + finger * 12;
      final reach = [39.0, 51.0, 46.0, 35.0][finger];
      final curled = reach * (.30 + .70 * (1 - effort));
      _stroke(
        canvas,
        Path()
          ..moveTo(x, 88)
          ..quadraticBezierTo(
              x + 4 * effort, 83 - curled, x + 3 - 6 * effort, 81 - curled)
          ..quadraticBezierTo(x + 1 - 9 * effort, 81 - curled, x - 9 * effort,
              80 - curled + 22 * effort),
        _skin,
        10,
      );
    }
    _stroke(
      canvas,
      Path()
        ..moveTo(137, 95)
        ..quadraticBezierTo(123 + 8 * effort, 92 - 7 * effort,
            118 + 15 * effort, 79 + 5 * effort),
      _skin,
      11,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTRB(138, 121, 183, 138), const Radius.circular(5)),
      _fill(_forest),
    );
    if (effort < .99) {
      final alpha = math.min(.65, 1 - effort);
      _stroke(
        canvas,
        Path()
          ..moveTo(190, 95)
          ..quadraticBezierTo(202, 81, 203, 65),
        _sage.withValues(alpha: alpha),
        2,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MeditationPainter oldDelegate) =>
      activityId != oldDelegate.activityId ||
      cue != oldDelegate.cue ||
      precedingCue != oldDelegate.precedingCue ||
      motion != oldDelegate.motion ||
      reducedMotion != oldDelegate.reducedMotion;
}
