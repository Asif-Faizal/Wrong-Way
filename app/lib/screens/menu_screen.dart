import 'package:material_ui/material_ui.dart';

import '../build_info.dart';
import '../main.dart';
import '../ui.dart';
import '../walker.dart';
import 'lab_screen.dart';
import 'settings_screen.dart';
import 'world_screen.dart';

class MenuScreen extends StatelessWidget {
  const MenuScreen(this.app, {super.key});
  final App app;

  @override
  Widget build(BuildContext context) {
    final nav = Navigator.of(context);
    return ListenableBuilder(
      listenable: app.store,
      builder: (context, _) {
        final next = app.store.nextIn(app.catalog.order);
        final world = next == null ? app.catalog.worlds.last : app.catalog.worldOf(next);
        final fresh = !app.catalog.order.any(app.store.cleared);
        return Stack(children: [
          BarePage(title: 'wrong\nway', big: true, children: [
            const SizedBox(height: 16),
            if (next != null)
              BlockButton(fresh ? 'play' : 'continue', sub: app.catalog.levelName(next), look: Look.primary,
                  onPressed: () => openLevel(nav, app, world, next)),
            BlockButton('levels', sub: 'world ${world.code}, ${world.name}', look: next == null ? Look.primary : Look.normal,
                onPressed: () => nav.push(cut<void>(WorldScreen(app, world)))),
            BlockButton('settings', look: Look.quiet, onPressed: () => nav.push(cut<void>(SettingsScreen(app)))),
            if (labEnabled) BlockButton('mechanic lab', look: Look.quiet, onPressed: () => nav.push(cut<void>(LabScreen(app)))),
            if (labEnabled) const Dim('playtest build $appBuild'),
            const SizedBox(height: 90),
          ]),
          // Waiting for you to pick something.
          Positioned(
            right: 24,
            bottom: 12,
            child: IgnorePointer(
              child: SafeArea(
                child: Clock(
                  still: app.store.settings.reduceMotion,
                  builder: (_, seconds) =>
                      CustomPaint(size: const Size(64, 80), painter: WalkerPainter(seconds, WalkerMood.bored)),
                ),
              ),
            ),
          ),
        ]);
      },
    );
  }
}
