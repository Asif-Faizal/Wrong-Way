import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import 'data/catalog.dart';
import 'data/store.dart';
import 'game_session.dart';
import 'host/game_host.dart';
import 'online/api.dart';
import 'screens/friends_screen.dart';
import 'screens/title_screen.dart';
import 'skins.dart';
import 'ui.dart';

/// The long-lived objects every screen needs.
class App {
  App(this.catalog, this.skins, this.store, this.session, {Online? online}) : online = online ?? Online(store);
  final Catalog catalog;
  final Skins skins;
  final Store store;
  final GameSession session;
  final Online online;

  /// An invite that has not been looked at yet.
  final link = ValueNotifier<Uri?>(null);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Browsers cannot tell us about screen readers, so names are always on there.
  if (kIsWeb) SemanticsBinding.instance.ensureSemantics();
  final store = await Store.open();
  runApp(WrongWayApp(App(await Catalog.load(), await Skins.load(), store, GameSession(createGameHost(), store))));
}

class WrongWayApp extends StatefulWidget {
  const WrongWayApp(this.app, {super.key, this.splash = true});
  final App app;
  final bool splash;

  @override
  State<WrongWayApp> createState() => _WrongWayAppState();
}

class _WrongWayAppState extends State<WrongWayApp> with WidgetsBindingObserver {
  final _nav = GlobalKey<NavigatorState>();

  App get app => widget.app;

  @override
  void initState() {
    super.initState();
    // Before MaterialApp, which would look for a page with that name.
    WidgetsBinding.instance.addObserver(this);
    final first = kIsWeb ? Uri.base : Uri.tryParse(WidgetsBinding.instance.platformDispatcher.defaultRouteName);
    if (first != null && isInvite(first)) app.link.value = first;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation route) async {
    if (!isInvite(route.uri)) return false;
    app.link.value = route.uri;
    final nav = _nav.currentState;
    if (nav == null || SplashScreen.showing) return true; // the splash looks for it
    await app.session.leave();
    nav.popUntil((r) => r.isFirst);
    openInvite(nav, app);
    return true;
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'wrong way',
        debugShowCheckedModeBanner: false,
        theme: theme,
        navigatorKey: _nav,
        initialRoute: '/',
        home: widget.splash ? SplashScreen(app) : firstScreen(app),
      );
}
