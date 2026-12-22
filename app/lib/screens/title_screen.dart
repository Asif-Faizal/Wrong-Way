import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../main.dart';
import '../ui.dart';
import '../walker.dart';
import 'menu_screen.dart';
import 'world_screen.dart';

/// The studio's own artwork, shown as supplied. Nothing is drawn on top of it.
class SplashScreen extends StatefulWidget {
  const SplashScreen(this.app, {super.key});
  final App app;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  static const _shown = Duration(milliseconds: 1500);
  static const _art = AssetImage('assets/ragebait-splash.png');
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Counts from when the picture is there, so a slow load is not a blank flash.
    precacheImage(_art, context).whenComplete(() {
      if (mounted) _timer ??= Timer(_shown, _go);
    });
  }

  void _go() {
    _timer?.cancel();
    if (mounted) Navigator.pushReplacement(context, cut<void>(TitleScreen(widget.app)));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _go,
          child: SizedBox.expand(
            child: LayoutBuilder(
              builder: (context, box) => Image(
                image: _art,
                semanticLabel: 'ragebait labs',
                fit: box.maxWidth < box.maxHeight * 0.6 ? BoxFit.cover : BoxFit.contain,
              ),
            ),
          ),
        ),
      );
}

/// "wrong way", an arrow, and someone walking against it.
class TitleScreen extends StatelessWidget {
  const TitleScreen(this.app, {super.key});
  final App app;

  void _enter(BuildContext context) {
    final world = app.catalog.worlds.first;
    final nav = Navigator.of(context)..pushReplacement(cut<void>(MenuScreen(app)));
    // Nobody wants a menu before their first level.
    if (!world.levels.any(app.store.cleared)) openLevel(nav, app, world, world.levels.first);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Semantics(
          button: true,
          label: 'tap anywhere to start',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _enter(context),
            child: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Spacer(flex: 2),
                      FittedBox(child: Text('wrong\nway', style: display(96))),
                      const SizedBox(height: 40),
                      SizedBox(
                        height: 110,
                        width: double.infinity,
                        child: Clock(
                          still: app.store.settings.reduceMotion,
                          builder: (_, seconds) => CustomPaint(painter: _AgainstTheArrow(seconds)),
                        ),
                      ),
                      const Spacer(flex: 3),
                      const Center(child: Text('tap anywhere', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
                      const SizedBox(height: 12),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

class _AgainstTheArrow extends CustomPainter {
  const _AgainstTheArrow(this.seconds);
  final double seconds;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height - 8;
    final line = Paint()
      ..color = silver
      ..strokeWidth = 4
      ..style = PaintingStyle.stroke;
    canvas.drawLine(Offset(0, y), Offset(size.width - 3, y), line);
    canvas.drawPath(
        Path()..addPolygon([Offset(size.width - 14, y - 12), Offset(size.width - 2, y), Offset(size.width - 14, y + 12)], false), line);
    // Walks left forever, off one edge and back in from the other.
    const w = 74.0;
    final x = size.width * 0.55 - (seconds * 42) % (size.width + w);
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width, y));
    canvas.translate(x < -w ? x + size.width + w : x, y - 88);
    WalkerPainter(seconds, WalkerMood.walking).paint(canvas, const Size(w, 94));
  }

  @override
  bool shouldRepaint(_AgainstTheArrow old) => old.seconds != seconds;
}
