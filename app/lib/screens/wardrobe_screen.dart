import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../main.dart';
import '../skins.dart';
import '../ui.dart';
import '../walker.dart';

/// Where he gets dressed. Every tap is worn and saved at once, so there is
/// nothing to confirm. It changes how he looks and nothing else.
class WardrobeScreen extends StatefulWidget {
  const WardrobeScreen(this.app, {super.key});
  final App app;

  @override
  State<WardrobeScreen> createState() => _WardrobeScreenState();
}

class _WardrobeScreenState extends State<WardrobeScreen> {
  static final _random = Random();
  late String _slot = widget.app.skins.slots.first.id;
  final _scroll = ScrollController();

  App get _app => widget.app;
  Outfit get _look => _app.store.look;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _wear(Outfit look) {
    if (_app.store.settings.haptics) HapticFeedback.selectionClick();
    _app.store.saveLook(look);
    _app.session.applySettings();
  }

  void _open(String slot) {
    setState(() => _slot = slot);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _app.store,
        builder: (context, _) => Scaffold(
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                  child: LayoutBuilder(
                    builder: (context, box) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(children: [
                        IconButton(
                          padding: EdgeInsets.zero,
                          alignment: Alignment.centerLeft,
                          tooltip: 'back',
                          icon: const Icon(Icons.arrow_back, color: white),
                          onPressed: () => Navigator.maybePop(context),
                        ),
                        Expanded(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text('dress up', style: display(26)))),
                      ]),
                      const SizedBox(height: 8),
                      _stage(max(120, box.maxHeight * 0.25)),
                      const SizedBox(height: 10),
                      for (var i = 0; i < _app.skins.slots.length; i += 4)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(children: [
                            for (final (n, s) in _app.skins.slots.skip(i).take(4).indexed) ...[
                              if (n > 0) const SizedBox(width: 6),
                              Expanded(child: _tab(s.id, s.name)),
                            ],
                          ]),
                        ),
                      const SizedBox(height: 4),
                      Expanded(child: _items()),
                      const SizedBox(height: 10),
                      Row(children: [
                        Expanded(child: BlockButton('surprise me', look: Look.primary, onPressed: () => _wear(_app.skins.random(_random)))),
                        const SizedBox(width: 8),
                        Expanded(child: BlockButton('take it all off', look: Look.quiet, onPressed: _look.isEmpty ? null : () => _wear(const {}))),
                      ]),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _stage(double height) => Semantics(
        image: true,
        label: _look.isEmpty ? 'wearing nothing' : 'wearing ${[for (final s in _app.skins.slots) ?_app.skins.find(_look, s.id)?.name].join(', ')}',
        child: Container(
          height: height,
          color: charcoal,
          alignment: Alignment.bottomCenter,
          padding: const EdgeInsets.only(bottom: 14),
          child: ClipRect(
            child: Clock(
              still: _app.store.settings.reduceMotion,
              builder: (_, seconds) => CustomPaint(
                size: Size(double.infinity, height - 14),
                painter: WalkerPainter(seconds, WalkerMood.walking,
                    facing: 1, skins: _app.skins, look: _look, view: const Rect.fromLTRB(-24, -14, 56, 47)),
              ),
            ),
          ),
        ),
      );

  Widget _tab(String id, String name) {
    final here = id == _slot;
    return Semantics(
      button: true,
      selected: here,
      label: name,
      excludeSemantics: true,
      onTap: () => _open(id),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _open(id),
        child: Container(
          height: 44,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          color: here ? white : charcoal,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            // Underlined while something of it is worn.
            child: Text(name,
                style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: here ? black : white,
                    decoration: _look.containsKey(id) ? TextDecoration.underline : null,
                    decorationColor: here ? black : white,
                    decorationThickness: 2)),
          ),
        ),
      ),
    );
  }

  Widget _items() {
    final items = _app.skins.items[_slot]!;
    return GridView.builder(
      controller: _scroll,
      padding: EdgeInsets.zero,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: 0.86),
      itemCount: items.length + 1,
      itemBuilder: (context, i) => i == 0
          ? _Tile(_app, _slot, null, worn: !_look.containsKey(_slot), onTap: () => _wear({..._look}..remove(_slot)))
          : _Tile(_app, _slot, items[i - 1], worn: _look[_slot] == items[i - 1].id, onTap: () => _wear({..._look, _slot: items[i - 1].id})),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.app, this.slot, this.skin, {required this.worn, required this.onTap});
  final App app;
  final String slot;

  /// Null takes off whatever is worn there.
  final Skin? skin;
  final bool worn;
  final VoidCallback onTap;

  /// The part of him worth looking at.
  static const _views = {
    'hat': Rect.fromLTRB(4, -13, 36, 21),
    'top': Rect.fromLTRB(3, 14, 37, 43),
    'bottom': Rect.fromLTRB(4, 25, 36, 48),
    'shoes': Rect.fromLTRB(5, 33, 36, 49),
    'trail': Rect.fromLTRB(-28, 0, 32, 48),
    'hold': Rect.fromLTRB(10, -8, 50, 48),
  };

  Rect get _view {
    if (slot != 'pet') return _views[slot] ?? const Rect.fromLTRB(-4, -5, 44, 48);
    final up = (skin?.data['fly'] as num? ?? 0).toDouble();
    return Rect.fromLTRB(-5, 29 - up, 15, 47 - up);
  }

  @override
  Widget build(BuildContext context) {
    final name = skin?.name ?? (slot == 'skin' ? 'paper' : 'nothing'), id = skin?.id;
    return Semantics(
      button: true,
      selected: worn,
      label: name,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(color: charcoal, border: Border.all(color: worn ? white : charcoal, width: 3)),
          child: Column(children: [
            Expanded(
              child: ClipRect(
                child: skin == null && slot == 'pet'
                    ? const SizedBox.expand()
                    : CustomPaint(
                        size: Size.infinite,
                        painter: WalkerPainter(3, slot == 'trail' ? WalkerMood.walking : WalkerMood.bored,
                            facing: 1,
                            skins: app.skins,
                            look: {if (slot != 'skin') 'skin': ?app.store.look['skin'], slot: ?id},
                            view: _view,
                            alone: slot == 'pet'),
                      ),
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: 32,
              child: Center(
                child: Text(name,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.1),
                    style: const TextStyle(fontSize: 13, height: 1.15)),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
