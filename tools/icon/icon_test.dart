// Draws the app icon with the game's own character. From app/:
//   cp ../tools/icon/icon_test.dart test/ && flutter test --update-goldens test/icon_test.dart
//   rm test/icon_test.dart && python3 ../tools/icon/sizes.py /tmp/icon
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wrong_way/ui.dart';
import 'package:wrong_way/walker.dart';

class _Icon extends CustomPainter {
  _Icon(this.part, this.full);

  /// How much of the picture is used. Android cuts the edges off.
  final double part;
  final bool full;

  @override
  void paint(Canvas canvas, Size size) {
    if (full) canvas.drawRect(Offset.zero & size, Paint()..color = black);
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(size.width / 1024 * part);
    canvas.translate(-512, -512);
    final line = Paint()
      ..color = white
      ..strokeWidth = 56
      ..style = PaintingStyle.stroke;
    canvas.drawLine(const Offset(150, 800), const Offset(850, 800), line);
    canvas.drawPath(Path()..addPolygon(const [Offset(750, 690), Offset(860, 800), Offset(750, 910)], false), line);
    canvas.translate(165, 95);
    const WalkerPainter(0.5236, WalkerMood.walking).paint(canvas, const Size(620, 690));
  }

  @override
  bool shouldRepaint(_) => false;
}

void main() {
  testWidgets('icon', (tester) async {
    for (final (name, px, part, full) in [('full', 1024.0, 1.0, true), ('fore', 432.0, 0.6, false)]) {
      tester.view.physicalSize = Size(px, px);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(RepaintBoundary(child: CustomPaint(size: Size(px, px), painter: _Icon(part, full))));
      await expectLater(find.byType(RepaintBoundary).first, matchesGoldenFile('/tmp/icon/$name.png'));
    }
  });
}
