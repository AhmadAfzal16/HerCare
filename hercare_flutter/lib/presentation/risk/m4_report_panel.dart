import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/routing/app_router.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/theme_ext.dart';
import '../../providers/risk_provider.dart';
import '../crisis/care_directory_screen.dart';
import '../wellbeing/support_suggestion.dart';

typedef _Translate = String Function(String english, String urdu);

class M4ReportPanel extends StatelessWidget {
  const M4ReportPanel({
    super.key,
    required this.provider,
    required this.isUrdu,
  });

  final RiskProvider provider;
  final bool isUrdu;

  String _t(String en, String ur) => isUrdu ? ur : en;

  @override
  Widget build(BuildContext context) {
    final data = provider.m4;
    final report = _list(data?['reports'])
        .whereType<Map>()
        .where((item) => item['period'] == 'daily')
        .firstOrNull;
    final urgent = data?['safety_priority'] == true ||
        report?['level'] == 'safety_priority' ||
        report?['next_step'] == 'immediate_help';
    final asOf = _day(data?['as_of']);
    final checkin = _map(data?['checkin']);
    final answers = <String, int?>{
      for (final key in _checkinKeys)
        key: checkin['date'] == asOf && checkin[key] is int
            ? checkin[key] as int
            : null,
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!urgent) ...[
        Text(_t('Today’s suggestions', 'آج کی تجاویز'),
            style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 10),
      ],
      _SupportActions(
        step: urgent ? 'immediate_help' : report?['next_step'],
        tr: _t,
        onReturnFromCheckin: provider.refreshSuggestions,
        suggestedActions: report == null || urgent
            ? const []
            : _list(data?['today_suggestion_actions']).whereType<String>(),
      ),
      if (report == null && !urgent && !provider.loading) ...[
        const SizedBox(height: 10),
        Text(
          _t('Personal suggestions are unavailable right now.',
              'ذاتی تجاویز ابھی دستیاب نہیں ہیں۔'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
      if (!urgent) ...[
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: () => context.push(AppRoutes.crisis),
            icon: const Icon(Icons.health_and_safety_outlined),
            label: Text(_t('Immediate help', 'فوری مدد')),
          ),
        ),
      ],
      if (data != null && asOf != null) ...[
        const SizedBox(height: 12),
        _ContextCheckin(
          key: ValueKey((asOf, answers.values.join('|'))),
          tr: _t,
          provider: provider,
          answers: answers,
          asOf: asOf,
          onSupportSuggested: () {
            if (context.mounted && provider.m4?['safety_priority'] != true) {
              showSupportSuggestion(context, SupportSuggestion.practical);
            }
          },
        ),
      ],
    ]);
  }
}

const _checkinKeys = [
  'financial_strain',
  'relationship_strain',
  'support_gap',
  'recovery_difficulty',
];

class _ContextCheckin extends StatefulWidget {
  const _ContextCheckin({
    super.key,
    required this.tr,
    required this.provider,
    required this.answers,
    required this.asOf,
    required this.onSupportSuggested,
  });

  final _Translate tr;
  final RiskProvider provider;
  final Map<String, int?> answers;
  final String asOf;
  final VoidCallback onSupportSuggested;

  @override
  State<_ContextCheckin> createState() => _ContextCheckinState();
}

class _ContextCheckinState extends State<_ContextCheckin> {
  late final _answers = Map<String, int?>.of(widget.answers);

  @override
  Widget build(BuildContext context) {
    final tr = widget.tr;
    final busy = widget.provider.loading ||
        widget.provider.savingDetails ||
        widget.provider.working;
    final questions = [
      tr('How difficult was it to pay for essentials?',
          'بنیادی ضروریات پوری کرنا کتنا مشکل تھا؟'),
      tr('How much strain did relationships at home cause, including with your mother-in-law if applicable?',
          'گھر کے تعلقات سے کتنی پریشانی ہوئی، اگر لاگو ہو تو ساس کے ساتھ تعلق بھی شامل کریں؟'),
      tr('When you needed help, how often did you get enough?',
          'جب مدد کی ضرورت تھی تو کتنی بار کافی مدد ملی؟'),
      tr('How much did pain, illness, or recovery after childbirth make daily care harder?',
          'درد، بیماری یا زچگی کے بعد صحت یابی کی وجہ سے روزمرہ دیکھ بھال کتنی مشکل ہوئی؟'),
    ];
    final strainChoices = [
      tr('None', 'بالکل نہیں'),
      tr('A little', 'تھوڑی'),
      tr('Quite a bit', 'کافی'),
      tr('A lot', 'بہت زیادہ'),
    ];
    final choices = [
      [
        tr('Not difficult', 'مشکل نہیں'),
        tr('A little difficult', 'تھوڑا مشکل'),
        tr('Quite difficult', 'کافی مشکل'),
        tr('Very difficult', 'بہت مشکل'),
      ],
      strainChoices,
      [
        tr('Always', 'ہمیشہ'),
        tr('Usually', 'اکثر'),
        tr('Sometimes', 'کبھی کبھی'),
        tr('Rarely or never', 'بہت کم یا کبھی نہیں'),
      ],
      strainChoices,
    ];
    final changed =
        _checkinKeys.any((key) => _answers[key] != widget.answers[key]);
    return Card(
      child: ExpansionTile(
        title: Text(tr('What changed this week?', 'اس ہفتے کیا بدلا؟')),
        subtitle: Text(tr('Optional • Past 7 days', 'اختیاری • پچھلے ۷ دن')),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('Check-in for ${widget.asOf}', '${widget.asOf} کا اندراج')),
          const SizedBox(height: 12),
          for (var index = 0; index < _checkinKeys.length; index++) ...[
            Text(questions[index],
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final value in <int?>[0, 1, 2, 3, null])
                  ChoiceChip(
                    key: ValueKey('m4-${_checkinKeys[index]}-$value'),
                    label: Text(value == null
                        ? index == 2
                            ? tr('Skip / no help needed',
                                'چھوڑیں / مدد درکار نہیں تھی')
                            : tr('Skip / not applicable', 'چھوڑیں / لاگو نہیں')
                        : choices[index][value]),
                    selected: _answers[_checkinKeys[index]] == value,
                    onSelected: busy
                        ? null
                        : (_) => setState(() {
                              _answers[_checkinKeys[index]] = value;
                            }),
                  ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          FilledButton(
            key: const ValueKey('m4-save-context'),
            onPressed: busy || !changed
                ? null
                : () async {
                    final messenger = ScaffoldMessenger.of(context);
                    final onSupportSuggested = widget.onSupportSuggested;
                    final needsSupport = _checkinKeys.any((key) {
                      final answer = _answers[key];
                      return answer != null &&
                          answer >= 2 &&
                          answer != widget.answers[key];
                    });
                    final saved = await widget.provider.saveM4Checkin(
                      Map.of(_answers),
                      date: widget.asOf,
                    );
                    if (!messenger.mounted) return;
                    if (saved && needsSupport) onSupportSuggested();
                    messenger.showSnackBar(SnackBar(
                      content: Text(saved
                          ? tr('Check-in saved.', 'اندراج محفوظ ہو گیا۔')
                          : tr(
                              'Could not save. Review the check-in date and try again.',
                              'اندراج محفوظ نہیں ہوا۔ تاریخ دیکھ کر دوبارہ کوشش کریں۔')),
                    ));
                  },
            child: Text(tr('Save check-in', 'اندراج محفوظ کریں')),
          ),
        ],
      ),
    );
  }
}

class _SupportActions extends StatelessWidget {
  const _SupportActions({
    required this.step,
    required this.tr,
    required this.onReturnFromCheckin,
    required this.suggestedActions,
  });

  final Object? step;
  final _Translate tr;
  final Future<void> Function() onReturnFromCheckin;
  final Iterable<String> suggestedActions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final urgent = step == 'immediate_help';
    final (title, symbol) = switch (step) {
      'immediate_help' => (
          tr('Immediate help', 'فوری مدد'),
          Icons.health_and_safety_outlined
        ),
      'professional_support' => (
          tr('Talk with a professional', 'کسی ماہر سے بات کریں'),
          Icons.health_and_safety_outlined
        ),
      'screening_follow_up' => (
          tr('Plan your next check-in', 'اگلی جانچ کا شیڈول دیکھیں'),
          Icons.event_available_outlined
        ),
      'sleep_support' => (
          tr('Wind down gently', 'نرمی سے آرام کریں'),
          Icons.nightlight_outlined
        ),
      'practical_support' => (
          tr('Find practical support', 'عملی مدد تلاش کریں'),
          Icons.volunteer_activism_outlined
        ),
      'mood_support' => (
          tr('Take a moment for yourself', 'اپنے لیے کچھ وقت نکالیں'),
          Icons.spa_outlined
        ),
      _ => (
          tr('Support at your pace', 'اپنی سہولت کے مطابق مدد'),
          Icons.spa_outlined
        ),
    };
    final bellyBreathing = (
      tr('Try Belly Breathing', 'پیٹ سے سانس کی مشق کریں'),
      '${AppRoutes.breathing}?id=diaphragmatic',
    );
    final calmingContent = (
      tr('Explore calming content', 'سکون کے لیے مواد دیکھیں'),
      '${AppRoutes.content}?category=soothing',
    );
    final (description, actions) = switch (step) {
      'immediate_help' => (
          tr('Get support now if you feel unsafe or worried about harm.',
              'اگر آپ خود کو غیر محفوظ محسوس کریں یا نقصان کا خدشہ ہو تو ابھی مدد حاصل کریں۔'),
          [(tr('Open Immediate Help', 'فوری مدد کھولیں'), AppRoutes.crisis)],
        ),
      'professional_support' => (
          tr('Consider talking with a healthcare professional about how you feel.',
              'اپنی کیفیت کے بارے میں کسی طبی ماہر سے بات کرنے پر غور کریں۔'),
          [
            (tr('Find professional support', 'ماہر سے مدد تلاش کریں'), null),
            bellyBreathing,
            calmingContent,
          ],
        ),
      'screening_follow_up' => (
          tr('You can review your check-in schedule and take a moment to pause.',
              'آپ اپنے اندراجات کا شیڈول دیکھ سکتی ہیں اور تھوڑی دیر آرام کر سکتی ہیں۔'),
          [
            (
              tr('Open screening schedule', 'اسکریننگ کا شیڈول دیکھیں'),
              AppRoutes.tests
            ),
            bellyBreathing,
            calmingContent,
          ],
        ),
      'sleep_support' => (
          tr('If you have a moment to rest, try a guided body scan or browse calming content.',
              'اگر آرام کا کچھ وقت ملے تو جسم پر توجہ دینے کی رہنمائی یا سکون کا مواد دیکھیں۔'),
          [
            (
              tr('Try Body Scan', 'باڈی اسکین کی مشق کریں'),
              '${AppRoutes.meditation}?id=body_scan'
            ),
            calmingContent,
            (
              tr('Open sleep diary', 'نیند کی ڈائری کھولیں'),
              AppRoutes.digitalWellbeing
            ),
          ],
        ),
      'practical_support' => (
          tr('Explore ideas for getting support, or take a short breathing break.',
              'مدد حاصل کرنے کی تجاویز دیکھیں، یا سانس کی مختصر مشق کریں۔'),
          [
            (
              tr('Explore practical support', 'عملی مدد دیکھیں'),
              '${AppRoutes.content}?category=psychoeducation'
            ),
            bellyBreathing,
          ],
        ),
      'mood_support' => (
          tr('If you would like a short pause, try this exercise or browse soothing content.',
              'اگر کچھ دیر سکون چاہیں تو یہ مشق کریں یا پرسکون مواد دیکھیں۔'),
          [
            bellyBreathing,
            (
              tr('Explore mood support', 'موڈ کے لیے مدد دیکھیں'),
              calmingContent.$2
            ),
          ],
        ),
      _ => (
          tr('You can check in or choose a calming activity whenever it suits you.',
              'جب مناسب لگے اپنی کیفیت درج کریں یا سکون کی سرگرمی منتخب کریں۔'),
          [
            (tr('Log your mood', 'اپنا موڈ درج کریں'), AppRoutes.mood),
            (
              tr('Explore calming activities', 'سکون کی سرگرمیاں دیکھیں'),
              AppRoutes.therapy
            ),
            calmingContent,
          ],
        ),
    };
    final (primaryLabel, primaryRoute) = actions.first;
    final routes = {primaryRoute};
    final additional = <(String, String?)>[];
    if (!urgent && step != 'professional_support') {
      for (final suggestion in suggestedActions) {
        final action = _suggestion(suggestion);
        if (action != null && routes.add(action.$2)) additional.add(action);
        if (additional.length == 2) break;
      }
    }
    final hasGuidedSuggestion = additional
        .any((item) => item.$2?.startsWith(AppRoutes.meditation) == true);
    final secondary = [
      ...additional,
      ...actions.skip(1).where((item) {
        final route = item.$2;
        if (hasGuidedSuggestion &&
            (route == AppRoutes.therapy ||
                route?.startsWith(AppRoutes.breathing) == true)) {
          return false;
        }
        return routes.add(route);
      }),
    ].take(3);
    return Container(
      decoration: BoxDecoration(
        color: (urgent ? colors.error : colors.primary)
            .withValues(alpha: context.isDark ? .14 : .06),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: context.hcOutline),
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color:
                      urgent ? colors.errorContainer : colors.primaryContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(symbol,
                    color: urgent
                        ? colors.onErrorContainer
                        : colors.onPrimaryContainer),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(title, style: theme.textTheme.titleLarge)),
            ],
          ),
          const SizedBox(height: 12),
          Text(description,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: context.hcTextSecondary)),
          const SizedBox(height: 18),
          FilledButton.icon(
            style: urgent
                ? FilledButton.styleFrom(
                    backgroundColor: AppColors.crisis,
                    foregroundColor: Colors.white)
                : null,
            onPressed: () => _open(context, primaryRoute),
            icon: Icon(_actionIcon(primaryRoute)),
            label: Text(primaryLabel),
          ),
          for (final (label, route) in secondary) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _open(context, route),
              icon: Icon(_actionIcon(route)),
              label: Text(label),
            ),
          ],
        ],
      ),
    );
  }

  (String, String)? _suggestion(String action) => switch (action) {
        'body_scan' => (
            tr('Try Body Scan', 'باڈی اسکین کی مشق کریں'),
            '${AppRoutes.meditation}?id=body_scan'
          ),
        'mindful_pause' => (
            tr('Try a mindful pause', 'ذہنی سکون کا وقفہ لیں'),
            '${AppRoutes.meditation}?id=mindfulness'
          ),
        'practical_resources' => (
            tr('Explore practical support', 'عملی مدد دیکھیں'),
            '${AppRoutes.content}?category=psychoeducation'
          ),
        'ask_for_support' => (
            tr('Ask for practical help', 'عملی مدد مانگیں'),
            AppRoutes.motherSupportRequests
          ),
        'screening_schedule' => (
            tr('View PHQ-9 follow-up', 'PHQ-9 کی اگلی جانچ دیکھیں'),
            AppRoutes.tests
          ),
        _ => null,
      };

  IconData _actionIcon(String? route) => switch (route?.split('?').first) {
        AppRoutes.crisis || null => Icons.health_and_safety_outlined,
        AppRoutes.content => Icons.auto_stories_outlined,
        AppRoutes.tests => Icons.fact_check_outlined,
        AppRoutes.digitalWellbeing => Icons.bedtime_outlined,
        AppRoutes.mood => Icons.mood_outlined,
        AppRoutes.motherSupportRequests => Icons.volunteer_activism_outlined,
        _ => Icons.self_improvement_outlined,
      };

  Future<void> _open(BuildContext context, String? route) async {
    if (route != null) {
      final destination = route == AppRoutes.tests &&
              suggestedActions.contains('screening_schedule')
          ? '$route?highlight=phq9'
          : route;
      await context.push<void>(destination,
          extra: route == AppRoutes.crisis
              ? ImmediateHelpEntry.withGrounding
              : null);
      if (context.mounted &&
          const [AppRoutes.mood, AppRoutes.digitalWellbeing, AppRoutes.tests]
              .contains(route)) {
        await onReturnFromCheckin();
      }
      return;
    }
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => CareDirectoryScreen(
        onUrgentHelp: () {
          if (context.mounted) context.push(AppRoutes.crisis);
        },
      ),
    ));
  }
}

Map _map(Object? value) => value is Map ? value : const {};
List _list(Object? value) => value is List ? value : const [];
String? _day(Object? value) =>
    value is String && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)
        ? value
        : null;
