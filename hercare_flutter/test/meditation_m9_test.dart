import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hercare/data/models/therapy_models.dart';
import 'package:hercare/presentation/therapy/meditation_audio.dart';
import 'package:hercare/presentation/therapy/practice_guidance.dart';
import 'package:hercare/presentation/therapy/meditation_screen.dart';
import 'package:hercare/providers/language_provider.dart';
import 'package:hercare/providers/therapy_provider.dart';
import 'package:hercare/services/therapy_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Audio extends MeditationAudio {
  final cues = <String>[];
  int pauses = 0, resumes = 0, stops = 0;
  bool failed = false, disposed = false;
  @override
  bool get unavailable => failed;
  @override
  void cue(String asset) => cues.add(asset);
  @override
  void pause() => pauses++;
  @override
  void resume() => resumes++;
  @override
  void stop() => stops++;
  void fail() {
    failed = true;
    notifyListeners();
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

class _Language extends LanguageProvider {
  Locale selected = const Locale('en');
  @override
  Locale get locale => selected;
  @override
  bool get isUrdu => selected.languageCode == 'ur';
  @override
  Future<void> setLocale(Locale locale) async {
    selected = locale;
    notifyListeners();
  }
}

class _Clock extends Stopwatch {
  Duration value = Duration.zero;
  bool running = false;
  @override
  Duration get elapsed => value;
  @override
  bool get isRunning => running;
  @override
  void start() => running = true;
  @override
  void stop() => running = false;
  @override
  void reset() => value = Duration.zero;
}

class _Service extends TherapyService {
  final saves = <Map<String, Object?>>[];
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
    saves.add({
      'completed': completed,
      'seconds': durationSeconds,
      'before': moodBefore,
      'after': moodAfter,
      'id': clientRequestId,
    });
    return TherapySession(
        id: clientRequestId ?? 'test',
        activityType: type,
        activityId: activityId,
        durationSeconds: durationSeconds,
        moodBefore: moodBefore,
        moodAfter: moodAfter,
        completed: completed,
        completedAt: clientCompletedAt ?? DateTime.now());
  }
}

Future<void> _mount(WidgetTester tester,
    {required _Audio audio,
    required _Clock clock,
    required _Service service,
    required LanguageProvider language,
    String id = 'body_scan',
    double scale = 1}) async {
  final provider = TherapyProvider(service: service)..bindAccount('mother-a');
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: language),
      ChangeNotifierProvider.value(value: provider),
    ],
    child: MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale), disableAnimations: true),
        child: Directionality(
            textDirection:
                language.isUrdu ? TextDirection.rtl : TextDirection.ltr,
            child: child!),
      ),
      home: MeditationScreen(activityId: id, audio: audio, activeClock: clock),
    ),
  ));
  await tester.pumpAndSettle();
  addTearDown(provider.dispose);
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    await PracticeGuidance.load();
  });

  test('all current bilingual narration ships and fits the meditation cues',
      () async {
    final guidance = await PracticeGuidance.load();
    final raw =
        await rootBundle.loadString('assets/audio/practice/manifest.json');
    final manifest = jsonDecode(raw) as Map<String, dynamic>;
    final clips = manifest['clips'] as Map<String, dynamic>;
    for (final (cue, line)
        in guidance.entries.map((entry) => (entry.key, entry.value))) {
      expect(line.en, isNotEmpty);
      expect(line.ur, contains(RegExp(r'[\u0600-\u06ff]')));
      for (final urdu in [false, true]) {
        final bytes = await rootBundle.load(PracticeGuidance.audio(cue, urdu));
        expect(bytes.lengthInBytes, greaterThan(1000));
      }
    }
    for (final activity
        in TherapyCatalog.activities.where((a) => a.type == 'meditation')) {
      for (final minutes in [3, 5, 10, 15]) {
        final total = minutes * 60;
        final timeline = meditationTimeline(activity.id, total);
        expect(timeline.first.second, 0);
        for (final (index, cue) in timeline.indexed) {
          final next =
              index + 1 < timeline.length ? timeline[index + 1].second : total;
          for (final urdu in [false, true]) {
            final file = PracticeGuidance.audio(cue.key, urdu).split('/').last;
            expect(clips[file]['seconds'], lessThanOrEqualTo(next - cue.second),
                reason: '$file must finish before the next cue');
          }
        }
      }
    }
  });

  test('external audio paths are rejected', () {
    final audio = BundledTherapyAudio();
    expect(() => audio.cue('https://example.com/user-journal.mp3'),
        throwsArgumentError);
    expect(() => audio.cue('assets/audio/practice/../../private.m4a'),
        throwsArgumentError);
    audio.dispose();
  });

  for (final urdu in [false, true]) {
    for (final id in ['body_scan', 'muscle_relaxation', 'mindfulness']) {
      testWidgets('$id ${urdu ? 'Urdu' : 'English'} 320px 200% setup/practice',
          (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 480));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final audio = _Audio(), clock = _Clock(), service = _Service();
        final language = _Language();
        await language.setLocale(Locale(urdu ? 'ur' : 'en'));
        await _mount(tester,
            audio: audio,
            clock: clock,
            service: service,
            language: language,
            id: id,
            scale: 2);
        await _tap(tester, urdu ? 'مشق شروع کریں' : 'Start practice');
        final total = TherapyCatalog.byId(id).minutes * 60;
        final timeline = meditationTimeline(id, total);
        final firstCue = timeline.first.key;
        expect(audio.cues, [PracticeGuidance.audio(firstCue, urdu)]);
        expect(find.byKey(ValueKey('meditationCue:$firstCue')), findsOneWidget);
        final nextCue = timeline[1];
        clock.value = Duration(seconds: nextCue.second);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(audio.cues.last, PracticeGuidance.audio(nextCue.key, urdu));
        expect(find.byKey(ValueKey('meditationCue:${nextCue.key}')),
            findsOneWidget);
        await _tap(tester, urdu ? 'وقفہ' : 'Pause');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        expect(audio.disposed, isTrue);
      });
    }
  }

  testWidgets(
      'pause/resume retains step; background and focus interruptions never auto-resume',
      (tester) async {
    final audio = _Audio(), clock = _Clock(), service = _Service();
    await _mount(tester,
        audio: audio, clock: clock, service: service, language: _Language());
    await _tap(tester, 'Start practice');
    clock.value = const Duration(seconds: 10);
    await tester.pump(const Duration(seconds: 1));
    await _tap(tester, 'Pause');
    expect(clock.running, isFalse);
    await _tap(tester, 'Resume');
    expect(audio.cues.length, 1);
    expect(audio.resumes, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(clock.running, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(clock.running, isFalse);
    await _tap(tester, 'Resume');
    audio.onInterruption?.call();
    await tester.pump();
    expect(clock.running, isFalse);
    expect(service.saves, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'language change updates captions and speaks the next cue in Urdu',
      (tester) async {
    final audio = _Audio(), clock = _Clock(), service = _Service();
    final language = _Language();
    await _mount(tester,
        audio: audio, clock: clock, service: service, language: language);
    await _tap(tester, 'Start practice');
    unawaited(language.setLocale(const Locale('ur')));
    await tester.pumpAndSettle();
    final timeline = meditationTimeline('body_scan', 300);
    expect(audio.cues.last, PracticeGuidance.audio(timeline.first.key, false));
    expect(find.text(PracticeGuidance.loaded![timeline.first.key]!.ur),
        findsOneWidget);
    clock.value = Duration(seconds: timeline[1].second);
    await tester.pump(const Duration(seconds: 1));
    expect(audio.cues.last, PracticeGuidance.audio(timeline[1].key, true));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('audio can be disabled and errors keep honest text guidance',
      (tester) async {
    final audio = _Audio(), clock = _Clock(), service = _Service();
    await _mount(tester,
        audio: audio, clock: clock, service: service, language: _Language());
    await _tap(tester, 'Start practice');
    audio.fail();
    await tester.pump();
    expect(find.textContaining('Audio could not play'), findsOneWidget);
    await tester.ensureVisible(find.byType(SwitchListTile));
    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();
    clock.value = const Duration(seconds: 160);
    await tester.pump(const Duration(seconds: 1));
    expect(audio.cues.length, 1);
    expect(clock.running, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ending early saves partial with optional ratings omitted',
      (tester) async {
    final audio = _Audio(), clock = _Clock(), service = _Service();
    await _mount(tester,
        audio: audio, clock: clock, service: service, language: _Language());
    await _tap(tester, 'Start practice');
    clock.value = const Duration(seconds: 70);
    await tester.pump(const Duration(seconds: 1));
    await _tap(tester, 'End early');
    expect(find.text('Save partial practice'), findsOneWidget);
    await _tap(tester, 'Save partial');
    expect(service.saves.single['completed'], isFalse);
    expect(service.saves.single['seconds'], 70);
    expect(service.saves.single['before'], isNull);
    expect(service.saves.single['after'], isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'timer is not proof; confirmed practice is required to save completion',
      (tester) async {
    final audio = _Audio(), clock = _Clock(), service = _Service();
    await _mount(tester,
        audio: audio, clock: clock, service: service, language: _Language());
    await _tap(tester, 'Start practice');
    clock.value = const Duration(seconds: 300);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Save completion'), findsOneWidget);
    await _tap(tester, 'Close without saving');
    expect(service.saves, isEmpty);
    await _tap(tester, 'Confirm practice and save');
    await _tap(tester, 'Save completion');
    expect(service.saves.single['completed'], isTrue);
    expect(service.saves.single['seconds'], 300);
    expect(clock.running, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a covered route pauses narration and active time',
      (tester) async {
    final audio = _Audio(), clock = _Clock(), service = _Service();
    await _mount(tester,
        audio: audio, clock: clock, service: service, language: _Language());
    await _tap(tester, 'Start practice');
    final context = tester.element(find.byType(MeditationScreen));
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Other page')))));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(clock.running, isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}
