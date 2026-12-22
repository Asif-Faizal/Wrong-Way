import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'ui.dart';

enum WalkerMood { walking, bored }

/// The player character on the menus: the same rig as the one in the game
/// (game/view/walker.gd), 40 wide with the feet on y = 45.
class WalkerPainter extends CustomPainter {
  const WalkerPainter(this.seconds, this.mood, {this.facing = -1});
  final double seconds, facing;
  final WalkerMood mood;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.height / 50);
    canvas.translate(size.width / (size.height / 50) / 2 - 20, 4);
    final limb = Paint()
      ..color = white
      ..strokeWidth = 3.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final fill = Paint()..color = white;
    void line(List<Offset> p) => canvas.drawPath(Path()..addPolygon(p, false), limb);

    var look = Offset.zero;
    if (mood == WalkerMood.walking) {
      final swing = sin(seconds * 9);
      canvas.translate(0, -(swing * swing) * 2);
      for (final (x, s) in [(17.0, swing), (23.0, -swing)]) {
        line([Offset(x, 33), Offset(x + s * 3, 39), Offset(x + s * 6, 44.5 - max(0, s * facing) * 2)]);
      }
      for (final (x, s) in [(14.0, -swing), (26.0, swing)]) {
        line([Offset(x, 23), Offset(x + s * 3, 28), Offset(x + s * 6 + facing * 1.5, 32)]);
      }
      look = Offset(facing * 2, 0);
    } else {
      line(const [Offset(17, 33), Offset(16, 39), Offset(16, 45)]);
      // Taps a foot now and then.
      final tap = seconds % 5 > 3.4 ? max(0.0, sin(seconds * 14)) * 3 : 0.0;
      line([const Offset(23, 33), const Offset(24, 39), Offset(25, 45 - tap)]);
      line(const [Offset(13, 23), Offset(8, 28), Offset(13, 32)]);
      line(const [Offset(27, 23), Offset(32, 28), Offset(27, 32)]);
      look = switch (seconds % 7) { < 1.2 => const Offset(-2, 0), < 2.4 => const Offset(2, 0), _ => Offset.zero };
    }
    canvas.drawRRect(RRect.fromLTRBR(13, 19, 27, 34, const Radius.circular(2.5)), fill);
    canvas.drawCircle(const Offset(20, 11), 8, fill);

    final ink = Paint()..color = black;
    final stroke = Paint()
      ..color = black
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;
    for (final x in [17.2, 22.8]) {
      final eye = Offset(x, 10) + look;
      if (seconds % 3.1 > 3.0) {
        canvas.drawLine(eye - const Offset(1.5, 0), eye + const Offset(1.5, 0), stroke);
      } else {
        canvas.drawCircle(eye, 1.5, ink);
      }
    }
    if (mood == WalkerMood.walking) {
      canvas.drawArc(Rect.fromCircle(center: const Offset(20, 13.6) + look, radius: 3.2), 0.5, pi - 1, false, stroke);
    } else {
      canvas.drawLine(const Offset(17, 15.5) + look, const Offset(23, 15.5) + look, stroke);
    }
  }

  @override
  bool shouldRepaint(WalkerPainter old) => old.seconds != seconds || old.mood != mood;
}

/// Rebuilds with the seconds since it appeared. Holds still with reduced motion.
class Clock extends StatefulWidget {
  const Clock({super.key, required this.still, required this.builder});
  final bool still;
  final Widget Function(BuildContext, double seconds) builder;

  @override
  State<Clock> createState() => _ClockState();
}

class _ClockState extends State<Clock> with SingleTickerProviderStateMixin {
  static const _span = Duration(hours: 1);
  late final _c = AnimationController(vsync: this, duration: _span, animationBehavior: AnimationBehavior.preserve);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.still || MediaQuery.disableAnimationsOf(context)) {
      _c.value = 0;
    } else {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      AnimatedBuilder(animation: _c, builder: (context, _) => widget.builder(context, _c.value * _span.inSeconds));
}
