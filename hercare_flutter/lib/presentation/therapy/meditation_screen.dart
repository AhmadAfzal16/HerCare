import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_text_styles.dart';
import '../../core/theme/theme_ext.dart';
import '../../data/models/therapy_models.dart';
import '../../providers/language_provider.dart';
import '../../providers/therapy_provider.dart';
import 'therapy_completion_sheet.dart';
import 'breathing_band_panel.dart';
import 'breathing_posture_screen.dart';
import 'session_check_card.dart';
import 'meditation_audio.dart';
import 'practice_guidance.dart';
import 'meditation_live_stage.dart';

class MeditationScreen extends StatefulWidget {
  const MeditationScreen(
      {super.key, required this.activityId, this.audio, this.activeClock});
  final String activityId;
  final MeditationAudio? audio;
  final Stopwatch? activeClock;
  @override
  State<MeditationScreen> createState() => _MeditationScreenState();
}

class _MeditationScreenState extends State<MeditationScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late int _minutes;
  late List<TimedPracticeCue> _timeline;
  int _elapsed = 0;
  bool _foreground = true;
  bool _starting = false;
  bool _started = false;
  bool _running = false;
  bool _saved = false;
  bool _completionOpen = false;
  TherapyMeasures _measures = const TherapyMeasures();
  late final Stopwatch _activeClock;
  late final AnimationController _cueProgress;
  late final MeditationAudio _audio;
  Map<String, PracticeLine>? _guides;
  bool _guidesFailed = false;
  bool _audioEnabled = true;
  bool? _lastUrdu;
  Future<void>? _preparedAudio;
  bool _reducedMotion = false;
  int _lastCue = -1;
  String? _owner;
  String get _activityId => const {
        'body_scan',
        'muscle_relaxation',
        'mindfulness'
      }.contains(widget.activityId)
          ? widget.activityId
          : 'mindfulness';
  Timer? _timer;

  int get _total => _minutes * 60;
  int get _remaining => (_total - _elapsed).clamp(0, _total);

  @override
  void initState() {
    super.initState();
    _minutes = TherapyCatalog.byId(_activityId).minutes;
    _timeline = meditationTimeline(_activityId, _total);
    _activeClock = widget.activeClock ?? Stopwatch();
    _cueProgress = AnimationController(vsync: this);
    _owner = context.read<TherapyProvider?>()?.accountId;
    _audio = widget.audio ?? BundledTherapyAudio();
    _guides = PracticeGuidance.loaded;
    _audio.addListener(_audioChanged);
    _audio.onInterruption = _pause;
    WidgetsBinding.instance.addObserver(this);
    PracticeGuidance.load().then((guides) {
      if (mounted) {
        setState(() => _guides = guides);
        _speakCue(_lastUrdu ?? false);
      }
    }).catchError((Object _) {
      if (mounted) setState(() => _guidesFailed = true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _pause();
  }

  bool get _ownerCurrent =>
      context.read<TherapyProvider?>()?.accountId == _owner;

  void _audioChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled ||
        ModalRoute.of(context)?.isCurrent == false) {
      _pause();
    }
    final urdu = context.watch<LanguageProvider>().isUrdu;
    if (_lastUrdu != urdu) {
      if (_lastUrdu != null) _audio.stop();
      _lastUrdu = urdu;
      _lastCue = _started ? _cueIndex : -1;
      _preparedAudio = null;
      if (_audioEnabled) _warmAudio(urdu);
    }
    final media = MediaQuery.of(context);
    final reduced = media.disableAnimations || media.accessibleNavigation;
    if (_reducedMotion != reduced) {
      _reducedMotion = reduced;
      _syncMotion();
    }
  }

  int get _cueIndex =>
      _timeline.lastIndexWhere((cue) => cue.second <= _elapsed);
  String get _cueKey => _timeline[_cueIndex].key;

  Future<void> _warmAudio(bool urdu) => _preparedAudio ??= _audio.prepare({
        for (final cue in _timeline) PracticeGuidance.audio(cue.key, urdu),
      });

  void _speakCue(bool isUrdu) {
    if (!_audioEnabled || _guides == null || !_running || _remaining == 0) {
      return;
    }
    if (_lastCue == _cueIndex) return;
    _lastCue = _cueIndex;
    _audio.cue(PracticeGuidance.audio(_cueKey, isUrdu));
  }

  void _setAudio(bool enabled) {
    setState(() => _audioEnabled = enabled);
    _audio.stop();
    _lastCue = _started ? _cueIndex : -1;
    if (enabled) {
      _preparedAudio = null;
      _warmAudio(_lastUrdu ?? false);
    }
  }

  void _selectMinutes(int value) {
    if (_started) return;
    setState(() {
      _minutes = value;
      _timeline = meditationTimeline(_activityId, _total);
    });
  }

  bool get _canStart =>
      _guides != null &&
      !_saved &&
      !_completionOpen &&
      _remaining > 0 &&
      _foreground &&
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      _ownerCurrent;

  Future<void> _toggle() async {
    if (_running) {
      _pause();
      return;
    }
    if (_starting || !_canStart) return;
    _starting = true;
    if (_audioEnabled) {
      await _warmAudio(_lastUrdu ?? false);
      if (!mounted) return;
      if (_canStart && _audioEnabled) await _audio.begin();
      if (!mounted) return;
    }
    _starting = false;
    if (!_canStart) {
      _audio.pause();
      return;
    }
    _activeClock.start();
    setState(() {
      _running = true;
      _started = true;
    });
    if (_audioEnabled && _lastCue == _cueIndex) {
      _audio.resume();
    } else {
      _speakCue(_lastUrdu ?? false);
    }
    _syncMotion();
    _scheduleTick();
  }

  void _scheduleTick() {
    const second = Duration.microsecondsPerSecond;
    final remainder = _activeClock.elapsed.inMicroseconds % second;
    _timer = Timer(Duration(microseconds: second - remainder), _tick);
  }

  void _syncMotion() {
    final start = _timeline[_cueIndex].second;
    const duration = 450 * Duration.microsecondsPerMillisecond;
    final elapsed = (_activeClock.elapsed.inMicroseconds -
            start * Duration.microsecondsPerSecond)
        .clamp(0, duration);
    _cueProgress.stop();
    _cueProgress.value = elapsed / duration;
    if (_running && !_reducedMotion && elapsed < duration) {
      _cueProgress.animateTo(
        1,
        duration: Duration(microseconds: duration - elapsed),
      );
    }
  }

  void _tick() {
    if (!mounted || !_running) return;
    if (!_ownerCurrent || ModalRoute.of(context)?.isCurrent == false) {
      _pause();
      return;
    }
    final seconds = _activeClock.elapsed.inSeconds.clamp(0, _total);
    if (seconds != _elapsed) {
      final previousCue = _cueIndex;
      setState(() => _elapsed = seconds);
      if (previousCue != _cueIndex) {
        _speakCue(_lastUrdu ?? false);
        _syncMotion();
      }
    }
    if (seconds >= _total) {
      _pause();
      HapticFeedback.mediumImpact();
      _finish();
    } else {
      _scheduleTick();
    }
  }

  void _pause() {
    _activeClock.stop();
    _cueProgress.stop();
    _audio.pause();
    _timer?.cancel();
    _timer = null;
    if (mounted && _running) {
      setState(() {
        _running = false;
        _elapsed = _activeClock.elapsed.inSeconds.clamp(0, _total);
      });
    }
  }

  String _guidance(bool urdu) {
    if (_guides == null) {
      return urdu
          ? 'آرام سے بیٹھیں اور سانس کو قدرتی رہنے دیں۔'
          : 'Sit comfortably and let your breathing stay natural.';
    }
    return _guides![_cueKey]!.text(urdu);
  }

  Future<void> _finish() async {
    if (_completionOpen || _saved || _remaining != 0) return;
    setState(() => _completionOpen = true);
    final isUrdu = context.read<LanguageProvider>().isUrdu;
    try {
      _measures = await maybeAfterReading(context, _measures, isUrdu);
      if (!mounted || !_ownerCurrent) return;
      final session = await showTherapyCompletionSheet(
        context,
        type: 'meditation',
        activityId: _activityId,
        durationSeconds: _elapsed.clamp(1, 7200),
        isUrdu: isUrdu,
        measures: _measures,
      );
      if (mounted && _ownerCurrent && session != null) _saved = true;
    } finally {
      if (mounted) setState(() => _completionOpen = false);
    }
  }

  Future<void> _endEarly() async {
    if (_completionOpen || _saved || _elapsed < 1 || !_ownerCurrent) return;
    _pause();
    setState(() => _completionOpen = true);
    final isUrdu = context.read<LanguageProvider>().isUrdu;
    try {
      _measures = await maybeAfterReading(context, _measures, isUrdu);
      if (!mounted || !_ownerCurrent) return;
      final session = await showTherapyCompletionSheet(
        context,
        type: 'meditation',
        activityId: _activityId,
        durationSeconds: _elapsed.clamp(1, 7200),
        isUrdu: isUrdu,
        completed: false,
        measures: _measures,
      );
      if (mounted && _ownerCurrent && session != null) _saved = true;
    } finally {
      if (mounted) setState(() => _completionOpen = false);
    }
  }

  void _tryAgain() {
    _pause();
    _activeClock.reset();
    _cueProgress.value = 0;
    _audio.stop();
    _lastCue = -1;
    setState(() {
      _elapsed = 0;
      _started = false;
      _saved = false;
      _measures = const TherapyMeasures();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _activeClock.stop();
    _timer?.cancel();
    _audio.removeListener(_audioChanged);
    _audio.onInterruption = null;
    _audio.dispose();
    _cueProgress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isUrdu = context.watch<LanguageProvider>().isUrdu;
    final activity = TherapyCatalog.byId(_activityId);
    return Scaffold(
      backgroundColor: context.hcBg,
      appBar: AppBar(
          backgroundColor: context.hcSurface,
          surfaceTintColor: Colors.transparent,
          title: Text(isUrdu ? activity.titleUr : activity.title,
              style: AppTextStyles.titleMedium)),
      body: SafeArea(
          child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildPractice(isUrdu),
            BreathingBandPanel(isUrdu: isUrdu, enabled: !_saved),
          ],
        ),
      )),
    );
  }

  Widget _audioControls(bool urdu) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: Text(urdu ? 'آواز میں رہنمائی' : 'Spoken guidance'),
            subtitle: Text(urdu
                ? 'اردو اور انگریزی آواز آف لائن بھی دستیاب ہے۔'
                : 'Urdu and English audio are included for offline use.'),
            value: _audioEnabled,
            onChanged: _setAudio,
          ),
          Text(
              urdu
                  ? 'مصنوعی آواز۔ ہر مرحلے کی رہنمائی کے بعد خاموش مشق کا وقت ہے۔'
                  : 'Synthetic voice. Each spoken step is followed by quiet practice time.',
              style: AppTextStyles.bodySmall),
          if (_audio.unavailable)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(urdu
                  ? 'آواز نہیں چل سکی۔ تحریری رہنمائی سے جاری رکھیں یا آواز بند کر کے دوبارہ چلائیں۔'
                  : 'Audio could not play. Continue with text, or switch audio off and on to retry.'),
            ),
          const SizedBox(height: 12),
        ],
      );

  Widget _buildPractice(bool isUrdu) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MeditationLiveStage(
          key: const ValueKey('liveMeditationStage'),
          activityId: _activityId,
          cue: _started ? _cueKey : null,
          precedingCue:
              _started && _cueIndex > 0 ? _timeline[_cueIndex - 1].key : null,
          motion: _cueProgress,
          remaining: _remaining,
          total: _total,
          reducedMotion: _reducedMotion,
        ),
        const SizedBox(height: 16),
        if (!_started) ...[
          Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
            for (final value in [3, 5, 10, 15])
              ChoiceChip(
                  label: Text('$value ${isUrdu ? 'منٹ' : 'min'}'),
                  selected: _minutes == value,
                  onSelected: (_) => _selectMinutes(value)),
          ]),
          const SizedBox(height: 16),
        ] else ...[
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: context.hcSurface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: context.hcOutline),
            ),
            child: Text(_guidance(isUrdu),
                textAlign: TextAlign.center, style: AppTextStyles.bodyLarge),
          ),
          const SizedBox(height: 16),
        ],
        if (_saved)
          Text(isUrdu ? 'مشق محفوظ ہو گئی' : 'Session saved',
              textAlign: TextAlign.center, style: AppTextStyles.titleMedium)
        else if (_remaining == 0)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton(
                onPressed: _completionOpen ? null : _finish,
                child: Text(isUrdu
                    ? 'مشق کی تصدیق اور محفوظ کریں'
                    : 'Confirm practice and save'),
              ),
              TextButton(
                onPressed: _completionOpen ? null : _tryAgain,
                child: Text(isUrdu ? 'دوبارہ کوشش کریں' : 'Try again'),
              ),
            ],
          )
        else
          FilledButton.icon(
            key: const ValueKey('sessionPlayback'),
            onPressed: _completionOpen || _guides == null ? null : _toggle,
            icon:
                Icon(_running ? Icons.pause_rounded : Icons.play_arrow_rounded),
            label: Text(_running
                ? (isUrdu ? 'وقفہ' : 'Pause')
                : (_started
                    ? (isUrdu ? 'جاری رکھیں' : 'Resume')
                    : (isUrdu ? 'مشق شروع کریں' : 'Start practice'))),
          ),
        if (_guidesFailed)
          Text(isUrdu
              ? 'رہنمائی لوڈ نہیں ہو سکی۔ مشق دوبارہ کھولیں۔'
              : 'Guidance could not load. Reopen this practice.'),
        if (_elapsed > 0 && _remaining > 0 && !_saved)
          TextButton(
            onPressed: _completionOpen ? null : _endEarly,
            child: Text(isUrdu ? 'ابھی ختم کریں' : 'End early'),
          ),
        _audioControls(isUrdu),
        if (!_started) ...[
          PreSessionCheck(
            isUrdu: isUrdu,
            measures: _measures,
            onChanged: (value) => setState(() => _measures = value),
          ),
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
            TextButton.icon(
              onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                      builder: (_) => BreathingPostureScreen(isUrdu: isUrdu))),
              icon: const Icon(Icons.camera_front_outlined),
              label:
                  Text(isUrdu ? 'بیٹھنے کا انداز دیکھیں' : 'Check my posture'),
            ),
        ],
        const SizedBox(height: 14),
        Text(
          isUrdu
              ? 'صرف ایپ کے سامنے فعال وقت گنا جاتا ہے؛ ایپ پس منظر میں جائے تو مشق رک جاتی ہے۔'
              : 'Only active foreground time counts; the session pauses when the app leaves the screen.',
          textAlign: TextAlign.center,
          style:
              AppTextStyles.bodySmall.copyWith(color: context.hcTextSecondary),
        ),
      ],
    );
  }
}
