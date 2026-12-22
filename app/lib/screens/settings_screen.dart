import 'package:material_ui/material_ui.dart';

import '../data/store.dart';
import '../main.dart';
import '../ui.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen(this.app, {super.key});
  final App app;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app.store,
        builder: (context, _) {
          final s = app.store.settings;
          Future<void> save(GameSettings next) async {
            await app.store.saveSettings(next);
            app.session.applySettings();
          }

          Widget toggle(String name, bool value, GameSettings Function(bool) next) => KeyValue(
              name,
              Semantics(
                label: name,
                child: Switch(
                    value: value,
                    activeThumbColor: black,
                    activeTrackColor: white,
                    inactiveThumbColor: silver,
                    inactiveTrackColor: black,
                    onChanged: (v) => save(next(v))),
              ));

          return BarePage(title: 'settings', children: [
            const Dim('swipe is always on.'),
            const SizedBox(height: 8),
            toggle('on-screen d-pad', s.dpad, (v) => s.copyWith(dpad: v)),
            toggle('haptics', s.haptics, (v) => s.copyWith(haptics: v)),
            toggle('reduce motion', s.reduceMotion, (v) => s.copyWith(reduceMotion: v)),
            KeyValue(
                'effects',
                NumberStepper(
                  text: '${(s.effects * 100).round()}%',
                  onLess: s.effects <= 0 ? null : () => save(s.copyWith(effects: ((s.effects * 10).round() - 1) / 10)),
                  onMore: s.effects >= 1 ? null : () => save(s.copyWith(effects: ((s.effects * 10).round() + 1) / 10)),
                )),
          ]);
        },
      );
}
