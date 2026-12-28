import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class GameSettings {
  const GameSettings({this.dpad = false, this.haptics = true, this.effects = 0.8, this.reduceMotion = false, this.unlockAll = false});

  GameSettings.fromJson(Map<String, Object?> j)
      : dpad = j['dpad'] == true,
        haptics = j['haptics'] != false,
        effects = switch (j['effects']) { final num n => n.toDouble().clamp(0, 1), _ => 0.8 },
        reduceMotion = j['reduce_motion'] == true,
        unlockAll = j['unlock_all'] == true;

  final bool dpad, haptics, reduceMotion;

  /// Testers only: every level can be opened from the map.
  final bool unlockAll;
  final double effects;

  GameSettings copyWith({bool? dpad, bool? haptics, double? effects, bool? reduceMotion, bool? unlockAll}) => GameSettings(
      dpad: dpad ?? this.dpad,
      haptics: haptics ?? this.haptics,
      effects: effects ?? this.effects,
      reduceMotion: reduceMotion ?? this.reduceMotion,
      unlockAll: unlockAll ?? this.unlockAll);

  Map<String, Object?> toJson() =>
      {'dpad': dpad, 'haptics': haptics, 'effects': effects, 'reduce_motion': reduceMotion, 'unlock_all': unlockAll};
}

/// Everything that outlives a level: settings, best results, playtest numbers
/// and playtest feedback, each under its own versioned key. Playtest data never
/// mixes with progress.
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
    if (_read(_playsKey)['runs'] case final Map<String, Object?> runs) {
      _plays = {
        for (final e in runs.entries)
          if (e.value case final Map<String, Object?> v) e.key: v
      };
    }
  }

  static const version = 1;
  static const _settingsKey = 'settings', _progressKey = 'progress', _feedbackKey = 'feedback', _playsKey = 'plays';
  static const _rememberedRuns = 200, _rememberedPlays = 500;

  static Future<Store> open() async => Store(await SharedPreferences.getInstance());

  final SharedPreferences _prefs;
  late GameSettings settings;
  List<Map<String, Object?>> feedback = [];
  Map<String, Map<String, Object?>> _best = {};
  List<String> _runs = [];
  Map<String, Map<String, Object?>> _plays = {};

  Map<String, Object?>? best(String levelId) => _best[levelId];
  bool cleared(String levelId) => _best.containsKey(levelId);

  /// Every run played, oldest first: attempts, fails, seconds, lines seen.
  Iterable<Map<String, Object?>> get plays => _plays.values;

  /// The first level of [levels] not cleared yet, or null when all are.
  String? nextIn(List<String> levels) => levels.where((l) => !cleared(l)).firstOrNull;

  /// A level opens once the one before it is cleared.
  bool isOpen(List<String> levels, String levelId) {
    final i = levels.indexOf(levelId);
    return settings.unlockAll || cleared(levelId) || i == 0 || (i > 0 && cleared(levels[i - 1]));
  }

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
    // A changed layout starts a new record. Results from before versions were
    // saved count as version 1.
    final version = result['content_version'] ?? 1;
    if (old == null || version != (old['content_version'] ?? 1) || moves < (old['moves']! as num)) {
      _best[levelId] = {'moves': moves, 'par': result['par'], 'seconds': result['seconds'], 'content_version': version};
    }
    await _write(_progressKey, {'best': _best, 'runs': _runs});
    return true;
  }

  /// The runtime reports a run's totals more than once; the last one counts.
  Future<void> recordPlay(Map<String, Object?> metrics) async {
    final runId = metrics['run_id'];
    if (runId is! String) return;
    _plays[runId] = {...metrics, 'at': _plays[runId]?['at'] ?? DateTime.now().toUtc().toIso8601String()};
    if (_plays.length > _rememberedPlays) _plays.remove(_plays.keys.first);
    await _write(_playsKey, {'runs': _plays});
  }

  /// Forgets cleared levels, so the next person starts from the beginning.
  /// Settings and playtest data stay.
  Future<void> resetProgress() {
    _best = {};
    return _write(_progressKey, {'best': _best, 'runs': _runs});
  }

  Future<void> addFeedback(Map<String, Object?> record) {
    feedback = [...feedback, record];
    return _write(_feedbackKey, {'records': feedback});
  }

  Future<void> clearPlaytest() async {
    feedback = [];
    _plays = {};
    await _write(_feedbackKey, {'records': feedback});
    await _write(_playsKey, {'runs': _plays});
  }

  String exportFeedback() =>
      const JsonEncoder.withIndent('  ').convert({'version': version, 'records': feedback, 'best': _best, 'plays': _plays.values.toList()});
}
