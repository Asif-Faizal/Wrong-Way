import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import 'data/catalog.dart';
import 'data/store.dart';
import 'game_session.dart';
import 'host/game_host.dart';
import 'screens/home_screen.dart';
import 'ui.dart';

/// The three long-lived objects every screen needs.
class App {
  App(this.catalog, this.store, this.session);
  final Catalog catalog;
  final Store store;
  final GameSession session;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Browsers cannot tell us about screen readers, so names are always on there.
  if (kIsWeb) SemanticsBinding.instance.ensureSemantics();
  final store = await Store.open();
  runApp(WrongWayApp(App(await Catalog.load(), store, GameSession(createGameHost(), store))));
}

class WrongWayApp extends StatelessWidget {
  const WrongWayApp(this.app, {super.key});
  final App app;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'wrong way',
        debugShowCheckedModeBanner: false,
        theme: theme,
        home: HomeScreen(app),
      );
}
