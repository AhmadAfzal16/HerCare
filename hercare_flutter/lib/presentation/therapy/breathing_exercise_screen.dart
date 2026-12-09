import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/theme/theme_ext.dart';
import '../../data/models/therapy_models.dart';
import '../../providers/language_provider.dart';
import 'activity_clock.dart';
import 'breathing_band_panel.dart';
import 'breathing_lungs.dart';
import 'breathing_posture_screen.dart';
import 'meditation_audio.dart';
import 'practice_guidance.dart';
import 'session_check_card.dart';
import 'therapy_completion_sheet.dart';

class BreathingExerciseScreen extends StatefulWidget {
  const BreathingExerciseScreen(
      {super.key, required this.patternId, this.audio, this.activeClock});
  final String patternId;
  final MeditationAudio? audio;
  final ActiveTherapyClock? activeClock;

  static int durationSeconds(String patternId) =>
      _BreathingPattern.fromId(patternId).durationSeconds;
  @override
  State<BreathingExerciseScreen> createState() =>
      _BreathingExerciseScreenState();
}

class _BreathingExerciseScreenState extends State<BreathingExerciseScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _pattern = _BreathingPattern.fromId(widget.patternId);
  late final AnimationController _animation;
  late final _clock = widget.activeClock ?? ActiveTherapyClock();
  late final MeditationAudio _audio;
  Future<void>? _voicePreparation;
  bool _voiceArmed = false;
  int _voiceRequest = 0;
  bool _starting = false;
  bool _started = false;
  bool _spokenCues = true;
  bool _isUrdu = false;
  Timer? _timer;
  int _phaseIndex = -1;
  int _cueNumber = -1;
  String? _lastSpoken;
  Map<String, PracticeLine>? _lines;
  bool _guidesFailed = false;
  int _phaseRemaining = 0;
  bool _running = false;
  bool _saving = false;
  bool _foreground = true;
  bool _routeActive = true;
  bool _reducedMotion = false;
  TherapyMeasures _measures = const TherapyMeasures();

  int get _closeAt => _pattern.cycleSeconds * _pattern.cycles;
  int get _targetSeconds => _pattern.durationSeconds;
  String get _cueKey {
    if (_phaseIndex < 0) return 'inhale';
    if (_phaseIndex >= _pattern.phases.length) return 'breathing_close';
    return _pattern.phases[_phaseIndex].cueKey;
  }

  @override
  void initState() {
    super.initState();
    _audio = widget.audio ?? BundledTherapyAudio();
    _audio.addListener(_audioChanged);
    _audio.onInterruption = () {
      if (mounted && _running) _pause();
    };
    WidgetsBinding.instance.addObserver(this);
    _animation = AnimationController(vsync: this);
    _phaseRemaining = _pattern.phases.first.seconds;
    _lines = PracticeGuidance.loaded;
    PracticeGuidance.load().then((lines) {
      if (mounted) setState(() => _lines = lines);
    }).catchError((Object _) {
      if (mounted) setState(() => _guidesFailed = true);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final urdu = context.watch<LanguageProvider>().isUrdu;
    if (_voicePreparation == null || _isUrdu != urdu) {
      _isUrdu = urdu;
      _voicePreparation = _prepareVoice();
    }
    _routeActive = TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    if (!_routeActive && _running) _pause();
    final media = MediaQuery.of(context);
    final reduced = media.disableAnimations || media.accessibleNavigation;
    if (_reducedMotion != reduced) {
      _reducedMotion = reduced;
      _animation.stop();
      if (_running) _syncPhase(animate: true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground && _running) {
      _pause();
    }
  }

  bool get _canStart =>
      !_saving &&
      _lines != null &&
      _foreground &&
      _routeActive &&
      _clock.seconds < _targetSeconds;

  Future<void> _start() async {
    if (!_canStart || _starting) return;
    setState(() => _starting = true);
    if (_spokenCues) await _armVoice();
    if (!mounted) return;
    if (!_canStart) {
      _audio.stop();
      setState(() => _starting = false);
      return;
    }
    _clock.resume();
    setState(() {
      _starting = false;
      _running = true;
      _started = true;
    });
    _syncPhase(animate: true, speak: true);
    _scheduleTick();
  }

  // Every phase boundary and countdown change lands on a whole second.
  // Re-anchor each timer to the foreground clock instead of accumulating delay.
  void _scheduleTick() {
    final remainder =
        _clock.elapsed.inMicroseconds % Duration.microsecondsPerSecond;
    _timer = Timer(
      Duration(microseconds: Duration.microsecondsPerSecond - remainder),
      () {
        if (!mounted || !_running) return;
        if (_clock.seconds >= _targetSeconds) {
          _phaseRemaining = 0;
          _pause();
          unawaited(_finish());
          return;
        }
        setState(_syncPhase);
        _scheduleTick();
      },
    );
  }

  void _syncPhase({bool animate = false, bool speak = false}) {
    final elapsed = _clock.elapsed.inMilliseconds;
    final cycleMs = _pattern.cycleSeconds * 1000;
    int index;
    int number;
    int position;
    int length;
    if (elapsed >= _closeAt * 1000) {
      index = _pattern.phases.length;
      number = _pattern.cycles * index;
      length = _BreathingPattern.closingSeconds * 1000;
      position = elapsed - _closeAt * 1000;
    } else {
      index = 0;
      position = elapsed % cycleMs;
      while (position >= _pattern.phases[index].seconds * 1000) {
        position -= _pattern.phases[index].seconds * 1000;
        index++;
      }
      number = (elapsed ~/ cycleMs) * _pattern.phases.length + index;
      length = _pattern.phases[index].seconds * 1000;
    }
    final changed = number != _cueNumber;
    _cueNumber = number;
    _phaseIndex = index;
    _phaseRemaining =
        ((length - position) / 1000).ceil().clamp(0, length ~/ 1000);
    if (changed || speak) _speak(resume: speak && !changed);
    if ((!changed && !animate) || _reducedMotion) return;
    if (index == _pattern.phases.length) {
      _animation.value = 0;
      return;
    }
    _animation.value = (position / length).clamp(0.0, 1.0);
    _animation.animateTo(1,
        duration: Duration(milliseconds: length - position),
        curve: Curves.linear);
  }

  void _audioChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _prepareVoice() => _audio.prepare([
        for (final phase in _pattern.phases)
          PracticeGuidance.audio(phase.cueKey, _isUrdu),
        PracticeGuidance.audio('breathing_close', _isUrdu),
      ]);

  Future<void> _armVoice() async {
    final request = ++_voiceRequest;
    await (_voicePreparation ??= _prepareVoice());
    if (!mounted || !_spokenCues || request != _voiceRequest) return;
    await _audio.begin();
    if (mounted && _spokenCues && request == _voiceRequest) _voiceArmed = true;
  }

  void _setSpokenCues(bool enabled) {
    setState(() => _spokenCues = enabled);
    if (enabled && _running) {
      // Keep the current phase intact. Join the guidance at the next cue.
      _voicePreparation = _prepareVoice();
      unawaited(_armVoice());
    } else if (!enabled) {
      _voiceRequest++;
      _voiceArmed = false;
      _lastSpoken = null;
      _audio.stop();
    }
  }

  void _speak({bool resume = false}) {
    if (!_spokenCues || !_voiceArmed) return;
    final path = PracticeGuidance.audio(_cueKey, _isUrdu);
    if (resume && !_audio.unavailable && _lastSpoken == path) {
      _audio.resume();
    } else {
      _audio.cue(path);
    }
    _lastSpoken = path;
  }

  void _pause() {
    _clock.pause();
    _timer?.cancel();
    _timer = null;
    _voiceRequest++;
    _voiceArmed = false;
    _audio.pause();
    _animation.stop();
    if (mounted) setState(() => _running = false);
  }

  Future<void> _finish() async {
    if (_saving || _clock.elapsed == Duration.zero) return;
    _pause();
    setState(() => _saving = true);
    final isUrdu = context.read<LanguageProvider>().isUrdu;
    _measures = await maybeAfterReading(context, _measures, isUrdu);
    if (!mounted) return;
    final session = await showTherapyCompletionSheet(
      context,
      type: 'breathing',
      activityId: _pattern.id,
      durationSeconds: _clock.recordedSeconds,
      completed: _clock.seconds >= _targetSeconds,
      isUrdu: isUrdu,
      measures: _measures,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (session != null) Navigator.pop(context);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock.pause();
    _audio.removeListener(_audioChanged);
    _audio.onInterruption = null;
    if (widget.audio == null) {
      _audio.dispose();
    } else {
      _audio.stop();
    }
    _timer?.cancel();
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isUrdu = context.watch<LanguageProvider>().isUrdu;
    final activity = TherapyCatalog.byId(_pattern.id);
    final elapsed = _clock.seconds;
    final durationLabel =
        '${_targetSeconds ~/ 60}:${(_targetSeconds % 60).toString().padLeft(2, '0')}';
    final done = elapsed >= _targetSeconds;
    final phaseIndex = _phaseIndex >= 0 && _phaseIndex < _pattern.phases.length
        ? _phaseIndex
        : null;
    final pattern = switch (_pattern.id) {
      'breathing_478' => BreathingGuideStyle.triangle,
      'box_breathing' => BreathingGuideStyle.box,
      'cyclic_sighing' => BreathingGuideStyle.sigh,
      'diaphragmatic' => BreathingGuideStyle.belly,
      _ => BreathingGuideStyle.steady,
    };
    final visual = BreathingLungs(
      key: const ValueKey('liveBreathingLungs'),
      style: pattern,
      phaseIndex: phaseIndex,
      phaseSeconds: [for (final phase in _pattern.phases) phase.seconds],
      progress: _reducedMotion
          ? const AlwaysStoppedAnimation<double>(.5)
          : _animation,
    );
    return Scaffold(
      backgroundColor: context.hcBg,
      appBar: AppBar(
        backgroundColor: context.hcSurface,
        surfaceTintColor: Colors.transparent,
        title: Text(isUrdu ? activity.titleUr : activity.title,
            style: AppTextStyles.titleMedium),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 30),
          child: Column(children: [
            visual,
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                key: const ValueKey('sessionPlayback'),
                onPressed: _starting || _saving || done || _lines == null
                    ? null
                    : (_running ? _pause : _start),
                icon: Icon(
                    _running ? Icons.pause_rounded : Icons.play_arrow_rounded),
                label: Text(_running
                    ? (isUrdu ? 'وقفہ' : 'Pause')
                    : (!_started
                        ? (isUrdu ? 'سانس کی مشق شروع کریں' : 'Start breathing')
                        : (isUrdu ? 'جاری رکھیں' : 'Resume'))),
              ),
            ),
            if (_guidesFailed)
              Text(isUrdu
                  ? 'رہنمائی لوڈ نہیں ہو سکی۔ مشق دوبارہ کھولیں۔'
                  : 'Guidance could not load. Reopen this practice.'),
            if (_started) ...[
              const SizedBox(height: 16),
              Text(
                done
                    ? (isUrdu ? 'مشق مکمل' : 'Practice complete')
                    : _lines![_cueKey]!.text(isUrdu),
                textAlign: TextAlign.center,
                style: _phaseIndex < 0 || _phaseIndex >= _pattern.phases.length
                    ? AppTextStyles.bodyLarge
                    : AppTextStyles.headlineSmall,
              ),
              Text('$_phaseRemaining',
                  style: AppTextStyles.headlineLarge
                      .copyWith(color: AppColors.primary)),
            ] else ...[
              const SizedBox(height: 12),
              Text(
                isUrdu
                    ? 'آرام دہ انداز میں بیٹھیں۔ سانس کو زور سے نہ روکیں۔ چکر یا تکلیف ہو تو رک جائیں اور معمول کی سانس لیں۔'
                    : 'Sit comfortably. Never force a breath hold. Stop and breathe normally if you feel dizzy or uncomfortable.',
                textAlign: TextAlign.center,
                style: AppTextStyles.bodySmall
                    .copyWith(color: context.hcTextSecondary),
              ),
            ],
            const SizedBox(height: 20),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: _pattern.phases.asMap().entries.map((entry) {
                final selected = entry.key == _phaseIndex;
                return Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: selected
                        ? AppColors.primaryContainer
                        : context.hcSurface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                        color:
                            selected ? AppColors.primary : context.hcOutline),
                  ),
                  child: Text(
                      '${entry.value.label(isUrdu)} ${entry.value.seconds}s',
                      style: AppTextStyles.labelSmall),
                );
              }).toList(),
            ),
            const SizedBox(height: 20),
            Text(
              isUrdu
                  ? 'کل وقت $durationLabel۔ جب چاہیں رک سکتی ہیں۔'
                  : 'Session length $durationLabel. Stop whenever you need to.',
              textAlign: TextAlign.center,
              style: AppTextStyles.bodySmall,
            ),
            const SizedBox(height: 12),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(isUrdu ? 'آواز میں رہنمائی' : 'Spoken cues'),
              subtitle: _audio.unavailable
                  ? Text(isUrdu
                      ? 'آواز نہیں چل سکی۔ دوبارہ کوشش کے لیے آواز بند کر کے پھر چلائیں۔'
                      : 'Audio could not play. Switch spoken cues off and on to retry.')
                  : null,
              value: _spokenCues,
              onChanged: _setSpokenCues,
            ),
            if (!_started)
              PreSessionCheck(
                isUrdu: isUrdu,
                measures: _measures,
                enabled: !_saving,
                onChanged: (value) => setState(() => _measures = value),
              ),
            if (!_running &&
                !done &&
                !_saving &&
                !kIsWeb &&
                defaultTargetPlatform == TargetPlatform.android)
              TextButton.icon(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                      builder: (_) => BreathingPostureScreen(isUrdu: isUrdu)),
                ),
                icon: const Icon(Icons.camera_front_outlined),
                label: Text(
                    isUrdu ? 'بیٹھنے کا انداز دیکھیں' : 'Check my posture'),
              ),
            BreathingBandPanel(
              key: const Key('breathing-band'),
              isUrdu: isUrdu,
              enabled: true,
            ),
            if (elapsed > 0 || done) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: _saving ? null : _finish,
                  child: Text(done
                      ? (isUrdu ? 'مکمل مشق محفوظ کریں' : 'Save practice')
                      : (isUrdu ? 'ابھی روکیں' : 'Stop early')),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text(
                '${(elapsed ~/ 60).toString().padLeft(2, '0')}:${(elapsed % 60).toString().padLeft(2, '0')}',
                style: AppTextStyles.labelLarge
                    .copyWith(color: context.hcTextSecondary)),
            const SizedBox(height: 8),
            LinearProgressIndicator(
                value: (elapsed / _targetSeconds).clamp(0, 1)),
          ]),
        ),
      ),
    );
  }
}

/// topUp: the short second inhale of a cyclic sigh (Balban et al. 2023).
enum _PhaseKind { inhale, topUp, hold, exhale, rest }

class _BreathingPhase {
  const _BreathingPhase(this.kind, this.seconds);
  final _PhaseKind kind;
  final int seconds;
  String get cueKey => kind == _PhaseKind.topUp ? 'top_up' : kind.name;
  String label(bool urdu) => switch (kind) {
        _PhaseKind.inhale => urdu ? 'سانس لیں' : 'Inhale',
        _PhaseKind.topUp => urdu ? 'تھوڑا اور سانس' : 'Top-up breath',
        _PhaseKind.hold => urdu ? 'روکیں' : 'Hold',
        _PhaseKind.exhale => urdu ? 'سانس چھوڑیں' : 'Exhale',
        _PhaseKind.rest => urdu ? 'آرام' : 'Rest',
      };
}

class _BreathingPattern {
  const _BreathingPattern(this.id, this.cycles, this.phases);
  static const closingSeconds = 10;
  final int cycles;
  int get cycleSeconds => phases.fold(0, (sum, phase) => sum + phase.seconds);
  int get durationSeconds => cycleSeconds * cycles + closingSeconds;
  final String id;
  final List<_BreathingPhase> phases;
  static _BreathingPattern fromId(String id) => switch (id) {
        // Phone-guided cyclic sigh, 4 + 1 + 8 seconds (Riedl et al., Fig. 2).
        'cyclic_sighing' => const _BreathingPattern('cyclic_sighing', 5, [
            _BreathingPhase(_PhaseKind.inhale, 4),
            _BreathingPhase(_PhaseKind.topUp, 1),
            _BreathingPhase(_PhaseKind.exhale, 8),
          ]),
        // 5 s in, 5 s out = 6 breaths a minute, the usual resonance rate.
        'resonance_breathing' =>
          const _BreathingPattern('resonance_breathing', 29, [
            _BreathingPhase(_PhaseKind.inhale, 5),
            _BreathingPhase(_PhaseKind.exhale, 5),
          ]),
        'breathing_478' => const _BreathingPattern('breathing_478', 4, [
            _BreathingPhase(_PhaseKind.inhale, 4),
            _BreathingPhase(_PhaseKind.hold, 7),
            _BreathingPhase(_PhaseKind.exhale, 8),
          ]),
        'diaphragmatic' => const _BreathingPattern('diaphragmatic', 17, [
            _BreathingPhase(_PhaseKind.inhale, 4),
            _BreathingPhase(_PhaseKind.exhale, 6),
          ]),
        _ => const _BreathingPattern('box_breathing', 14, [
            _BreathingPhase(_PhaseKind.inhale, 4),
            _BreathingPhase(_PhaseKind.hold, 4),
            _BreathingPhase(_PhaseKind.exhale, 4),
            _BreathingPhase(_PhaseKind.rest, 4),
          ]),
      };
}
