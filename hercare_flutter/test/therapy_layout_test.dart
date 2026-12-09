import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hercare/core/routing/app_router.dart';
import 'package:hercare/data/models/therapy_models.dart';
import 'package:hercare/data/models/user_model.dart';
import 'package:hercare/presentation/therapy/breathing_exercise_screen.dart';
import 'package:hercare/presentation/therapy/cbt_exercise_screen.dart';
import 'package:hercare/presentation/therapy/meditation_screen.dart';
import 'package:hercare/presentation/therapy/practice_guidance.dart';
import 'package:hercare/presentation/therapy/therapy_game_screen.dart';
import 'package:hercare/presentation/therapy/therapy_hub_screen.dart';
import 'package:hercare/providers/auth_provider.dart';
import 'package:hercare/providers/language_provider.dart';
import 'package:hercare/providers/therapy_provider.dart';
import 'package:hercare/services/therapy_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const phaseAudio = MethodChannel('hercare.practice/phase_audio');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() async {
    SharedPreferences.setMockInitialValues(const {'app_language': 'en'});
    messenger.setMockMethodCallHandler(phaseAudio, (_) async => true);
    await PracticeGuidance.load();
  });
  tearDown(() => messenger.setMockMethodCallHandler(phaseAudio, null));

  testWidgets('therapy hub remains overflow-free on a small phone',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => LanguageProvider()),
        ChangeNotifierProvider(
            create: (_) => TherapyProvider(service: _FakeTherapyService())),
      ],
      child: const MaterialApp(home: TherapyHubScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Suggested for you'), findsOneWidget);
    await tester.tap(find.text('Games'));
    await tester.pumpAndSettle();
    expect(find.text('Bubble Shooter'), findsOneWidget);
    await tester.tap(find.text('Self-care Tools'));
    await tester.pumpAndSettle();
    expect(find.text('Everyday coping skills'), findsOneWidget);
    expect(find.text('Positive Reflection'), findsOneWidget);
    expect(find.text('Worry Time'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the main app opens every practice page from its Calm tab',
      (tester) async {
    final router = AppRouter.router..go(AppRoutes.therapy);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>(create: (_) => _MotherSession()),
        ChangeNotifierProvider(create: (_) => LanguageProvider()),
        ChangeNotifierProvider(
            create: (_) => TherapyProvider(service: _FakeTherapyService())),
      ],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    for (final (label, id, types) in [
      ('Exercises', 'exercises', {'breathing', 'meditation'}),
      ('Games', 'games', {'game'}),
      ('Self-care Tools', 'tools', {'cbt'}),
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      final list = find.byKey(PageStorageKey(id));
      final scrollable =
          find.descendant(of: list, matching: find.byType(Scrollable));
      for (final activity in TherapyCatalog.activities
          .where((activity) => types.contains(activity.type))) {
        final tile = find.byKey(ValueKey('activity-${activity.id}'));
        await tester.scrollUntilVisible(tile, 130, scrollable: scrollable);
        await tester.tap(tile);
        await tester.pumpAndSettle();
        final actualId = switch (activity.type) {
          'breathing' => tester
              .widget<BreathingExerciseScreen>(
                  find.byType(BreathingExerciseScreen))
              .patternId,
          'meditation' => tester
              .widget<MeditationScreen>(find.byType(MeditationScreen))
              .activityId,
          'game' => tester
              .widget<TherapyGameScreen>(find.byType(TherapyGameScreen))
              .gameId,
          _ => tester
              .widget<CbtExerciseScreen>(find.byType(CbtExerciseScreen))
              .activityId,
        };
        expect(actualId, activity.id);
        router.pop();
        await tester.pumpAndSettle();
        expect(list.hitTestable(), findsOneWidget);
      }
    }
    await tester.tap(find.byTooltip('Activity history'));
    await tester.pumpAndSettle();
    expect(find.byType(TherapyHistoryScreen), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const PageStorageKey('tools')).hitTestable(),
        findsOneWidget);
    router.go('${AppRoutes.cbtExercise}?id=worry_time');
    await tester.pumpAndSettle();
    expect(find.byType(TherapyHubScreen), findsOneWidget);
    expect(find.byType(CbtExerciseScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('breathing guide remains overflow-free on a small phone',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => LanguageProvider(),
      child: const MaterialApp(
          home: BreathingExerciseScreen(patternId: 'breathing_478')),
    ));
    await tester.pump();
    expect(find.text('4-7-8 Breathing'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'meditation shows a live stage and offers an optional posture check',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => LanguageProvider()),
        ChangeNotifierProvider(
            create: (_) => TherapyProvider(service: _FakeTherapyService())),
      ],
      child: const MaterialApp(home: MeditationScreen(activityId: 'body_scan')),
    ));
    await tester.pump();
    expect(find.byKey(const ValueKey('liveMeditationStage')), findsOneWidget);
    expect(find.text('Start practice'), findsOneWidget);
    expect(find.text('Check my posture'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('memory game remains overflow-free on a small phone',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => LanguageProvider(),
      child: const MaterialApp(home: TherapyGameScreen(gameId: 'memory_match')),
    ));
    await tester.pump();
    expect(
        find.text('Turn over two cards at a time to find six matching pairs.'),
        findsOneWidget);
    expect(find.byKey(const ValueKey('memory-11')), findsOneWidget);
    expect(tester.getSize(find.byKey(const ValueKey('memory-0'))).width,
        greaterThan(80));
    expect(tester.takeException(), isNull);
  });
}

class _MotherSession extends AuthProvider {
  @override
  bool get isAuthenticated => true;

  @override
  final user = UserModel(
    id: 'test-mother',
    phone: '',
    role: 'mother',
    language: 'en',
    onboardingComplete: true,
    createdAt: DateTime.utc(2026),
  );
}

class _FakeTherapyService extends TherapyService {
  @override
  Future<void> syncPending() async {}

  @override
  Future<TherapyRecommendation?> recommendation() async =>
      const TherapyRecommendation(
        activityType: 'breathing',
        activityId: 'box_breathing',
        reason: 'A short balanced breathing session is a gentle daily reset.',
        reasonUr: '',
        safetyPriority: false,
      );

  @override
  Future<TherapySummary?> summary() async => const TherapySummary(
      totalSessions: 2, completedSessions: 2, totalSeconds: 360);

  @override
  Future<List<TherapySession>> history({int limit = 30}) async => const [];
}
