import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../build_info.dart';
import '../data/store.dart';
import 'sign_in.dart';

/// Something the server, or the way to it, did not like. [say] is for the player.
class Refused implements Exception {
  const Refused(this.code, this.say);
  final String code, say;
  @override
  String toString() => say;
}

class Person {
  Person(Map<String, Object?> j) : id = '${j['id']}', name = '${j['name']}';
  final String id, name;
}

class Friend extends Person {
  Friend(super.j)
      : online = j['online'] == true,
        room = '${j['room'] ?? ''}',
        played = _int(j['played']),
        beatThem = _int(j['beat_them']),
        beatYou = _int(j['beat_you']);
  final bool online;

  /// The code of a room they are in, if there is a place for you.
  final String room;
  final int played, beatThem, beatYou;
}

class Invite {
  Invite(Map<String, Object?> j) : fromId = '${j['from_id']}', from = '${j['from']}', code = '${j['code']}';
  final String fromId, from, code;
}

int _int(Object? v) => v is num ? v.toInt() : 0;

/// Everything about playing with friends that is not the race itself. Nothing
/// here runs until somebody opens "with friends" for the first time.
class Online extends ChangeNotifier {
  Online(this.store, {http.Client? client, SignIn? signIn}) : _http = client ?? http.Client(), signIn = signIn ?? PhoneSignIn();

  final Store store;
  final SignIn signIn;
  final http.Client _http;
  Timer? _timer;
  int _watchers = 0;

  Person? me;
  String friendCode = '';
  List<Friend> friends = [];
  List<Person> requests = [], sent = [], blocked = [];
  List<Invite> invites = [];

  /// Set while the server cannot be reached.
  String? trouble;

  String get server {
    if (labEnabled && store.online['server'] is String) return store.online['server']! as String;
    if (defaultServer != '') return defaultServer;
    // The browser version comes from the server itself.
    return kIsWeb && Uri.base.path.startsWith('/play/') ? Uri.base.origin : '';
  }

  bool get available => server != '' || labEnabled;

  /// One account per server. A token is never shown to another one.
  String? get _token => switch (store.online['tokens']) { final Map<String, Object?> all => all[server] as String?, _ => null };

  Future<void> _keep(String? token) {
    final all = {...?(store.online['tokens'] as Map<String, Object?>?)}..remove(server);
    if (token != null) all[server] = token;
    return store.saveOnline({...store.online, 'tokens': all});
  }

  bool get known => _token != null && !_guest;

  /// This phone's player has no account, and the server wants one. The token
  /// stays, because signing in with it keeps the name and the friends.
  bool _guest = false;

  /// Whether this server wants a Google or Apple account. One on somebody's own
  /// computer does not.
  bool get accounts => signIn.ways.isNotEmpty && server.startsWith('https://');

  Future<void> setServer(String address) {
    var text = address.trim();
    while (text.endsWith('/')) {
      text = text.substring(0, text.length - 1);
    }
    if (text != '' && !text.contains('://')) text = 'http://$text';
    _answered = null;
    return store.saveOnline({...store.online, 'server': text}).then((_) => _forget());
  }

  void _forget() {
    _guest = false;
    me = null;
    friendCode = '';
    friends = [];
    requests = sent = blocked = [];
    invites = [];
    notifyListeners();
  }

  /// Set while a server that sleeps when nobody plays is starting. Free hosts
  /// need about a minute for that, and answer with a page of their own, or not
  /// at all, until then.
  bool waking = false;

  /// How long to wait for it, and how long between two tries.
  static Duration patience = const Duration(seconds: 100), pause = const Duration(seconds: 3);

  Future<Map<String, Object?>> _ask(String method, String path, [Map<String, Object?>? body]) async {
    // Only a server that is known to be awake gets a request that changes something.
    await wake();
    return _askOnce(method, path, body);
  }

  Future<void> wake() async {
    if (!_awake) await (_starting ??= _wake().whenComplete(() => _starting = null));
  }

  Future<void>? _starting;
  DateTime? _answered;
  bool get _awake => _answered != null && DateTime.now().difference(_answered!) < const Duration(minutes: 10);

  Future<void> _wake() async {
    final base = Uri.tryParse(server);
    if (base == null || !base.hasAuthority) return;
    // A server at home never sleeps. If it does not answer, it is not there.
    if (base.scheme != 'https') return;
    final until = DateTime.now().add(patience);
    final slow = Timer(const Duration(seconds: 4), () {
      waking = true;
      notifyListeners();
    });
    try {
      while (true) {
        try {
          final r = await _http.get(Uri.parse('$server/healthz')).timeout(const Duration(seconds: 30));
          if (r.statusCode == 200 && r.body.trim() == 'ok') {
            _answered = DateTime.now();
            return;
          }
        } on http.ClientException {
          return; // no internet, which waiting does not fix
        } on TimeoutException {
          // Not yet.
        }
        if (DateTime.now().isAfter(until)) return;
        await Future<void>.delayed(pause);
      }
    } finally {
      slow.cancel();
      if (waking) {
        waking = false;
        notifyListeners();
      }
    }
  }

  Future<Map<String, Object?>> _askOnce(String method, String path, [Map<String, Object?>? body]) async {
    final base = Uri.tryParse(server);
    if (base == null || !base.hasAuthority) throw const Refused('no_server', 'there is no server yet.');
    final r = http.Request(method, Uri.parse('$server$path'))
      ..headers['X-App'] = '$appNumber'
      ..headers['Content-Type'] = 'application/json';
    if (_token case final token?) r.headers['Authorization'] = 'Bearer $token';
    if (body != null) r.body = jsonEncode(body);
    final http.Response answer;
    final Object? data;
    try {
      answer = await http.Response.fromStream(await _http.send(r)).timeout(const Duration(seconds: 12));
      data = jsonDecode(utf8.decode(answer.bodyBytes));
    } on Exception {
      throw const Refused('offline', 'we could not reach the server. it might be us.');
    }
    final map = data is Map<String, Object?> ? data : const <String, Object?>{};
    if (map.isNotEmpty || answer.statusCode == 200) _answered = DateTime.now();
    if (answer.statusCode == 200) return map;
    if (map['error'] == 'sign_in') {
      await _keep(null);
      _forget();
    }
    if (map['error'] == 'account' && !_guest) {
      _guest = true;
      notifyListeners();
    }
    throw Refused('${map['error']}', '${map['say'] ?? 'we broke something. try again.'}');
  }

  Future<void> signUp(String name) async {
    final out = await _ask('POST', '/v1/guest', {'name': name});
    await _keep('${out['token']}');
    await refresh();
  }

  /// False if this account is new here and needs a [name] first.
  Future<bool> enter(Way way, String proof, {String? name}) async {
    final out = await _ask('POST', '/v1/sign-in', {'with': way.name, 'token': proof, 'name': ?name});
    if (out['new'] == true) return false;
    await _keep('${out['token']}');
    _guest = false;
    await refresh();
    return true;
  }

  /// Leaves this phone. The account stays.
  Future<void> signOut() async {
    await _ask('DELETE', '/v1/sign-in');
    await signIn.forget();
    await _keep(null);
    _forget();
  }

  Future<void> rename(String name) => _then(_ask('PATCH', '/v1/me', {'name': name}));

  Future<void> deleteAccount() async {
    await _ask('DELETE', '/v1/me');
    await signIn.forget();
    await _keep(null);
    _forget();
  }

  Future<void> _then(Future<void> work) async {
    await work;
    await refresh();
  }

  static List<T> _list<T>(Object? from, T Function(Map<String, Object?>) make) =>
      from is List ? [for (final x in from) if (x is Map<String, Object?>) make(x)] : [];

  /// Never throws: a list that is a little old is better than none.
  Future<void> refresh() async {
    if (!known) return;
    try {
      final all = await _ask('GET', '/v1/friends');
      if (all['me'] case final Map<String, Object?> j) {
        me = Person(j);
        friendCode = '${j['friend_code']}';
      }
      friends = _list(all['friends'], Friend.new);
      // Whoever you can play with now comes first.
      int rank(Friend f) => f.room != '' ? 0 : (f.online ? 1 : 2);
      friends.sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : a.name.compareTo(b.name));
      requests = _list(all['requests'], Person.new);
      sent = _list(all['sent'], Person.new);
      blocked = _list(all['blocked'], Person.new);
      invites = _list(all['invites'], Invite.new);
      trouble = null;
    } on Refused catch (e) {
      trouble = e.say;
    }
    notifyListeners();
  }

  /// Keeps the lists fresh while a screen shows them.
  void watch() {
    _watchers++;
    unawaited(refresh());
    _timer ??= Timer.periodic(const Duration(seconds: 15), (_) => refresh());
  }

  void unwatch() {
    if (--_watchers > 0) return;
    _timer?.cancel();
    _timer = null;
  }

  Future<Map<String, Object?>> newRoom() => _ask('POST', '/v1/rooms');
  Future<Map<String, Object?>> findRoom(String code) => _ask('GET', '/v1/rooms/${Uri.encodeComponent(code)}');

  /// True if that made you friends at once, because they had asked you.
  Future<bool> addFriend({String? id, String? code}) async {
    final out = await _ask('POST', '/v1/friend-requests', {'player_id': ?id, 'friend_code': ?code});
    await refresh();
    return out['friends'] == true;
  }

  Future<void> accept(String id) => _then(_ask('POST', '/v1/friend-requests/$id/accept'));
  Future<void> ignore(String id) => _then(_ask('DELETE', '/v1/friend-requests/$id'));
  Future<void> unfriend(String id) => _then(_ask('DELETE', '/v1/friends/$id'));
  Future<void> block(String id) => _then(_ask('POST', '/v1/blocks', {'player_id': id}));
  Future<void> unblock(String id) => _then(_ask('DELETE', '/v1/blocks/$id'));
  Future<void> report(String id) => _ask('POST', '/v1/reports', {'player_id': id, 'reason': 'name'});
  Future<void> invite(String id, String room) => _ask('POST', '/v1/invites', {'player_id': id, 'code': room});
  Future<void> dismiss(String id) => _then(_ask('DELETE', '/v1/invites/$id'));
  Future<List<Map<String, Object?>>> history() async => _list((await _ask('GET', '/v1/matches'))['matches'], (j) => j);

  @override
  void dispose() {
    _timer?.cancel();
    _http.close();
    super.dispose();
  }
}

/// The room code in a link such as https://x/r/KRTVB, wrongway://r/KRTVB or
/// .../play/?room=KRTVB.
String? codeIn(Uri link) {
  final parts = [if (link.scheme == 'wrongway') link.host, ...link.pathSegments];
  final at = parts.indexOf('r');
  final code = (link.queryParameters['room'] ?? (at >= 0 && at + 1 < parts.length ? parts[at + 1] : '')).toUpperCase();
  return RegExp(r'^[B-DF-HJ-NP-TV-XZ]{5}$').hasMatch(code) ? code : null;
}

/// An invite to a room, or in lab builds the address of somebody's own server.
bool isInvite(Uri link) => codeIn(link) != null || (labEnabled && link.scheme == 'wrongway' && link.queryParameters['server'] != null);
