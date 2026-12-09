import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../providers/guardian_provider.dart';
import '../../providers/language_provider.dart';

enum _Topic {
  meal(
      'meal',
      Icons.restaurant_outlined,
      'Help with a meal',
      'کھانے میں مدد',
      'Could you take care of a meal today?',
      'کیا آج آپ کھانے کا انتظام کر سکتے ہیں؟'),
  rest(
      'rest',
      Icons.nightlight_outlined,
      'Time to rest',
      'آرام کا وقت',
      'Could you look after the baby while I rest?',
      'کیا میرے آرام کے دوران آپ بچے کا خیال رکھ سکتے ہیں؟'),
  checkIn(
      'check_in',
      Icons.favorite_border_rounded,
      'Check in with me',
      'میرا حال پوچھیں',
      'Could you check in with me today?',
      'کیا آپ آج میرا حال پوچھ سکتے ہیں؟');

  const _Topic(this.id, this.icon, this.english, this.urdu, this.englishMessage,
      this.urduMessage);
  final String id;
  final IconData icon;
  final String english, urdu, englishMessage, urduMessage;

  String label(bool isUrdu) => isUrdu ? urdu : english;
  String message(bool isUrdu) => isUrdu ? urduMessage : englishMessage;
}

class GuardianSupportRequestsScreen extends StatefulWidget {
  const GuardianSupportRequestsScreen({super.key, required this.asMother});

  final bool asMother;

  @override
  State<GuardianSupportRequestsScreen> createState() =>
      _GuardianSupportRequestsScreenState();
}

class _GuardianSupportRequestsScreenState
    extends State<GuardianSupportRequestsScreen> with WidgetsBindingObserver {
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
    if (guardian.hasActiveLink) await guardian.loadSupportRequests();
    if (mounted) setState(() => _loadingLink = false);
  }

  @override
  Widget build(BuildContext context) {
    final urdu = context.watch<LanguageProvider>().isUrdu;
    final guardian = context.watch<GuardianProvider>();
    final theme = Theme.of(context);
    String t(String en, String ur) => urdu ? ur : en;
    final requests = guardian.supportRequests;
    final pendingTopics = {
      for (final row in requests)
        if (row['accepted_at'] == null) row['topic'],
    };
    final ordered = [
      ...requests.where((row) => row['accepted_at'] == null),
      ...requests.where((row) => row['accepted_at'] != null),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.asMother
            ? t('Ask for support', 'مدد مانگیں')
            : t('Support requests', 'مدد کی درخواستیں')),
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            if (_loadingLink)
              const LinearProgressIndicator()
            else if (!guardian.hasActiveLink) ...[
              Text(t('Connect with a guardian to share support requests.',
                  'مدد کی درخواستیں بھیجنے کے لیے کسی سرپرست سے جڑیں۔')),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: () async {
                    await context.push(AppRoutes.guardianLink);
                    if (mounted) await _refresh();
                  },
                  child: Text(t('Open guardian link', 'سرپرست کا لنک کھولیں')),
                ),
              ),
            ] else ...[
              if (widget.asMother) ...[
                Text(t('What would help today?', 'آج کس کام میں مدد چاہیے؟'),
                    style: theme.textTheme.headlineSmall),
                const SizedBox(height: 6),
                Text(t('Tap a request to send it to your linked guardian.',
                    'اپنے سرپرست کو درخواست بھیجنے کے لیے اس پر ٹیپ کریں۔')),
                const SizedBox(height: 12),
                for (final topic in _Topic.values)
                  Card(
                    child: ListTile(
                      leading:
                          Icon(topic.icon, color: theme.colorScheme.primary),
                      title: Text(topic.label(urdu)),
                      subtitle: Text(pendingTopics.contains(topic.id)
                          ? t('Request sent', 'درخواست بھیج دی گئی')
                          : topic.message(urdu)),
                      trailing: Icon(pendingTopics.contains(topic.id)
                          ? Icons.check_rounded
                          : Icons.send_outlined),
                      enabled: !guardian.isLoading &&
                          !pendingTopics.contains(topic.id),
                      onTap: () => guardian.sendSupportRequest(topic.id),
                    ),
                  ),
                const SizedBox(height: 18),
                Text(t('Your requests', 'آپ کی درخواستیں'),
                    style: theme.textTheme.titleLarge),
              ] else
                Text(t('See what would help and choose what you can do.',
                    'دیکھیں کس کام میں مدد چاہیے اور منتخب کریں کہ آپ کیا کر سکتے ہیں۔')),
              const SizedBox(height: 8),
              if (ordered.isEmpty)
                Text(t('No requests yet.', 'ابھی کوئی درخواست نہیں۔')),
              for (final row in ordered)
                _SupportRequestCard(
                  request: row,
                  urdu: urdu,
                  asMother: widget.asMother,
                  busy: guardian.isLoading,
                  onAccept: () =>
                      guardian.acceptSupportRequest(row['id'] as String),
                ),
            ],
            if (guardian.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                    t('Could not update support requests. Pull down to retry.',
                        'درخواستیں اپ ڈیٹ نہیں ہو سکیں۔ دوبارہ کوشش کے لیے صفحہ نیچے کھینچیں۔'),
                    style: TextStyle(color: theme.colorScheme.error)),
              ),
          ],
        ),
      ),
    );
  }
}

class _SupportRequestCard extends StatelessWidget {
  const _SupportRequestCard({
    required this.request,
    required this.urdu,
    required this.asMother,
    required this.busy,
    required this.onAccept,
  });

  final Map<String, dynamic> request;
  final bool urdu, asMother, busy;
  final VoidCallback onAccept;

  @override
  Widget build(BuildContext context) {
    final topic = _Topic.values
        .where((topic) => topic.id == request['topic'])
        .firstOrNull;
    if (topic == null) return const SizedBox.shrink();
    final accepted = request['accepted_at'] != null;
    final timestamp =
        DateTime.tryParse(request['created_at'] as String? ?? '')?.toLocal();
    final localizations = MaterialLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    String t(String en, String ur) => urdu ? ur : en;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 5,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(topic.icon, size: 20, color: scheme.primary),
                Text(topic.label(urdu), style: textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 6),
            Text(topic.message(urdu)),
            const SizedBox(height: 6),
            Text(
              accepted
                  ? t('Accepted', 'قبول کر لی گئی')
                  : t('Awaiting response', 'جواب کا انتظار ہے'),
              style: textTheme.labelLarge?.copyWith(color: scheme.primary),
            ),
            if (timestamp != null)
              Text(
                '${localizations.formatMediumDate(timestamp)} · ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(timestamp))}',
                style: textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            if (!asMother) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (!accepted)
                    FilledButton(
                      onPressed: busy ? null : onAccept,
                      child: Text(t('I can help', 'میں مدد کر سکتا ہوں')),
                    ),
                  OutlinedButton.icon(
                    onPressed: () => context.push(AppRoutes.secureChat),
                    icon: const Icon(Icons.chat_bubble_outline_rounded),
                    label: Text(t('Open chat', 'چیٹ کھولیں')),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
