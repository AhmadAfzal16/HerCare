import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hercare/core/routing/app_router.dart';
import 'package:hercare/core/theme/app_theme.dart';
import 'package:hercare/presentation/risk/m4_report_panel.dart';
import 'package:hercare/providers/risk_provider.dart';

void main() {
  testWidgets('support actions use today’s step without showing results',
      (tester) async {
    await _showReport(tester, const {
      'level': 'monitor',
      'direction': 'improving',
      'score': 22.0,
      'coverage': 74,
      'groups': [
        {'key': 'epds', 'points': 12, 'weight': 35},
      ],
      'screenings': {
        'epds': {'latest_date': '2026-11-13', 'latest_score': 9}
      },
      'findings': [
        'epds_falling',
        'sleep_worsening',
        'recurring_text_distress'
      ],
      'next_step': 'sleep_support',
    });
    expect(find.text('Try Body Scan'), findsOneWidget);
    expect(find.text('Explore calming content'), findsOneWidget);
    expect(find.text('Open sleep diary'), findsOneWidget);
    expect(find.text('Today’s suggestions'), findsOneWidget);
    expect(find.text('Find professional support'), findsNothing);
    expect(find.text('7 days'), findsNothing);
    expect(find.text('14 days'), findsNothing);
    expect(find.text('Overall'), findsNothing);
    expect(find.textContaining('EPDS'), findsNothing);
    expect(find.textContaining('22.0'), findsNothing);
    expect(find.textContaining('74%'), findsNothing);
    expect(find.text('Score details'), findsNothing);
  });

  testWidgets(
      'today’s model suggestions combine actions without showing scores',
      (tester) async {
    final provider = _ReportProvider({
      'reports': [
        {
          'period': 'daily',
          'next_step': 'sleep_support',
          'score': 29.4,
        },
      ],
      'today_suggestion_actions': [
        'body_scan',
        'ask_for_support',
        'ask_for_support',
        'unknown_action',
        'screening_schedule',
      ],
    });
    addTearDown(provider.dispose);
    final router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (_, __) => Scaffold(
          body: SingleChildScrollView(
            child: M4ReportPanel(provider: provider, isUrdu: false),
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.tests,
        builder: (_, state) => Scaffold(
          body: Text('Highlight ${state.uri.queryParameters['highlight']}'),
        ),
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    expect(find.text('Today’s suggestions'), findsOneWidget);
    expect(find.text('Try Body Scan'), findsOneWidget);
    expect(find.text('Ask for practical help'), findsOneWidget);
    expect(find.text('29.4'), findsNothing);
    expect(find.text('unknown_action'), findsNothing);

    await tester.tap(find.text('View PHQ-9 follow-up'));
    await tester.pumpAndSettle();
    expect(find.text('Highlight phq9'), findsOneWidget);
  });

  testWidgets('safety priority still shows immediate help first',
      (tester) async {
    await _showReport(
        tester,
        const {
          'level': 'monitor',
          'direction': 'improving',
          'findings': ['epds_falling', 'sleep_worsening'],
          'next_step': 'sleep_support',
        },
        safetyPriority: true,
        suggestedActions: const ['ask_for_support', 'screening_schedule']);
    expect(find.text('Immediate help'), findsOneWidget);
    expect(find.text('Open Immediate Help'), findsOneWidget);
    expect(find.text('Try Body Scan'), findsNothing);
    expect(find.text('Explore calming content'), findsNothing);
    expect(find.text('Ask for practical help'), findsNothing);
    expect(find.text('View PHQ-9 follow-up'), findsNothing);
  });

  testWidgets('safety priority survives missing suggestions for today',
      (tester) async {
    await _showReport(tester, null, safetyPriority: true);
    expect(find.text('Open Immediate Help'), findsOneWidget);
    expect(find.text('Personal suggestions are unavailable right now.'),
        findsNothing);
  });

  testWidgets(
      'without today’s report, general support takes precedence over earlier suggestions',
      (tester) async {
    await _showReport(tester, null,
        suggestedActions: const ['ask_for_support']);
    expect(find.text('Explore calming activities'), findsOneWidget);
    expect(find.text('Immediate help'), findsOneWidget);
    expect(find.text('Find professional support'), findsNothing);
    expect(find.text('Ask for practical help'), findsNothing);
    expect(find.text('Personal suggestions are unavailable right now.'),
        findsOneWidget);
  });

  for (final isUrdu in [false, true]) {
    testWidgets('support actions fit a small screen at 200% text, Urdu=$isUrdu',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 480));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await _showReport(tester, const {'next_step': 'professional_support'},
          isUrdu: isUrdu, largeText: true);
      expect(
          find.text(
              isUrdu ? 'ماہر سے مدد تلاش کریں' : 'Find professional support'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _showReport(WidgetTester tester, Map<String, dynamic>? report,
    {bool safetyPriority = false,
    bool isUrdu = false,
    bool largeText = false,
    List<String> suggestedActions = const []}) async {
  final provider = _ReportProvider({
    'safety_priority': safetyPriority,
    'today_suggestion_actions': suggestedActions,
    'reports': [
      {'period': 'weekly', 'next_step': 'professional_support'},
      {'period': 'fortnightly', 'next_step': 'practical_support'},
      {'period': 'overall', 'next_step': 'mood_support'},
      if (report != null) {'period': 'daily', ...report},
    ],
  });
  addTearDown(provider.dispose);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.lightTheme,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(largeText ? 2 : 1)),
      child: Directionality(
        textDirection: isUrdu ? TextDirection.rtl : TextDirection.ltr,
        child: child!,
      ),
    ),
    home: Scaffold(
      body: SingleChildScrollView(
        child: M4ReportPanel(provider: provider, isUrdu: isUrdu),
      ),
    ),
  ));
}

class _ReportProvider extends RiskProvider {
  _ReportProvider(this.m4);

  @override
  final Map<String, dynamic> m4;
}
