import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/theme/theme_ext.dart';
import '../../data/models/therapy_models.dart';
import '../../providers/language_provider.dart';
import '../../providers/therapy_provider.dart';
import 'breathing_exercise_screen.dart';
import 'therapy_sync_recovery.dart';

class TherapyHubScreen extends StatefulWidget {
  const TherapyHubScreen({super.key});
  @override
  State<TherapyHubScreen> createState() => _TherapyHubScreenState();
}

class _TherapyHubScreenState extends State<TherapyHubScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<TherapyProvider>().load();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        mounted &&
        (ModalRoute.of(context)?.isCurrent ?? true)) {
      context.read<TherapyProvider>().load();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _open(TherapyActivity activity) async {
    final provider = context.read<TherapyProvider>();
    final owner = provider.accountId;
    final encoded = Uri.encodeComponent(activity.id);
    String? route;
    switch (activity.type) {
      case 'breathing':
        route = AppRoutes.breathing;
      case 'meditation':
        route = AppRoutes.meditation;
      case 'cbt':
        route = AppRoutes.cbtExercise;
      case 'game':
        route = AppRoutes.therapyGame;
    }
    if (route != null) {
      await context.push('$route?id=$encoded');
      if (mounted && provider.accountId == owner && provider.canUseAccount) {
        await provider.load();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isUrdu = context.watch<LanguageProvider>().isUrdu;
    final provider = context.watch<TherapyProvider>();
    final tabHeight = MediaQuery.textScalerOf(context).scale(14) * 2.7;
    Tab tab(String label) => Tab(
          height: tabHeight.clamp(48.0, double.infinity),
          child: Text(label, textAlign: TextAlign.center),
        );
    final recommendation = provider.recommendation;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: context.hcBg,
        appBar: AppBar(
          backgroundColor: context.hcBg,
          surfaceTintColor: Colors.transparent,
          title: Text(isUrdu ? 'سکون اور سرگرمیاں' : 'Calm & Activities'),
          actions: [
            IconButton(
              tooltip: isUrdu ? 'سرگرمیوں کی تاریخ' : 'Activity history',
              icon: const Icon(Icons.history_rounded),
              onPressed: () => context.push(AppRoutes.therapyHistory),
            ),
          ],
          bottom: TabBar(
            labelPadding: const EdgeInsets.symmetric(horizontal: 4),
            tabs: [
              tab(isUrdu ? 'مشقیں' : 'Exercises'),
              tab(isUrdu ? 'کھیل' : 'Games'),
              tab(isUrdu ? 'اپنی دیکھ بھال' : 'Self-care Tools'),
            ],
          ),
        ),
        body: SafeArea(
          top: false,
          child: TabBarView(
            children: [
              _tabList('exercises', provider, isUrdu, [
                if (recommendation != null &&
                    !recommendation.safetyPriority &&
                    recommendation.activityId !=
                        TherapyCatalog.retiredWorryTimeId)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 18),
                    child: _recommendation(recommendation, isUrdu),
                  ),
                _section(
                  isUrdu ? 'سانس کی مشقیں' : 'Guided breathing',
                  'breathing',
                  Icons.air_rounded,
                  AppColors.accent,
                  isUrdu,
                ),
                _section(
                  isUrdu ? 'مراقبہ اور آرام' : 'Meditation & relaxation',
                  'meditation',
                  Icons.self_improvement_rounded,
                  AppColors.primary,
                  isUrdu,
                  imageAsset: 'assets/images/meditation_seated_posture.jpg',
                ),
              ]),
              _tabList('games', provider, isUrdu, [
                _section(
                  isUrdu ? 'مختصر کھیل' : 'Quick games',
                  'game',
                  Icons.extension_outlined,
                  AppColors.success,
                  isUrdu,
                ),
              ]),
              _tabList('tools', provider, isUrdu, [
                _section(
                  isUrdu ? 'عملی طریقے' : 'Everyday coping skills',
                  'cbt',
                  Icons.psychology_alt_outlined,
                  AppColors.secondary,
                  isUrdu,
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Widget _recommendation(TherapyRecommendation value, bool isUrdu) =>
      _RecommendationCard(
        value: value,
        isUrdu: isUrdu,
        onTap: () => _open(TherapyCatalog.byId(value.activityId)),
      );

  Widget _section(
    String title,
    String type,
    IconData icon,
    Color color,
    bool isUrdu, {
    String? imageAsset,
  }) =>
      _Section(
        title: title,
        icon: icon,
        color: color,
        imageAsset: imageAsset,
        values: TherapyCatalog.activities
            .where((activity) => activity.type == type)
            .toList(),
        isUrdu: isUrdu,
        onTap: _open,
      );

  Widget _tabList(
    String id,
    TherapyProvider provider,
    bool isUrdu,
    List<Widget> sections,
  ) {
    final recommendation = provider.recommendation;
    return RefreshIndicator(
      onRefresh: provider.load,
      child: ListView(
        key: PageStorageKey(id),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 34),
        children: [
          if (recommendation != null && recommendation.safetyPriority)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: _recommendation(recommendation, isUrdu),
            ),
          if (provider.isOffline && recommendation?.safetyPriority != true) ...[
            Text(
              isUrdu
                  ? 'آپ آف لائن ہیں۔ تجاویز پرانی ہو سکتی ہیں۔'
                  : 'You’re offline. Suggestions may be out of date.',
              style: AppTextStyles.bodySmall,
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () => context.push(AppRoutes.crisis),
                icon: const Icon(Icons.health_and_safety_outlined),
                label: Text(isUrdu ? 'فوری مدد' : 'Immediate support'),
              ),
            ),
          ],
          if (provider.syncWarning != null) ...[
            Text(
              isUrdu
                  ? 'کچھ آف لائن ریکارڈ ابھی سرور پر محفوظ نہیں ہوئے۔'
                  : 'Some offline records have yet to sync.',
              style: AppTextStyles.bodySmall,
            ),
            if (provider.pendingIssues.isNotEmpty)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: () => showTherapySyncRecovery(context),
                  icon: const Icon(Icons.sync_problem_rounded),
                  label: Text(isUrdu
                      ? 'زیر التوا ریکارڈ دیکھیں'
                      : 'Review pending records'),
                ),
              ),
            const SizedBox(height: 12),
          ],
          ...sections,
          if (provider.error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                provider.error!,
                textAlign: TextAlign.center,
                style: AppTextStyles.bodySmall.copyWith(color: AppColors.error),
              ),
            ),
          Text(
            isUrdu
                ? 'یہ سرگرمیاں اپنی دیکھ بھال میں مدد دیتی ہیں۔ علاج یا تشخیص کے لیے کسی ماہر سے رابطہ کریں۔'
                : 'These activities support self-care. For assessment or treatment, speak with a health professional.',
            textAlign: TextAlign.center,
            style: AppTextStyles.bodySmall
                .copyWith(color: context.hcTextSecondary),
          ),
        ],
      ),
    );
  }
}

class TherapyHistoryScreen extends StatefulWidget {
  const TherapyHistoryScreen({super.key});

  @override
  State<TherapyHistoryScreen> createState() => _TherapyHistoryScreenState();
}

class _TherapyHistoryScreenState extends State<TherapyHistoryScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<TherapyProvider>().load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isUrdu = context.watch<LanguageProvider>().isUrdu;
    final provider = context.watch<TherapyProvider>();
    final summary = provider.summary;
    final history = provider.history;
    return Scaffold(
      backgroundColor: context.hcBg,
      appBar: AppBar(
        title: Text(isUrdu ? 'سرگرمیوں کی تاریخ' : 'Activity history'),
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: provider.load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 34),
            children: [
              if (provider.isOffline) ...[
                Text(
                  isUrdu
                      ? 'آف لائن: خلاصہ پرانا ہو سکتا ہے۔'
                      : 'Offline. Your summary may be out of date.',
                  style: AppTextStyles.bodySmall,
                ),
                const SizedBox(height: 12),
              ],
              if (summary != null) ...[
                Text(
                  isUrdu
                      ? 'گزشتہ ${summary.periodDays} دن'
                      : 'Last ${summary.periodDays} days',
                  style: AppTextStyles.titleSmall,
                ),
                const SizedBox(height: 8),
                _Progress(summary: summary, isUrdu: isUrdu),
                const SizedBox(height: 8),
                Text(
                  isUrdu
                      ? 'موڈ کا فرق آپ کے اختیاری جوابات کا اوسط ہے۔'
                      : 'Mood difference is the average of your optional ratings.',
                  style: AppTextStyles.bodySmall
                      .copyWith(color: context.hcTextSecondary),
                ),
                const SizedBox(height: 24),
              ],
              if (history.isNotEmpty) ...[
                Text(isUrdu ? 'حالیہ سرگرمیاں' : 'Recent activities',
                    style: AppTextStyles.titleSmall),
                const SizedBox(height: 8),
                for (final session in history)
                  _HistoryItem(session: session, isUrdu: isUrdu),
              ] else if (provider.isLoading)
                const Center(child: CircularProgressIndicator())
              else if (provider.error == null)
                Text(provider.isOffline
                    ? (isUrdu
                        ? 'آف لائن رہتے ہوئے کوئی ریکارڈ دستیاب نہیں۔'
                        : 'No activity history is available offline.')
                    : (isUrdu
                        ? 'ابھی تک کوئی سرگرمی محفوظ نہیں ہوئی۔'
                        : 'No saved activities yet.')),
              if (provider.error case final error?) Text(error),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecommendationCard extends StatelessWidget {
  const _RecommendationCard(
      {required this.value, required this.isUrdu, required this.onTap});
  final TherapyRecommendation value;
  final bool isUrdu;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final activity = TherapyCatalog.byId(value.activityId);
    return Material(
      color: value.safetyPriority
          ? AppColors.errorContainer
          : AppColors.primaryContainer,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap:
            value.safetyPriority ? () => context.push(AppRoutes.crisis) : onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(
                value.safetyPriority
                    ? Icons.health_and_safety_outlined
                    : Icons.auto_awesome_rounded,
                color:
                    value.safetyPriority ? AppColors.error : AppColors.primary),
            const SizedBox(width: 12),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(isUrdu ? 'آپ کے لیے تجویز' : 'Suggested for you',
                      style: AppTextStyles.labelSmall),
                  const SizedBox(height: 3),
                  Text(
                      value.safetyPriority
                          ? (isUrdu ? 'فوری مدد' : 'Immediate support')
                          : (isUrdu ? activity.titleUr : activity.title),
                      style: AppTextStyles.titleMedium),
                  const SizedBox(height: 4),
                  Text(isUrdu ? value.reasonUr : value.reason,
                      style: AppTextStyles.bodySmall),
                ])),
            const Icon(Icons.arrow_forward_ios_rounded, size: 16),
          ]),
        ),
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.summary, required this.isUrdu});
  final TherapySummary summary;
  final bool isUrdu;
  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) {
        // Side by side on normal phones; stacked on tiny screens or very
        // large text so nothing is squeezed.
        final wide = constraints.maxWidth >= 300 &&
            MediaQuery.textScalerOf(context).scale(14) <= 18.5;
        final stats = [
          _Stat(
              value: '${summary.completedSessions}',
              label: isUrdu ? 'سیشن' : 'Sessions'),
          _Stat(
              value: '${(summary.totalSeconds / 60).round()}',
              label: isUrdu ? 'منٹ' : 'Minutes'),
          _Stat(
              value: summary.averageMoodChange == null
                  ? '—'
                  : '${summary.averageMoodChange! >= 0 ? '+' : ''}${summary.averageMoodChange!.toStringAsFixed(2)}',
              label: isUrdu ? 'اختیاری موڈ فرق' : 'Optional mood difference'),
        ];
        if (!wide) {
          return Column(children: [
            for (var i = 0; i < stats.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              SizedBox(width: double.infinity, child: stats[i]),
            ],
          ]);
        }
        return IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < stats.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(child: stats[i]),
            ],
          ]),
        );
      });
}

class _HistoryItem extends StatelessWidget {
  const _HistoryItem({required this.session, required this.isUrdu});
  final TherapySession session;
  final bool isUrdu;

  @override
  Widget build(BuildContext context) {
    final activity = TherapyCatalog.byId(session.activityId);
    final seconds = session.durationSeconds;
    final minutes = seconds ~/ 60;
    final remainder = (seconds % 60).toString().padLeft(2, '0');
    final occurred = session.completedAt.toLocal();
    final date = occurred.millisecondsSinceEpoch <= 0
        ? ''
        : '${occurred.year}-${occurred.month.toString().padLeft(2, '0')}-${occurred.day.toString().padLeft(2, '0')}';
    final status = session.completed
        ? (isUrdu ? 'مکمل' : 'Completed')
        : (isUrdu ? 'پہلے روکا' : 'Stopped early');
    final sync = session.isSynced
        ? ''
        : (isUrdu ? ' • ابھی صرف فون پر محفوظ' : ' • Saved on this phone');
    final participation = switch (session.breathingParticipation) {
      'most_cues' => isUrdu ? 'زیادہ تر ہدایات' : 'Followed most cues',
      'some_cues' => isUrdu ? 'کچھ ہدایات' : 'Followed some cues',
      'stopped_early' => isUrdu ? 'جلد رک گئیں' : 'Stopped early',
      _ => null,
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: context.hcSurface,
          borderRadius: BorderRadius.circular(18),
          boxShadow: context.hcSoftShadow,
          border: context.isDark ? Border.all(color: context.hcOutline) : null),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(isUrdu ? activity.titleUr : activity.title,
              style: AppTextStyles.titleSmall),
          const SizedBox(height: 3),
          Text('$status • $minutes:$remainder$sync',
              style: AppTextStyles.bodySmall),
          if (date.isNotEmpty) Text(date, style: AppTextStyles.bodySmall),
          if (participation != null)
            Text(
                isUrdu
                    ? 'آپ کا جواب: $participation'
                    : 'Self-reported: $participation',
                style: AppTextStyles.bodySmall),
          if (session.moodChange != null)
            Text(
                isUrdu
                    ? 'آپ کا بتایا ہوا موڈ فرق: ${session.moodChange}'
                    : 'Your reported mood difference: ${session.moodChange}',
                style: AppTextStyles.bodySmall),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});
  final String value;
  final String label;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
        decoration: BoxDecoration(
            color: context.hcSurface,
            borderRadius: BorderRadius.circular(18),
            boxShadow: context.hcSoftShadow,
            border:
                context.isDark ? Border.all(color: context.hcOutline) : null),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text(value,
              style: AppTextStyles.titleLarge
                  .copyWith(color: Theme.of(context).colorScheme.primary)),
          const SizedBox(height: 2),
          Text(label,
              textAlign: TextAlign.center,
              style: AppTextStyles.labelSmall
                  .copyWith(color: context.hcTextSecondary))
        ]),
      );
}

class _Section extends StatelessWidget {
  const _Section(
      {required this.title,
      required this.icon,
      this.imageAsset,
      required this.color,
      required this.values,
      required this.isUrdu,
      required this.onTap});
  final String title;
  final IconData icon;
  final String? imageAsset;
  final Color color;
  final List<TherapyActivity> values;
  final bool isUrdu;
  final ValueChanged<TherapyActivity> onTap;

  String _duration(TherapyActivity activity) {
    if (activity.type == 'meditation') {
      return isUrdu ? '3–15 منٹ' : '3–15 min';
    }
    final seconds = BreathingExerciseScreen.durationSeconds(activity.id);
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 26),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            if (imageAsset == null)
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                    color: color.withValues(alpha: context.isDark ? 0.2 : 0.12),
                    borderRadius: BorderRadius.circular(12)),
                child: Icon(icon, color: color, size: 20),
              )
            else
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.asset(imageAsset!,
                    width: 36, height: 36, fit: BoxFit.cover),
              ),
            const SizedBox(width: 12),
            Expanded(
                child: Text(title,
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontSize: 18)))
          ]),
          const SizedBox(height: 12),
          ...values.map((activity) => Container(
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: context.hcSurface,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: context.hcSoftShadow,
                  border: context.isDark
                      ? Border.all(color: context.hcOutline)
                      : null,
                ),
                child: Material(
                  type: MaterialType.transparency,
                  borderRadius: BorderRadius.circular(20),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: ValueKey('activity-${activity.id}'),
                    onTap: () => onTap(activity),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(children: [
                        if (imageAsset == null)
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                                color: color.withValues(
                                    alpha: context.isDark ? 0.2 : 0.1),
                                borderRadius: BorderRadius.circular(14)),
                            child: Icon(icon, color: color, size: 22),
                          )
                        else
                          CircleAvatar(
                            radius: 22,
                            backgroundImage: AssetImage(imageAsset!),
                          ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(isUrdu ? activity.titleUr : activity.title,
                                    style:
                                        Theme.of(context).textTheme.titleSmall),
                                const SizedBox(height: 2),
                                Text(
                                    isUrdu
                                        ? activity.descriptionUr
                                        : activity.description,
                                    style: AppTextStyles.bodySmall.copyWith(
                                        color: context.hcTextSecondary)),
                              ]),
                        ),
                        const SizedBox(width: 8),
                        if (activity.type == 'breathing' ||
                            activity.type == 'meditation')
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                                color: color.withValues(
                                    alpha: context.isDark ? 0.2 : 0.1),
                                borderRadius: BorderRadius.circular(99)),
                            child: Text(_duration(activity),
                                style: AppTextStyles.labelSmall
                                    .copyWith(color: color)),
                          ),
                        if (activity.type == 'game' || activity.type == 'cbt')
                          Icon(Icons.chevron_right_rounded,
                              color: color,
                              textDirection: Directionality.of(context)),
                      ]),
                    ),
                  ),
                ),
              )),
        ]),
      );
}
