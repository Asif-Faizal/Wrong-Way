import 'package:material_ui/material_ui.dart';

import '../build_info.dart';
import '../main.dart';
import '../ui.dart';
import 'feedback_log_screen.dart';
import 'game_screen.dart';

/// Development only: pick a mechanic, pick a test, play it, rate it.
class LabScreen extends StatefulWidget {
  const LabScreen(this.app, {super.key});
  final App app;

  @override
  State<LabScreen> createState() => _LabScreenState();
}

class _LabScreenState extends State<LabScreen> {
  int _mechanic = 1, _test = 0;
  final _params = <String, double>{};

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final all = app.catalog.mechanics;
    final m = all[_mechanic];
    final levelId = m.tests[_test];
    return ListenableBuilder(
      listenable: Listenable.merge([app.store, app.session]),
      builder: (context, _) {
        final best = app.store.best(levelId);
        return BarePage(title: 'mechanic lab', children: [
          const Dim('build $appBuild. experimental mechanics.'),
          const SizedBox(height: 16),
          for (final (i, x) in all.indexed) _row(i, '${x.name} v${x.version}', x.tests.length),
          const SizedBox(height: 24),
          Text(m.intent, style: const TextStyle(fontSize: 17)),
          const SizedBox(height: 12),
          KeyValue.text('test ${_test + 1} of ${m.tests.length}', app.catalog.levelName(levelId)),
          KeyValue.text('your best', best == null ? 'not cleared' : '${best['moves']} moves · par ${best['par']}'),
          for (final p in m.params)
            KeyValue(p.name, () {
              final v = _params[p.id];
              void set(double to) => setState(() => _params[p.id] = to.clamp(p.min, p.max));
              return Row(mainAxisSize: MainAxisSize.min, children: [
                if (v != null)
                  TextButton(onPressed: () => setState(() => _params.remove(p.id)), child: const Text('reset')),
                NumberStepper(
                  text: v == null ? 'as set' : '${v.toStringAsFixed(2)} ${p.unit}',
                  onLess: () => set((v ?? p.initial) - p.step),
                  onMore: () => set((v ?? p.initial) + p.step),
                ),
              ]);
            }()),
          const SizedBox(height: 16),
          BlockButton('launch ${m.name} · test ${_test + 1}', look: Look.primary,
              onPressed: () => Navigator.push(context, MaterialPageRoute<void>(
                  builder: (_) => GameScreen(app, mechanic: m, levels: m.tests, start: _test,
                      params: {for (final p in m.params) if (_params[p.id] != null) p.id: _params[p.id]})))),
          Row(children: [
            Expanded(child: BlockButton('prev', look: Look.quiet, onPressed: _test == 0 ? null : () => setState(() => _test--))),
            const SizedBox(width: 10),
            Expanded(child: BlockButton('next', look: Look.quiet,
                onPressed: _test + 1 == m.tests.length ? null : () => setState(() => _test++))),
          ]),
          BlockButton('saved feedback', sub: '${app.store.feedback.length} ratings · ${app.store.plays.length} runs', look: Look.quiet,
              onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => FeedbackLogScreen(app)))),
          const SizedBox(height: 14),
          KeyValue(
              'unlock every level',
              Semantics(
                label: 'unlock every level',
                child: PlainSwitch(app.store.settings.unlockAll,
                    (v) => app.store.saveSettings(app.store.settings.copyWith(unlockAll: v))),
              )),
          KeyValue.text('runtime', app.session.ready
              ? '${app.session.runtimeVersion} · godot ${app.session.godotVersion.split('.').take(2).join('.')}'
              : 'starts with the first level'),
          KeyValue.text('last event', app.session.lastEvent),
        ]);
      },
    );
  }

  Widget _row(int i, String name, int tests) {
    final on = i == _mechanic;
    return Semantics(
      button: true,
      selected: on,
      child: InkWell(
        onTap: () => setState(() {
          _mechanic = i;
          _test = 0;
        }),
        child: Container(
          constraints: const BoxConstraints(minHeight: 50),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
              color: on ? white : black, border: const Border(bottom: BorderSide(color: charcoal))),
          child: Row(children: [
            Expanded(child: Text(name, style: TextStyle(fontSize: 16, color: on ? black : white))),
            Text(tests == 1 ? '1 test' : '$tests tests',
                style: TextStyle(fontWeight: FontWeight.w700, color: on ? black : silver)),
          ]),
        ),
      ),
    );
  }
}
