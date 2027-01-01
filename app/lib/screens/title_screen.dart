import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../game_session.dart';
import '../main.dart';
import '../skins.dart';
import '../ui.dart';
import '../walker.dart';
import 'friends_screen.dart';
import 'menu_screen.dart';
import 'sign_in_part.dart';
import 'world_screen.dart';

/// The studio's artwork while the game runtime starts behind it. The bar in the
/// picture is empty; its filling is drawn here and follows the real start.
class SplashScreen extends StatefulWidget {
  const SplashScreen(this.app, {super.key});
  final App app;

  /// While it is up, an invite waits for it to end.
  static bool showing = false;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  static const _art = AssetImage('assets/ragebait-splash.png');
  static const _size = Size(1530, 2720);
  static final _bar = RRect.fromLTRBR(415.5, 2297, 1114.5, 2314.5, const Radius.circular(8.75));

  /// Long enough for the sound, and for the filled bar to be seen.
  static const _atLeast = Duration(milliseconds: 1800), _full = Duration(milliseconds: 350);

  /// A stuck runtime must not keep anyone here. The level screen reports it.
  static const _atMost = Duration(seconds: 20);

  bool _started = false, _heard = false;
  Timer? _min, _max, _end;

  GameSession get _session => widget.app.session;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    SplashScreen.showing = true;
    _started = true;
    _session.addListener(_check);
    precacheImage(_art, context).whenComplete(() {
      if (!mounted) return;
      unawaited(_session.host.play('assets/splash.wav', widget.app.store.settings.effects));
      _min = Timer(_atLeast, () {
        _heard = true;
        _check();
      });
      _max = Timer(_atMost, _go);
      // After the picture is on screen, since starting Godot holds up drawing.
      WidgetsBinding.instance.addPostFrameCallback((_) => _session.preload());
    });
  }

  void _check() {
    if (_heard && (_session.ready || _session.error != null || _session.host.unavailable != null)) {
      _end ??= Timer(_session.ready ? _full : Duration.zero, _go);
    }
  }

  void _go() {
    if (!mounted) return;
    SplashScreen.showing = false;
    final nav = Navigator.of(context);
    if (widget.app.link.value == null) {
      nav.pushReplacement(cut<void>(firstScreen(widget.app)));
    } else {
      nav.pushReplacement(cut<void>(MenuScreen(widget.app)));
      openInvite(nav, widget.app);
    }
  }

  @override
  void dispose() {
    SplashScreen.showing = false;
    _session.removeListener(_check);
    _min?.cancel();
    _max?.cancel();
    _end?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _go,
          child: SizedBox.expand(
            child: LayoutBuilder(
              builder: (context, box) => FittedBox(
                fit: box.maxWidth < box.maxHeight * 0.6 ? BoxFit.cover : BoxFit.contain,
                clipBehavior: Clip.hardEdge,
                child: SizedBox.fromSize(
                  size: _size,
                  child: Stack(fit: StackFit.expand, children: [
                    const Image(image: _art, semanticLabel: 'ragebait labs', fit: BoxFit.fill),
                    ListenableBuilder(
                      listenable: _session,
                      builder: (context, _) => TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: _session.loaded),
                        duration: const Duration(milliseconds: 250),
                        builder: (context, part, _) => Semantics(
                          label: 'loading',
                          value: '${(part * 100).round()}%',
                          child: CustomPaint(painter: _Filling(_bar, part)),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}

class _Filling extends CustomPainter {
  const _Filling(this.bar, this.part);
  final RRect bar;
  final double part;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRRect(bar);
    canvas.drawRect(Rect.fromLTWH(bar.left, bar.top, bar.width * part, bar.height), Paint()..color = white);
  }

  @override
  bool shouldRepaint(_Filling old) => old.part != part;
}

/// The title is for someone new. Anyone who has cleared a level goes home, where
/// the way back into the game is one tap.
Widget firstScreen(App app) => app.catalog.order.any(app.store.cleared) ? MenuScreen(app) : TitleScreen(app);

/// "wrong way", an arrow, and someone walking against it.
class TitleScreen extends StatelessWidget {
  const TitleScreen(this.app, {super.key});
  final App app;

  Future<void> _enter(BuildContext context) async {
    final world = app.catalog.worlds.first;
    final nav = Navigator.of(context);
    final online = app.online;
    // Once. After that, "with friends" asks.
    if (online.accounts && !online.known && app.store.online['asked'] != true) {
      await app.store.saveOnline({...app.store.online, 'asked': true});
      await nav.push(cut<void>(WelcomeScreen(app)));
    }
    unawaited(nav.pushReplacement(cut<void>(MenuScreen(app))));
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
                          builder: (_, seconds) => CustomPaint(painter: _AgainstTheArrow(seconds, app.skins, app.store.look)),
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
  const _AgainstTheArrow(this.seconds, this.skins, this.look);
  final double seconds;
  final Skins skins;
  final Outfit look;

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
    // Wide enough for a pet and a trail behind him.
    const w = 180.0;
    final x = size.width * 0.55 - (seconds * 42) % (size.width + w);
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width, y));
    canvas.translate(x < -w ? x + size.width + w : x, y - 88);
    WalkerPainter(seconds, WalkerMood.walking, skins: skins, look: look).paint(canvas, const Size(w, 94));
  }

  @override
  bool shouldRepaint(_AgainstTheArrow old) => old.seconds != seconds;
}
