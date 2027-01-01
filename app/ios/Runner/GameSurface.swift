import AVFoundation
import Flutter
import UIKit
import WebKit

/// Runs the game on iPhone. Godot has no official way into another iOS app, so
/// the browser export of the game runs in a web view over Flutter. Its files are
/// part of the app. Same channels as GameSurface.kt, so Dart sees no difference.
final class GameSurface: NSObject, FlutterStreamHandler, WKScriptMessageHandler, WKNavigationDelegate {
  private var box: UIView?
  private var web: WKWebView?
  private let wait = UILabel()
  private var drawn = false
  private var sink: FlutterEventSink?
  private var waiting: [String] = []
  private var player: AVAudioPlayer?
  private let channel: FlutterMethodChannel

  init(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "wrong_way/game", binaryMessenger: messenger)
    super.init()
    FlutterEventChannel(name: "wrong_way/game_events", binaryMessenger: messenger).setStreamHandler(self)
    channel.setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
  }

  private func handle(_ call: FlutterMethodCall, _ result: FlutterResult) {
    switch call.method {
    case "preload":
      create()
    case "show":
      create()
      box.map { $0.superview?.bringSubviewToFront($0) }
      visible(true)
    case "hide":
      visible(false)
    case "send":
      if let text = call.arguments as? String { send(text) }
    case "play":
      let given = call.arguments as? [String: Any]
      if let asset = given?["asset"] as? String { play(asset, Float(given?["volume"] as? Double ?? 1)) }
    case "share":
      if let text = call.arguments as? String { share(text) }
    case "open":
      if let text = call.arguments as? String, let url = URL(string: text) { UIApplication.shared.open(url) }
    default:
      return result(FlutterMethodNotImplemented)
    }
    result(nil)
  }

  private var root: UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return scenes.flatMap(\.windows).first { $0.rootViewController is FlutterViewController }?.rootViewController
  }

  /// See-through instead of hidden: a hidden web view may not start the game.
  private func visible(_ yes: Bool) {
    // Only the first level is slow enough for this to be seen.
    wait.alpha = 0
    if yes, !drawn { UIView.animate(withDuration: 0.2, delay: 0.3) { self.wait.alpha = 1 } }
    box?.alpha = yes ? 1 : 0
    box?.isUserInteractionEnabled = yes
    box?.accessibilityElementsHidden = !yes
  }

  private func create() {
    guard box == nil, let view = root?.view else { return }
    let setup = WKWebViewConfiguration()
    setup.setURLSchemeHandler(GameFiles(), forURLScheme: GameFiles.scheme)
    setup.allowsInlineMediaPlayback = true
    setup.mediaTypesRequiringUserActionForPlayback = []
    // The web view keeps its handlers alive, so it only gets a weak one.
    setup.userContentController.add(Weak(self), name: "wrongWay")

    let web = WKWebView(frame: .zero, configuration: setup)
    web.navigationDelegate = self
    web.isOpaque = false
    web.backgroundColor = .black
    web.scrollView.isScrollEnabled = false
    web.scrollView.bounces = false
    web.scrollView.contentInsetAdjustmentBehavior = .never
    web.allowsLinkPreview = false
    #if DEBUG
      if #available(iOS 16.4, *) { web.isInspectable = true }
    #endif

    // Up to the edges. The app tells the game what the camera covers.
    let box = UIView(frame: view.bounds)
    box.backgroundColor = .black
    for view in [box, web] as [UIView] { view.autoresizingMask = [.flexibleWidth, .flexibleHeight] }
    web.frame = box.bounds
    box.addSubview(web)
    wait.text = "loading"
    wait.textColor = UIColor(white: 0.6, alpha: 1)
    wait.font = .systemFont(ofSize: 17, weight: .semibold)
    wait.textAlignment = .center
    wait.frame = box.bounds
    wait.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    box.addSubview(wait)
    view.addSubview(box)
    self.box = box
    self.web = web
    visible(false)
    web.load(URLRequest(url: GameFiles.start))
  }

  private func send(_ text: String) {
    // As an argument, so nothing in the text can become code. What arrives
    // before the page is ready is kept by the page or sent again by the app.
    web?.callAsyncJavaScript("wrongWayBridge.receive(text)", arguments: ["text": text], in: nil, in: .page) { answer in
      if case .failure(let error) = answer { NSLog("wrong way: %@", "\(error)") }
    }
  }

  // Texts are messages of the protocol, numbers are how much has loaded.
  func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
    if let text = message.body as? String {
      if let sink { sink(text) } else { waiting.append(text) }
    } else if let given = message.body as? [String: Any], given["drawn"] != nil {
      drawn = true
      wait.layer.removeAllAnimations()
      wait.alpha = 0
    } else if let given = message.body as? [String: Any], let ms = given["vibrate"] as? Double {
      UIImpactFeedbackGenerator(style: ms < 20 ? .light : ms < 60 ? .medium : .heavy).impactOccurred()
    } else if let part = message.body as? Double {
      channel.invokeMethod("loading", arguments: part)
    }
  }

  /// iOS may end the page to get memory back, mostly in the background.
  /// Loading nothing, 0, tells the app to open its level again afterwards.
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    drawn = false
    channel.invokeMethod("loading", arguments: 0.0)
    webView.load(URLRequest(url: GameFiles.start))
  }

  func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    decisionHandler(action.request.url?.scheme == GameFiles.scheme ? .allow : .cancel)
  }

  private func play(_ asset: String, _ volume: Float) {
    let key = FlutterDartProject.lookupKey(forAsset: asset)
    guard let path = Bundle.main.path(forResource: key, ofType: nil) else { return }
    // Quiet when the phone is set to quiet, and never stops somebody's music.
    try? AVAudioSession.sharedInstance().setCategory(.ambient)
    player = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: path))
    player?.volume = volume
    player?.play()
  }

  private func share(_ text: String) {
    guard let root else { return }
    let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
    sheet.popoverPresentationController?.sourceView = root.view
    sheet.popoverPresentationController?.sourceRect = CGRect(x: root.view.bounds.midX, y: root.view.bounds.maxY - 40, width: 1, height: 1)
    (root.presentedViewController ?? root).present(sheet, animated: true)
  }

  func onListen(withArguments _: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    waiting.forEach(events)
    waiting = []
    return nil
  }

  func onCancel(withArguments _: Any?) -> FlutterError? {
    sink = nil
    return nil
  }
}

private final class Weak: NSObject, WKScriptMessageHandler {
  private weak var to: GameSurface?
  init(_ to: GameSurface) { self.to = to }
  func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
    to?.userContentController(c, didReceive: message)
  }
}

/// Hands the page the files of the folder "game" in the app, and nothing else.
private final class GameFiles: NSObject, WKURLSchemeHandler {
  static let scheme = "wrongway-game"
  static let start = URL(string: "wrongway-game://game/index.html")!
  private static let kinds = ["html": "text/html", "js": "text/javascript", "wasm": "application/wasm", "png": "image/png"]

  func webView(_: WKWebView, start task: WKURLSchemeTask) {
    guard let url = task.request.url, let folder = Bundle.main.url(forResource: "game", withExtension: nil),
      let data = try? Data(contentsOf: folder.appendingPathComponent(url.lastPathComponent), options: .mappedIfSafe)
    else { return task.didFailWithError(URLError(.fileDoesNotExist)) }
    let headers = [
      "Content-Type": Self.kinds[url.pathExtension] ?? "application/octet-stream",
      "Content-Length": "\(data.count)",
    ]
    task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
    task.didReceive(data)
    task.didFinish()
  }

  func webView(_: WKWebView, stop _: WKURLSchemeTask) {}
}
