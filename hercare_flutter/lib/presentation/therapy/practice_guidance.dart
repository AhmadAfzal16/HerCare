import 'dart:convert';

import 'package:flutter/services.dart';

class PracticeLine {
  const PracticeLine(this.en, this.ur);
  final String en;
  final String ur;

  String text(bool isUrdu) => isUrdu ? ur : en;
}

abstract final class PracticeGuidance {
  static Map<String, PracticeLine>? _loaded;
  static Future<Map<String, PracticeLine>>? _pending;
  static Map<String, PracticeLine>? get loaded => _loaded;

  static Future<Map<String, PracticeLine>> load() =>
      _pending ??= _load().catchError((Object error) {
        _pending = null;
        throw error;
      });

  static Future<Map<String, PracticeLine>> _load() async {
    final raw = await rootBundle.loadString('assets/practice_voice.json');
    final data = jsonDecode(raw) as Map<String, dynamic>;
    return _loaded = Map.unmodifiable(data.map((key, value) => MapEntry(
        key, PracticeLine(value['en'] as String, value['ur'] as String))));
  }

  static String audio(String cue, bool urdu) =>
      'assets/audio/practice/${urdu ? 'ur' : 'en'}_$cue.m4a';
}

class TimedPracticeCue {
  const TimedPracticeCue(this.second, this.key);
  final int second;
  final String key;
}

/// The five-second effort is fixed at every duration. Lengthening a session
/// lengthens the quiet intervals, never the time a muscle stays contracted.
List<TimedPracticeCue> meditationTimeline(String id, int seconds) {
  final end = TimedPracticeCue(seconds - 12, 'meditation_close');
  if (id == 'muscle_relaxation') {
    final cues = [const TimedPracticeCue(0, 'muscle_intro')];
    const groups = ['muscle_hands', 'muscle_shoulders', 'muscle_feet'];
    final section = (seconds - 46) ~/ groups.length;
    for (var i = 0; i < groups.length; i++) {
      final start = 20 + section * i;
      final repeat = start + section ~/ 2;
      cues.addAll([
        TimedPracticeCue(start, groups[i]),
        TimedPracticeCue(start + 5, 'muscle_release'),
        TimedPracticeCue(repeat, groups[i]),
        TimedPracticeCue(repeat + 5, 'muscle_release'),
      ]);
    }
    return [...cues, TimedPracticeCue(seconds - 26, 'muscle_whole'), end];
  }
  final steps = id == 'body_scan'
      ? ['scan_feet', 'scan_legs', 'scan_hands', 'scan_shoulders', 'scan_face']
      : ['pause_notice', 'pause_focus', 'pause_widen'];
  return [
    for (var i = 0; i < steps.length; i++)
      TimedPracticeCue(i * seconds ~/ steps.length, steps[i]),
    end,
  ];
}
