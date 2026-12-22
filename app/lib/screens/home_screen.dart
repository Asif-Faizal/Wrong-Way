import 'package:material_ui/material_ui.dart';

import '../build_info.dart';
import '../main.dart';
import '../ui.dart';
import 'game_screen.dart';
import 'lab_screen.dart';
import 'settings_screen.dart';

/// Development home. The real title and menu arrive with milestone 7.
class HomeScreen extends StatelessWidget {
  const HomeScreen(this.app, {super.key});
  final App app;

  @override
  Widget build(BuildContext context) {
    void open(Widget screen) =>
        Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen));
    final basics = app.catalog.mechanics.first;
    return ListenableBuilder(
      listenable: Listenable.merge([app.session, app.store]),
      builder: (context, _) {
        final result = app.session.lastResult;
        return BarePage(title: 'wrong\nway', big: true, children: [
          const Dim('playtest build. unfinished on purpose.'),
          const SizedBox(height: 32),
          BlockButton('play', sub: app.catalog.levelName(basics.tests.first), look: Look.primary,
              onPressed: () => open(GameScreen(app, mechanic: basics))),
          if (labEnabled) BlockButton('mechanic lab', onPressed: () => open(LabScreen(app))),
          BlockButton('settings', look: Look.quiet, onPressed: () => open(SettingsScreen(app))),
          const SizedBox(height: 24),
          KeyValue.text('build', appBuild),
          KeyValue.text('runtime', app.session.ready
              ? '${app.session.runtimeVersion} · godot ${app.session.godotVersion.split('.').take(2).join('.')}'
              : 'starts with the first level'),
          KeyValue.text('last event', app.session.lastEvent),
          if (result != null)
            KeyValue.text('last result', result['reason'] != null
                ? '${result['reason']} after ${result['moves']} moves'
                : 'cleared · ${result['moves']} moves · par ${result['par']}'),
        ]);
      },
    );
  }
}
