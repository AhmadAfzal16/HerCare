import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/theme/theme_ext.dart';
import '../../data/models/therapy_models.dart';
import '../../providers/language_provider.dart';
import 'activity_clock.dart';
import 'therapy_completion_sheet.dart';

enum CalmTool {
  grounding('grounding_54321', Icons.spa_outlined),
  smallStep('behavior_plan', Icons.emoji_nature_outlined),
  thought('thought_challenge', Icons.wb_sunny_outlined);

  const CalmTool(this.activityId, this.icon);

  final String activityId;
  final IconData icon;

  static CalmTool fromId(String id) =>
      values.firstWhere((tool) => tool.activityId == id, orElse: () => thought);
}

class CalmToolScreen extends StatefulWidget {
  const CalmToolScreen({
    super.key,
    required this.tool,
    this.optionalWorksheet,
  });

  final CalmTool tool;
  final Widget? optionalWorksheet;

  @override
  State<CalmToolScreen> createState() => _CalmToolScreenState();
}

class _CalmToolScreenState extends State<CalmToolScreen>
    with WidgetsBindingObserver {
  final _clock = ActiveTherapyClock();
  int _step = 0;
  int? _choice;
  bool _finished = false;
  bool _saving = false;
  bool _saved = false;
  bool _foreground = true;
  bool _routeActive = true;
  bool get _canRun =>
      _foreground && _routeActive && !_saving && !_finished && !_saved;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeActive = TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    _updateClock();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _updateClock();
  }

  void _updateClock() {
    if (_canRun) {
      _clock.resume();
    } else {
      _clock.pause();
    }
  }

  void _completePrompts() {
    setState(() {
      _finished = true;
      _clock.pause();
    });
  }

  Future<void> _save() async {
    if (_saving || _saved) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _clock.pause();
    });
    final session = await showTherapyCompletionSheet(
      context,
      type: 'cbt',
      activityId: widget.tool.activityId,
      durationSeconds: _clock.recordedSeconds,
      completed: _finished,
      isUrdu: context.read<LanguageProvider>().isUrdu,
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saved = session != null;
      _updateClock();
    });
  }

  void _done() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      context.go(AppRoutes.therapy);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock.pause();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isUrdu = context.watch<LanguageProvider>().isUrdu;
    final activity = TherapyCatalog.byId(widget.tool.activityId);
    final theme = Theme.of(context);
    String t(String english, String urdu) => isUrdu ? urdu : english;
    return Scaffold(
      backgroundColor: context.hcBg,
      appBar: AppBar(title: Text(t(activity.title, activity.titleUr))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Icon(widget.tool.icon,
                    size: 54, color: theme.colorScheme.primary),
                const SizedBox(height: 24),
                if (_saved) ...[
                  Text(t('Session saved', 'سرگرمی محفوظ ہو گئی'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 24),
                  FilledButton(
                      onPressed: _done, child: Text(t('Done', 'ہو گیا'))),
                ] else if (_finished) ...[
                  Text(
                    widget.tool == CalmTool.grounding
                        ? t('All five senses explored.',
                            'پانچوں حواس کی مشق مکمل۔')
                        : t('Take a moment before you move on.',
                            'آگے بڑھنے سے پہلے ایک لمحہ رکیں۔'),
                    style: theme.textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(t('Complete exercise', 'مشق مکمل کریں')),
                  ),
                ] else ...[
                  widget.tool == CalmTool.smallStep
                      ? _smallStep(t)
                      : _prompt(t),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _saving ? null : _save,
                    child: Text(t('Stop early', 'پہلے روکیں')),
                  ),
                  if (widget.optionalWorksheet case final worksheet?) ...[
                    const SizedBox(height: 16),
                    worksheet,
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _prompt(String Function(String, String) t) {
    final isGrounding = widget.tool == CalmTool.grounding;
    final prompts = isGrounding ? _grounding : positiveReflectionPrompts;
    final (en, ur) = prompts[_step];
    final last = _step == prompts.length - 1;
    final nextLabel = isGrounding
        ? (last
            ? t('I noticed it', 'میں نے محسوس کیا')
            : t('Next sense', 'اگلا احساس'))
        : (last ? t('Finish', 'ختم کریں') : t('Next', 'اگلا مرحلہ'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LinearProgressIndicator(value: (_step + 1) / prompts.length),
        const SizedBox(height: 20),
        Text(t(en, ur), style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _saving
              ? null
              : (last ? _completePrompts : () => setState(() => _step++)),
          child: Text(nextLabel),
        ),
        if (_step > 0)
          TextButton(
            onPressed: _saving ? null : () => setState(() => _step--),
            child: Text(t('Previous', 'پچھلا مرحلہ')),
          ),
      ],
    );
  }

  Widget _smallStep(String Function(String, String) t) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t('Which small step feels possible today?',
                'آج کون سا چھوٹا کام ممکن لگتا ہے؟'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 16),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (index, (en, ur)) in _smallSteps.indexed)
              ChoiceChip(
                label: Text(t(en, ur)),
                selected: _choice == index,
                onSelected: (selected) =>
                    setState(() => _choice = selected ? index : null),
              ),
          ]),
          if (_choice != null) ...[
            const SizedBox(height: 20),
            Text(t('Think of a time today when you could do it.',
                'آج کا کوئی وقت سوچیں جب آپ یہ کر سکیں۔')),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving ? null : _completePrompts,
              child: Text(t('Choose this step', 'یہ قدم چنیں')),
            ),
          ],
        ],
      );
}

const _grounding = [
  ('Notice five things you can see.', 'پانچ چیزیں دیکھیں جو آپ کے سامنے ہیں۔'),
  (
    'Notice four things you can feel, like your feet on the floor.',
    'چار چیزیں محسوس کریں، جیسے فرش پر اپنے پاؤں۔'
  ),
  ('Listen for three sounds.', 'تین آوازوں پر توجہ دیں۔'),
  ('Notice two things you can smell.', 'دو خوشبوؤں یا مہک پر توجہ دیں۔'),
  ('Notice one taste in your mouth.', 'اپنے منہ میں ایک ذائقہ محسوس کریں۔'),
];

const positiveReflectionPrompts = [
  (
    'Think of one good or comforting moment. It could be a warm drink, a kind word, or a few quiet minutes.',
    'کسی اچھے یا پُرسکون لمحے کو یاد کریں۔ یہ گرم چائے، کسی کی پیاری بات یا چند لمحوں کا سکون ہو سکتا ہے۔'
  ),
  (
    'What made that moment feel good? Notice one small detail you would like to remember.',
    'اس لمحے میں کیا اچھا لگا؟ کوئی ایک چھوٹی سی بات سوچیں جسے آپ یاد رکھنا چاہیں گی۔'
  ),
  (
    'What kind words could you say to yourself about that moment?',
    'اس لمحے کو یاد کرتے ہوئے آپ اپنے آپ سے کیا پیاری سی بات کہہ سکتی ہیں؟'
  ),
];

const _smallSteps = [
  ('Drink a glass of water', 'ایک گلاس پانی پئیں'),
  ('Take a short break', 'تھوڑی دیر آرام کریں'),
  ('Ask someone for help', 'کسی سے مدد مانگیں'),
];
