import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class GameSettings {
  const GameSettings({this.dpad = false, this.haptics = true, this.effects = 0.8, this.reduceMotion = false});

  GameSettings.fromJson(Map<String, Object?> j)
      : dpad = j['dpad'] == true,
        haptics = j['haptics'] != false,
        effects = switch (j['effects']) { final num n => n.toDouble().clamp(0, 1), _ => 0.8 },
        reduceMotion = j['reduce_motion'] == true;

  final bool dpad, haptics, reduceMotion;
  final double effects;

  GameSettings copyWith({bool? dpad, bool? haptics, double? effects, bool? reduceMotion}) => GameSettings(
      dpad: dpad ?? this.dpad,
      haptics: haptics ?? this.haptics,
      effects: effects ?? this.effects,
      reduceMotion: reduceMotion ?? this.reduceMotion);

  Map<String, Object?> toJson() =>
      {'dpad': dpad, 'haptics': haptics, 'effects': effects, 'reduce_motion': reduceMotion};
}

/// Everything that outlives a level: settings, best results and playtest
/// feedback, each under its own versioned key. Feedback never mixes with
/// progress.
class Store extends ChangeNotifier {
  Store(this._prefs) {
    settings = GameSettings.fromJson(_read(_settingsKey));
    final progress = _read(_progressKey);
    if (progress['best'] case final Map<String, Object?> best) {
      _best = {
        for (final e in best.entries)
          if (e.value case final Map<String, Object?> v) e.key: v
      };
    }
    if (progress['runs'] case final List<Object?> runs) _runs = runs.whereType<String>().toList();
    if (_read(_feedbackKey)['records'] case final List<Object?> records) {
      feedback = records.whereType<Map<String, Object?>>().toList();
    }
  }

  static const version = 1;
  static const _settingsKey = 'settings', _progressKey = 'progress', _feedbackKey = 'feedback';
  static const _rememberedRuns = 200;

  static Future<Store> open() async => Store(await SharedPreferences.getInstance());

  final SharedPreferences _prefs;
  late GameSettings settings;
  List<Map<String, Object?>> feedback = [];
  Map<String, Map<String, Object?>> _best = {};
  List<String> _runs = [];

  Map<String, Object?>? best(String levelId) => _best[levelId];

  /// Missing or unreadable data starts empty. The unreadable text is kept
  /// under a second key rather than thrown away.
  Map<String, Object?> _read(String key) {
    final text = _prefs.getString(key);
    if (text == null) return {};
    try {
      final data = jsonDecode(text);
      if (data is Map<String, Object?> && data['version'] == version) return data;
    } on FormatException {
      // Falls through to the backup below.
    }
    _prefs.setString('$key.unreadable', text);
    return {};
  }

  Future<void> _write(String key, Map<String, Object?> data) async {
    notifyListeners();
    await _prefs.setString(key, jsonEncode({'version': version, ...data}));
  }

  Future<void> saveSettings(GameSettings s) {
    settings = s;
    return _write(_settingsKey, s.toJson());
  }

  /// Applies a finished run once. A repeated callback for the same run id
  /// changes nothing and returns false.
  Future<bool> recordRun(Map<String, Object?> result) async {
    final runId = result['run_id'], levelId = result['level_id'], moves = result['moves'];
    if (runId is! String || levelId is! String || moves is! num || _runs.contains(runId)) return false;
    _runs.add(runId);
    if (_runs.length > _rememberedRuns) _runs.removeAt(0);
    final old = _best[levelId];
    if (old == null || moves < (old['moves']! as num)) {
      _best[levelId] = {'moves': moves, 'par': result['par'], 'seconds': result['seconds']};
    }
    await _write(_progressKey, {'best': _best, 'runs': _runs});
    return true;
  }

  Future<void> addFeedback(Map<String, Object?> record) {
    feedback = [...feedback, record];
    return _write(_feedbackKey, {'records': feedback});
  }

  Future<void> clearFeedback() {
    feedback = [];
    return _write(_feedbackKey, {'records': feedback});
  }

  String exportFeedback() =>
      const JsonEncoder.withIndent('  ').convert({'version': version, 'records': feedback});
}
