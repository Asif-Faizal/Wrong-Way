import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wrong_way/data/catalog.dart';
import 'package:wrong_way/data/store.dart';
import 'package:wrong_way/game_session.dart';
import 'package:wrong_way/host/game_host.dart';
import 'package:wrong_way/host/protocol.dart';
import 'package:wrong_way/main.dart';

/// Stands in for the runtime: records commands, lets a test emit events.
class FakeHost implements GameHost {
  final sent = <Map<String, Object?>>[];
  final _out = StreamController<String>.broadcast(sync: true);
  bool visible = false;

  @override
  Stream<String> get events => _out.stream;
  @override
  String? unavailable;
  @override
  Future<void> show() async => visible = true;
  @override
  Future<void> hide() async => visible = false;
  @override
  void send(String text) => sent.add(jsonDecode(text) as Map<String, Object?>);

  List<Object?> get types => [for (final m in sent) m['type']];
  String get session => sent.lastWhere((m) => m['type'] == 'load_level')['session']! as String;

  void emit(String type, [Map<String, Object?> payload = const {}, String? s]) =>
      _out.add(jsonEncode({'v': 1, 'type': type, 'session': s ?? (type == 'runtime_ready' ? '' : session), 'payload': payload}));
  void ready() => emit('runtime_ready', {'runtime_version': '0.1.0', 'godot': '4.8-stable', 'protocol': 1});
  void raw(String text) => _out.add(text);
}

Map<String, Object?> cleared(String run, int moves) =>
    {'run_id': run, 'level_id': 'w01_l07', 'moves': moves, 'par': 7, 'retries': 0, 'seconds': 3.2};

Future<Store> newStore([Map<String, Object> values = const {}]) async {
  SharedPreferences.setMockInitialValues(values);
  return Store.open();
}

Catalog readCatalog() => Catalog.fromJson(
    jsonDecode(File('assets/catalog.json').readAsStringSync()) as Map<String, Object?>);

void main() {
  group('stays in step with the Godot project', () {
    test('catalog copy matches', () {
      expect(File('assets/catalog.json').readAsStringSync(),
          File('../game/levels/catalog.json').readAsStringSync(), reason: 'run tools/build.sh sync');
    });
    test('command list and version match protocol.gd', () {
      final gd = File('../game/bridge/protocol.gd').readAsStringSync();
      final block = RegExp(r'const COMMANDS := \[(.*?)\]', dotAll: true).firstMatch(gd)!.group(1)!;
      expect(RegExp('"(.*?)"').allMatches(block).map((m) => m.group(1)).toSet(), commandTypes);
      expect(gd, contains('const VERSION := $protocolVersion\n'));
    });
    test('every event the runtime sends is known', () {
      final main = File('../game/main.gd').readAsStringSync();
      final sent = RegExp(r'_send\("(\w+)"').allMatches(main).map((m) => m.group(1)).toSet();
      expect(sent, eventTypes);
    });
  });

  group('session', () {
    late FakeHost host;
    late Store store;
    late GameSession session;
    setUp(() async {
      host = FakeHost();
      store = await newStore();
      session = GameSession(host, store);
    });

    test('waits for the runtime, then initializes, loads and starts', () async {
      await session.play('w01_l07');
      expect(host.visible, isTrue);
      expect(host.sent, isEmpty);
      host.ready();
      expect(host.types, ['initialize_game', 'load_level']);
      host.ready();
      expect(host.types, hasLength(2), reason: 'a second ready changes nothing');
      host.emit('level_loaded');
      expect(host.types.last, 'start_level');
      expect(host.sent.last['session'], host.session);
    });

    test('a repeated completion is saved once', () async {
      await session.play('w01_l07');
      host.ready();
      host.emit('level_completed', cleared('r1', 9));
      host.emit('level_completed', cleared('r1', 5));
      expect(store.best('w01_l07')!['moves'], 9);
      host.emit('level_completed', cleared('r2', 7));
      expect(store.best('w01_l07')!['moves'], 7);
      host.emit('level_completed', cleared('r3', 8));
      expect(store.best('w01_l07')!['moves'], 7);
    });

    test('events from a level we left are ignored', () async {
      await session.play('w01_l07');
      host.ready();
      final old = host.session;
      await session.play('w01_l08');
      host.emit('level_completed', cleared('r1', 7), old);
      expect(store.best('w01_l07'), isNull);
    });

    test('bad messages and runtime errors surface instead of crashing', () async {
      await session.play('w01_l07');
      for (final bad in ['nope', '[]', '{"v":2}', '{"v":1,"type":"reboot","session":"","payload":{}}']) {
        session.error = null;
        host.raw(bad);
        expect(session.error, isNotNull, reason: bad);
      }
      host.ready();
      host.emit('runtime_error', {'code': 'invalid_level', 'message': 'no exit'});
      expect(session.error, contains('no exit'));
    });

    test('an unsupported platform says so', () async {
      host.unavailable = 'not here';
      await session.play('w01_l07');
      expect(session.error, 'not here');
      expect(host.visible, isFalse);
    });
  });

  group('store', () {
    test('survives a restart', () async {
      final store = await newStore();
      await store.recordRun(cleared('r1', 7));
      await store.saveSettings(const GameSettings(dpad: true, effects: 0.3));
      await store.addFeedback({'note': 'hm'});
      final again = await Store.open();
      expect(again.best('w01_l07')!['moves'], 7);
      expect(again.settings.dpad, isTrue);
      expect(again.settings.effects, 0.3);
      expect(again.feedback.single['note'], 'hm');
      expect(await again.recordRun(cleared('r1', 1)), isFalse, reason: 'run ids are remembered');
    });
    test('corrupt or foreign data starts clean and is kept aside', () async {
      final store = await newStore({'progress': '{oops', 'settings': '{"version":99,"dpad":true}'});
      expect(store.best('w01_l07'), isNull);
      expect(store.settings.dpad, isFalse);
      expect((await SharedPreferences.getInstance()).getString('progress.unreadable'), '{oops');
    });
  });

  testWidgets('lab: launch a test, rate it, record is tied to what was played', (tester) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final host = FakeHost();
    final store = await newStore();
    await tester.pumpWidget(WrongWayApp(App(readCatalog(), store, GameSession(host, store))));
    await tester.tap(find.text('mechanic lab'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('moving walls v1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('more'));
    await tester.pumpAndSettle();
    expect(find.text('2.25 s'), findsOneWidget);
    await tester.tap(find.text('next'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('launch moving walls · test 2'));
    await tester.pumpAndSettle();
    host.ready();
    final load = host.sent.last['payload']! as Map<String, Object?>;
    expect(load['level_id'], 'w01_l10');
    expect(load['params'], {'beat': 2.25});
    host.emit('playtest_metrics', {'fails': 2});
    host.emit('navigation_requested', {'target': 'feedback'});
    await tester.pumpAndSettle();
    expect(host.visible, isFalse);
    await tester.tap(find.bySemanticsLabel('fun 4'));
    await tester.tap(find.bySemanticsLabel('replay yes'));
    await tester.enterText(find.byType(TextField), 'too slow');
    await tester.tap(find.text('save · done'));
    await tester.pumpAndSettle();
    final r = store.feedback.single;
    expect(r['mechanic_id'], 'moving_walls');
    expect(r['mechanic_version'], 1);
    expect(r['level_id'], 'w01_l10');
    expect(r['params'], {'beat': 2.25});
    expect(r['ratings'], {'fun': 4});
    expect(r['would_replay'], true);
    expect(r['note'], 'too slow');
    expect(r['metrics'], {'fails': 2});
    expect(find.text('mechanic lab'), findsOneWidget, reason: 'back in the lab');
  });

  testWidgets('back pauses first, then leaves', (tester) async {
    final host = FakeHost();
    final store = await newStore();
    await tester.pumpWidget(WrongWayApp(App(readCatalog(), store, GameSession(host, store))));
    await tester.tap(find.text('play'));
    await tester.pumpAndSettle();
    host.ready();
    host.emit('level_started');
    await tester.binding.handlePopRoute();
    expect(host.types.last, 'pause_game');
    host.emit('pause_state_changed', {'paused': true});
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(host.types.last, 'suspend_runtime');
    expect(host.visible, isFalse);
    expect(find.text('settings'), findsOneWidget);
  });

  testWidgets('back on a results card leaves', (tester) async {
    final host = FakeHost();
    final store = await newStore();
    await tester.pumpWidget(WrongWayApp(App(readCatalog(), store, GameSession(host, store))));
    await tester.tap(find.text('play'));
    await tester.pumpAndSettle();
    host.ready();
    host.emit('level_started');
    host.emit('level_failed', {'level_id': 'w01_l03', 'reason': 'fell', 'moves': 1});
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(host.types.last, 'suspend_runtime');
    expect(find.text('settings'), findsOneWidget);
  });
}
