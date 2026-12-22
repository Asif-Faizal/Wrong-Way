import 'dart:io';

import 'package:flutter/services.dart';

import 'game_host.dart';

GameHost createGameHost() => NativeGameHost();

/// Talks to GameSurface.kt, which owns the GodotFragment.
class NativeGameHost implements GameHost {
  static const _commands = MethodChannel('wrong_way/game');
  static const _events = EventChannel('wrong_way/game_events');

  @override
  late final Stream<String> events =
      _events.receiveBroadcastStream().map((e) => e as String).asBroadcastStream();

  @override
  String? get unavailable =>
      Platform.isAndroid ? null : 'The game runtime is not hosted on this platform yet.';

  @override
  Future<void> show() => _commands.invokeMethod<void>('show');

  @override
  Future<void> hide() => _commands.invokeMethod<void>('hide');

  @override
  void send(String text) => _commands.invokeMethod<void>('send', text);
}
