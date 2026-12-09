import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hercare/data/models/therapy_models.dart';
import 'package:hercare/presentation/therapy/activity_clock.dart';
import 'package:hercare/presentation/therapy/breathing_exercise_screen.dart';
import 'package:hercare/presentation/therapy/breathing_band_panel.dart';
import 'package:hercare/presentation/therapy/breathing_lungs.dart';
import 'package:hercare/presentation/therapy/bubble_board.dart';
import 'package:hercare/presentation/therapy/calm_tools.dart';
import 'package:hercare/presentation/therapy/meditation_audio.dart';
import 'package:hercare/presentation/therapy/practice_guidance.dart';
import 'package:hercare/presentation/therapy/cbt_exercise_screen.dart';
import 'package:hercare/presentation/therapy/therapy_game_screen.dart';
import 'package:hercare/presentation/therapy/therapy_completion_sheet.dart';
import 'package:hercare/presentation/therapy/therapy_hub_screen.dart';
import 'package:hercare/providers/language_provider.dart';
import 'package:hercare/providers/therapy_provider.dart';
import 'package:hercare/services/therapy_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(PracticeGuidance.load);

  testWidgets(
      'optional band picker displays a live reading and clears it on exit',
      (tester) async {
    const control = MethodChannel('com.hercare/breathing_band');
    const events = MethodChannel('com.hercare/breathing_band/events');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(control, (call) async {
      calls.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(events, (_) async => null);
    addTearDown(() {
      messenger.setMockMethodCallHandler(control, null);
      messenger.setMockMethodCallHandler(events, null);
    });
    Future<void> show(bool enabled) => tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: BreathingBandPanel(isUrdu: false, enabled: enabled))));
    Future<void> event(Map<String, Object> data) async {
      await messenger.handlePlatformMessage(events.name,
          const StandardMethodCodec().encodeSuccessEnvelope(data), (_) {});
      await tester.pump();
    }

    await show(true);
    await tester.tap(find.text('Connect band'));
    await tester.pump();
    expect(calls.last.method, 'scan');
    await event({
      'device': {'id': '0', 'name': 'Xiaomi Smart Band 10'}
    });
    await tester.tap(find.text('Xiaomi Smart Band 10'));
    await tester.pump();
    expect(calls.last.arguments, {'id': '0'});
    await event({'status': 'live', 'bpm': 72});
    expect(find.text('Live heart rate: 72 bpm'), findsOneWidget);
    await event({'status': 'no_reading'});
    expect(find.text('Live heart rate: 72 bpm'), findsNothing);
    await show(false);
    await tester.pump();
    expect(calls.last.method, 'stop');
    expect(find.text('Connect band'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  test('active clock excludes background and saves rounded active time only',
      () {
    var monotonic = Duration.zero;
    final clock = ActiveTherapyClock(elapsedSource: () => monotonic);
    clock.resume();
    monotonic = const Duration(milliseconds: 1400);
    expect(clock.seconds, 1);
    expect(clock.recordedSeconds, 2);
    clock.pause();
    monotonic = const Duration(hours: 5);
    expect(clock.seconds, 1);
    clock.resume();
    monotonic += const Duration(milliseconds: 600);
    clock.pause();
    expect(clock.seconds, 2);
    clock.resume();
    monotonic += const Duration(hours: 10);
    expect(clock.recordedSeconds, 7200);
  });

  for (final language in ['en', 'ur']) {
    for (final activity in TherapyCatalog.activities
        .where((activity) => activity.type != 'meditation')) {
      testWidgets('$language ${activity.id} fits 320x480 at 200% text',
          (tester) async {
        await _smallPhone(tester);
        final screen = switch (activity.type) {
          'breathing' => BreathingExerciseScreen(
              patternId: activity.id, audio: _BreathingAudio()),
          'cbt' => CbtExerciseScreen(activityId: activity.id),
          _ => TherapyGameScreen(gameId: activity.id),
        };
        await _pump(tester, screen, language: language, scale: 2);
        for (var scroll = 0; scroll < 5; scroll += 1) {
          await tester.drag(
              find.byType(Scrollable).first, const Offset(0, -250));
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  testWidgets('grounding completes only after all five explicit steps',
      (tester) async {
    await _pump(tester, const CbtExerciseScreen(activityId: 'grounding_54321'));
    expect(find.text('Complete exercise'), findsNothing);
    for (var i = 0; i < 4; i += 1) {
      await tester.ensureVisible(find.text('Next sense'));
      await tester.tap(find.text('Next sense'));
      await tester.pump();
      expect(find.text('Complete exercise'), findsNothing);
    }
    await tester.ensureVisible(find.text('I noticed it'));
    await tester.tap(find.text('I noticed it'));
    await tester.pump();
    expect(find.text('All five senses explored.'), findsOneWidget);
    expect(find.text('Complete exercise'), findsOneWidget);
  });

  for (final language in ['en', 'ur']) {
    testWidgets(
        '$language optional CBT answer fits with keyboard and 200% text',
        (tester) async {
      await _smallPhone(tester);
      await _pump(
          tester, const CbtExerciseScreen(activityId: 'thought_challenge'),
          language: language, scale: 2);
      expect(find.byType(TextField), findsNothing);
      final worksheet = find.text(language == 'ur'
          ? 'اختیاری ذاتی تحریر'
          : 'Optional private worksheet');
      await tester.scrollUntilVisible(worksheet.hitTestable(), 100,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(worksheet);
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 160);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final answer = find.byKey(const ValueKey('cbt-answer-0'));
      await tester.scrollUntilVisible(answer.hitTestable(), 100,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.enterText(answer, 'Private reflection');
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('positive reflection completes through taps', (tester) async {
    final service = _FakeService();
    await _pump(
        tester, const CbtExerciseScreen(activityId: 'thought_challenge'),
        service: service);
    expect(find.text('Positive Reflection'), findsOneWidget);
    for (final (index, (en, _)) in positiveReflectionPrompts.indexed) {
      expect(find.text(en), findsOneWidget);
      final button = find.text(index < 2 ? 'Next' : 'Finish');
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pump();
    }
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Complete exercise'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save completion'));
    await tester.tap(find.text('Save completion'));
    await tester.pumpAndSettle();
    expect(service.saved.single.activityId, 'thought_challenge');
    expect(service.saved.single.completed, isTrue);
  });

  test('a match drops only bubbles disconnected from the ceiling', () {
    final board = BubbleBoard(['LL...H...', '.C......']);
    final clear = board.land((1, 0), BubbleColor.lavender);
    expect(clear.popped.keys, unorderedEquals([(0, 0), (0, 1), (1, 0)]));
    expect(clear.falling, {(1, 1): BubbleColor.coral});
    expect(board.bubbles, {(0, 5): BubbleColor.honey});
  });

  test('a bounced shot lands on the board and a pair stays attached', () {
    final board = BubbleBoard([]);
    final bounced = board.trace(.8);
    expect(bounced.path.any((point) => (point.dx - 17).abs() < .001), isTrue);
    expect(bounced.landing?.$1, 0);
    board.land(bounced.landing, BubbleColor.honey);
    final landed = bounced.landing!;
    final nextColumn = landed.$2 == 0 ? 1 : landed.$2 - 1;
    final pair = board.land((0, nextColumn), BubbleColor.honey);
    expect(pair.popped, isEmpty);
    expect(board.bubbles, hasLength(2));
  });

  testWidgets('Bubble Shooter animates a match and resets the round',
      (tester) async {
    await _pump(tester, const TherapyGameScreen(gameId: 'breathing_bubbles'),
        reduceMotion: false);
    final board = find.byKey(const Key('bubble-board'));
    final starting = BubbleBoard().bubbles.length;
    const target = Offset(.15, 4.0);
    final opening = BubbleBoard();
    final shot = opening.trace(BubbleBoard.aimAngle(target));
    final clear = opening.land(shot.landing, BubbleColor.lavender);
    expect(clear.popped.length, greaterThanOrEqualTo(3));
    expect(clear.falling, isNotEmpty);

    final rect = tester.getRect(board);
    final scale = rect.width / BubbleBoard.width;
    expect(find.text('Bubbles left: $starting'), findsOneWidget);
    await tester.tapAt(rect.topLeft + target * scale);
    await tester.pump(const Duration(milliseconds: 65));
    expect(find.text('Bubbles left: $starting'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(
        find.text('Bubbles left: ${opening.bubbles.length}'), findsOneWidget);
    expect(find.text('Round complete'), findsNothing);

    final restart = find.text('New round');
    await tester.scrollUntilVisible(restart.hitTestable(), 100);
    await tester.pumpAndSettle();
    await tester.tap(restart);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 380));
    await tester.pumpAndSettle();
    expect(find.text('Bubbles left: $starting'), findsOneWidget);
    expect(find.text('Next: Mint'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unfinished game stores partial rather than completed',
      (tester) async {
    final service = _FakeService();
    await _pump(tester, const TherapyGameScreen(gameId: 'domestic_puzzle'),
        service: service);
    await tester.ensureVisible(find.text('Stop early'));
    await tester.tap(find.text('Stop early'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save partial'));
    await tester.tap(find.text('Save partial'));
    await tester.pumpAndSettle();
    expect(service.saved, hasLength(1));
    expect(service.saved.single.completed, isFalse);
    expect(service.saved.single.moodChange, isNull);
  });

  testWidgets('domestic puzzle requires correct matches and save can retry',
      (tester) async {
    final service = _FakeService();
    await _pump(tester, const TherapyGameScreen(gameId: 'domestic_puzzle'),
        service: service);
    const items = ['Book', 'Cup', 'Towel'];
    int currentItem() => items.indexOf(
        tester.widget<Text>(find.byKey(const Key('household-target'))).data!);
    await tester
        .tap(find.byKey(ValueKey('household-${(currentItem() + 1) % 3}')));
    await tester.pump();
    expect(find.text('Try another choice.'), findsOneWidget);
    expect(find.text('0 of 3 items'), findsOneWidget);
    for (var i = 0; i < 3; i += 1) {
      final correct = find.byKey(ValueKey('household-${currentItem()}'));
      await tester.ensureVisible(correct);
      await tester.tap(correct);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(service.saved, isEmpty);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.pop();
    await tester.pumpAndSettle();
    expect(find.text('Save completed game'), findsOneWidget);
    await tester.tap(find.text('Save completed game'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save completion'));
    await tester.tap(find.text('Save completion'));
    await tester.pumpAndSettle();
    expect(service.saved, hasLength(1));
    expect(service.saved.single.completed, isTrue);
    expect(find.text('Session saved'), findsOneWidget);
  });

  testWidgets('Color Calm describes the picture for players using color names',
      (tester) async {
    final service = _FakeService();
    await _pump(tester, const TherapyGameScreen(gameId: 'color_calm'),
        service: service);
    const names = ['Purple', 'Pink', 'Blue', 'Green'];
    for (var i = 0; i < 6; i += 1) {
      final label = tester
          .widget<Semantics>(find.byKey(ValueKey('color-picture-$i')))
          .properties
          .label!;
      final missing = names.indexWhere((name) => !label.contains(name));
      final target = find.byKey(ValueKey('color-$missing'));
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save completion'));
    await tester.tap(find.text('Save completion'));
    await tester.pumpAndSettle();
    expect(service.saved.single.completed, isTrue);
  });

  testWidgets('breathing pauses when backgrounded and when route is covered',
      (tester) async {
    final audio = _BreathingAudio();
    addTearDown(audio.dispose);
    await _pump(tester,
        BreathingExerciseScreen(patternId: 'breathing_478', audio: audio));
    final button = find.byKey(const Key('sessionPlayback'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    expect(find.text('Pause'), findsOneWidget);
    expect(audio.cues, ['assets/audio/practice/en_inhale.m4a']);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(find.text('Pause'), findsNothing);
    expect(audio.pauses, greaterThan(0));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.tap(button);
    await tester.pump();
    expect(find.text('Pause'), findsOneWidget);
    final navigator =
        tester.state<NavigatorState>(find.byType(Navigator).first);
    navigator.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Covered route'))));
    await tester.pumpAndSettle();
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('Pause'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  const breathingPhases = {
    'resonance_breathing': [(5, 'inhale'), (5, 'exhale')],
    'diaphragmatic': [(4, 'inhale'), (6, 'exhale')],
    'box_breathing': [(4, 'inhale'), (4, 'hold'), (4, 'exhale'), (4, 'rest')],
    'cyclic_sighing': [(4, 'inhale'), (1, 'top_up'), (8, 'exhale')],
    'breathing_478': [(4, 'inhale'), (7, 'hold'), (8, 'exhale')],
  };
  for (final entry in breathingPhases.entries) {
    testWidgets('${entry.key} advances the lungs and voice together each cycle',
        (tester) async {
      final audio = _BreathingAudio();
      final language = entry.key == 'box_breathing' ? 'ur' : 'en';
      final origin = tester.binding.clock.now();
      final clock = ActiveTherapyClock(
        elapsedSource: () => tester.binding.clock.now().difference(origin),
      );
      await _pump(
        tester,
        BreathingExerciseScreen(
          patternId: entry.key,
          audio: audio,
          activeClock: clock,
        ),
        language: language,
      );
      final stage = find.byKey(const ValueKey('liveBreathingLungs'));
      final playback = find.byKey(const ValueKey('sessionPlayback'));
      int? phase() => tester.widget<BreathingLungs>(stage).phaseIndex;
      expect(phase(), isNull);
      expect(audio.cues, isEmpty);
      await tester.ensureVisible(playback);
      await tester.tap(playback);
      await tester.pump();
      for (final (index, (seconds, cue)) in entry.value.indexed) {
        expect(phase(), index);
        expect(audio.cues.last, PracticeGuidance.audio(cue, language == 'ur'));
        await tester.pump(Duration(milliseconds: seconds * 1000 - 1));
        expect(phase(), index);
        await tester.pump(const Duration(milliseconds: 1));
      }
      expect(phase(), 0);
      expect(audio.cues.length, entry.value.length + 1);
      expect(audio.cues.first, audio.cues.last);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
      'breathing check-in saves an optional self-report separately from completion',
      (tester) async {
    final service = _FakeService();
    await _pump(
        tester,
        Builder(
            builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () => showTherapyCompletionSheet(context,
                        type: 'breathing',
                        activityId: 'box_breathing',
                        durationSeconds: 15,
                        completed: false,
                        isUrdu: false),
                    child: const Text('Open save sheet'),
                  ),
                )),
        service: service);
    await tester.tap(find.text('Open save sheet'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Some cues'));
    await tester.tap(find.text('Some cues'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save partial'));
    await tester.tap(find.text('Save partial'));
    await tester.pumpAndSettle();
    expect(service.saved.single.breathingParticipation, 'some_cues');
    expect(service.saved.single.completed, false);
  });

  testWidgets(
      'monitoring: before/after comparison is shown, distress is saved and support is offered',
      (tester) async {
    final service = _FakeService();
    await _pump(
        tester,
        Builder(
            builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () => showTherapyCompletionSheet(context,
                        type: 'breathing',
                        activityId: 'cyclic_sighing',
                        durationSeconds: 300,
                        isUrdu: false,
                        measures: const TherapyMeasures(
                            tensionBefore: 7,
                            hrBefore: 88,
                            hrvBefore: 24,
                            hrAfter: 76,
                            hrvAfter: 39,
                            physioSource: 'camera')),
                    child: const Text('Open save sheet'),
                  ),
                )),
        service: service);
    await tester.tap(find.text('Open save sheet'));
    await tester.pumpAndSettle();
    expect(find.text('Heart rate: 88 → 76 bpm'), findsOneWidget);
    expect(find.text('Variability: 24 → 39 ms'), findsOneWidget);
    expect(find.text('Camera readings are approximate.'), findsOneWidget);
    // She did a before-check, so the "after" questions are already open.
    await tester.ensureVisible(find.byKey(const Key('distress-true')));
    await tester.tap(find.byKey(const Key('distress-true')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save completion'));
    await tester.tap(find.text('Save completion'));
    await tester.pumpAndSettle();
    final saved = service.saved.single.measures!;
    expect(saved.distressReported, true);
    expect(saved.tensionBefore, 7);
    expect(saved.tensionAfter, isNull,
        reason: 'untouched slider is not an answer');
    expect([saved.hrBefore, saved.hrAfter, saved.physioSource],
        [88, 76, 'camera']);
    expect(find.text('Thank you for telling us'), findsOneWidget);
    expect(find.text('5-4-3-2-1 grounding (eyes open)'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text("I'm okay for now"));
    await tester.tap(find.text("I'm okay for now"));
    await tester.pumpAndSettle();
    expect(find.text('Thank you for telling us'), findsNothing);
  });

  testWidgets(
      'no before-check: the after questions stay collapsed and nothing extra is saved',
      (tester) async {
    final service = _FakeService();
    await _pump(
        tester,
        Builder(
            builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () => showTherapyCompletionSheet(context,
                        type: 'meditation',
                        activityId: 'body_scan',
                        durationSeconds: 300,
                        isUrdu: false),
                    child: const Text('Open save sheet'),
                  ),
                )),
        service: service);
    await tester.tap(find.text('Open save sheet'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('distress-true')), findsNothing);
    await tester.ensureVisible(find.text('Save completion'));
    await tester.tap(find.text('Save completion'));
    await tester.pumpAndSettle();
    expect(service.saved.single.measures, isNull);
    expect(find.text('Thank you for telling us'), findsNothing);
  });

  test('measures: heart readings need a source; ranges match the server', () {
    const noSource = TherapyMeasures(hrBefore: 80, tensionBefore: 4);
    expect(noSource.toJson(), {'tension_before': 4},
        reason: 'heart readings are dropped without their source');
    const camera =
        TherapyMeasures(hrBefore: 80, hrvBefore: 30, physioSource: 'camera');
    expect(TherapyMeasures.validJson(camera.toJson()), isTrue);
    for (final bad in [
      {'tension_before': 11},
      {'hr_before': 80},
      {'physio_source': 'band'},
      {'hr_before': 80, 'physio_source': 'guess'},
      {'distress_reported': 'yes'},
      {'raw_frames': []},
    ]) {
      expect(TherapyMeasures.validJson(bad), isFalse, reason: '$bad');
    }
    final session = TherapySession.fromJson({
      'id': '1',
      'activity_type': 'breathing',
      'activity_id': 'cyclic_sighing',
      'duration_seconds': 300,
      'completed': true,
      'completed_at': '2026-11-17T10:00:00Z',
      'measures': {
        'tension_before': 7,
        'tension_after': 3,
        'distress_reported': false
      },
    });
    expect(session.measures!.tensionChange, -4);
    expect(needsSupport(session), isFalse);
    expect(
        needsSupport(TherapySession.fromJson({
          'completed': true,
          'measures': {'tension_before': 2, 'tension_after': 6},
        })),
        isTrue,
        reason: 'tension rose by 3 or more');
  });

  testWidgets(
      'calming sigh shows its top-up breath and a collapsed before-check',
      (tester) async {
    await _pump(
        tester,
        BreathingExerciseScreen(
            patternId: 'cyclic_sighing', audio: _BreathingAudio()));
    await tester.pumpAndSettle();
    expect(find.text('Calming Sigh'), findsOneWidget);
    expect(find.text('Top-up breath 1s'), findsOneWidget);
    expect(find.text('Exhale 8s'), findsOneWidget);
    expect(find.text('Before you start (optional)'), findsOneWidget);
    expect(find.byKey(const Key('heart-before')), findsNothing,
        reason: 'collapsed until she opens it');
    final beforeCheck = find.text('Before you start (optional)');
    await tester.ensureVisible(beforeCheck);
    await tester.pumpAndSettle();
    await tester.tap(beforeCheck);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('heart-before')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('activity history presents partial sessions and mood summary',
      (tester) async {
    await _smallPhone(tester);
    final service = _FakeService();
    service.saved.add(TherapySession(
      id: 'partial',
      activityType: 'game',
      activityId: 'domestic_puzzle',
      durationSeconds: 12,
      completed: false,
      completedAt: DateTime(2026, 10, 12),
      moodBefore: 1,
      moodAfter: 5,
      isSynced: false,
    ));
    await _pump(tester, const TherapyHistoryScreen(),
        service: service, scale: 2);
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Recent activities'), 150,
        scrollable: find.byType(Scrollable).first);
    await tester.pump();
    expect(find.textContaining('Stopped early'), findsOneWidget);
    expect(find.textContaining('Your reported mood difference'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _BreathingAudio extends MeditationAudio {
  final cues = <String>[];
  int pauses = 0;
  @override
  bool get unavailable => false;
  @override
  void cue(String asset) => cues.add(asset);
  @override
  void pause() => pauses++;
  @override
  void resume() {}
  @override
  void stop() {}
}

Future<void> _smallPhone(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(320, 480));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Future<void> _pump(WidgetTester tester, Widget screen,
    {String language = 'en',
    double scale = 1,
    bool reduceMotion = true,
    _FakeService? service}) async {
  SharedPreferences.setMockInitialValues({'app_language': language});
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => LanguageProvider()),
      ChangeNotifierProvider(
          create: (_) => TherapyProvider(service: service ?? _FakeService())),
    ],
    child: MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: reduceMotion,
        ),
        child: Directionality(
          textDirection:
              language == 'ur' ? TextDirection.rtl : TextDirection.ltr,
          child: child!,
        ),
      ),
      home: screen,
    ),
  ));
  await tester.pump();
}

class _FakeService extends TherapyService {
  final List<TherapySession> saved = [];

  @override
  Future<void> syncPending() async {}

  @override
  Future<TherapyRecommendation?> recommendation() async => null;

  @override
  Future<TherapySummary?> summary() async => TherapySummary(
      totalSessions: saved.length,
      completedSessions: 0,
      totalSeconds: 0,
      periodDays: 30);

  @override
  Future<List<TherapySession>> history({int limit = 30}) async => saved;

  @override
  Future<TherapySession> record({
    required String type,
    required String activityId,
    required int durationSeconds,
    int? moodBefore,
    int? moodAfter,
    String? breathingParticipation,
    bool completed = true,
    String? clientRequestId,
    DateTime? clientCompletedAt,
    TherapyMeasures? measures,
  }) async {
    final session = TherapySession(
      id: 'test-${saved.length}',
      activityType: type,
      activityId: activityId,
      durationSeconds: durationSeconds,
      moodBefore: moodBefore,
      moodAfter: moodAfter,
      breathingParticipation: breathingParticipation,
      measures: measures,
      completed: completed,
      completedAt: DateTime.now(),
    );
    saved.add(session);
    return session;
  }
}
