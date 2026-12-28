import 'package:material_ui/material_ui.dart';

import '../data/catalog.dart';
import '../main.dart';
import '../ui.dart';
import 'game_screen.dart';

/// Opens a level with its world's map underneath, so leaving lands on the map.
void openLevel(NavigatorState nav, App app, World world, String levelId, {bool mapIsOpen = false}) {
  if (!mapIsOpen) nav.push(cut<void>(WorldScreen(app, world)));
  nav.push(cut<void>(GameScreen(app, levels: world.levels, start: world.levels.indexOf(levelId), exitLabel: 'world map')));
}

class WorldScreen extends StatelessWidget {
  const WorldScreen(this.app, this.world, {super.key});
  final App app;
  final World world;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app.store,
        builder: (context, _) {
          final store = app.store;
          final done = world.levels.where(store.cleared).length;
          final next = store.nextIn(world.levels);
          final worlds = app.catalog.worlds;
          final at = worlds.indexOf(world);
          void go(World to) => Navigator.of(context).pushReplacement(cut<void>(WorldScreen(app, to)));
          return BarePage(title: 'world ${world.code}', children: [
            Text(world.name, style: const TextStyle(fontSize: 17)),
            const SizedBox(height: 20),
            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 4,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              children: [
                for (final (i, id) in world.levels.indexed)
                  _Cell(
                    number: '${i + 1}',
                    name: app.catalog.levelName(id),
                    best: store.best(id),
                    next: id == next,
                    skipped: store.skipped(id),
                    onTap: store.isOpen(app.catalog.order, id)
                        ? () => openLevel(Navigator.of(context), app, world, id, mapIsOpen: true)
                        : null,
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Text(done == world.levels.length ? 'all $done cleared. for now.' : '$done of ${world.levels.length} cleared',
                style: const TextStyle(fontWeight: FontWeight.w700)),
            if (done > 0) ...[
              const SizedBox(height: 4),
              const Dim('the small number is your fewest moves. a line under it means par, without a marked route.'),
            ],
            const SizedBox(height: 4),
            Text('${store.favours} favour${store.favours == 1 ? '' : 's'} left. ask when you are stuck.',
                style: const TextStyle(color: silver, fontSize: 14, height: 1.4)),
            const SizedBox(height: 20),
            if (at + 1 < worlds.length)
              _WorldLink(worlds[at + 1],
                  open: store.isOpen(app.catalog.order, worlds[at + 1].levels.first),
                  primary: next == null,
                  onPressed: () => go(worlds[at + 1])),
            if (at > 0) _WorldLink(worlds[at - 1], open: true, onPressed: () => go(worlds[at - 1])),
          ]);
        },
      );
}

class _WorldLink extends StatelessWidget {
  const _WorldLink(this.world, {required this.open, required this.onPressed, this.primary = false});
  final World world;
  final bool open, primary;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => BlockButton('world ${world.code}',
      sub: open ? world.name : 'locked. finish this one first.',
      look: primary && open ? Look.primary : Look.quiet,
      onPressed: open ? onPressed : null);
}

class _Cell extends StatelessWidget {
  const _Cell({required this.number, required this.name, required this.best, required this.next, required this.skipped, this.onTap});
  final String number, name;
  final Map<String, Object?>? best;
  final bool next, skipped;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cleared = best != null;
    final atPar = cleared && best!['helped'] != true && (best!['moves']! as num) <= (best!['par'] as num? ?? 0);
    final ink = cleared ? black : (onTap == null ? silver : white);
    return Semantics(
      button: true,
      enabled: onTap != null,
      excludeSemantics: true,
      label: '$name, ${cleared ? 'cleared in ${best!['moves']} moves${atPar ? ', par' : ''}' : onTap == null ? 'locked' : skipped ? 'skipped' : next ? 'next' : 'not cleared'}',
      onTap: onTap,
      child: Material(
        color: cleared ? white : (onTap == null ? charcoal : black),
        shape: RoundedRectangleBorder(side: next ? const BorderSide(color: white, width: 3) : (cleared || onTap == null ? BorderSide.none : const BorderSide(color: silver))),
        child: InkWell(
          onTap: onTap,
          child: Stack(alignment: Alignment.center, children: [
            Text(number, style: display(26).copyWith(color: skipped ? silver : ink)),
            if (skipped)
              const Positioned(bottom: 7, child: Text('skipped', style: TextStyle(color: silver, fontSize: 12, height: 1.15))),
            if (cleared)
              Positioned(
                bottom: 7,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: atPar ? black : white, width: 2))),
                  child: Text('${best!['moves']}', style: const TextStyle(color: black, fontSize: 13, height: 1.15, fontWeight: FontWeight.w700)),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
