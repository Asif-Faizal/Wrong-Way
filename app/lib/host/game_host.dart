export 'host_stub.dart'
    if (dart.library.js_interop) 'host_web.dart'
    if (dart.library.io) 'host_native.dart'
    show createGameHost;

/// Where the Godot runtime lives on this platform. One runtime per process.
/// It is kept alive between levels and only shown or hidden.
abstract interface class GameHost {
  /// Raw protocol text coming from the runtime.
  Stream<String> get events;

  /// Null when the runtime can run here, otherwise the reason it cannot.
  String? get unavailable;

  /// How much of the runtime has started, 0 to 1. 1 only means it is about to
  /// say `runtime_ready`.
  Stream<double> get loading;

  /// Starts the runtime out of sight, so the first level opens at once.
  Future<void> preload();

  /// Plays one of the app's own sound files. Silent where that is not allowed.
  Future<void> play(String asset, double volume);

  /// Offers a text to other apps. False if it could only be copied.
  Future<bool> share(String text);

  /// Opens a web page, such as the rules, outside the game.
  Future<void> open(String url);

  Future<void> show();
  Future<void> hide();
  void send(String text);
}
