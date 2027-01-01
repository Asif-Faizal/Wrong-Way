import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// What someone wears: slot to id, only for what is worn.
typedef Outfit = Map<String, String>;

class Skin {
  const Skin(this.slot, this.id, this.data);
  final String slot, id;
  final Map<String, Object?> data;

  String get name => data['name']! as String;
  List<String> shapes(String key) => (data[key] as List<Object?>? ?? const []).cast<String>();
}

/// Clothes and company for the character, from game/skins/skins.json. The game
/// draws the same file (game/view/skins.gd). The format is in docs/skins.md.
class Skins {
  Skins.fromJson(Map<String, Object?> json)
      : slots = [
          for (final s in (json['slots']! as List<Object?>).cast<Map<String, Object?>>()) (id: s['id']! as String, name: s['name']! as String),
        ],
        items = {
          for (final s in (json['slots']! as List<Object?>).cast<Map<String, Object?>>())
            s['id']! as String: [
              for (final i in (json[s['id']]! as List<Object?>).cast<Map<String, Object?>>()) Skin(s['id']! as String, i['id']! as String, i),
            ],
        };

  static Future<Skins> load() async =>
      Skins.fromJson(jsonDecode(await rootBundle.loadString('assets/skins.json')) as Map<String, Object?>);

  final List<({String id, String name})> slots;
  final Map<String, List<Skin>> items;

  Skin? find(Outfit look, String slot) => items[slot]?.where((i) => i.id == look[slot]).firstOrNull;

  int get count => items.values.fold(0, (n, l) => n + l.length);

  /// Something for every slot, but not always: too much is not funny either.
  Outfit random(Random r) => {
        for (final MapEntry(key: slot, value: all) in items.entries)
          if (r.nextDouble() < 0.8) slot: all[r.nextInt(all.length)].id,
      };
}

/// `#rrggbb` or `#rrggbbaa`, as in Godot.
Color readColor(String s) {
  final v = int.parse(s.substring(1), radix: 16);
  return Color(s.length == 9 ? (v >> 8) | (v & 0xFF) << 24 : v | 0xFF000000);
}

/// One line of the file as something to draw.
class Shape {
  Shape._(this.color, this.path, this.stroke);
  final String color;
  final Path path;

  /// How thick the line is, or null for a filled shape.
  final double? stroke;

  static final _known = <String, Shape>{};
  factory Shape(String text) => _known[text] ??= Shape._read(text);

  factory Shape._read(String text) {
    final parts = text.split(' '), color = parts[1];
    final n = [for (final p in parts.skip(2)) double.parse(p)];
    List<Offset> pairs(int from) => [for (var i = from; i < n.length - 1; i += 2) Offset(n[i], n[i + 1])];
    // Clockwise from the right, in degrees.
    double sweep(double a, double b) => (b <= a ? b + 360 - a : b - a) * pi / 180;
    Rect round(double x, double y, double rx, double ry) => Rect.fromCenter(center: Offset(x, y), width: rx * 2, height: ry * 2);
    final p = Path();
    switch (parts[0]) {
      case 'circle':
        p.addOval(round(n[0], n[1], n[2], n[2]));
      case 'oval':
        p.addOval(round(n[0], n[1], n[2], n[3]));
      case 'pie':
        p
          ..moveTo(n[0], n[1])
          ..arcTo(round(n[0], n[1], n[2], n[2]), n[3] * pi / 180, sweep(n[3], n[4]), false)
          ..close();
      case 'rect':
        p.addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(n[0], n[1], n[2], n[3]), Radius.circular(n.length > 4 ? n[4] : 0)));
      case 'poly':
        p.addPolygon(pairs(0), true);
      case 'line':
        return Shape._(color, p..addPolygon(pairs(1), false), n[0]);
      case 'arc':
        return Shape._(color, p..addArc(round(n[1], n[2], n[3], n[3]), n[4] * pi / 180, sweep(n[4], n[5])), n[0]);
      case 'ring':
        return Shape._(color, p..addOval(round(n[1], n[2], n[3], n[4])), n[0]);
      case final kind:
        throw FormatException('unknown shape $kind');
    }
    return Shape._(color, p, null);
  }
}
