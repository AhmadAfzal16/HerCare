import 'dart:math';
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';
import 'bubble_board.dart';

typedef _BubbleStyle = ({
  Color fill,
  Color edge,
  IconData icon,
  String en,
  String ur
});

const _styles = <BubbleColor, _BubbleStyle>{
  BubbleColor.lavender: (
    fill: Color(0xFFDCCCFF),
    edge: Color(0xFF7153AE),
    icon: Icons.diamond_outlined,
    en: 'Lavender',
    ur: 'جامنی',
  ),
  BubbleColor.mint: (
    fill: Color(0xFFAEE8D4),
    edge: Color(0xFF227665),
    icon: Icons.circle_outlined,
    en: 'Mint',
    ur: 'سبز',
  ),
  BubbleColor.coral: (
    fill: Color(0xFFFFBECE),
    edge: Color(0xFFAD4765),
    icon: Icons.add_rounded,
    en: 'Coral',
    ur: 'گلابی',
  ),
  BubbleColor.honey: (
    fill: Color(0xFFFFDE9D),
    edge: Color(0xFF946213),
    icon: Icons.change_history_rounded,
    en: 'Honey',
    ur: 'سنہری',
  ),
};

class BubbleShooter extends StatefulWidget {
  const BubbleShooter(
      {super.key, required this.isUrdu, required this.onRemaining});

  final bool isUrdu;
  final ValueChanged<int> onRemaining;

  @override
  State<BubbleShooter> createState() => _BubbleShooterState();
}

class _BubbleShooterState extends State<BubbleShooter>
    with SingleTickerProviderStateMixin {
  final _board = BubbleBoard();
  final _random = Random();
  late final _motion = AnimationController(vsync: this);
  BubbleColor _current = BubbleColor.lavender;
  BubbleColor _next = BubbleColor.mint;
  PathMetric? _flight;
  BubbleClear? _effect;
  double _angle = 0;
  bool _blocked = false;

  bool get _finished => _blocked || _board.atLimit || _board.bubbles.isEmpty;
  bool get _canShoot => !_finished && _flight == null && _effect == null;

  String _name(BubbleColor color) {
    final style = _styles[color]!;
    return widget.isUrdu ? style.ur : style.en;
  }

  String _aimLabel(double angle) {
    final degrees = (angle.abs() * 180 / pi).round();
    if (degrees == 0) return widget.isUrdu ? 'سیدھا' : 'Straight ahead';
    final direction = angle < 0
        ? (widget.isUrdu ? 'بائیں' : 'left')
        : (widget.isUrdu ? 'دائیں' : 'right');
    return widget.isUrdu
        ? '$direction $degrees درجے'
        : '$degrees degrees $direction';
  }

  void _aim(double angle) {
    if (_canShoot) setState(() => _angle = angle);
  }

  void _swap() {
    if (!_canShoot) return;
    setState(() {
      final previous = _current;
      _current = _next;
      _next = previous;
    });
  }

  void _reload() {
    final available = _board.bubbles.values.toSet();
    if (available.isEmpty) return;
    _current = available.contains(_next)
        ? _next
        : available.elementAt(_random.nextInt(available.length));
    final other = available.where((color) => color != _current).toList();
    _next = other.isEmpty ? _current : other[_random.nextInt(other.length)];
  }

  Future<void> _shoot(double angle) async {
    if (!_canShoot) return;
    final shot = _board.trace(angle);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final shotColor = _current;

    try {
      if (!reducedMotion) {
        final path = Path()..addPolygon(shot.path, false);
        if (shot.landing case final cell?) {
          final landing = BubbleBoard.center(cell);
          path.lineTo(landing.dx, landing.dy);
        }
        final flight = path.computeMetrics().first;
        setState(() {
          _angle = angle;
          _flight = flight;
        });
        _motion.duration = Duration(
            milliseconds: (flight.length * 25).round().clamp(140, 620));
        await _motion.forward(from: 0).orCancel;
        if (!mounted) return;
      }

      final clear = _board.land(shot.landing, shotColor);
      final showEffect = !reducedMotion && clear.popped.isNotEmpty;
      setState(() {
        _angle = angle;
        _flight = null;
        _blocked = shot.landing == null;
        _effect = showEffect ? clear : null;
        _reload();
      });
      if (showEffect) {
        _motion.duration = const Duration(milliseconds: 460);
        await _motion.forward(from: 0).orCancel;
        if (!mounted) return;
        setState(() => _effect = null);
      }
      widget.onRemaining(_board.bubbles.length);
    } on TickerCanceled {
      // Restarting or leaving the page disposes this round.
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final urdu = widget.isUrdu;
    final colors = Theme.of(context).colorScheme;
    final aim = _canShoot ? _board.trace(_angle) : null;
    final aimRight = min(_angle + .12, BubbleBoard.maxAim);
    final aimLeft = max(_angle - .12, -BubbleBoard.maxAim);
    final nextStyle = _styles[_next]!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(builder: (context, constraints) {
          final scale = constraints.maxWidth / BubbleBoard.width;
          double angle(Offset local) => BubbleBoard.aimAngle(local / scale);
          return Semantics(
            button: true,
            enabled: _canShoot,
            label: urdu
                ? 'بلبلوں کا بورڈ۔ موجودہ بلبلہ: ${_name(_current)}'
                : 'Bubble board. Current bubble: ${_name(_current)}',
            value: _aimLabel(_angle),
            increasedValue: _canShoot ? _aimLabel(aimRight) : null,
            decreasedValue: _canShoot ? _aimLabel(aimLeft) : null,
            hint: urdu
                ? 'نشانہ بدلنے کے لیے اوپر یا نیچے سوائپ کریں، پھر دو بار چھوئیں۔'
                : 'Swipe up or down to adjust aim. Double-tap to shoot.',
            onIncrease: _canShoot ? () => _aim(aimRight) : null,
            onDecrease: _canShoot ? () => _aim(aimLeft) : null,
            onTap: _canShoot ? () => _shoot(_angle) : null,
            child: GestureDetector(
              excludeFromSemantics: true,
              onTapDown: (event) => _aim(angle(event.localPosition)),
              onTapUp: (event) => _shoot(angle(event.localPosition)),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: AspectRatio(
                  aspectRatio: BubbleBoard.width / BubbleBoard.height,
                  child: RepaintBoundary(
                    child: CustomPaint(
                      key: const ValueKey('bubble-board'),
                      painter: _BubblePainter(
                        colors: colors,
                        bubbles: _board.bubbles,
                        angle: _angle,
                        current: _current,
                        dottedAim: aim?.path,
                        flight: _flight,
                        effect: _effect,
                        progress: _motion,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }),
        const SizedBox(height: 10),
        if (!_finished)
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.center,
            children: [
              Chip(
                avatar: CircleAvatar(
                  backgroundColor: nextStyle.fill,
                  child: Icon(nextStyle.icon, color: nextStyle.edge, size: 15),
                ),
                label: Text(
                    urdu ? 'اگلا: ${_name(_next)}' : 'Next: ${_name(_next)}'),
              ),
              TextButton.icon(
                onPressed: _canShoot && _current != _next ? _swap : null,
                icon: const Icon(Icons.swap_horiz_rounded),
                label: Text(urdu ? 'بلبلے بدلیں' : 'Swap bubbles'),
              ),
            ],
          ),
        if (_blocked || _board.atLimit)
          Text(
            urdu
                ? 'بورڈ بھر گیا۔ دوبارہ کھیلنے کے لیے نیا کھیل شروع کریں۔'
                : 'The board is full. Start a new round to try again.',
            textAlign: TextAlign.center,
          ),
      ],
    );
  }
}

class _BubblePainter extends CustomPainter {
  _BubblePainter({
    required this.colors,
    required this.bubbles,
    required this.angle,
    required this.current,
    required this.dottedAim,
    required this.flight,
    required this.effect,
    required this.progress,
  }) : super(repaint: progress);

  final ColorScheme colors;
  final Map<BubbleCell, BubbleColor> bubbles;
  final double angle;
  final BubbleColor current;
  final List<Offset>? dottedAim;
  final PathMetric? flight;
  final BubbleClear? effect;
  final Animation<double> progress;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / BubbleBoard.width);
    const area = Rect.fromLTWH(0, 0, BubbleBoard.width, BubbleBoard.height);
    final background = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [colors.primaryContainer, colors.surfaceContainer],
    );
    canvas.drawRect(area, Paint()..shader = background.createShader(area));
    final rails = Paint()
      ..color = colors.onPrimaryContainer.withValues(alpha: .18);
    canvas.drawRect(const Rect.fromLTWH(0, 0, BubbleBoard.width, .28), rails);
    canvas.drawRect(const Rect.fromLTWH(0, 0, .12, BubbleBoard.height), rails);
    canvas.drawRect(
        const Rect.fromLTWH(
            BubbleBoard.width - .12, 0, .12, BubbleBoard.height),
        rails);

    if (dottedAim case final points?) {
      final track = (Path()..addPolygon(points, false)).computeMetrics().first;
      final dotPaint = Paint()
        ..color = colors.onPrimaryContainer.withValues(alpha: .35);
      for (var distance = 2.6; distance < track.length; distance += .61) {
        final position = track.getTangentForOffset(distance)!.position;
        canvas.drawCircle(position, .065, dotPaint);
      }
    }

    final limit = BubbleBoard.center((BubbleBoard.rowCount - 1, 0)).dy +
        BubbleBoard.radius;
    for (var x = .45; x < BubbleBoard.width - .45; x += .8) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(x, limit, .38, .08), const Radius.circular(.04)),
        rails,
      );
    }

    for (final MapEntry(key: cell, value: color) in bubbles.entries) {
      _bubble(canvas, BubbleBoard.center(cell), color);
    }
    _launcher(canvas);

    if (flight case final track?) {
      _bubble(
          canvas,
          track.getTangentForOffset(track.length * progress.value)!.position,
          current);
    }
    if (effect case final clear?) {
      final value = progress.value;
      for (final MapEntry(key: cell, value: color) in clear.popped.entries) {
        _bubble(canvas, BubbleBoard.center(cell), color,
            scale: 1 - value * .9, opacity: 1 - value);
      }
      for (final MapEntry(key: cell, value: color) in clear.falling.entries) {
        final center = BubbleBoard.center(cell);
        final distance = (BubbleBoard.height + 1 - center.dy) * value * value;
        _bubble(
            canvas,
            center.translate((cell.$2.isEven ? -.4 : .4) * value, distance),
            color,
            opacity: 1 - value * .28);
      }
    }
    canvas.restore();
  }

  void _launcher(Canvas canvas) {
    const center = BubbleBoard.launchPoint;
    canvas.drawCircle(
        center, 1.38, Paint()..color = colors.primary.withValues(alpha: .14));
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTRB(-.56, -2.25, .56, .18),
          const Radius.circular(.32)),
      Paint()..color = colors.primary,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTRB(-.68, -2.34, .68, -1.99),
          const Radius.circular(.16)),
      Paint()..color = colors.tertiary,
    );
    canvas.restore();
    if (flight == null) _bubble(canvas, center, current, scale: .90);
  }

  void _bubble(Canvas canvas, Offset position, BubbleColor color,
      {double scale = 1, double opacity = 1}) {
    final style = _styles[color]!;
    const r = BubbleBoard.radius;
    canvas.save();
    canvas.translate(position.dx, position.dy);
    canvas.scale(scale);
    const bounds = Rect.fromLTRB(-r, -r, r, r);
    final fill = RadialGradient(
      center: const Alignment(-.38, -.51),
      radius: 1.02,
      colors: [
        Color.lerp(style.fill, Colors.white, .55)!.withValues(alpha: opacity),
        style.fill.withValues(alpha: opacity),
        Color.lerp(style.fill, style.edge, .34)!.withValues(alpha: opacity),
      ],
      stops: const [0, .52, 1],
    );
    canvas.drawCircle(
        Offset.zero, r, Paint()..shader = fill.createShader(bounds));
    final outline = Paint()
      ..color = style.edge.withValues(alpha: opacity)
      ..strokeWidth = .095
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(Offset.zero, r - .045, outline);
    const markCenter = Offset(0, .07);
    switch (color) {
      case BubbleColor.lavender:
        canvas.drawPath(
            Path()
              ..addPolygon(const [
                Offset(0, -.27),
                Offset(.32, .07),
                Offset(0, .41),
                Offset(-.32, .07)
              ], true),
            outline);
      case BubbleColor.mint:
        canvas.drawCircle(markCenter, .27, outline);
      case BubbleColor.coral:
        canvas.drawLine(
            const Offset(-.27, .07), const Offset(.27, .07), outline);
        canvas.drawLine(const Offset(0, -.20), const Offset(0, .34), outline);
      case BubbleColor.honey:
        canvas.drawPath(
            Path()
              ..addPolygon(
                  const [Offset(0, -.27), Offset(.33, .31), Offset(-.33, .31)],
                  true),
            outline);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _BubblePainter oldDelegate) => true;
}
