import 'dart:convert';

/// The versioned message format shared with the Godot runtime.
/// See docs/bridge.md. Envelope: {v, type, session, payload}.
const protocolVersion = 1;

const commandTypes = {
  'initialize_game', 'load_level', 'start_level', 'pause_game', 'resume_game',
  'restart_level', 'update_game_settings', 'set_debug_options', 'suspend_runtime',
  'update_help', 'open_race', 'race_note', 'race_friends', 'race_back',
};

const eventTypes = {
  'runtime_ready', 'level_loaded', 'level_started', 'level_completed', 'level_failed',
  'level_restarted', 'pause_state_changed', 'mechanic_event', 'playtest_metrics',
  'runtime_error', 'navigation_requested', 'help_requested', 'race_opened', 'race_action',
};

class GameEvent {
  const GameEvent(this.type, this.session, this.payload);

  final String type;
  final String session;
  final Map<String, Object?> payload;

  /// Throws [FormatException] on anything that is not a known v1 event.
  factory GameEvent.decode(String text) {
    final Object? raw = jsonDecode(text);
    if (raw is! Map<String, Object?>) throw const FormatException('not a JSON object');
    if (raw['v'] != protocolVersion) throw FormatException('protocol ${raw['v']}');
    final type = raw['type'];
    final session = raw['session'];
    final payload = raw['payload'];
    if (type is! String || !eventTypes.contains(type)) throw FormatException('unknown event $type');
    if (session is! String || payload is! Map<String, Object?>) {
      throw FormatException('malformed $type');
    }
    return GameEvent(type, session, payload);
  }
}

String encodeCommand(String type, {String session = '', Map<String, Object?> payload = const {}}) {
  assert(commandTypes.contains(type), 'unknown command $type');
  return jsonEncode({'v': protocolVersion, 'type': type, 'session': session, 'payload': payload});
}
