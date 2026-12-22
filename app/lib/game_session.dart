import 'dart:async';
import 'dart:math';
import 'dart:ui' show PlatformDispatcher;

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
  Map<String, Object?>? _pending;

  /// Buttons pressed on the runtime's own cards: a [NavChoice.id] or 'exit'.
  Stream<String> get navigation => _navigation.stream;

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

  Future<void> play(String levelId, {List<NavChoice> nav = const [], Map<String, Object?> params = const {}}) async {
    error = host.unavailable;
    playing = false;
    lastMetrics = null;
    _session = '${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${Random().nextInt(1 << 20).toRadixString(36)}';
    _pending = {'level_id': levelId, 'params': params, 'nav': [for (final n in nav) n.toJson()], 'insets': _insets()};
    notifyListeners();
    if (error != null) return;
    try {
      await host.show();
    } on Exception catch (e) {
      _fail('$e');
      return;
    }
    if (ready) _load();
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

  void pause() => _send('pause_game');
  void resume() => _send('resume_game');
  void restart() => _send('restart_level');

  Future<void> leave() async {
    if (host.unavailable != null) return;
    if (ready) _send('suspend_runtime');
    _pending = null;
    await host.hide();
  }

  void applySettings() {
    if (ready) _send('update_game_settings', store.settings.toJson());
  }

  void _load() {
    final level = _pending;
    if (level == null) return;
    _pending = null;
    _send('load_level', level);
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
          _send('initialize_game', {'settings': store.settings.toJson()});
          if (_pending == null) unawaited(host.hide());
          _load();
        }
      case 'level_loaded':
        _send('start_level');
      case 'level_completed':
        playing = false;
        lastResult = e.payload;
        store.recordRun(e.payload);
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
      case 'navigation_requested':
        _navigation.add('${e.payload['target']}');
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _sub.cancel();
    _loadingSub.cancel();
    _navigation.close();
    super.dispose();
  }
}
