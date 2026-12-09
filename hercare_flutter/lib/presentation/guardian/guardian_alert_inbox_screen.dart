import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../providers/guardian_provider.dart';
import '../../providers/language_provider.dart';

class GuardianAlertInboxScreen extends StatefulWidget {
  const GuardianAlertInboxScreen({super.key});

  @override
  State<GuardianAlertInboxScreen> createState() =>
      _GuardianAlertInboxScreenState();
}

class _GuardianAlertInboxScreenState extends State<GuardianAlertInboxScreen>
    with WidgetsBindingObserver {
  bool _unreadOnly = false;
  bool _loadingLink = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refresh();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        ModalRoute.of(context)?.isCurrent == true) {
      _refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _refresh() async {
    final guardian = context.read<GuardianProvider>();
    await guardian.loadLink();
    if (!mounted) return;
    if (guardian.hasActiveLink) await guardian.loadAlerts(limit: 100);
    if (mounted) setState(() => _loadingLink = false);
  }

  @override
  Widget build(BuildContext context) {
    final urdu = context.watch<LanguageProvider>().isUrdu;
    final guardian = context.watch<GuardianProvider>();
    final theme = Theme.of(context);
    String t(String en, String ur) => urdu ? ur : en;
    final visible = guardian.alerts
        .whereType<Map<String, dynamic>>()
        .where(
          (alert) => !_unreadOnly || alert['is_read'] == false,
        )
        .toList();

    return Scaffold(
      appBar: AppBar(title: Text(t('Alert inbox', 'الرٹس'))),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            if (_loadingLink)
              const LinearProgressIndicator()
            else if (!guardian.hasActiveLink)
              Text(t('An active guardian link is needed to see alerts.',
                  'الرٹس دیکھنے کے لیے فعال سرپرست لنک ضروری ہے۔'))
            else ...[
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  ChoiceChip(
                    label: Text(t('All alerts', 'تمام الرٹس')),
                    selected: !_unreadOnly,
                    onSelected: (_) => setState(() => _unreadOnly = false),
                  ),
                  ChoiceChip(
                    label: Text(
                        '${t('Unread', 'بغیر پڑھے')} (${guardian.unreadAlertCount})'),
                    selected: _unreadOnly,
                    onSelected: (_) => setState(() => _unreadOnly = true),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (visible.isEmpty)
                Text(_unreadOnly
                    ? t('You’re caught up.', 'آپ نے تمام الرٹس پڑھ لیے ہیں۔')
                    : t('No alerts yet.', 'ابھی کوئی الرٹ نہیں۔')),
              for (final alert in visible)
                _AlertCard(
                  alert: alert,
                  urdu: urdu,
                  busy: guardian.isLoading,
                  markRead: () => guardian.markAlertsRead(
                    alertIds: [alert['id'] as String],
                  ),
                  recordCheckIn: () =>
                      guardian.recordAlertCheckIn(alert['id'] as String),
                ),
            ],
            if (guardian.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                    t('Could not update alerts. Pull down to retry.',
                        'الرٹس اپ ڈیٹ نہیں ہو سکے۔ دوبارہ کوشش کے لیے صفحہ نیچے کھینچیں۔'),
                    style: TextStyle(color: theme.colorScheme.error)),
              ),
          ],
        ),
      ),
    );
  }
}

class _AlertCard extends StatelessWidget {
  const _AlertCard({
    required this.alert,
    required this.urdu,
    required this.busy,
    required this.markRead,
    required this.recordCheckIn,
  });

  final Map<String, dynamic> alert;
  final bool urdu, busy;
  final VoidCallback markRead, recordCheckIn;

  @override
  Widget build(BuildContext context) {
    String t(String en, String ur) => urdu ? ur : en;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final lo = MaterialLocalizations.of(context);
    final created =
        DateTime.tryParse(alert['triggered_at'] as String? ?? '')?.toLocal();
    final checkedInAt =
        DateTime.tryParse(alert['checked_in_at'] as String? ?? '')?.toLocal();
    final unread = alert['is_read'] == false;
    final type = alert['alert_type'];
    final urgent = type == 'crisis' || type == 'risk_severe';
    final heading = switch (type) {
      'crisis' || 'risk_severe' => t('Urgent support', 'فوری مدد'),
      'risk_high' => t('Support needed', 'مدد درکار ہے'),
      'mood_drop' => t('Mood update', 'موڈ کی اطلاع'),
      'epds_spike' => t('Screening update', 'اسکریننگ کی اطلاع'),
      _ => t('Wellbeing update', 'خیریت کی اطلاع'),
    };

    String timestamp(DateTime date) =>
        '${lo.formatMediumDate(date)} · ${lo.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: urgent
          ? scheme.errorContainer.withValues(alpha: .38)
          : unread
              ? scheme.primaryContainer.withValues(alpha: .32)
              : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(
                    urgent
                        ? Icons.priority_high_rounded
                        : Icons.notifications_none_rounded,
                    size: 20,
                    color: urgent ? scheme.error : scheme.primary),
                Text(heading, style: theme.textTheme.titleMedium),
                Text(unread ? t('Unread', 'بغیر پڑھے') : t('Read', 'پڑھ لیا'),
                    style: theme.textTheme.labelLarge
                        ?.copyWith(color: scheme.primary)),
              ],
            ),
            if (created != null)
              Text(timestamp(created), style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            Text((urdu ? alert['message_ur'] : alert['message'])?.toString() ??
                alert['message']?.toString() ??
                ''),
            if (checkedInAt != null) ...[
              const SizedBox(height: 8),
              Text(
                  '${t('Checked in', 'حال پوچھ لیا')} · ${timestamp(checkedInAt)}',
                  style: theme.textTheme.labelLarge
                      ?.copyWith(color: scheme.primary)),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (checkedInAt == null)
                  FilledButton.tonal(
                    onPressed: busy ? null : recordCheckIn,
                    child: Text(t('Record check-in', 'حال پوچھنے کا اندراج')),
                  ),
                if (unread)
                  OutlinedButton(
                    onPressed: busy ? null : markRead,
                    child: Text(t('Mark read', 'پڑھ لیا')),
                  ),
                TextButton(
                  onPressed: () => context.push(AppRoutes.secureChat),
                  child: Text(t('Open chat', 'چیٹ کھولیں')),
                ),
                if (urgent)
                  TextButton(
                    onPressed: () => context.push(AppRoutes.crisis),
                    child: Text(t('Immediate help', 'فوری مدد')),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
