import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'meditation_focus_gate.dart';

/// Injected in tests; production only plays the bundled public allow-listed cues.
abstract class MeditationAudio extends ChangeNotifier {
  bool get unavailable;
  VoidCallback? onInterruption;
  Future<void> prepare(Iterable<String> assets) async {}
  Future<void> begin() async {}
  void cue(String asset);
  void pause();
  void resume();
  void stop();
}

class BundledTherapyAudio extends MeditationAudio {
  static const _channel = MethodChannel('hercare.practice/phase_audio');
  static int _nextOwner = 0;
  final int _owner = ++_nextOwner;
  final bool _android =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  final Set<String> _prepared = {};
  bool _poolAvailable = true;
  bool _playingOnPool = false;

  AudioPlayer? _player;
  AudioSession? _session;
  Future<void>? _initializing;
  StreamSubscription<AudioInterruptionEvent>? _interruptions;
  StreamSubscription<void>? _noisy;
  Future<void> _tail = Future.value();
  int _generation = 0;
  bool _disposed = false;
  bool _wanted = false;
  bool _unavailable = false;
  String? _asset;
  String? _loadedAsset;

  @override
  bool get unavailable => _unavailable;

  Future<void> _initialize() => _initializing ??= (() async {
        final session = await AudioSession.instance;
        if (_disposed) return;
        await session.configure(const AudioSessionConfiguration.speech());
        if (_disposed) return;
        _session = session;
        _interruptions = session.interruptionEventStream.listen((event) {
          if (event.begin && _wanted) {
            pause();
            onInterruption?.call();
          }
          // Never auto-resume after a call or another app takes audio focus.
        });
        _noisy = session.becomingNoisyEventStream.listen((_) {
          if (_wanted) {
            pause();
            onInterruption?.call();
          }
        });
      })();

  void _fail(int generation) {
    if (_disposed || generation != _generation) return;
    _unavailable = true;
    _wanted = false;
    if (_playingOnPool) unawaited(_controlPool('pause'));
    unawaited(_player?.pause().catchError((Object _) {}));
    unawaited(_releaseFocus().catchError((Object _) {}));
    if (_session == null) _initializing = null;
    notifyListeners();
  }

  void _schedule(Future<void> Function(int generation) action) {
    final generation = ++_generation;
    _tail = _tail.then((_) async {
      if (_disposed || generation != _generation) return;
      try {
        await action(generation);
      } catch (_) {
        _fail(
            generation); // captions/timing still work; no false playback claim
      }
    });
  }

  bool _current(int generation) =>
      !_disposed && generation == _generation && _wanted;

  Future<void> _releaseFocus() async {
    final session = _session;
    if (session == null) return;
    await MeditationFocusGate.shared.release(this, deactivate: () async {
      await session.setActive(false);
    });
  }

  Future<bool> _acquireFocus(int generation) async {
    if (!_current(generation)) return false;
    final session = _session;
    if (session == null) return false;
    final acquired = await MeditationFocusGate.shared.acquire(this,
        activate: () => session.setActive(true),
        deactivate: () async {
          await session.setActive(false);
        },
        isCurrent: () => _current(generation));
    return acquired && _current(generation);
  }

  @override
  Future<void> prepare(Iterable<String> assets) async {
    if (_disposed) return;
    final requested = assets.toSet();
    if (requested.any((asset) => !_permitted(asset))) {
      throw ArgumentError('Only bundled activity audio is supported');
    }
    if (!_android || !_poolAvailable) return;
    final pending =
        requested.where(_practiceCue.hasMatch).toSet().difference(_prepared);
    if (pending.isEmpty) return;
    try {
      // The call completes only once native decoding has finished.
      final loaded = await _channel.invokeMethod<bool>(
        'prepare',
        {'assets': pending.toList()},
      ).timeout(const Duration(seconds: 4));
      if (loaded == true) {
        _prepared.addAll(pending);
      } else {
        _poolAvailable = false;
      }
    } on PlatformException {
      _poolAvailable = false;
    } on MissingPluginException {
      _poolAvailable = false;
    } on TimeoutException {
      _poolAvailable = false;
    }
  }

  @override
  Future<void> begin() async {
    if (_disposed) return;
    final generation = ++_generation;
    _wanted = true;
    _unavailable = false;
    try {
      await _initialize();
      if (_current(generation) && !await _acquireFocus(generation)) {
        _fail(generation);
      }
    } catch (_) {
      _fail(generation);
    }
  }

  Future<void> _controlPool(String action) async {
    try {
      await _channel.invokeMethod<void>(action, {'owner': _owner});
    } on PlatformException {
      // Route or engine may already be torn down.
    } on MissingPluginException {
      // Unit tests and unsupported platforms use the streamed player.
    }
  }

  Future<bool> _playPrepared(String asset) async {
    if (!_poolAvailable || !_prepared.contains(asset)) return false;
    try {
      return await _channel.invokeMethod<bool>(
            'play',
            {'owner': _owner, 'asset': asset},
          ) ==
          true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  void _playStreamed(int generation) {
    // play's Future ends with playback, not its start. Don't block pause/next cue.
    unawaited(_player!.play().catchError((Object _) => _fail(generation)));
  }

  @override
  void cue(String asset) {
    if (_disposed) return;
    if (!_permitted(asset)) {
      throw ArgumentError('Only bundled activity audio is supported');
    }
    _asset = asset;
    _wanted = true;
    _unavailable = false;
    _schedule((generation) async {
      await _initialize();
      if (!_current(generation)) return;
      if (!await _acquireFocus(generation)) {
        if (_current(generation)) _fail(generation);
        return;
      }
      if (!_current(generation)) return;
      if (await _playPrepared(asset)) {
        // A pause can arrive during the platform round trip. Keep the asset so
        // resume continues that paused stream instead of replaying its start.
        if (!_disposed && _asset == asset) {
          _playingOnPool = true;
          _loadedAsset = asset;
        }
        return;
      }
      if (_playingOnPool) {
        await _controlPool('stop');
        _playingOnPool = false;
      }
      if (!_current(generation)) return;
      final player = _player ??= AudioPlayer(
          handleInterruptions: false, handleAudioSessionActivation: false);
      await player.setAsset(asset);
      if (_disposed || _asset != asset) return;
      _loadedAsset = asset;
      if (_current(generation)) _playStreamed(generation);
    });
  }

  static bool _permitted(String asset) =>
      _practiceCue.hasMatch(asset) || _legacyCue.hasMatch(asset);

  static final _practiceCue = RegExp(
    r'^assets/audio/practice/(en|ur)_(steady_intro|sigh_intro|belly_intro|box_intro|four_intro|inhale|top_up|exhale|hold|rest|breathing_close|scan_(feet|legs|hands|shoulders|face)|pause_(notice|focus|widen)|muscle_(intro|hands|shoulders|feet|release|whole)|meditation_close)\.m4a$',
  );
  static final _legacyCue = RegExp(
    r'^assets/audio/(meditation/(en|ur)_(body_scan|muscle_relaxation|mindfulness)_[0-3]\.m4a|breathing/(en|ur)_(inhale|hold|exhale|rest)\.wav)$',
  );

  @override
  void pause() {
    if (_disposed) return;
    ++_generation;
    _wanted = false;
    if (_android && _prepared.isNotEmpty) unawaited(_controlPool('pause'));
    unawaited(_player?.pause().catchError((Object _) {}));
    unawaited(_releaseFocus().catchError((Object _) {}));
  }

  @override
  void resume() {
    if (_disposed || _asset == null) return;
    _wanted = true;
    _schedule((generation) async {
      if (_loadedAsset != _asset) {
        cue(_asset!);
        return;
      }
      if (!await _acquireFocus(generation)) {
        if (_current(generation)) _fail(generation);
        return;
      }
      if (!_current(generation)) return;
      if (_playingOnPool) {
        await _controlPool('resume');
        return;
      }
      // Completed cues remain quiet until the next caption; no repeated loop.
      if (_player != null &&
          _player!.processingState != ProcessingState.completed) {
        _playStreamed(generation);
      }
    });
  }

  @override
  void stop() {
    pause();
    _asset = null;
    _loadedAsset = null;
    _playingOnPool = false;
    if (_android && _prepared.isNotEmpty) unawaited(_controlPool('stop'));
    unawaited(_player?.stop().catchError((Object _) {}));
  }

  @override
  void dispose() {
    if (_disposed) return;
    stop();
    _disposed = true;
    ++_generation;
    unawaited(_interruptions?.cancel());
    unawaited(_noisy?.cancel());
    unawaited(_player?.dispose().catchError((Object _) {}));
    super.dispose();
  }
}
