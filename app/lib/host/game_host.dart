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

  Future<void> show();
  Future<void> hide();
  void send(String text);
}
