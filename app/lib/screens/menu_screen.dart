import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../build_info.dart';
import '../data/catalog.dart';
import '../main.dart';
import '../skins.dart';
import '../ui.dart';
import '../walker.dart';
import 'friends_screen.dart';
import 'lab_screen.dart';
import 'settings_screen.dart';
import 'wardrobe_screen.dart';
import 'world_screen.dart';

/// Home. Every world is one tap away, and the way back into the game is one big
/// button within reach of a thumb, with someone standing on it.
class MenuScreen extends StatefulWidget {
  const MenuScreen(this.app, {super.key});
  final App app;

  @override
  State<MenuScreen> createState() => _MenuScreenState();
}

class _MenuScreenState extends State<MenuScreen> {
  /// What he has to say about the last locked world that was tapped.
  String _remark = '';

  App get _app => widget.app;

  void _tick() {
    if (_app.store.settings.haptics) HapticFeedback.selectionClick();
  }

  void _open(void Function(NavigatorState nav) go) {
    _tick();
    setState(() => _remark = '');
    go(Navigator.of(context));
  }

  void _refuse(int world) {
    _tick();
    setState(() => _remark = 'locked.\nfinish world ${_app.catalog.worlds[world - 1].code} first.');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _app.store,
        builder: (context, _) => Scaffold(
          body: SafeArea(
            child: LayoutBuilder(
              // Fills the screen, and scrolls where the screen or the text size
              // leaves no room.
              builder: (context, box) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: 460, minHeight: box.maxHeight),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [_top(box.maxHeight), _bottom()],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _top(double height) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(
          alignment: Alignment.centerRight,
          child: IconButton(
            padding: EdgeInsets.zero,
            alignment: Alignment.centerRight,
            tooltip: 'settings',
            icon: const Icon(Icons.settings, color: white, size: 26),
            onPressed: () => _open((nav) => nav.push(cut<void>(SettingsScreen(_app)))),
          ),
        ),
        SizedBox(height: height > 700 ? 24 : 0),
        if (height > 700)
          FittedBox(fit: BoxFit.fitWidth, child: Text('wrong\nway', style: display(64)))
        else
          Align(alignment: Alignment.centerLeft, child: FittedBox(child: Text('wrong\nway', style: display(44)))),
        const SizedBox(height: 24),
      ]);

  Widget _bottom() {
    final store = _app.store, catalog = _app.catalog;
    final next = store.nextIn(catalog.order);
    final world = next == null ? catalog.worlds.last : catalog.worldOf(next);
    final done = catalog.order.where(store.cleared).length;
    final still = store.settings.reduceMotion;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.end, spacing: 16, children: [
        const Text('worlds', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        Text('$done of ${catalog.order.length} cleared', style: const TextStyle(color: silver, fontSize: 14)),
      ]),
      const SizedBox(height: 10),
      GridView.count(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        crossAxisCount: 5,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        children: [
          for (final (i, w) in catalog.worlds.indexed)
            _WorldTile(
              w,
              done: w.levels.where(store.cleared).length,
              open: store.isOpen(catalog.order, w.levels.first),
              here: next != null && w == world,
              still: still,
              onTap: store.isOpen(catalog.order, w.levels.first)
                  ? () => _open((nav) => nav.push(cut<void>(WorldScreen(_app, w))))
                  : () => _refuse(i),
            ),
        ],
      ),
      const SizedBox(height: 20),
      PlayButton(
        next == null ? 'levels' : (done == 0 ? 'play' : 'continue'),
        sub: next == null ? 'all $done cleared. for now.' : catalog.levelName(next),
        remark: _remark,
        still: still,
        skins: _app.skins,
        look: store.look,
        onDressUp: () => _open((nav) => nav.push(cut<void>(WardrobeScreen(_app)))),
        onPressed: () => _open((nav) =>
            next == null ? nav.push(cut<void>(WorldScreen(_app, world))) : openLevel(nav, _app, world, next)),
      ),
      if (_app.online.available) ...[
        const SizedBox(height: 10),
        BlockButton('with friends', onPressed: () => _open((nav) => nav.push(cut<void>(FriendsScreen(_app))))),
      ],
      if (labEnabled)
        Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 16, children: [
          TextButton(
            style: TextButton.styleFrom(
                foregroundColor: silver, padding: EdgeInsets.zero, minimumSize: const Size(48, 48), alignment: Alignment.centerLeft),
            onPressed: () => _open((nav) => nav.push(cut<void>(LabScreen(_app)))),
            child: const Text('mechanic lab'),
          ),
          const Text(appBuild, style: TextStyle(color: silver, fontSize: 14)),
        ])
      else
        const SizedBox(height: 12),
    ]);
  }
}

/// A world on the home screen, in the black, white and charcoal of the cells on
/// the world map. A bar shows how much of it is cleared.
class _WorldTile extends StatelessWidget {
  const _WorldTile(this.world, {required this.done, required this.open, required this.here, required this.still, required this.onTap});
  final World world;
  final int done;
  final bool open, here, still;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final total = world.levels.length, full = done == total;
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: 'world ${world.code}, ${world.name}, ${open ? '$done of $total cleared' : 'locked'}${here ? ', you are here' : ''}',
      onTap: onTap,
      child: _Pressable(
        onTap: onTap,
        color: full ? white : (open ? black : charcoal),
        still: still,
        child: DecoratedBox(
          decoration: BoxDecoration(
              border: open && !full ? Border.all(color: here ? white : silver, width: here ? 3 : 1) : null),
          child: Stack(children: [
            Center(
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('${int.parse(world.code)}',
                      style: display(22).copyWith(color: full ? black : (open ? white : silver), fontFeatures: const [FontFeature.liningFigures()])),
                ),
              ),
            ),
            if (open && !full)
              Positioned(
                left: 9,
                right: 9,
                bottom: 9,
                child: ColoredBox(
                  color: const Color(0xFF3A3A40),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: done / total),
                    duration: still ? Duration.zero : const Duration(milliseconds: 500),
                    curve: Curves.easeOutCubic,
                    builder: (_, part, _) => FractionallySizedBox(
                        alignment: Alignment.centerLeft, widthFactor: part, child: const SizedBox(height: 4, child: ColoredBox(color: white))),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// The one big button. He stands on it, so he goes down with it.
class PlayButton extends StatefulWidget {
  const PlayButton(this.label, {super.key, required this.sub, required this.onPressed, required this.onDressUp, required this.skins, required this.look, this.remark = '', this.still = false});
  final String label, sub, remark;
  final bool still;
  final VoidCallback onPressed, onDressUp;
  final Skins skins;
  final Outfit look;

  @override
  State<PlayButton> createState() => _PlayButtonState();
}

class _PlayButtonState extends State<PlayButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Semantics(
                  liveRegion: true,
                  child: Text(widget.remark, style: const TextStyle(fontSize: 15, height: 1.35, fontWeight: FontWeight.w700)),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: white, padding: EdgeInsets.zero, minimumSize: const Size(48, 48)),
                  onPressed: widget.onDressUp,
                  icon: const Icon(Icons.checkroom, size: 22),
                  label: const Text('dress up', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ]),
            ),
          ),
          const SizedBox(width: 12),
          _Sunk(
            _down,
            still: widget.still,
            // Tapping him does the same. The button beside him says so.
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: widget.onDressUp,
              child: Clock(
                still: widget.still,
                builder: (_, seconds) => CustomPaint(
                    size: const Size(64, 80), painter: WalkerPainter(seconds, WalkerMood.bored, skins: widget.skins, look: widget.look)),
              ),
            ),
          ),
          const SizedBox(width: 12),
        ]),
        Semantics(
          button: true,
          excludeSemantics: true,
          label: '${widget.label}, ${widget.sub}',
          onTap: widget.onPressed,
          child: _Pressable(
            onTap: widget.onPressed,
            color: white,
            still: widget.still,
            onDown: (down) => setState(() => _down = down),
            child: Container(
              constraints: const BoxConstraints(minHeight: 88),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(widget.label, style: display(28).copyWith(color: black)),
                const SizedBox(height: 6),
                Text(widget.sub, style: const TextStyle(color: black, fontSize: 16)),
              ]),
            ),
          ),
        ),
      ]);
}

/// A flat surface that sinks a little while a finger is on it.
class _Pressable extends StatefulWidget {
  const _Pressable({required this.onTap, required this.color, required this.still, required this.child, this.onDown});
  final VoidCallback onTap;
  final Color color;
  final bool still;
  final ValueChanged<bool>? onDown;
  final Widget child;

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _down = false;

  @override
  Widget build(BuildContext context) => _Sunk(
        _down,
        still: widget.still,
        child: Material(
          color: widget.color,
          child: InkWell(
            onTap: widget.onTap,
            onHighlightChanged: (down) {
              setState(() => _down = down);
              widget.onDown?.call(down);
            },
            child: widget.child,
          ),
        ),
      );
}

class _Sunk extends StatelessWidget {
  const _Sunk(this.down, {required this.still, required this.child});
  final bool down, still;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: still ? Duration.zero : const Duration(milliseconds: 70),
        transform: Matrix4.translationValues(0, down ? 5 : 0, 0),
        child: child,
      );
}
