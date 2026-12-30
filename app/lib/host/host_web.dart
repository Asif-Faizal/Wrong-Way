import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'game_host.dart';

GameHost createGameHost() => WebGameHost();

/// Development and preview host: the Godot web export in a full-page iframe on
/// our own origin, laid over Flutter the same way the Android surface is.
class WebGameHost implements GameHost {
  WebGameHost() {
    web.window.addEventListener('message', _onMessage.toJS);
  }

  final _loading = StreamController<double>.broadcast();
  final _controller = StreamController<String>.broadcast();
  web.HTMLIFrameElement? _frame;

  @override
  Stream<String> get events => _controller.stream;

  @override
  String? get unavailable => null;

  void _onMessage(web.MessageEvent e) {
    final data = e.data;
    // Origin first, and no Dart equality on the source: when a page on another
    // origin embeds the app, Dart's == on its window throws a SecurityError.
    if (e.origin != web.window.location.origin) return;
    final game = _frame?.contentWindow, source = e.source;
    if (game == null || source == null || !(source as JSAny).strictEquals(game as JSAny).toDart) return;
    if (data.isA<JSString>()) _controller.add((data as JSString).toDart);
    if (data.isA<JSNumber>()) _loading.add((data as JSNumber).toDartDouble);
  }

  @override
  Stream<double> get loading => _loading.stream;

  @override
  Future<void> preload() async {
    if (_frame != null) return;
    _frame = _create();
    await hide();
  }

  /// Browsers refuse sound until the page has been touched once.
  @override
  Future<void> play(String asset, double volume) async {
    final audio = web.HTMLAudioElement()
      ..src = 'assets/$asset'
      ..volume = volume;
    try {
      await audio.play().toDart;
    } on Object {
      // Not allowed yet: stay silent.
    }
  }

  @override
  Future<bool> share(String text) async {
    try {
      await web.window.navigator.share(web.ShareData(text: text)).toDart;
      return true;
    } on Object {
      // No share sheet, or no permission for one: copy it instead.
    }
    try {
      await web.window.navigator.clipboard.writeText(text).toDart;
    } on Object {
      // Plain http pages may not touch the clipboard either. The code is on screen.
    }
    return false;
  }

  @override
  Future<void> open(String url) async => web.window.open(url, '_blank', 'noopener');

  @override
  Future<void> show() async {
    final frame = _frame ??= _create();
    frame.style.visibility = 'visible';
    frame.style.pointerEvents = 'auto';
    frame.focus();
    frame.contentWindow?.focus();
  }

  @override
  Future<void> hide() async {
    _frame?.style.visibility = 'hidden';
    _frame?.style.pointerEvents = 'none';
    web.window.focus();
  }

  @override
  void send(String text) {
    final origin = web.window.location.origin;
    _frame?.contentWindow?.postMessage(text.toJS, (origin == 'null' ? '*' : origin).toJS);
  }

  web.HTMLIFrameElement _create() {
    final frame = web.HTMLIFrameElement()
      ..src = 'game/index.html'
      ..title = 'Wrong Way level'
      ..allow = 'autoplay';
    frame.style
      ..position = 'fixed'
      ..inset = '0'
      ..width = '100%'
      ..height = '100%'
      ..border = '0'
      ..zIndex = '10';
    web.document.body!.append(frame);
    return frame;
  }
}
