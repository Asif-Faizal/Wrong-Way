import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'data/store.dart';
import 'host/game_host.dart';
import 'host/protocol.dart';

class NavChoice {
  const NavChoice(this.id, this.label, {this.primary = false});
  final String id, label;
  final bool primary;
  Map<String, Object?> toJson() => {'id': id, 'label': label, 'primary': primary};
}

/// Drives the runtime: starts it, loads levels, saves what it reports.
/// Holds no gameplay rules.
class GameSession extends ChangeNotifier {
  GameSession(this.host, this.store) {
    _loadingSub = host.loading.listen((part) {
      if (part == 0 && ready) _startedOver();
      loaded = max(loaded, part * 0.95);
      notifyListeners();
    });
    _sub = host.events.listen(_onText, onError: (Object e) => _fail('$e'));
  }

  final GameHost host;
  final Store store;
  late final StreamSubscription<String> _sub;
  late final StreamSubscription<double> _loadingSub;
  final _navigation = StreamController<String>.broadcast();
  final _raceActions = StreamController<Map<String, Object?>>.broadcast();

  bool ready = false;

  /// How far the runtime has come, 0 to 1. It is 1 only once it is [ready].
  double loaded = 0;
  bool playing = false;
  String runtimeVersion = '', godotVersion = '';
  String? error;
  String lastEvent = 'none yet';
  Map<String, Object?>? lastResult;
  Map<String, Object?>? lastMetrics;

  String _session = '';

  /// The level that is open if help is on offer in it, and whether it can be skipped.
  String? _helpIn;
  bool _canSkip = false;
  Map<String, Object?>? _pending;

  /// What the runtime has open, in case it has to open it again.
  Map<String, Object?>? _loaded;
  bool _pendingRace = false;
  Timer? _late;

  /// Longer than a slow phone needs. A runtime that is only late still gets in.
  static const _patience = Duration(seconds: 40);

  /// Buttons pressed on the runtime's own cards: a [NavChoice.id] or 'exit'.
  Stream<String> get navigation => _navigation.stream;

  /// iOS may take the game's memory back. It starts again with nothing loaded: a
  /// level opens once more, and a race goes back to the friends.
  void _startedOver() {
    ready = false;
    loaded = 0;
    if (!_pendingRace) {
      _pending = _loaded;
    } else if (raceOpen) {
      _navigation.add('exit');
    }
  }

  /// Starts the runtime behind the splash. A failure shows up when a level is
  /// opened, which tries again.
  Future<void> preload() async {
    if (ready || host.unavailable != null) return;
    try {
      await host.preload();
    } on Exception catch (e) {
      _fail('$e');
    }
  }

  Future<void> play(String levelId, {List<NavChoice> nav = const [], Map<String, Object?> params = const {}, bool help = false, bool canSkip = false}) async {
    error = host.unavailable;
    playing = false;
    lastMetrics = null;
    _session = _newSession();
    _pendingRace = false;
    _helpIn = help ? levelId : null;
    _canSkip = canSkip;
    _pending = {
      'level_id': levelId, 'params': params, 'nav': [for (final n in nav) n.toJson()], 'insets': _insets(),
      if (help) 'help': _help(levelId),
    };
    notifyListeners();
    if (error != null) return;
    await _open();
  }

  static String _newSession() =>
      '${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${Random().nextInt(1 << 20).toRadixString(36)}';

  Future<void> _open() async {
    if (ready) {
      if (await _show()) _load();
      return;
    }
    // Until the runtime can draw it is only a black sheet over the app, so the
    // screen underneath stays in view and says that it is loading.
    _late?.cancel();
    _late = Timer(_patience, () => _fail('The game did not start. Close the app and open it again.'));
    await preload();
  }

  Future<bool> _show() async {
    try {
      await host.show();
      return true;
    } on Exception catch (e) {
      _fail('$e');
      return false;
    }
  }

  /// System bars, as parts of the screen height. Godot only knows about notches.
  static Map<String, double> _insets() {
    final view = PlatformDispatcher.instance.implicitView;
    if (view == null || view.physicalSize.height <= 0) return const {'top': 0, 'bottom': 0};
    return {
      'top': view.viewPadding.top / view.physicalSize.height,
      'bottom': view.viewPadding.bottom / view.physicalSize.height,
    };
  }

  /// Opens a room with friends. The runtime holds the connection itself.
  Future<void> openRace(Map<String, Object?> room) async {
    error = host.unavailable;
    playing = false;
    _session = _newSession();
    _helpIn = null;
    raceOpen = false;
    _pending = {...room, 'insets': _insets()};
    _pendingRace = true;
    notifyListeners();
    if (error != null) return;
    await _open();
  }

  /// What the runtime wants for a player: `invite`, `share`, `add_friend`, `block` or `report`.
  Stream<Map<String, Object?>> get raceActions => _raceActions.stream;

  /// The runtime has the room open. Before that it refuses to hear about it.
  bool raceOpen = false;

  void raceNote(String text) {
    if (raceOpen) _send('race_note', {'text': text});
  }

  void raceFriends(List<Map<String, Object?>> friends) {
    if (raceOpen) _send('race_friends', {'friends': friends});
  }

  void raceBack() => _send('race_back');

  void pause() => _send('pause_game');
  void resume() => _send('resume_game');
  void restart() => _send('restart_level');

  Future<void> leave() async {
    raceOpen = false;
    if (host.unavailable != null) return;
    _pending = _loaded = null;
    _late?.cancel();
    // Before it is ready it is out of sight already, and hiding it would stop
    // it from starting.
    if (!ready) return;
    _send('suspend_runtime');
    await host.hide();
  }

  Map<String, Object?> _settings() => {...store.settings.toJson(), 'look': store.look};

  void applySettings() {
    if (ready) _send('update_game_settings', _settings());
  }

  Map<String, Object?> _help(String levelId) => {
        'favours': store.favours,
        'marks': store.marksIn(levelId),
        'options': [for (final o in store.helpFor(levelId, canSkip: _canSkip).entries) {'id': o.key, 'cost': o.value}],
      };

  void _load() {
    final level = _pending;
    if (level == null) return;
    _pending = null;
    _loaded = level;
    _send(_pendingRace ? 'open_race' : 'load_level', level);
  }

  void _send(String type, [Map<String, Object?> payload = const {}]) =>
      host.send(encodeCommand(type, session: _session, payload: payload));

  void _fail(String message) {
    error = message;
    notifyListeners();
  }

  void _onText(String text) {
    final GameEvent e;
    try {
      e = GameEvent.decode(text);
    } on FormatException catch (err) {
      _fail('Unreadable message from the runtime: ${err.message}');
      return;
    }
    // Anything about a level we already left is out of date.
    final aboutLevel = e.type != 'runtime_ready' && e.type != 'runtime_error';
    if (aboutLevel && e.session != _session) return;
    lastEvent = e.type;
    switch (e.type) {
      case 'runtime_ready':
        runtimeVersion = '${e.payload['runtime_version']}';
        godotVersion = '${e.payload['godot']}';
        if (!ready) {
          ready = true;
          loaded = 1;
          _late?.cancel();
          if (_pending != null) error = null;
          _send('initialize_game', {'settings': _settings()});
          unawaited(_pending == null ? host.hide() : _show());
          _load();
        }
      case 'level_loaded':
        _send('start_level');
      case 'level_completed':
        playing = false;
        lastResult = e.payload;
        final before = store.favours;
        store.recordRun(e.payload);
        if (_helpIn case final level?) _send('update_help', {..._help(level), 'earned': store.favours - before});
      case 'level_failed':
        playing = false;
        lastResult = e.payload;
      case 'playtest_metrics':
        lastMetrics = e.payload;
        store.recordPlay(e.payload);
      case 'pause_state_changed':
        playing = e.payload['paused'] != true;
      case 'level_started' || 'level_restarted':
        playing = true;
      case 'runtime_error':
        error = '${e.payload['code']}: ${e.payload['message']}';
      case 'help_requested':
        // Always answered, granted or not: the runtime waits for it.
        if (_helpIn case final level?) {
          final id = '${e.payload['id']}';
          final granted = store.buyHelp(level, id, canSkip: _canSkip);
          _send('update_help', {..._help(level), if (granted) 'granted': id});
        }
      case 'race_opened':
        raceOpen = true;
      case 'race_action':
        _raceActions.add(e.payload);
      case 'navigation_requested':
        _navigation.add('${e.payload['target']}');
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _late?.cancel();
    _sub.cancel();
    _loadingSub.cancel();
    _navigation.close();
    _raceActions.close();
    super.dispose();
  }
}
