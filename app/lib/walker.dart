import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'skins.dart';
import 'ui.dart';

enum WalkerMood { walking, bored }

/// The player character on the menus: the same rig as the one in the game
/// (game/view/walker.gd), 40 wide with the feet on y = 45.
class WalkerPainter extends CustomPainter {
  const WalkerPainter(this.seconds, this.mood, {this.facing = -1, this.skins, this.look = const {}, this.view = _whole, this.alone = false});
  final double seconds, facing;
  final WalkerMood mood;
  final Skins? skins;
  final Outfit look;

  /// The part of the rig to show.
  final Rect view;

  /// Only who comes along, without him.
  final bool alone;
  static const _whole = Rect.fromLTRB(0, -4, 40, 46);

  @override
  void paint(Canvas canvas, Size size) {
    final scale = min(size.height / view.height, view == _whole ? double.infinity : size.width / view.width);
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.translate(-view.center.dx, -view.center.dy);
    final worn = {for (final slot in look.keys) slot: ?skins?.find(look, slot)};
    // Only walking leaves one.
    if (worn['trail'] case final t? when mood == WalkerMood.walking) _light(canvas, t);
    if (!alone) {
      canvas.save();
      _body(canvas, worn);
      canvas.restore();
    }
    if (worn['pet'] case final p?) _pet(canvas, p);
    canvas.restore();
  }

  Color _color(String name, Map<String, Skin> worn) => switch (name) {
        'skin' => worn['skin'] == null ? white : readColor(worn['skin']!.data['fill']! as String),
        'ink' => worn['skin']?.data['ink'] == null ? black : readColor(worn['skin']!.data['ink']! as String),
        _ => readColor(name),
      };

  void _shapes(Canvas canvas, Iterable<String> shapes, Map<String, Skin> worn) {
    for (final text in shapes) {
      final s = Shape(text);
      canvas.drawPath(s.path, _paint(_color(s.color, worn), s.stroke, text.startsWith('line')));
    }
  }

  static Paint _paint(Color color, [double? stroke, bool? round]) => Paint()
    ..color = color
    ..strokeWidth = stroke ?? 0
    ..strokeCap = round == false ? StrokeCap.butt : StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..style = stroke == null ? PaintingStyle.fill : PaintingStyle.stroke;

  void _body(Canvas canvas, Map<String, Skin> worn) {
    void line(List<Offset> p, Color color, double width) =>
        canvas.drawPath(Path()..addPolygon(p, false), _paint(color, width));
    final holding = worn['hold'] != null;
    final List<List<Offset>> legs, arms;
    var eyes = Offset.zero;
    if (mood == WalkerMood.walking) {
      final swing = sin(seconds * 9);
      canvas.translate(0, -(swing * swing) * 2);
      legs = [
        for (final (x, s) in [(17.0, swing), (23.0, -swing)])
          [Offset(x, 33), Offset(x + s * 3, 39), Offset(x + s * 6, 44.5 - max(0, s * facing) * 2)],
      ];
      arms = [
        // The hand that holds something swings less.
        for (final (x, s) in [(14.0, -swing), (26.0, holding ? swing * 0.25 : swing)])
          [Offset(x, 23), Offset(x + s * 3 + (x > 20 && holding ? 2 : 0), 28), Offset(x + s * 6 + (x > 20 && holding ? 4 : facing * 1.5), 32)],
      ];
      eyes = Offset(facing * 2, 0);
    } else {
      // Taps a foot now and then.
      final tap = seconds % 5 > 3.4 ? max(0.0, sin(seconds * 14)) * 3 : 0.0;
      legs = [
        const [Offset(17, 33), Offset(16, 39), Offset(16, 45)],
        [const Offset(23, 33), const Offset(24, 39), Offset(25, 45 - tap)],
      ];
      arms = [
        const [Offset(13, 23), Offset(8, 28), Offset(13, 32)],
        holding ? const [Offset(27, 23), Offset(29, 28), Offset(31, 33)] : const [Offset(27, 23), Offset(32, 28), Offset(27, 32)],
      ];
      eyes = switch (seconds % 7) { < 1.2 => const Offset(-2, 0), < 2.4 => const Offset(2, 0), _ => Offset.zero };
    }

    // From the back to the front, in the order of the game.
    final skin = worn['skin'], top = worn['top'], bottom = worn['bottom'], hat = worn['hat'], shoes = worn['shoes'];
    final fill = _color('skin', worn);
    final trunk = RRect.fromLTRBR(13, 19, 27, 34, const Radius.circular(2.5));
    if (skin?.data['edge'] case final String edge) {
      final c = readColor(edge);
      for (final l in [...legs, ...arms]) {
        line(l, c, 5.6);
      }
      canvas.drawRRect(trunk.inflate(1.1), _paint(c));
      canvas.drawCircle(const Offset(20, 11), 9.1, _paint(c));
    }
    _shapes(canvas, [...?top?.shapes('back'), ...?hat?.shapes('back')], worn);
    for (final (i, l) in legs.indexed) {
      line(l, fill, 3.4);
      if (bottom?.data['legs'] case [final String color, final String length]) {
        final leg = length == 'short' ? [l[0], Offset.lerp(l[0], l[1], 0.95)!] : [l[0], l[1], Offset.lerp(l[1], l[2], 0.72)!];
        line(leg, readColor(color), 4.8);
        if (bottom!.data['stripe'] case final String stripe) {
          line([for (final p in leg) p + Offset(i == 0 ? -1.5 : 1.5, 0)], readColor(stripe), 1);
        }
      }
    }
    if (shoes != null) {
      for (final (i, l) in legs.indexed) {
        canvas.save();
        canvas.translate(l[2].dx, l[2].dy);
        if (i == 0 && shoes.data['same'] != true) canvas.scale(-1, 1);
        _shapes(canvas, shoes.shapes('parts'), worn);
        canvas.restore();
      }
    }
    canvas.drawRRect(trunk, _paint(fill));
    bool onBody(String s) => Shape(s).path.getBounds().center.dy > 19;
    final marks = skin?.shapes('parts') ?? const [];
    _shapes(canvas, marks.where(onBody), worn);
    if (bottom?.data['waist'] case final String c) {
      canvas.drawRRect(RRect.fromLTRBR(12.8, 29.4, 27.2, 34.4, const Radius.circular(2)), _paint(readColor(c)));
    }
    if (top?.data['body'] case final String c) {
      canvas.drawRRect(RRect.fromLTRBR(12.6, 18.6, 27.4, 31.6, const Radius.circular(2.2)), _paint(readColor(c)));
    }
    _shapes(canvas, [...?bottom?.shapes('parts'), ...?top?.shapes('parts')], worn);
    for (final l in arms) {
      line(l, fill, 3.4);
      if (top?.data['sleeves'] case [final String color, final String length]) {
        line(length == 'short' ? [l[0], Offset.lerp(l[0], l[1], 0.9)!] : [l[0], l[1], Offset.lerp(l[1], l[2], 0.6)!], readColor(color), 4.6);
      }
    }
    canvas.drawCircle(const Offset(20, 11), 8, _paint(fill));
    _shapes(canvas, marks.where((s) => !onBody(s)), worn);
    _face(canvas, eyes, _color('ink', worn));
    _shapes(canvas, hat?.shapes('parts') ?? const [], worn);
    if (worn['hold'] case final h?) {
      final hand = arms[1][2];
      canvas.save();
      canvas.translate(hand.dx, hand.dy);
      if (h.data['sway'] == true) canvas.rotate(sin(seconds * 1.9) * 0.07);
      _shapes(canvas, h.shapes('parts'), worn);
      canvas.drawCircle(Offset.zero, 1.7, _paint(fill));
      canvas.restore();
    }
  }

  void _face(Canvas canvas, Offset look, Color color) {
    final ink = _paint(color), stroke = _paint(color, 1.4, false);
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

  /// Behind him while he walks, and beside him while he waits.
  void _pet(Canvas canvas, Skin pet) {
    final walking = mood == WalkerMood.walking;
    var up = (pet.data['fly'] as num? ?? 0).toDouble();
    up += switch (pet.data['gait']) {
      'walk' when walking => sin(seconds * 17).abs() * 2,
      'hop' when walking => sin(seconds * 11).abs() * 6,
      'fly' => sin(seconds * 3.4) * 1.6,
      _ => 0,
    };
    canvas.save();
    canvas.translate(20 - (walking ? facing * 21 : 15), 45 - up);
    if (walking && facing < 0) canvas.scale(-1, 1);
    _shapes(canvas, pet.shapes('parts'), {for (final slot in look.keys) slot: ?skins?.find(look, slot)});
    canvas.restore();
  }

  /// The game leaves it where he walked. Here he walks on the spot.
  void _light(Canvas canvas, Skin trail) {
    const long = 52.0, y = 28.0;
    final glow = [for (final c in trail.shapes('glow')) readColor(c)];
    if (glow.isNotEmpty) {
      final from = Offset(20, y), to = Offset(20 - facing * long, y);
      // The same thin sheets as in the game.
      for (final (width, solid) in [(0.56, 0.025), (0.48, 0.03), (0.4, 0.035), (0.32, 0.04), (0.24, 0.05), (0.16, 0.06), (0.08, 0.1)]) {
        final n = max(2, glow.length + 1);
        canvas.drawLine(
            from,
            to,
            Paint()
              ..strokeWidth = width * 58
              ..shader = LinearGradient(
                begin: facing > 0 ? Alignment.centerRight : Alignment.centerLeft,
                end: facing > 0 ? Alignment.centerLeft : Alignment.centerRight,
                colors: [for (var i = 0; i < n; i++) glow[min(i, glow.length - 1)].withValues(alpha: solid * (1 - i / (n - 1)))],
              ).createShader(Rect.fromPoints(from - const Offset(0, 20), to + const Offset(0, 20))));
      }
    }
    final glitter = [for (final c in trail.shapes('glitter')) readColor(c)];
    if (glitter.isEmpty) return;
    for (var i = 0; i < 26; i++) {
      final r = Random(i), life = 0.6 + r.nextDouble() * 0.6;
      final part = ((seconds + r.nextDouble() * life) % life) / life;
      final at = Offset(20 - facing * (part * long + r.nextDouble() * 6), 6 + r.nextDouble() * 36 + part * part * 8);
      final size = (0.018 + r.nextDouble() * 0.022) * 88;
      final shine = 0.55 + 0.45 * sin(seconds * 22 + i * 1.7);
      canvas.drawPath(
          Path()..addPolygon([at + Offset(0, -size), at + Offset(size * 0.6, 0), at + Offset(0, size), at + Offset(-size * 0.6, 0)], true),
          _paint(glitter[i % glitter.length].withValues(alpha: (1 - part) * 0.8 * shine)));
    }
  }

  @override
  bool shouldRepaint(WalkerPainter old) => old.seconds != seconds || old.mood != mood || old.look != look || old.view != view;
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
