import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hercare/data/models/risk_models.dart';
import 'package:hercare/presentation/risk/prenatal_phq9_panel.dart';
import 'package:hercare/presentation/risk/risk_insights_screen.dart';
import 'package:hercare/providers/language_provider.dart';
import 'package:hercare/providers/risk_provider.dart';
import 'package:hercare/services/risk_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the mother’s suggestions never include the forecast card',
      (tester) async {
    SharedPreferences.setMockInitialValues(const {'app_language': 'en'});
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => LanguageProvider()),
          ChangeNotifierProvider(
            create: (_) => RiskProvider(service: _FakeRiskService()),
          ),
        ],
        child: const MaterialApp(home: RiskInsightsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Today’s suggestions'), findsOneWidget);
    expect(find.text('14-day forecast'), findsNothing);
  });

  testWidgets('risk insights remain overflow-free on a small phone',
      (tester) async {
    SharedPreferences.setMockInitialValues(const {'app_language': 'en'});
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => LanguageProvider()),
          ChangeNotifierProvider(
            create: (_) => RiskProvider(service: _FakeRiskService()),
          ),
        ],
        child: const MaterialApp(home: RiskInsightsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Today’s suggestions'), findsOneWidget);
    expect(find.text('7 days'), findsNothing);
    expect(find.text('22.0 / 100 concern points'), findsNothing);
    expect(find.text('Score details'), findsNothing);
    expect(find.text('5.0 / 100 concern points'), findsNothing);
    final details = find.text('Optional personal details');
    await tester.scrollUntilVisible(details, 120);
    await tester.ensureVisible(details);
    await tester.pumpAndSettle();
    await tester.tap(details);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Optional research participation'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Optional research participation'), findsOneWidget);
    expect(find.text('Research baseline'), findsNothing);
    expect(find.text('Earlier wellbeing summary'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('risk insights submits only the chosen context answers and date',
      (tester) async {
    SharedPreferences.setMockInitialValues(const {'app_language': 'en'});
    final service = _FakeRiskService();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => LanguageProvider()),
          ChangeNotifierProvider(create: (_) => RiskProvider(service: service)),
        ],
        child: const MaterialApp(home: RiskInsightsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final questionnaire = find.text('What changed this week?');
    await tester.scrollUntilVisible(questionnaire, 180);
    await tester.ensureVisible(questionnaire);
    await tester.pumpAndSettle();
    await tester.tap(questionnaire);
    await tester.pumpAndSettle();
    final answer = find.byKey(const ValueKey('m4-financial_strain-2'));
    await tester.scrollUntilVisible(answer, 100);
    await tester.ensureVisible(answer);
    await tester.pumpAndSettle();
    await tester.tap(answer);
    await tester.pumpAndSettle();
    final save = find.byKey(const ValueKey('m4-save-context'));
    await tester.scrollUntilVisible(save, 200);
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(service.checkin, {
      'date': '2026-11-13',
      'financial_strain': 2,
      'relationship_strain': null,
      'support_gap': null,
      'recovery_difficulty': null,
    });
    expect(find.text('Check-in saved.'), findsOneWidget);
    expect(find.text('Find a little support'), findsOneWidget);
  });

  test('risk provider discards reports from a previous account', () async {
    final oldReport = Completer<Map<String, dynamic>>();
    final service = _FakeRiskService(delayedReport: oldReport.future);
    final provider = RiskProvider(service: service);
    addTearDown(provider.dispose);
    provider.bindAccount('first');
    final request = provider.initialize();
    provider.bindAccount('second');
    service.delayedReport = null;
    await provider.initialize();
    oldReport.complete({'as_of': '2026-11-12'});
    await request;
    expect(provider.m4?['as_of'], '2026-11-13');
    provider.bindAccount(null);
    expect(provider.m4, isNull);
  });

  testWidgets(
      'optional pregnancy record only loads on request and can be removed',
      (tester) async {
    final service = _FakeRiskService();
    final provider = RiskProvider(service: service);
    addTearDown(provider.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: ListenableBuilder(
            listenable: provider,
            builder: (_, __) => PrenatalPhq9Panel(
              provider: provider,
              isUrdu: false,
            ),
          ),
        ),
      ),
    ));
    expect(service.prenatalLoads, 0);
    expect(find.byType(TextFormField), findsNothing);
    await tester.tap(find.text('Optional pregnancy PHQ-9 record'));
    await tester.pumpAndSettle();
    expect(service.prenatalLoads, 1);

    final total = find.byKey(const ValueKey('prenatal-phq9-total'));
    final save = find.text('Save pregnancy record');
    await tester.enterText(total, '28');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Enter the recorded total from 0 to 27.'), findsOneWidget);
    expect(service.prenatalWrites, 0);

    await tester.enterText(total, '10');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(service.prenatalRecord.toJson(), {
      'baby_birth_date': '2026-08-13',
      'prenatal_phq9_date': '2026-06-12',
      'prenatal_phq9_score': 10,
    });
    expect(service.prenatalWrites, 1);

    await tester.tap(find.text('Remove saved record'));
    await tester.pumpAndSettle();
    expect(service.prenatalRecord.toJson().values, everyElement(isNull));
    expect(service.prenatalWrites, 2);
    expect(find.text('Remove saved record'), findsNothing);
  });

  testWidgets('mood support opens the soothing category of the curated catalog',
      (tester) async {
    SharedPreferences.setMockInitialValues(const {'app_language': 'en'});
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const RiskInsightsScreen()),
      GoRoute(
        path: '/content',
        builder: (_, state) => Scaffold(
          body: Text(
              'Catalog category: ${state.uri.queryParameters['category']}'),
        ),
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => LanguageProvider()),
          ChangeNotifierProvider(
            create: (_) => RiskProvider(
              service: _FakeRiskService(
                nextStep: 'mood_support',
                findings: const ['epds_falling', 'supporting_changes'],
              ),
            ),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Try Belly Breathing'), findsOneWidget);
    expect(find.textContaining('EPDS fell'), findsNothing);
    await tester.tap(find.text('Explore mood support'));
    await tester.pumpAndSettle();
    expect(find.text('Catalog category: soothing'), findsOneWidget);
  });
}

class _FakeRiskService extends RiskService {
  _FakeRiskService({
    this.delayedReport,
    this.nextStep = 'continue_checkins',
    this.findings = const [],
  });

  Future<Map<String, dynamic>>? delayedReport;
  Map<String, dynamic>? checkin;
  M4BachpanContext prenatalRecord = M4BachpanContext(
    birthDate: DateTime(2026, 8, 13),
    prenatalDate: DateTime(2026, 6, 12),
    prenatalScore: 12,
  );
  int prenatalLoads = 0;
  int prenatalWrites = 0;
  final String nextStep;
  final List<String> findings;

  @override
  Future<Map<String, dynamic>> m4Reports() async {
    final pending = delayedReport;
    if (pending != null) return pending;
    return {
      'as_of': '2026-11-13',
      'text_enabled': false,
      'checkin': checkin,
      'reports': [
        for (final (period, points) in [('weekly', 22.0), ('daily', 5.0)])
          {
            'period': period,
            'start_date': period == 'weekly' ? '2026-11-07' : '2026-11-13',
            'end_date': '2026-11-13',
            'score': points,
            'coverage': 54,
            'level': 'monitor',
            'direction': 'unchanged',
            'next_step': nextStep,
            'findings': findings,
          },
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> saveM4Checkin(
    Map<String, int?> values, {
    required String date,
  }) async =>
      checkin = {'date': date, ...values};

  @override
  Future<M4BachpanContext> m4BachpanContext() async {
    prenatalLoads++;
    return prenatalRecord;
  }

  @override
  Future<M4BachpanContext> saveM4BachpanContext(M4BachpanContext record) async {
    prenatalWrites++;
    return prenatalRecord = record;
  }

  @override
  Future<Map<String, dynamic>> recovery() async => {
        'periods': [
          for (final days in [1, 7, 14, 30])
            {
              'window_days': days,
              'direction': 'recorded_index_increased',
              'relative_index_change_percent': 2.0,
              'index_change_points': 1.0,
              'current': {'index_mean': 51.0},
              'previous': {'index_mean': 50.0},
            }
        ],
        'screening_changes': [],
      };

  @override
  Future<Map<String, dynamic>> modelContext() async => {
        'number_of_children': null,
        'basic_needs_affordable': null,
        'mother_in_law_relationship': null,
      };

  @override
  Future<Map<String, dynamic>> researchConsent() async =>
      {'enabled': false, 'eligible': false};
  @override
  Future<RiskStatus> getStatus() async => const RiskStatus(consentTier3: true);

  @override
  Future<RiskPrediction?> latest() async => RiskPrediction(
        id: 'prediction-id',
        modelVersion: 'm4-ensemble-v1',
        modelScope: 'cross_sectional_baseline',
        depressionProbability: .64,
        riskLevel: 'high',
        confidence: .56,
        dataCompleteness: .82,
        contributors: const [
          RiskContributor(factor: 'recent_screening', strength: .7),
          RiskContributor(factor: 'late_night_use', strength: .4),
        ],
        generatedAt: DateTime.utc(2026, 9, 24),
        isClinicalForecast: false,
      );

  @override
  Future<RiskPrediction> generatePrediction() async => RiskPrediction(
        id: 'new-prediction-id',
        modelVersion: 'm4-ensemble-v1',
        modelScope: 'cross_sectional_baseline',
        depressionProbability: .68,
        riskLevel: 'high',
        confidence: .56,
        dataCompleteness: .82,
        contributors: const [],
        generatedAt: DateTime.utc(2026, 11, 13),
        isClinicalForecast: false,
      );

  @override
  Future<TelemetryPermissions> permissions() async =>
      const TelemetryPermissions(
        isAndroid: true,
        notificationAccess: false,
        usageAccess: false,
      );

  @override
  Future<void> setMonitoringEnabled(bool enabled) async {}
}
