import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wrong_way/data/catalog.dart';
import 'package:wrong_way/data/store.dart';
import 'package:wrong_way/game_session.dart';
import 'package:wrong_way/host/game_host.dart';
import 'package:wrong_way/host/protocol.dart';
import 'package:wrong_way/main.dart';
import 'package:wrong_way/online/api.dart';
import 'package:wrong_way/online/sign_in.dart';
import 'package:wrong_way/screens/friends_screen.dart';
import 'package:wrong_way/screens/menu_screen.dart';
import 'package:wrong_way/skins.dart';
import 'package:wrong_way/ui.dart';

/// Stands in for the runtime: records commands, lets a test emit events.
class FakeHost implements GameHost {
  final sent = <Map<String, Object?>>[];
  final _out = StreamController<String>.broadcast(sync: true);
  final parts = StreamController<double>.broadcast(sync: true);
  final played = <String>[], shared = <String>[];
  bool preloaded = false;
  bool visible = false;

  @override
  Stream<String> get events => _out.stream;
  @override
  String? unavailable;
  @override
  Stream<double> get loading => parts.stream;
  @override
  Future<void> preload() async => preloaded = true;
  @override
  Future<void> play(String asset, double volume) async => played.add(asset);
  @override
  Future<bool> share(String text) async {
    shared.add(text);
    return true;
  }

  @override
  Future<void> open(String url) async => shared.add(url);
  @override
  Future<void> show() async => visible = true;
  @override
  Future<void> hide() async => visible = false;
  @override
  void send(String text) => sent.add(jsonDecode(text) as Map<String, Object?>);

  List<Object?> get types => [for (final m in sent) m['type']];
  String get session => sent.lastWhere((m) => m['type'] == 'load_level' || m['type'] == 'open_race')['session']! as String;

  void emit(String type, [Map<String, Object?> payload = const {}, String? s]) =>
      _out.add(jsonEncode({'v': 1, 'type': type, 'session': s ?? (type == 'runtime_ready' ? '' : session), 'payload': payload}));
  void ready() => emit('runtime_ready', {'runtime_version': '0.2.0', 'godot': '4.8-stable', 'protocol': 1});
  void raw(String text) => _out.add(text);
}

/// Stands in for Google's and Apple's own windows.
class FakeSignIn implements SignIn {
  FakeSignIn(this.ways);
  @override
  final List<Way> ways;
  final asked = <Way>[];
  String? answer = 'proof';
  int forgotten = 0;

  @override
  Future<String?> ask(Way way) async {
    asked.add(way);
    return answer;
  }

  @override
  Stream<String> get fromButton => const Stream.empty();
  @override
  Future<void> forget() async => forgotten++;
}

Map<String, Object?> cleared(String run, int moves) =>
    {'run_id': run, 'level_id': 'w01_l07', 'moves': moves, 'par': 7, 'retries': 0, 'seconds': 3.2};

/// On the menu as someone who has cleared [levels], or past the title and in the
/// first level as someone who has cleared none.
Future<(FakeHost, Store)> openMenu(WidgetTester tester, List<String> levels) async {
  tester.view.physicalSize = const Size(400, 1500);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  final host = FakeHost();
  final store = await newStore();
  for (final l in levels) {
    await store.recordRun({'run_id': l, 'level_id': l, 'moves': 9, 'par': 9, 'seconds': 3});
  }
  await tester.pumpWidget(WrongWayApp(App(readCatalog(), readSkins(), store, GameSession(host, store)), splash: false));
  if (levels.isEmpty) await tester.tap(find.text('tap anywhere'));
  await tester.pumpAndSettle();
  return (host, store);
}

Future<Store> newStore([Map<String, Object> values = const {}]) async {
  SharedPreferences.setMockInitialValues(values);
  return Store.open();
}

Catalog readCatalog() => Catalog.fromJson(
    jsonDecode(File('assets/catalog.json').readAsStringSync()) as Map<String, Object?>);

Skins readSkins() => Skins.fromJson(jsonDecode(File('assets/skins.json').readAsStringSync()) as Map<String, Object?>);

void main() {
  group('stays in step with the Godot project', () {
    test('catalog copy matches', () {
      expect(File('assets/catalog.json').readAsStringSync(),
          File('../game/levels/catalog.json').readAsStringSync(), reason: 'run tools/build.sh sync');
    });
    test('skins copy matches', () {
      expect(File('assets/skins.json').readAsStringSync(), File('../game/skins/skins.json').readAsStringSync(), reason: 'run tools/build.sh sync');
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
      expect(host.preloaded, isTrue);
      expect(host.visible, isFalse, reason: 'until it can draw it is only a black sheet over the app');
      expect(host.sent, isEmpty);
      host.ready();
      expect(host.visible, isTrue);
      expect(host.types, ['initialize_game', 'load_level']);
      host.ready();
      expect(host.types, hasLength(2), reason: 'a second ready is only the answer to initialize_game');
      host.emit('level_loaded');
      expect(host.types.last, 'start_level');
      expect(host.sent.last['session'], host.session);
    });

    test('leaving before the runtime is ready keeps it out of sight', () async {
      await session.play('w01_l07');
      await session.leave();
      host.ready();
      expect(host.visible, isFalse);
      expect(host.types, ['initialize_game']);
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
    test('a changed level starts a new record but stays cleared', () async {
      final store = await newStore();
      await store.recordRun(cleared('r1', 1));
      await store.recordRun({...cleared('r2', 17), 'content_version': 2});
      expect(store.best('w01_l07')!['moves'], 17);
    });
    test('corrupt or foreign data starts clean and is kept aside', () async {
      final store = await newStore({'progress': '{oops', 'settings': '{"version":99,"dpad":true}'});
      expect(store.best('w01_l07'), isNull);
      expect(store.settings.dpad, isFalse);
      expect((await SharedPreferences.getInstance()).getString('progress.unreadable'), '{oops');
    });
  });

  testWidgets('the splash waits for the runtime and shows how far it is', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final host = FakeHost();
    final store = await newStore();
    await tester.pumpWidget(WrongWayApp(App(readCatalog(), readSkins(), store, GameSession(host, store))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    await tester.pump();
    expect(host.played, ['assets/splash.wav']);
    expect(host.preloaded, isTrue);
    host.parts.add(0.6);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('loading'), findsOneWidget);
    expect(tester.getSemantics(find.bySemanticsLabel('loading')).value, '57%');
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('tap anywhere'), findsNothing, reason: 'still loading');
    host.visible = true;
    host.ready();
    expect(host.visible, isFalse, reason: 'stays out of sight until a level');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('tap anywhere'), findsOneWidget);
  });

  testWidgets('a runtime that never starts does not trap you on the splash', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final store = await newStore();
    await tester.pumpWidget(WrongWayApp(App(readCatalog(), readSkins(), store, GameSession(FakeHost(), store))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    await tester.pump(const Duration(seconds: 21));
    await tester.pumpAndSettle();
    expect(find.text('tap anywhere'), findsOneWidget);
  });

  testWidgets('a first launch goes straight into 1-01 and leaves to the map', (tester) async {
    final (host, _) = await openMenu(tester, []);
    host.ready();
    final load = host.sent.last['payload']! as Map<String, Object?>;
    expect(load['level_id'], 'w01_l01');
    expect([for (final n in load['nav']! as List) (n as Map)['label']], contains('world map'));
    host.emit('navigation_requested', {'target': 'exit'});
    await tester.pumpAndSettle();
    expect(find.text('world 01'), findsOneWidget);
    expect(find.text('0 of 20 cleared'), findsOneWidget);
  });

  testWidgets('continue, next, and the map follow progress', (tester) async {
    final (host, store) = await openMenu(tester, ['w01_l01', 'w01_l02']);
    expect(find.text('1-03 corners'), findsOneWidget);
    await tester.tap(find.text('continue'));
    await tester.pumpAndSettle();
    host.ready();
    host.emit('level_completed', {'run_id': 'a', 'level_id': 'w01_l03', 'moves': 11, 'par': 11});
    host.emit('playtest_metrics', {'run_id': 'a', 'level_id': 'w01_l03', 'attempts': 1, 'fails': 0});
    host.emit('playtest_metrics', {'run_id': 'a', 'level_id': 'w01_l03', 'attempts': 2, 'fails': 1});
    expect(store.plays.single['attempts'], 2, reason: 'one record per run, the latest');
    host.emit('navigation_requested', {'target': 'next'});
    await tester.pump();
    expect((host.sent.last['payload']! as Map)['level_id'], 'w01_l04');
    host.emit('navigation_requested', {'target': 'exit'});
    await tester.pumpAndSettle();
    expect(find.text('3 of 20 cleared'), findsOneWidget);
    final sent = host.sent.length;
    await tester.tap(find.bySemanticsLabel(RegExp('^1-05.*locked')));
    await tester.pumpAndSettle();
    expect(host.sent, hasLength(sent), reason: 'locked');
    await store.saveSettings(store.settings.copyWith(unlockAll: true));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(RegExp('^1-20')));
    await tester.pumpAndSettle();
    final nav = (host.sent.last['payload']! as Map)['nav']! as List;
    expect([for (final n in nav) (n as Map)['id']], ['feedback', 'exit'], reason: 'nothing after the last level');
  });

  testWidgets('a finished world opens the next one', (tester) async {
    final first = readCatalog().worlds.first.levels;
    final (host, store) = await openMenu(tester, first.sublist(0, first.length - 1));
    await tester.tap(find.bySemanticsLabel(RegExp('^world 01')));
    await tester.pumpAndSettle();
    expect(find.text('locked. finish this one first.'), findsOneWidget);
    await store.recordRun({'run_id': 'z', 'level_id': first.last, 'moves': 9, 'par': 9, 'seconds': 3});
    await tester.pumpAndSettle();
    await tester.tap(find.text('world 02'));
    await tester.pumpAndSettle();
    expect(find.text('trust issues'), findsOneWidget);
    expect(find.text('0 of 12 cleared'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(RegExp('^2-01')));
    await tester.pumpAndSettle();
    host.ready();
    expect((host.sent.last['payload']! as Map)['level_id'], 'w02_l01');
    host.emit('navigation_requested', {'target': 'exit'});
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('back'));
    await tester.pumpAndSettle();
    expect(find.text('2-01 no going back'), findsOneWidget, reason: 'continue follows into the new world');
  });

  testWidgets('home shows every world, and a locked one says why', (tester) async {
    final (host, store) = await openMenu(tester, ['w01_l01', 'w01_l02']);
    expect(find.text('tap anywhere'), findsNothing, reason: 'the title is for someone new');
    expect(find.text('2 of 128 cleared'), findsOneWidget);
    expect(find.bySemanticsLabel('world 01, the beginning, 2 of 20 cleared, you are here'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^world \d\d, .*locked$')), findsNWidgets(9));
    await tester.tap(find.bySemanticsLabel(RegExp('^world 03')));
    await tester.pumpAndSettle();
    expect(find.text('locked.\nfinish world 02 first.'), findsOneWidget);
    expect(host.sent, isEmpty);
    await store.saveSettings(store.settings.copyWith(unlockAll: true));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(RegExp('^world 03')));
    await tester.pumpAndSettle();
    expect(find.text('0 of 12 cleared'), findsOneWidget);
    await tester.tap(find.byTooltip('back'));
    await tester.pumpAndSettle();
    expect(find.textContaining('locked.'), findsNothing);
  });

  testWidgets('with everything cleared, the big button opens the last world', (tester) async {
    await openMenu(tester, readCatalog().order);
    await tester.tap(find.text('all 128 cleared. for now.'));
    await tester.pumpAndSettle();
    expect(find.text('world 10'), findsOneWidget);
  });

  testWidgets('home fits small screens and large text', (tester) async {
    await openMenu(tester, ['w01_l01']);
    for (final (size, scale) in [(const Size(320, 480), 1.0), (const Size(360, 640), 2.0), (const Size(844, 390), 1.0), (const Size(800, 1280), 1.0)]) {
      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$size at $scale');
      await tester.ensureVisible(find.text('continue'));
      expect(find.text('continue').hitTestable(), findsOneWidget, reason: '$size at $scale');
    }
  });

  testWidgets('start over asks first, then keeps playtest data', (tester) async {
    final (_, store) = await openMenu(tester, ['w01_l01']);
    await store.addFeedback({'note': 'x'});
    await tester.tap(find.byTooltip('settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('start over'));
    await tester.pumpAndSettle();
    expect(store.cleared('w01_l01'), isTrue);
    await tester.tap(find.text('forget every cleared level?'));
    await tester.pumpAndSettle();
    expect(store.cleared('w01_l01'), isFalse);
    expect(store.feedback, hasLength(1));
  });

  testWidgets('lab: launch a test, rate it, record is tied to what was played', (tester) async {
    final (host, store) = await openMenu(tester, ['w01_l01']);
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
    final (host, _) = await openMenu(tester, []);
    host.ready();
    host.emit('level_started');
    await tester.binding.handlePopRoute();
    expect(host.types.last, 'pause_game');
    host.emit('pause_state_changed', {'paused': true});
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(host.types.last, 'suspend_runtime');
    expect(host.visible, isFalse);
    expect(find.text('world 01'), findsOneWidget);
  });

  testWidgets('back on a results card leaves', (tester) async {
    final (host, _) = await openMenu(tester, []);
    host.ready();
    host.emit('level_started');
    host.emit('level_failed', {'level_id': 'w01_l03', 'reason': 'fell', 'moves': 1});
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(host.types.last, 'suspend_runtime');
    expect(find.text('world 01'), findsOneWidget);
  });

  testWidgets('tapping "world map" again and again leaves once', (tester) async {
    final (host, _) = await openMenu(tester, []);
    host.ready();
    host.emit('level_started');
    host.emit('pause_state_changed', {'paused': true});
    for (var i = 0; i < 4; i++) {
      host.emit('navigation_requested', {'target': 'exit'});
    }
    await tester.pumpAndSettle();
    expect(find.text('world 01'), findsOneWidget);
    // A tap that arrives while the level is fading out.
    await tester.tap(find.text('1'));
    await tester.pumpAndSettle();
    host.emit('navigation_requested', {'target': 'exit'});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    host.emit('navigation_requested', {'target': 'exit'});
    await tester.pumpAndSettle();
    expect(find.text('world 01'), findsOneWidget);
  });

  testWidgets('a level opened twice by a double tap still leaves to the map', (tester) async {
    final (host, _) = await openMenu(tester, ['w01_l01']);
    host.ready();
    final play = tester.widget<PlayButton>(find.byType(PlayButton)).onPressed;
    play();
    play();
    await tester.pumpAndSettle();
    host.emit('navigation_requested', {'target': 'exit'});
    await tester.pumpAndSettle();
    expect(find.text('world 01'), findsOneWidget);
    expect(find.text('loading'), findsNothing);
  });

  group('dressing up', () {
    test('every shape in the file can be drawn', () {
      final skins = readSkins();
      expect(skins.count, greaterThan(100));
      for (final i in skins.items.values.expand((l) => l)) {
        for (final text in [...i.shapes('parts'), ...i.shapes('back')]) {
          expect(Shape(text).path.getBounds().longestSide, greaterThan(0), reason: '${i.id}: $text');
        }
      }
    });

    test('a look is kept, sent to the game, and survives starting over', () async {
      final host = FakeHost(), store = await newStore();
      final session = GameSession(host, store);
      await store.saveLook({'hat': 'cone', 'pet': 'duck'});
      await session.play('w01_l07');
      host.ready();
      expect(((host.sent.first['payload']! as Map)['settings']! as Map)['look'], {'hat': 'cone', 'pet': 'duck'});
      await store.resetProgress();
      expect((await Store.open()).look, {'hat': 'cone', 'pet': 'duck'});
      await store.saveLook(const {});
      session.applySettings();
      expect((host.sent.last['payload']! as Map)['look'], isEmpty);
    });

    testWidgets('from home: try things on, take them off', (tester) async {
      final (host, store) = await openMenu(tester, ['w01_l01']);
      host.ready();
      await tester.tap(find.text('dress up'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('traffic cone'));
      await tester.pump();
      expect(store.look, {'hat': 'cone'});
      expect(host.types.last, 'update_game_settings');
      await tester.tap(find.text('pet'));
      await tester.pump();
      await tester.tap(find.text('duck'));
      await tester.pump();
      expect(find.bySemanticsLabel('wearing traffic cone, duck'), findsOneWidget);
      await tester.tap(find.text('nothing'));
      await tester.pump();
      expect(store.look, {'hat': 'cone'});
      await tester.tap(find.text('take it all off'));
      await tester.pump();
      expect(store.look, isEmpty);
      await tester.tap(find.text('surprise me'));
      await tester.pump();
      expect(store.look, isNotEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('fits small screens and large text', (tester) async {
      await openMenu(tester, ['w01_l01']);
      for (final (size, text) in [(const Size(320, 568), 1.0), (const Size(320, 568), 1.5), (const Size(412, 915), 2.0)]) {
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = text;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('dress up'));
        await tester.tap(find.text('dress up'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$size at $text');
        await tester.tap(find.byTooltip('back'));
        await tester.pumpAndSettle();
      }
    });
  });

  group('favours', () {
    Map<String, Object?> run(String level, int moves, {bool helped = false}) =>
        {'run_id': '$level-$moves-$helped', 'level_id': level, 'moves': moves, 'par': 7, 'seconds': 3, 'helped': helped};

    test('one for every four levels cleared the first time, nine at most', () async {
      final store = await newStore();
      expect(store.favours, 3);
      final order = readCatalog().order;
      for (final l in order.take(3)) {
        await store.recordRun(run(l, 9));
      }
      await store.recordRun(run(order.first, 8));
      expect(store.favours, 3, reason: 'a level counts once');
      await store.recordRun(run(order[3], 9));
      expect(store.favours, 4);
      for (final l in order.skip(4)) {
        await store.recordRun(run(l, 9));
      }
      expect(store.favours, 9);
    });

    test('progress from before favours counts, and the balance is saved', () async {
      final old = jsonEncode({'version': 1, 'best': {for (final l in readCatalog().order.take(9)) l: {'moves': 9, 'par': 9}}, 'runs': <String>[]});
      final store = await newStore({'progress': old});
      expect(store.favours, 5);
      expect(store.buyHelp('w01_l10', 'some'), isTrue);
      final again = await Store.open();
      expect((again.favours, again.marksIn('w01_l10')), (4, 'some'));
    });

    test('costs are taken once, and never more than there is', () async {
      final store = await newStore();
      expect(store.helpFor('w02_l01'), {'some': 1, 'all': 2, 'skip': 3});
      expect(store.buyHelp('w02_l01', 'some'), isTrue);
      expect(store.buyHelp('w02_l01', 'some'), isFalse, reason: 'already there');
      expect(store.helpFor('w02_l01'), {'all': 1, 'skip': 3}, reason: 'only the difference');
      expect(store.buyHelp('w02_l01', 'skip'), isFalse, reason: 'two left');
      expect(store.buyHelp('w02_l01', 'all'), isTrue);
      expect((store.favours, store.marksIn('w02_l01')), (1, 'all'));
      expect(store.buyHelp('w02_l01', 'nonsense'), isFalse);
      expect(store.favours, 1);
    });

    test('a helped clear counts, but par has to be earned without the route', () async {
      final store = await newStore();
      store.buyHelp('w01_l07', 'all');
      await store.recordRun(run('w01_l07', 7, helped: true));
      expect(store.cleared('w01_l07'), isTrue);
      expect(store.best('w01_l07')!['helped'], isTrue);
      expect(store.marksIn('w01_l07'), '', reason: 'the next go is their own');
      await store.recordRun(run('w01_l07', 7));
      expect(store.best('w01_l07')!['helped'], isNull);
      await store.recordRun(run('w01_l07', 7, helped: true)..['run_id'] = 'later');
      expect(store.best('w01_l07')!['helped'], isNull);
    });

    test('a skipped level opens the next, stays uncleared, and comes back last', () async {
      final store = await newStore();
      final levels = readCatalog().worlds.first.levels;
      expect(store.buyHelp(levels[0], 'skip'), isTrue);
      expect(store.isOpen(levels, levels[1]), isTrue);
      expect(store.cleared(levels[0]), isFalse);
      expect(store.nextIn(levels), levels[1]);
      for (final l in levels.skip(1)) {
        await store.recordRun(run(l, 9));
      }
      expect(store.nextIn(levels), levels[0]);
      await store.recordRun(run(levels[0], 9));
      expect((store.skipped(levels[0]), store.nextIn(levels)), (false, null));
      await store.resetProgress();
      expect((store.favours, store.cleared(levels[0])), (3, false));
    });

    testWidgets('the app answers every request, and a skip goes on to the next level', (tester) async {
      final (host, store) = await openMenu(tester, ['w01_l01']);
      await tester.tap(find.text('continue'));
      await tester.pumpAndSettle();
      host.ready();
      Map<Object?, Object?> payload() => host.sent.last['payload']! as Map;
      expect((payload()['help'] as Map)['favours'], 3);
      host.emit('help_requested', {'id': 'some'});
      expect(host.types.last, 'update_help');
      expect((payload()['granted'], payload()['favours'], payload()['marks']), ('some', 2, 'some'));
      host.emit('help_requested', {'id': 'skip'});
      expect((payload().containsKey('granted'), payload()['favours']), (false, 2));
      store.favours = 3;
      host.emit('help_requested', {'id': 'skip'});
      expect(payload()['granted'], 'skip');
      host.emit('navigation_requested', {'target': 'next'});
      await tester.pump();
      expect(payload()['level_id'], 'w01_l03');
      host.emit('navigation_requested', {'target': 'exit'});
      await tester.pumpAndSettle();
      expect(find.text('0 favours left. ask when you are stuck.'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^1-02.*skipped')), findsOneWidget);
    });

    testWidgets('a fourth clear says so on the results card', (tester) async {
      final (host, _) = await openMenu(tester, ['w01_l01', 'w01_l02', 'w01_l03']);
      await tester.tap(find.text('continue'));
      await tester.pumpAndSettle();
      host.ready();
      host.emit('level_completed', run('w01_l04', 8));
      expect(host.types.last, 'update_help');
      expect((host.sent.last['payload']! as Map)['earned'], 1);
    });
  });

  group('with friends', () {
    test('an invite is a code in a link, and nothing else is', () {
      for (final good in ['https://x.test/r/KRTVB', 'http://1.2.3.4:8080/r/krtvb', 'wrongway://r/KRTVB', 'https://x.test/play/?room=KRTVB']) {
        expect(codeIn(Uri.parse(good)), 'KRTVB', reason: good);
      }
      for (final bad in ['/', 'https://x.test/r/', 'https://x.test/r/KRTV', 'https://x.test/r/AEIOU', 'https://x.test/privacy']) {
        expect(codeIn(Uri.parse(bad)), null, reason: bad);
      }
    });

    /// A server with one friend request, as the real one answers.
    Future<(FakeHost, Store, List<String>)> open(WidgetTester tester, {String? join}) async {
      tester.view.physicalSize = const Size(400, 1500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final asked = <String>[];
      var friends = false;
      final client = MockClient((r) async {
        asked.add('${r.method} ${r.url.path}');
        http.Response out(Object o, [int code = 200]) => http.Response(jsonEncode(o), code);
        final signedIn = r.headers['Authorization'] == 'Bearer secret';
        switch ('${r.method} ${r.url.path}') {
          case 'POST /v1/guest':
            final name = (jsonDecode(r.body) as Map)['name'];
            return name == 'x' ? out({'error': 'name', 'say': 'two letters at least.'}, 400) : out({'player': {'id': 'me', 'name': name}, 'token': 'secret'});
          case 'GET /v1/friends' when signedIn:
            return out({
              'me': {'id': 'me', 'name': 'asif', 'friend_code': 'BCDFGHJK'},
              'friends': [if (friends) {'id': 's', 'name': 'sam', 'played': 11, 'beat_them': 7, 'beat_you': 4, 'online': true, 'room': ''}],
              'requests': [if (!friends) {'id': 's', 'name': 'sam'}],
              'sent': <Object>[], 'blocked': <Object>[], 'invites': <Object>[],
            });
          case 'POST /v1/friend-requests/s/accept' when signedIn:
            friends = true;
            return out({});
          case 'POST /v1/rooms' || 'GET /v1/rooms/KRTVB' when signedIn:
            return out({'code': 'KRTVB', 'url': 'ws://x', 'ticket': 't', 'link': 'l'});
        }
        return out({'error': 'sign_in', 'say': 'who are you again?'}, 401);
      });
      final host = FakeHost();
      final store = await newStore();
      await store.saveOnline({'server': 'http://server.test'});
      final app = App(readCatalog(), readSkins(), store, GameSession(host, store), online: Online(store, client: client));
      await tester.pumpWidget(MaterialApp(theme: theme, home: MenuScreen(app)));
      await tester.pumpAndSettle();
      expect(asked, isEmpty, reason: 'nothing goes out before somebody asks for friends');
      if (join == null) {
        await tester.tap(find.text('with friends'));
      } else {
        app.link.value = Uri.parse(join);
        openInvite(tester.state<NavigatorState>(find.byType(Navigator)), app);
      }
      await tester.pumpAndSettle();
      return (host, store, asked);
    }

    Future<void> signUp(WidgetTester tester, String name, String button) async {
      await tester.enterText(find.byType(TextField), name);
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
    }

    testWidgets('a name is enough, and a bad one is explained', (tester) async {
      final (_, store, _) = await open(tester);
      await signUp(tester, 'x', 'that is me');
      expect(find.text('two letters at least.'), findsOneWidget);
      await signUp(tester, 'asif', 'that is me');
      expect(find.text('create a room'), findsOneWidget);
      expect(store.online['tokens'], {'http://server.test': 'secret'});

      await tester.tap(find.text('yes'));
      await tester.pumpAndSettle();
      expect(find.text('online · you 7, sam 4'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an invite asks for a name and goes straight in', (tester) async {
      final (host, _, _) = await open(tester, join: 'https://server.test/r/KRTVB');
      host.ready();
      await signUp(tester, 'asif', 'join KRTVB');
      expect(host.types.last, 'open_race');
      expect((host.sent.last['payload']! as Map)['ticket'], 't');

      host.emit('race_opened');
      await tester.binding.handlePopRoute();
      expect(host.types.last, 'race_back');
      host.emit('race_action', {'action': 'share', 'text': 'i won'});
      await tester.pump();
      expect(host.shared, ['i won']);
      host.emit('navigation_requested', {'target': 'exit'});
      await tester.pumpAndSettle();
      expect(host.types.last, 'suspend_runtime');
      expect(find.text('create a room'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    test('a sleeping server is waited for, and asked only once it is awake', () async {
      Online.pause = Duration.zero;
      final store = await newStore();
      final asked = <String>[];
      final online = Online(store, client: MockClient((r) async {
        asked.add('${r.method} ${r.url.path}');
        return asked.length < 4 ? http.Response('<html>one moment</html>', asked.length == 1 ? 502 : 200)
            : http.Response(r.url.path == '/healthz' ? 'ok\n' : '{"token": "one"}', 200);
      }));
      await online.setServer('https://free.test');
      await online.signUp('asif');
      expect(asked, [...List.filled(4, 'GET /healthz'), 'POST /v1/guest', 'GET /v1/friends']);
    });

    test('without internet nobody waits for a server to wake up', () async {
      final online = Online(await newStore(), client: MockClient((r) async => throw http.ClientException('no')));
      await online.setServer('https://free.test');
      await expectLater(online.newRoom(), throwsA(isA<Refused>().having((e) => e.code, 'code', 'offline')));
    });

    test('a token goes only to the server it came from', () async {
      final store = await newStore();
      final seen = <String?>[];
      final online = Online(store, client: MockClient((r) async {
        seen.add(r.headers['Authorization']);
        return http.Response('{"token": "one"}', 200);
      }));
      await online.setServer('one.test:8080/');
      expect(online.server, 'http://one.test:8080');
      await online.signUp('asif');
      await online.setServer('two.test');
      expect(online.known, false);
      await online.newRoom();
      expect(seen.last, null);
      await online.setServer('one.test:8080');
      expect(online.known, true);
    });
  });

  group('accounts', () {
    /// A server that wants an account. "proof" is from somebody it does not know,
    /// until they have said their name.
    Future<(FakeHost, Store, FakeSignIn, List<Map<String, Object?>>)> open(WidgetTester tester, {bool title = true, String? token}) async {
      tester.view.physicalSize = const Size(400, 1500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final proofs = <Map<String, Object?>>[];
      final client = MockClient((r) async {
        http.Response out(Object o, [int code = 200]) => http.Response(jsonEncode(o), code);
        final auth = r.headers['Authorization'];
        switch ('${r.method} ${r.url.path}') {
          case 'GET /healthz':
            return http.Response('ok', 200);
          case 'POST /v1/sign-in':
            final body = jsonDecode(r.body) as Map<String, Object?>;
            proofs.add({...body, 'auth': auth});
            if (body['name'] == 'x') return out({'error': 'bad_name', 'say': 'two letters at least.'}, 400);
            if (body['name'] == null && auth != 'Bearer guest') return out({'new': true});
            return out({'player': {'id': 'me', 'name': 'asif'}, 'token': 'secret'});
          case _ when auth == 'Bearer guest':
            return out({'error': 'account', 'say': 'sign in first.'}, 403);
          case 'GET /v1/friends':
            return out({'me': {'id': 'me', 'name': 'asif', 'friend_code': 'BCDFGHJK'}, 'friends': <Object>[], 'requests': <Object>[], 'sent': <Object>[], 'blocked': <Object>[], 'invites': <Object>[]});
          case 'GET /v1/matches':
            return out({'matches': <Object>[]});
        }
        return out({});
      });
      final host = FakeHost(), store = await newStore(), phone = FakeSignIn([Way.apple, Way.google]);
      await store.saveOnline({'server': 'https://server.test', if (token != null) 'tokens': {'https://server.test': token}});
      if (!title) await store.recordRun({'run_id': 'a', 'level_id': 'w01_l01', 'moves': 9, 'par': 9, 'seconds': 3});
      final app = App(readCatalog(), readSkins(), store, GameSession(host, store), online: Online(store, client: client, signIn: phone));
      await tester.pumpWidget(WrongWayApp(app, splash: false));
      await tester.pumpAndSettle();
      await tester.tap(find.text(title ? 'tap anywhere' : 'with friends'));
      await tester.pumpAndSettle();
      return (host, store, phone, proofs);
    }

    Future<void> tap(WidgetTester tester, String text) async {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    testWidgets('the first start offers an account, and skip goes to the first level', (tester) async {
      final (host, store, phone, proofs) = await open(tester);
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.text('Continue with Apple'), findsOneWidget);
      await tap(tester, 'skip');
      host.ready();
      expect(host.types.last, 'load_level');
      expect([...phone.asked, ...proofs], isEmpty);
      expect(store.online['asked'], true);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('signing in at the first start asks for a name, then starts the first level', (tester) async {
      final (host, store, phone, proofs) = await open(tester);
      phone.answer = null; // closes Google's window
      await tap(tester, 'Continue with Google');
      expect(proofs, isEmpty);
      phone.answer = 'proof';
      await tap(tester, 'Continue with Apple');
      await tester.enterText(find.byType(TextField), 'x');
      await tap(tester, 'that is me');
      expect(find.text('two letters at least.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'asif');
      await tap(tester, 'that is me');
      expect(proofs.last, {'with': 'apple', 'token': 'proof', 'name': 'asif', 'auth': null});
      expect(store.online['tokens'], {'https://server.test': 'secret'});
      host.ready();
      expect(host.types.last, 'load_level');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('friends need an account, and signing out takes it off the phone', (tester) async {
      final (_, store, phone, _) = await open(tester, title: false);
      expect(find.text('create a room'), findsNothing);
      await tap(tester, 'Continue with Google');
      await tester.enterText(find.byType(TextField), 'asif');
      await tap(tester, 'that is me');
      expect(find.text('create a room'), findsOneWidget);
      await tap(tester, 'you: asif');
      await tap(tester, 'sign out');
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(store.online['tokens'], isEmpty);
      expect(phone.forgotten, 1);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a guest from before signs in and stays who they are', (tester) async {
      final (_, store, _, proofs) = await open(tester, title: false, token: 'guest');
      expect(find.text('create a room'), findsNothing);
      await tap(tester, 'Continue with Google');
      expect(proofs.single['auth'], 'Bearer guest');
      expect(find.text('create a room'), findsOneWidget);
      expect(store.online['tokens'], {'https://server.test': 'secret'});
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('a runtime that had to start again opens the same level', (tester) async {
    final (host, _) = await openMenu(tester, []);
    host.ready();
    final level = host.sent.last;
    host.parts.add(0);
    host.ready();
    expect(host.sent.last, level);
    expect(host.types.sublist(host.types.length - 2), ['initialize_game', 'load_level']);
    await tester.pumpWidget(const SizedBox());
  });
}
