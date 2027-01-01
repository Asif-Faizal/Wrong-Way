import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'game_host.dart';

GameHost createGameHost() => NativeGameHost();

/// Talks to GameSurface.kt, which owns the GodotFragment, or to
/// GameSurface.swift, which owns a web view with the same game.
class NativeGameHost implements GameHost {
  NativeGameHost() {
    _commands.setMethodCallHandler((call) async {
      if (call.method == 'loading') _loading.add((call.arguments as num).toDouble());
    });
  }

  final _loading = StreamController<double>.broadcast();
  static const _commands = MethodChannel('wrong_way/game');
  static const _events = EventChannel('wrong_way/game_events');

  @override
  late final Stream<String> events =
      _events.receiveBroadcastStream().map((e) => e as String).asBroadcastStream();

  @override
  String? get unavailable =>
      Platform.isAndroid || Platform.isIOS ? null : 'The game runtime is not hosted on this platform yet.';

  @override
  Stream<double> get loading => _loading.stream;

  @override
  Future<void> preload() => _commands.invokeMethod<void>('preload');

  @override
  Future<void> play(String asset, double volume) =>
      _commands.invokeMethod<void>('play', {'asset': asset, 'volume': volume});

  @override
  Future<bool> share(String text) async {
    await _commands.invokeMethod<void>('share', text);
    return true;
  }

  @override
  Future<void> open(String url) => _commands.invokeMethod<void>('open', url);

  @override
  Future<void> show() => _commands.invokeMethod<void>('show');

  @override
  Future<void> hide() => _commands.invokeMethod<void>('hide');

  @override
  void send(String text) => _commands.invokeMethod<void>('send', text);
}
