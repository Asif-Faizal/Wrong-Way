import 'dart:convert';

import 'package:flutter/services.dart';

class LabParam {
  LabParam.fromJson(Map<String, Object?> j)
      : id = j['id']! as String,
        name = j['name']! as String,
        unit = j['unit']! as String,
        min = (j['min']! as num).toDouble(),
        max = (j['max']! as num).toDouble(),
        step = (j['step']! as num).toDouble(),
        initial = (j['default']! as num).toDouble();

  final String id, name, unit;
  final double min, max, step, initial;
}

class Mechanic {
  Mechanic.fromJson(Map<String, Object?> j)
      : id = j['id']! as String,
        name = j['name']! as String,
        version = j['version']! as int,
        intent = j['intent']! as String,
        params = [
          for (final p in (j['params'] as List?) ?? const []) LabParam.fromJson(p as Map<String, Object?>)
        ],
        tests = (j['tests']! as List).cast<String>();

  final String id, name, intent;
  final int version;
  final List<LabParam> params;
  final List<String> tests;
}

class World {
  World.fromJson(Map<String, Object?> j)
      : code = j['code']! as String,
        name = j['name']! as String,
        levels = (j['levels']! as List).cast<String>();

  final String code, name;

  /// In the order they are played.
  final List<String> levels;
}

/// Names and ids only. What a level does is Godot's business.
class Catalog {
  Catalog.fromJson(Map<String, Object?> j)
      : mechanics = [
          for (final m in j['mechanics']! as List) Mechanic.fromJson(m as Map<String, Object?>)
        ],
        worlds = [
          for (final w in j['worlds']! as List) World.fromJson(w as Map<String, Object?>)
        ],
        _names = {
          for (final l in (j['levels']! as List).cast<Map<String, Object?>>())
            l['id']! as String: '${l['code']} ${l['name']}'
        };

  final List<Mechanic> mechanics;
  final List<World> worlds;
  final Map<String, String> _names;

  /// Every level of every world, in the order they are played.
  late final List<String> order = [for (final w in worlds) ...w.levels];

  World worldOf(String levelId) => worlds.firstWhere((w) => w.levels.contains(levelId));

  String levelName(String id) => _names[id] ?? id;

  static Future<Catalog> load() async => Catalog.fromJson(
      jsonDecode(await rootBundle.loadString('assets/catalog.json')) as Map<String, Object?>);
}
