import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../providers/guardian_provider.dart';
import '../../providers/language_provider.dart';

enum _Period {
  daily('Daily', 'روزانہ'),
  weekly('Weekly', 'ہفتہ وار'),
  fortnightly('14 days', '۱۴ دن');

  const _Period(this.english, this.urdu);
  final String english;
  final String urdu;
}

class GuardianTrendsScreen extends StatefulWidget {
  const GuardianTrendsScreen({super.key});

  @override
  State<GuardianTrendsScreen> createState() => _GuardianTrendsScreenState();
}

class _GuardianTrendsScreenState extends State<GuardianTrendsScreen>
    with WidgetsBindingObserver {
  _Period _period = _Period.weekly;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _started = true);
      _refresh();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        ModalRoute.of(context)?.isCurrent == true) {
      _refresh();
    }
  }

  Future<void> _refresh() =>
      context.read<GuardianProvider>().loadWellbeingTrends();

  void _showSharingDetails(bool urdu) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(urdu ? 'میں کیا دیکھ سکتا ہوں؟' : 'What I can see',
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              Text(urdu
                  ? 'اس چارٹ میں والدہ کی شیئر کردہ موڈ ریٹنگ اور حالیہ EPDS اسکریننگ کا خلاصہ ہے۔ اس چارٹ میں ذاتی جریدہ، ہم راز کی گفتگو یا والدہ کی M4 رپورٹ شامل نہیں۔'
                  : 'This chart summarizes shared mood check-ins and recent EPDS screening. Private journals, Hum-Raaz conversations and the mother’s M4 report stay private.'),
              const SizedBox(height: 10),
              Text(urdu
                  ? 'اگر دونوں ذرائع دستیاب ہوں تو موڈ کا وزن ۶۰٪ اور EPDS کا ۴۰٪ ہے۔ EPDS نتیجہ سات دن تک شمار ہو سکتا ہے۔ کم کوریج کا مطلب ہے کہ چارٹ کے لیے کم معلومات دستیاب تھیں۔'
                  : 'When both sources are available, mood contributes 60% and EPDS 40%. A recent screening can contribute for up to seven days. Lower coverage means fewer sources were available for that period.'),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final urdu = context.watch<LanguageProvider>().isUrdu;
    final guardian = context.watch<GuardianProvider>();
    final periods = guardian.wellbeingTrends?['periods'] as Map?;
    final report = periods?[_period.name] as Map?;
    final bars = (report?['bars'] as List?)?.whereType<Map>().toList();
    final direction = switch (report?['direction']) {
      'improving' =>
        urdu ? 'تازہ ترین اسکور زیادہ ہے' : 'Latest shared score is higher',
      'declining' =>
        urdu ? 'تازہ ترین اسکور کم ہے' : 'Latest shared score is lower',
      'similar' => urdu ? 'معمولی تبدیلی' : 'Little change in the shared score',
      _ =>
        urdu ? 'موازنے کے لیے ناکافی ریکارڈ' : 'Not enough comparable records',
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(
          urdu ? 'شیئر کردہ خیریت' : 'Shared wellbeing',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: urdu ? 'رپورٹ کی تاریخ' : 'Report history',
            icon: const Icon(Icons.history),
            onPressed: () async {
              await context.push(AppRoutes.reports);
              if (mounted) await _refresh();
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final period in _Period.values)
                  ChoiceChip(
                    label: Text(urdu ? period.urdu : period.english),
                    selected: _period == period,
                    onSelected: (_) => setState(() => _period = period),
                  ),
              ],
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () => _showSharingDetails(urdu),
                icon: const Icon(Icons.info_outline_rounded, size: 20),
                label: Text(urdu ? 'میں کیا دیکھ سکتا ہوں؟' : 'What I can see'),
              ),
            ),
            const SizedBox(height: 6),
            if (!_started || guardian.loadingWellbeingTrends)
              const LinearProgressIndicator()
            else if (bars == null || bars.isEmpty) ...[
              Text(urdu
                  ? 'رپورٹ دستیاب نہیں۔ فعال سرپرست لنک اور شیئرنگ کی اجازت درکار ہے۔'
                  : 'Reports are unavailable. Check the connection and that guardian sharing is active.'),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: _refresh,
                  child: Text(urdu ? 'دوبارہ کوشش کریں' : 'Try again'),
                ),
              ),
            ] else ...[
              Card(
                color: Theme.of(context)
                    .colorScheme
                    .primaryContainer
                    .withValues(alpha: .45),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        liveRegion: true,
                        header: true,
                        child: Text(direction,
                            style: Theme.of(context).textTheme.titleLarge),
                      ),
                      const SizedBox(height: 6),
                      if (bars.length >= 2 &&
                          report?['direction'] != 'insufficient_data')
                        Text(
                            '${_dateRange(context, bars[bars.length - 2])} → ${_dateRange(context, bars.last)}'),
                      const SizedBox(height: 4),
                      Text(urdu
                          ? 'اسکور موڈ اور اسکریننگ کے مشترکہ ریکارڈ کا خلاصہ ہے۔'
                          : 'Based on shared mood and screening records.'),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                urdu
                    ? 'شیئر کردہ خیریت کا اسکور (۰–۱۰۰)'
                    : 'Shared wellbeing score (0–100)',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(urdu
                  ? 'زیادہ اسکور شیئر کردہ ریکارڈ میں بہتر خیریت کو ظاہر کرتا ہے۔'
                  : 'Higher scores reflect more favorable shared records.'),
              const SizedBox(height: 8),
              for (final bar in bars.reversed)
                _ScoreBar(
                    bar: bar, urdu: urdu, latest: identical(bar, bars.last)),
            ],
          ],
        ),
      ),
    );
  }
}

String _dateRange(BuildContext context, Map bar) {
  final localizations = MaterialLocalizations.of(context);
  final start = DateTime.tryParse(bar['start_date'] as String? ?? '');
  final end = DateTime.tryParse(bar['end_date'] as String? ?? '');
  if (start == null || end == null) return '';
  return start == end
      ? localizations.formatShortDate(end)
      : '${localizations.formatShortDate(start)} – ${localizations.formatShortDate(end)}';
}

class _ScoreBar extends StatelessWidget {
  const _ScoreBar(
      {required this.bar, required this.urdu, required this.latest});

  final Map bar;
  final bool urdu, latest;

  @override
  Widget build(BuildContext context) {
    final dateLabel = _dateRange(context, bar);
    if (dateLabel.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final score = bar['score'] as num?;
    final coverage = bar['coverage'] as num?;
    final moodDays = bar['mood_days'] as int?;
    final measures = bar['measures'] as List? ?? const [];
    final scoreLabel = score == null
        ? (urdu ? 'ناکافی ریکارڈ' : 'Insufficient data')
        : '${score.toStringAsFixed(score == score.roundToDouble() ? 0 : 1)} / 100';
    final source =
        switch ((measures.contains('mood'), measures.contains('epds'))) {
      (true, true) => urdu ? 'موڈ اور EPDS' : 'Mood and EPDS',
      (true, false) => urdu ? 'صرف موڈ' : 'Mood only',
      (false, true) => urdu ? 'صرف EPDS' : 'EPDS only',
      _ => null,
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                Text(dateLabel, style: theme.textTheme.labelLarge),
                Text(scoreLabel,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: score == null
                          ? scheme.onSurfaceVariant
                          : scheme.primary,
                    )),
              ],
            ),
            if (score != null) ...[
              const SizedBox(height: 6),
              ExcludeSemantics(
                child: LinearProgressIndicator(
                  value: (score / 100).clamp(0.0, 1.0),
                  minHeight: 11,
                  color: latest ? scheme.primary : scheme.tertiary,
                  borderRadius: BorderRadius.circular(7),
                ),
              ),
            ],
            if (source != null || coverage != null || (moodDays ?? 0) > 0) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 10,
                runSpacing: 4,
                children: [
                  if (source != null)
                    Text(source, style: theme.textTheme.bodySmall),
                  if (coverage != null)
                    Text(urdu ? '$coverage٪ ڈیٹا' : '$coverage% coverage',
                        style: theme.textTheme.bodySmall),
                  if (moodDays != null && moodDays > 0)
                    Text(
                        urdu
                            ? 'موڈ کے $moodDays دن'
                            : '$moodDays mood ${moodDays == 1 ? 'day' : 'days'}',
                        style: theme.textTheme.bodySmall),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
