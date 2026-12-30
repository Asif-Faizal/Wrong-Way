import 'dart:async';
import 'dart:convert';
import 'dart:math';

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

/// What a favour buys, and what it costs. First guesses, to tune after playtests.
const favourCosts = {'some': 1, 'all': 2, 'skip': 3};
const _firstFavours = 3, _mostFavours = 9, _clearsPerFavour = 4;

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
    if (progress['skipped'] case final List<Object?> skipped) _skipped = skipped.whereType<String>().toSet();
    if (progress['helped'] case final Map<String, Object?> helped) {
      _helped = {
        for (final e in helped.entries)
          if (e.value case final String v) e.key: v
      };
    }
    // Someone who played before there were favours gets what they had earned.
    favours = switch (progress['favours']) {
      final num n => n.toInt().clamp(0, _mostFavours),
      _ => min(_mostFavours, _firstFavours + _best.length ~/ _clearsPerFavour),
    };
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
  static const _settingsKey = 'settings', _progressKey = 'progress', _feedbackKey = 'feedback', _playsKey = 'plays', _onlineKey = 'online', _lookKey = 'look';
  static const _rememberedRuns = 200, _rememberedPlays = 500;

  static Future<Store> open() async => Store(await SharedPreferences.getInstance());

  final SharedPreferences _prefs;
  late GameSettings settings;
  List<Map<String, Object?>> feedback = [];
  Map<String, Map<String, Object?>> _best = {};
  List<String> _runs = [];
  Set<String> _skipped = {};

  /// Levels not cleared yet with a route that was paid for: 'some' or 'all'.
  Map<String, String> _helped = {};

  /// Spent on hints and skips. Running out never stops anyone from playing.
  int favours = _firstFavours;
  Map<String, Map<String, Object?>> _plays = {};

  Map<String, Object?>? best(String levelId) => _best[levelId];
  bool cleared(String levelId) => _best.containsKey(levelId);

  /// Every run played, oldest first: attempts, fails, seconds, lines seen.
  Iterable<Map<String, Object?>> get plays => _plays.values;

  bool skipped(String levelId) => _skipped.contains(levelId);
  bool _passed(String levelId) => cleared(levelId) || skipped(levelId);

  /// The first level of [levels] not cleared or skipped yet, then the skipped
  /// ones, or null when all are cleared.
  String? nextIn(List<String> levels) =>
      levels.where((l) => !_passed(l)).firstOrNull ?? levels.where((l) => !cleared(l)).firstOrNull;

  /// A level opens once the one before it is cleared or skipped.
  bool isOpen(List<String> levels, String levelId) {
    final i = levels.indexOf(levelId);
    return settings.unlockAll || cleared(levelId) || i == 0 || (i > 0 && _passed(levels[i - 1]));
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
    final helped = result['helped'] == true;
    if (old == null ||
        version != (old['content_version'] ?? 1) ||
        moves < (old['moves']! as num) ||
        (moves == old['moves'] && old['helped'] == true && !helped)) {
      _best[levelId] = {
        'moves': moves, 'par': result['par'], 'seconds': result['seconds'], 'content_version': version,
        if (helped) 'helped': true,
      };
    }
    _skipped.remove(levelId);
    _helped.remove(levelId);
    if (old == null && _best.length % _clearsPerFavour == 0) favours = min(_mostFavours, favours + 1);
    await _saveProgress();
    return true;
  }

  Future<void> _saveProgress() => _write(_progressKey, {
        'best': _best, 'runs': _runs, 'skipped': _skipped.toList(), 'helped': _helped, 'favours': favours,
      });

  /// Help still on offer in a level: what it is, and what it costs. Whoever has
  /// part of a route pays only the difference for all of it.
  Map<String, int> helpFor(String levelId, {bool canSkip = true}) => {
        if (!_helped.containsKey(levelId)) 'some': favourCosts['some']!,
        if (_helped[levelId] != 'all') 'all': favourCosts['all']! - (_helped[levelId] == null ? 0 : favourCosts['some']!),
        if (canSkip && !_passed(levelId)) 'skip': favourCosts['skip']!,
      };

  /// How much of the route is marked in a level: '', 'some' or 'all'.
  String marksIn(String levelId) => _helped[levelId] ?? '';

  /// Pays for help and remembers it, so leaving the level does not lose it.
  /// Returns false, and takes nothing, if it is not on offer or costs too much.
  bool buyHelp(String levelId, String id, {bool canSkip = true}) {
    final cost = helpFor(levelId, canSkip: canSkip)[id];
    if (cost == null || cost > favours) return false;
    favours -= cost;
    id == 'skip' ? _skipped.add(levelId) : _helped[levelId] = id;
    unawaited(_saveProgress());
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
    _skipped = {};
    _helped = {};
    favours = _firstFavours;
    return _saveProgress();
  }

  Future<void> addFeedback(Map<String, Object?> record) {
    feedback = [...feedback, record];
    return _write(_feedbackKey, {'records': feedback});
  }

  /// For playing with friends: `tokens` by server, and in lab builds `server`.
  /// Kept apart from progress, which never leaves the phone.
  late Map<String, Object?> online = Map.of(_read(_onlineKey));

  Future<void> saveOnline(Map<String, Object?> data) {
    online = data;
    return _write(_onlineKey, data);
  }

  /// What the character wears, slot to id. Kept when progress is forgotten.
  late Map<String, String> look = switch (_read(_lookKey)['worn']) {
    final Map<String, Object?> worn => {
        for (final e in worn.entries)
          if (e.value case final String id) e.key: id,
      },
    _ => const {},
  };

  Future<void> saveLook(Map<String, String> next) {
    look = next;
    return _write(_lookKey, {'worn': next});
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
