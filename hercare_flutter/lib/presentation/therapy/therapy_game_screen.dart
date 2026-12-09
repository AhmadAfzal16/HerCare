import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/language_provider.dart';
import 'activity_clock.dart';
import 'bubble_board.dart';
import 'bubble_shooter.dart';
import 'therapy_completion_sheet.dart';

class TherapyGameScreen extends StatelessWidget {
  const TherapyGameScreen({super.key, required this.gameId});

  final String gameId;

  @override
  Widget build(BuildContext context) => switch (gameId) {
        'breathing_bubbles' => const _BubbleShooterScreen(),
        'color_calm' => const _ColorCalmScreen(),
        'domestic_puzzle' => const _PeacefulHomeScreen(),
        _ => const _MemoryMatchScreen(),
      };
}

class _BubbleShooterScreen extends StatefulWidget {
  const _BubbleShooterScreen();

  @override
  State<_BubbleShooterScreen> createState() => _BubbleShooterScreenState();
}

class _BubbleShooterScreenState extends State<_BubbleShooterScreen> {
  static final _startingCount =
      BubbleBoard.opening.join().replaceAll('.', '').length;
  int _remaining = _startingCount;
  int _round = 0;

  @override
  Widget build(BuildContext context) {
    final isUrdu = context.watch<LanguageProvider>().isUrdu;
    return _GamePage(
      activityId: 'breathing_bubbles',
      title: isUrdu ? 'بلبلوں کا کھیل' : 'Bubble Shooter',
      instruction: isUrdu
          ? 'نشانہ لگانے اور بلبلہ چھوڑنے کے لیے بورڈ کو چھوئیں۔ ایک رنگ کے تین بلبلے ملائیں۔'
          : 'Tap to aim and shoot. Match three of the same color.',
      progress:
          isUrdu ? 'باقی بلبلے: $_remaining' : 'Bubbles left: $_remaining',
      complete: _remaining == 0,
      onRestart: () => setState(() {
        _remaining = _startingCount;
        _round++;
      }),
      child: BubbleShooter(
        key: ValueKey(_round),
        isUrdu: isUrdu,
        onRemaining: (count) => setState(() => _remaining = count),
      ),
    );
  }
}

class _MemoryMatchScreen extends StatefulWidget {
  const _MemoryMatchScreen();

  @override
  State<_MemoryMatchScreen> createState() => _MemoryMatchScreenState();
}

class _MemoryMatchScreenState extends State<_MemoryMatchScreen> {
  static const _symbols = [
    (Icons.local_florist_rounded, 'Flower', 'پھول'),
    (Icons.nightlight_rounded, 'Moon', 'چاند'),
    (Icons.spa_rounded, 'Leaf', 'پتا'),
    (Icons.favorite_rounded, 'Heart', 'دل'),
    (Icons.wb_sunny_rounded, 'Sun', 'سورج'),
    (Icons.umbrella_rounded, 'Umbrella', 'چھتری'),
  ];

  late List<int> _cards = _shuffle();
  final Set<int> _matched = {};
  final List<int> _open = [];
  Timer? _hideCards;

  List<int> _shuffle() =>
      List.generate(_symbols.length * 2, (index) => index ~/ 2)..shuffle();

  void _restart() {
    _hideCards?.cancel();
    setState(() {
      _cards = _shuffle();
      _matched.clear();
      _open.clear();
    });
  }

  void _flip(int index) {
    if (_open.length == 2 ||
        _open.contains(index) ||
        _matched.contains(index)) {
      return;
    }
    setState(() {
      _open.add(index);
      if (_open.length < 2) return;
      if (_cards[_open.first] == _cards[_open.last]) {
        _matched.addAll(_open);
        _open.clear();
      } else {
        _hideCards = Timer(const Duration(milliseconds: 1050), () {
          setState(_open.clear);
        });
      }
    });
  }

  @override
  void dispose() {
    _hideCards?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isUrdu = context.watch<LanguageProvider>().isUrdu;
    final colors = Theme.of(context).colorScheme;
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 170);
    final pairs = _matched.length ~/ 2;
    final total = _symbols.length;
    return _GamePage(
      activityId: 'memory_match',
      title: isUrdu ? 'جوڑے تلاش کریں' : 'Memory Match',
      instruction: isUrdu
          ? 'دو کارڈ کھولیں اور ایک جیسے چھ جوڑے تلاش کریں۔'
          : 'Turn over two cards at a time to find six matching pairs.',
      progress: isUrdu ? '$pairs / $total جوڑے' : '$pairs of $total pairs',
      complete: pairs == total,
      onRestart: _restart,
      child: _GameGrid(
        columns: 3,
        aspectRatio: 1.22,
        children: List.generate(_cards.length, (index) {
          final matched = _matched.contains(index);
          final open = _open.contains(index);
          final visible = matched || open;
          final symbol = _symbols[_cards[index]];
          final name = isUrdu ? symbol.$3 : symbol.$2;
          final canFlip = !visible && _open.length < 2;
          return Semantics(
            label: visible
                ? (matched
                    ? (isUrdu ? '$name، جوڑا مل گیا' : '$name, matched')
                    : name)
                : (isUrdu ? 'کارڈ ${index + 1}' : 'Card ${index + 1}'),
            button: true,
            enabled: canFlip,
            child: Material(
              color: matched
                  ? colors.tertiaryContainer
                  : visible
                      ? colors.primaryContainer
                      : colors.surfaceContainerHighest,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: colors.outlineVariant),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: ValueKey('memory-$index'),
                onTap: canFlip ? () => _flip(index) : null,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(
                      child: AnimatedSwitcher(
                        duration: motion,
                        transitionBuilder: (child, animation) =>
                            ScaleTransition(scale: animation, child: child),
                        child: Icon(
                          visible ? symbol.$1 : Icons.question_mark_rounded,
                          key: ValueKey(visible),
                          color: matched
                              ? colors.onTertiaryContainer
                              : visible
                                  ? colors.onPrimaryContainer
                                  : colors.onSurfaceVariant,
                          size: 36,
                        ),
                      ),
                    ),
                    if (matched)
                      PositionedDirectional(
                        top: 6,
                        end: 6,
                        child: Icon(Icons.check_rounded,
                            size: 15, color: colors.onTertiaryContainer),
                      ),
                  ],
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

class _ColorCalmScreen extends StatefulWidget {
  const _ColorCalmScreen();

  @override
  State<_ColorCalmScreen> createState() => _ColorCalmScreenState();
}

class _ColorCalmScreenState extends State<_ColorCalmScreen> {
  static const _rounds = 6;
  static const _choices = [
    ('Purple', 'جامنی', Color(0xFF875CCD)),
    ('Pink', 'گلابی', Color(0xFFD95887)),
    ('Blue', 'نیلا', Color(0xFF397FC6)),
    ('Green', 'سبز', Color(0xFF438F64)),
  ];
  final _random = Random();
  final _deck = <int>[];
  late int _missing = _nextMissing();
  late List<int> _visible = _pictureColors(_missing);
  int _score = 0;
  bool _retry = false;

  int _nextMissing({int? previous}) {
    if (_deck.isEmpty) {
      _deck.addAll(
          List.generate(_choices.length, (index) => index)..shuffle(_random));
      if (_deck.last == previous) _deck.insert(0, _deck.removeLast());
    }
    return _deck.removeLast();
  }

  List<int> _pictureColors(int missing) => [
        for (var index = 0; index < _choices.length; index++)
          if (index != missing) index,
      ]..shuffle(_random);

  void _select(int index) {
    if (_score == _rounds) return;
    setState(() {
      _retry = index != _missing;
      if (_retry) return;
      _score++;
      if (_score < _rounds) {
        _missing = _nextMissing(previous: _missing);
        _visible = _pictureColors(_missing);
      }
    });
  }

  void _restart() {
    setState(() {
      _deck.clear();
      _score = 0;
      _retry = false;
      _missing = _nextMissing();
      _visible = _pictureColors(_missing);
    });
  }

  @override
  Widget build(BuildContext context) {
    final isUrdu = context.watch<LanguageProvider>().isUrdu;
    final complete = _score == _rounds;
    String name(int index) => isUrdu ? _choices[index].$2 : _choices[index].$1;
    final colorNames = _visible.map(name).join(isUrdu ? '، ' : ', ');
    return _GamePage(
      activityId: 'color_calm',
      title: isUrdu ? 'پرسکون رنگ' : 'Color Calm',
      instruction: isUrdu
          ? 'تصویر میں کون سا رنگ نہیں ہے؟'
          : 'Which color is missing from the picture?',
      progress: isUrdu
          ? '$_score / $_rounds تصویریں'
          : '$_score of $_rounds pictures',
      complete: complete,
      onRestart: _restart,
      child: complete
          ? const SizedBox.shrink()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 210),
                  child: Semantics(
                    key: ValueKey('color-picture-$_score'),
                    image: true,
                    label: isUrdu
                        ? 'تصویر میں یہ رنگ ہیں: $colorNames'
                        : 'Picture colors: $colorNames',
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(22),
                      child: AspectRatio(
                        aspectRatio: 1.85,
                        child: CustomPaint(
                          painter: _CalmPicturePainter(
                            palette: [
                              for (final color in _visible) _choices[color].$3
                            ],
                            scene: _score % 3,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                LayoutBuilder(builder: (context, constraints) {
                  const gap = 10.0;
                  final twoColumns = constraints.maxWidth >= 225 &&
                      MediaQuery.textScalerOf(context).scale(14) <= 21;
                  final width = twoColumns
                      ? (constraints.maxWidth - gap) / 2
                      : constraints.maxWidth;
                  return Wrap(
                    spacing: gap,
                    runSpacing: 6,
                    children: [
                      for (var index = 0; index < _choices.length; index++)
                        SizedBox(
                          width: width,
                          child: OutlinedButton.icon(
                            key: ValueKey('color-$index'),
                            onPressed: () => _select(index),
                            icon: DecoratedBox(
                              decoration: BoxDecoration(
                                color: _choices[index].$3,
                                shape: BoxShape.circle,
                              ),
                              child: const SizedBox.square(dimension: 18),
                            ),
                            label: Text(name(index)),
                          ),
                        ),
                    ],
                  );
                }),
                if (_retry) _RetryLabel(isUrdu: isUrdu),
              ],
            ),
    );
  }
}

class _CalmPicturePainter extends CustomPainter {
  const _CalmPicturePainter({required this.palette, required this.scene});

  final List<Color> palette;
  final int scene;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 360, size.height / 194);
    final brush = Paint()..isAntiAlias = true;
    const paper = Colors.white;
    const ink = Color(0xFF574F47);
    canvas.drawRect(const Rect.fromLTWH(0, 0, 360, 194),
        brush..color = const Color(0xFFFAF6ED));

    switch (scene) {
      case 0:
        // Three paper flowers. The stems stay neutral so only the petals
        // count as colors on the board.
        for (final (index, (center, radius)) in [
          (const Offset(90, 101), 24.0),
          (const Offset(181, 62), 31.0),
          (const Offset(270, 95), 26.0),
        ].indexed) {
          final stem = Path()
            ..moveTo(center.dx, center.dy)
            ..quadraticBezierTo(center.dx + 12, 145, center.dx - 4, 173);
          canvas.drawPath(
              stem,
              Paint()
                ..color = ink
                ..strokeWidth = 2.5
                ..strokeCap = StrokeCap.round
                ..style = PaintingStyle.stroke);
          for (var petal = 0; petal < 7; petal++) {
            final angle = petal * 2 * pi / 7;
            final tip = center + Offset(cos(angle), sin(angle)) * radius;
            canvas.drawCircle(tip, radius * .66, brush..color = palette[index]);
          }
          canvas.drawCircle(center, radius * .57, brush..color = paper);
          canvas.drawCircle(center, 4, brush..color = ink);
        }
      case 1:
        canvas.drawCircle(const Offset(271, 52), 30, brush..color = palette[0]);
        canvas.drawPath(
          Path()
            ..moveTo(0, 124)
            ..cubicTo(66, 135, 121, 11, 226, 110)
            ..quadraticBezierTo(300, 171, 360, 126)
            ..lineTo(360, 194)
            ..lineTo(0, 194)
            ..close(),
          brush..color = palette[1],
        );
        canvas.drawPath(
          Path()
            ..moveTo(0, 166)
            ..quadraticBezierTo(87, 104, 180, 150)
            ..quadraticBezierTo(278, 185, 360, 112)
            ..lineTo(360, 194)
            ..lineTo(0, 194)
            ..close(),
          brush..color = palette[2],
        );
      case 2:
        for (final (index, center) in const [
          Offset(80, 94),
          Offset(178, 62),
          Offset(278, 110),
        ].indexed) {
          canvas.drawPath(
            Path()
              ..moveTo(center.dx, center.dy + 35)
              ..quadraticBezierTo(center.dx + 24, 154, center.dx - 7, 178),
            Paint()
              ..color = ink
              ..strokeWidth = 2
              ..style = PaintingStyle.stroke,
          );
          canvas.drawPath(
            Path()
              ..addPolygon([
                center.translate(0, -39),
                center.translate(34, -4),
                center.translate(0, 38),
                center.translate(-34, -4),
              ], true),
            brush..color = palette[index],
          );
          canvas.drawLine(
              center.translate(0, -27),
              center.translate(0, 25),
              Paint()
                ..color = paper.withValues(alpha: .83)
                ..strokeWidth = 2);
        }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CalmPicturePainter oldDelegate) =>
      scene != oldDelegate.scene || !listEquals(palette, oldDelegate.palette);
}

class _PeacefulHomeScreen extends StatefulWidget {
  const _PeacefulHomeScreen();

  @override
  State<_PeacefulHomeScreen> createState() => _PeacefulHomeScreenState();
}

class _PeacefulHomeScreenState extends State<_PeacefulHomeScreen> {
  static const _items = [
    (Icons.menu_book_rounded, 'Book', 'کتاب', 'Bookshelf', 'کتابوں کی الماری'),
    (
      Icons.local_cafe_outlined,
      'Cup',
      'کپ',
      'Kitchen shelf',
      'باورچی خانے کا شیلف'
    ),
    (
      Icons.dry_cleaning_outlined,
      'Towel',
      'تولیہ',
      'Linen basket',
      'کپڑوں کی ٹوکری'
    ),
  ];
  late List<int> _order = _shuffle();
  late List<int> _places = _shuffle();
  int _placed = 0;
  bool _retry = false;

  List<int> _shuffle() =>
      List.generate(_items.length, (index) => index)..shuffle();

  @override
  Widget build(BuildContext context) {
    final isUrdu = context.watch<LanguageProvider>().isUrdu;
    final complete = _placed == _items.length;
    final current = complete ? null : _order[_placed];
    final item = current == null ? null : _items[current];
    return _GamePage(
      activityId: 'domestic_puzzle',
      title: isUrdu ? 'پرسکون گھر' : 'A Peaceful Home',
      instruction: isUrdu
          ? 'ہر چیز کے لیے اس کی جگہ منتخب کریں۔'
          : 'Choose where each item belongs.',
      progress: isUrdu ? '$_placed / 3 چیزیں' : '$_placed of 3 items',
      complete: complete,
      onRestart: () => setState(() {
        _placed = 0;
        _retry = false;
        _order = _shuffle();
        _places = _shuffle();
      }),
      child: item == null
          ? const SizedBox.shrink()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(children: [
                      Icon(item.$1, size: 42),
                      const SizedBox(height: 6),
                      Text(isUrdu ? item.$3 : item.$2,
                          key: const ValueKey('household-target')),
                    ]),
                  ),
                ),
                const SizedBox(height: 10),
                for (final place in _places)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: OutlinedButton(
                      key: ValueKey('household-$place'),
                      onPressed: () => setState(() {
                        _retry = place != current;
                        if (!_retry) _placed++;
                      }),
                      child: Text(isUrdu ? _items[place].$5 : _items[place].$4),
                    ),
                  ),
                if (_retry) _RetryLabel(isUrdu: isUrdu),
              ],
            ),
    );
  }
}

class _RetryLabel extends StatelessWidget {
  const _RetryLabel({required this.isUrdu});

  final bool isUrdu;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Text(isUrdu ? 'ایک اور انتخاب کریں۔' : 'Try another choice.',
            textAlign: TextAlign.center),
      );
}

class _GamePage extends StatefulWidget {
  const _GamePage({
    required this.activityId,
    required this.title,
    required this.instruction,
    required this.progress,
    required this.complete,
    required this.onRestart,
    required this.child,
  });

  final String activityId;
  final String title;
  final String instruction;
  final String progress;
  final bool complete;
  final VoidCallback onRestart;
  final Widget child;

  @override
  State<_GamePage> createState() => _GamePageState();
}

class _GamePageState extends State<_GamePage> with WidgetsBindingObserver {
  ActiveTherapyClock _clock = ActiveTherapyClock();
  bool _foreground = true;
  bool _routeActive = true;
  bool _saving = false;
  bool _saved = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeActive = TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    _updateClock();
  }

  @override
  void didUpdateWidget(covariant _GamePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateClock();
    if (widget.complete && !oldWidget.complete) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _routeActive && _foreground && widget.complete) {
          unawaited(_save());
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _updateClock();
  }

  void _updateClock() {
    if (_foreground &&
        _routeActive &&
        !_saving &&
        !_saved &&
        !widget.complete) {
      _clock.resume();
    } else {
      _clock.pause();
    }
  }

  void _restart() {
    setState(() {
      _saved = false;
      _clock = ActiveTherapyClock();
    });
    widget.onRestart();
  }

  Future<void> _save() async {
    if (_saving || _saved) return;
    final completed = widget.complete;
    _clock.pause();
    setState(() => _saving = true);
    final session = await showTherapyCompletionSheet(
      context,
      type: 'game',
      activityId: widget.activityId,
      durationSeconds: _clock.recordedSeconds,
      completed: completed,
      isUrdu: context.read<LanguageProvider>().isUrdu,
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saved = session != null;
    });
    _updateClock();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock.pause();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isUrdu = context.watch<LanguageProvider>().isUrdu;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 450),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
              children: [
                Text(widget.instruction,
                    style: theme.textTheme.titleLarge,
                    textAlign: TextAlign.center),
                const SizedBox(height: 8),
                Semantics(
                  liveRegion: true,
                  child: Text(widget.progress,
                      style: theme.textTheme.labelLarge,
                      textAlign: TextAlign.center),
                ),
                const SizedBox(height: 24),
                if (!_saved || widget.complete) widget.child,
                const SizedBox(height: 16),
                if (widget.complete) ...[
                  Icon(Icons.check_circle_outline_rounded,
                      size: 36, color: theme.colorScheme.primary),
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    child: Text(isUrdu ? 'کھیل مکمل ہو گیا۔' : 'Round complete',
                        style: theme.textTheme.titleMedium,
                        textAlign: TextAlign.center),
                  ),
                  const SizedBox(height: 12),
                  if (_saved)
                    Text(isUrdu ? 'سرگرمی محفوظ ہو گئی' : 'Session saved',
                        textAlign: TextAlign.center)
                  else
                    FilledButton(
                      onPressed: _saving ? null : _save,
                      child: Text(isUrdu
                          ? 'مکمل کھیل محفوظ کریں'
                          : 'Save completed game'),
                    ),
                  OutlinedButton.icon(
                    onPressed: _saving ? null : _restart,
                    icon: const Icon(Icons.replay_rounded),
                    label: Text(isUrdu ? 'دوبارہ کھیلیں' : 'Play again'),
                  ),
                ] else ...[
                  if (_saved)
                    Text(isUrdu ? 'سرگرمی محفوظ ہو گئی' : 'Session saved',
                        textAlign: TextAlign.center),
                  TextButton(
                    onPressed: _saving ? null : _restart,
                    child: Text(isUrdu ? 'نیا کھیل' : 'New round'),
                  ),
                  if (!_saved)
                    TextButton(
                      onPressed: _saving ? null : _save,
                      child: Text(isUrdu ? 'پہلے روکیں' : 'Stop early'),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GameGrid extends StatelessWidget {
  const _GameGrid(
      {required this.columns,
      required this.aspectRatio,
      required this.children});

  final int columns;
  final double aspectRatio;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: GridView.count(
            crossAxisCount: columns,
            childAspectRatio: aspectRatio,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            children: children,
          ),
        ),
      );
}
