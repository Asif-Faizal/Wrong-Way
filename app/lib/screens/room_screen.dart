import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../game_session.dart';
import '../main.dart';
import '../online/api.dart';
import '../ui.dart';

/// Underneath a room. The runtime covers this and holds the connection. What it
/// needs from an account, such as adding a friend, is done here.
class RoomScreen extends StatefulWidget {
  const RoomScreen(this.app, this.room, {super.key});
  final App app;

  /// The server's answer: code, url, ticket, link.
  final Map<String, Object?> room;

  @override
  State<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends State<RoomScreen> {
  late final StreamSubscription<String> _nav;
  late final StreamSubscription<Map<String, Object?>> _asks;
  bool _leaving = false;

  GameSession get _session => widget.app.session;
  Online get _online => widget.app.online;

  @override
  void initState() {
    super.initState();
    _nav = _session.navigation.listen((_) => _leave());
    _asks = _session.raceActions.listen(_act);
    _online.watch();
    _online.addListener(_tellFriends);
    WidgetsBinding.instance.addPostFrameCallback((_) => _session.openRace({
          'url': widget.room['url'],
          'ticket': widget.room['ticket'],
          'friends': _friends(),
        }));
  }

  @override
  void dispose() {
    _online.removeListener(_tellFriends);
    _online.unwatch();
    _nav.cancel();
    _asks.cancel();
    super.dispose();
  }

  List<Map<String, Object?>> _friends() => [
        for (final f in _online.friends) {'id': f.id, 'name': f.name, 'online': f.online},
        // Asked already: no plus next to their name.
        for (final p in _online.sent) {'id': p.id, 'name': p.name, 'online': false},
      ];

  void _tellFriends() {
    _session.raceFriends(_friends());
  }

  Future<void> _act(Map<String, Object?> a) async {
    final id = '${a['player_id']}', name = '${a['name']}';
    try {
      final note = switch (a['action']) {
        'share' => await _session.host.share('${a['text']}') ? '' : 'copied.',
        'invite' => await _online.invite(id, '${a['code']}').then((_) => '$name can see it now.'),
        'add_friend' => await _online.addFriend(id: id) ? 'you and $name are friends now.' : 'asked $name. now it is up to them.',
        'block' => await _online.block(id).then((_) => 'you will not meet $name again after this.'),
        'report' => await _online.report(id).then((_) => 'told us. thank you.'),
        _ => '',
      };
      if (note != '') _session.raceNote(note);
    } on Refused catch (e) {
      _session.raceNote(e.say);
    }
  }

  Future<void> _leave() async {
    if (_leaving) return;
    _leaving = true;
    await _session.leave();
    if (!mounted) return;
    final route = ModalRoute.of(context)!;
    route.isCurrent ? Navigator.pop(context) : Navigator.removeRoute(context, route);
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _session.raceOpen && _session.error == null ? _session.raceBack() : _leave();
        },
        child: Scaffold(
          body: ListenableBuilder(
            listenable: _session,
            builder: (context, _) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: _session.error == null
                    // Not once it runs: this would flash by when the game leaves.
                    ? Dim(_session.ready ? '' : 'loading')
                    : Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(_session.error!, textAlign: TextAlign.center),
                        const SizedBox(height: 20),
                        BlockButton('back', onPressed: _leave),
                      ]),
              ),
            ),
          ),
        ),
      );
}
