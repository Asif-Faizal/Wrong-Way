import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../build_info.dart';
import '../main.dart';
import '../online/api.dart';
import '../ui.dart';
import 'room_screen.dart';
import 'sign_in_part.dart';

/// Shows the invite in [App.link] and takes it away from there.
void openInvite(NavigatorState nav, App app) {
  final link = app.link.value;
  app.link.value = null;
  if (link == null) return;
  final server = labEnabled && link.scheme == 'wrongway' ? link.queryParameters['server'] : null;
  nav.push(cut<void>(FriendsScreen(app, join: codeIn(link), server: server)));
}

/// "with friends": an account or a name first, then rooms, invites and friends on one page.
class FriendsScreen extends StatefulWidget {
  const FriendsScreen(this.app, {super.key, this.join, this.server});
  final App app;

  /// A room to go straight into, from an invite link.
  final String? join;
  final String? server;

  @override
  State<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends State<FriendsScreen> {
  final _code = TextEditingController(), _friend = TextEditingController(), _name = TextEditingController(), _server = TextEditingController();
  late String? _join = widget.join;
  String _say = '';
  bool _busy = false, _address = false;

  App get _app => widget.app;
  Online get _online => _app.online;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final server = widget.server;
    if (server != null && server != _online.server) await _online.setServer(server);
    _server.text = _online.server;
    _online.watch();
    if (_online.known) await _goIn();
  }

  @override
  void dispose() {
    _online.unwatch();
    for (final c in [_code, _friend, _name, _server]) {
      c.dispose();
    }
    super.dispose();
  }

  /// One thing at a time, and whatever goes wrong is said on the page.
  Future<void> _do(Future<String?> Function() work) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _say = '';
    });
    var say = '';
    try {
      say = await work() ?? '';
    } on Refused catch (e) {
      say = e.say;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _say = say;
    });
  }

  /// Into the room from the link, if there was one.
  Future<void> _goIn() async {
    final code = _join;
    _join = null;
    if (code != null) await _enter(() => _online.findRoom(code));
  }

  Future<void> _enter(Future<Map<String, Object?>> Function() find) => _do(() async {
        final room = await find();
        if (!mounted) return null;
        FocusScope.of(context).unfocus();
        return Navigator.push<String>(context, cut<String>(RoomScreen(_app, room)));
      });

  Future<void> _signUp() async {
    await _do(() async {
      await _online.signUp(_name.text.trim());
      return null;
    });
    if (_online.known) await _goIn();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _online,
        builder: (context, _) => BarePage(title: 'with friends', children: [
          if (_online.waking || _say != '' || _online.trouble != null)
            Semantics(
              liveRegion: true,
              child: Container(
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.all(12),
                color: charcoal,
                child: Text(_online.waking ? 'the server was asleep. it needs about a minute.' : _say != '' ? _say : _online.trouble!, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
            ),
          if (_online.server == '' || _address) ..._serverPart() else if (!_online.known) ...(_online.accounts ? _accountPart() : _namePart()) else ..._main(),
          if (labEnabled && _online.server != '' && !_address)
            BlockButton('server: ${Uri.parse(_online.server).host}', look: Look.quiet, onPressed: () => setState(() => _address = true)),
        ]),
      );

  List<Widget> _serverPart() => [
        const Dim('test builds need the address of a server. it is written in the window that opens with the server, such as 192.168.1.5:8080. or open that address in this phone\'s browser and tap "open the app".'),
        const SizedBox(height: 12),
        Field(_server, 'server address', onDone: _useServer),
        BlockButton('use this server', look: Look.primary, onPressed: _busy ? null : _useServer),
      ];

  void _useServer() => _do(() async {
        await _online.setServer(_server.text);
        _server.text = _online.server;
        _address = false;
        await _online.refresh();
        return null;
      });

  List<Widget> _namePart() => [
        const Text('who are you?', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        Field(_name, 'your name', length: 12, onDone: _signUp),
        BlockButton(_join == null ? 'that is me' : 'join $_join', look: Look.primary, onPressed: _busy ? null : _signUp),
        Legal(_app),
      ];

  List<Widget> _accountPart() => [
        const Text('racing friends needs an account.', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 16),
        SignInPart(_app, go: _join == null ? 'that is me' : 'join $_join', onDone: _goIn),
      ];

  List<Widget> _main() => [
        for (final i in _online.invites)
          _Row('${i.from} is waiting for you.', [
            Small('join', () => _enter(() => _online.findRoom(i.code)), strong: true),
            Small('no', () => _do(() async {
                  await _online.dismiss(i.fromId);
                  return null;
                }), about: i.from),
          ]),
        BlockButton('create a room', look: Look.primary, onPressed: _busy ? null : () => _enter(_online.newRoom)),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Field(_code, 'code', length: 5, capitals: true, onDone: _joinTyped)),
          const SizedBox(width: 10),
          SizedBox(width: 120, child: BlockButton('join', onPressed: _busy ? null : _joinTyped)),
        ]),
        const SizedBox(height: 18),
        for (final p in _online.requests)
          _Row('${p.name} wants to be friends.', [
            Small('yes', () => _do(() async {
                  await _online.accept(p.id);
                  return null;
                }), strong: true, about: p.name),
            Small('ignore', () => _do(() async {
                  await _online.ignore(p.id);
                  return null;
                }), about: p.name),
          ]),
        if (_online.requests.isNotEmpty) const SizedBox(height: 18),
        const Text('friends', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        if (_online.friends.isEmpty)
          const Padding(padding: EdgeInsets.symmetric(vertical: 10), child: Dim('nobody yet. race somebody, then tap the plus next to their name.')),
        for (final f in _online.friends)
          _Row(
            f.name,
            [
              if (f.room != '') Small('join', () => _enter(() => _online.findRoom(f.room)), strong: true, about: f.name),
              Small('more', () => Navigator.push(context, cut<void>(FriendScreen(_app, f))), about: f.name),
            ],
            sub: '${f.room != '' ? 'in a room' : f.online ? 'online' : 'not here'}${f.played > 0 ? ' · you ${f.beatThem}, ${f.name} ${f.beatYou}' : ''}',
          ),
        for (final p in _online.sent) _Row(p.name, const [], sub: 'has not answered'),
        const SizedBox(height: 18),
        const Text('add somebody', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Field(_friend, 'friend code', length: 9, capitals: true, onDone: _add)),
          const SizedBox(width: 10),
          SizedBox(width: 120, child: BlockButton('add', onPressed: _busy ? null : _add)),
        ]),
        if (_online.friendCode != '') ...[
          Dim('your friend code is ${_online.friendCode}.'),
          Align(
            alignment: Alignment.centerLeft,
            child: Small('send it to somebody', () async {
              final sent = await _app.session.host.share('add me in wrong way. my friend code is ${_online.friendCode}.');
              if (!sent && mounted) setState(() => _say = 'copied.');
            }),
          ),
        ],
        const SizedBox(height: 18),
        BlockButton('you: ${_online.me?.name ?? '...'}', look: Look.quiet, onPressed: () => Navigator.push(context, cut<void>(AccountScreen(_app)))),
      ];

  void _joinTyped() => _enter(() => _online.findRoom(_code.text.trim().toUpperCase()));

  void _add() => _do(() async {
        final now = await _online.addFriend(code: _friend.text.trim());
        _friend.clear();
        return now ? 'you are friends now.' : 'asked. now it is up to them.';
      });
}

/// One friend: the score between you, and the ways out.
class FriendScreen extends StatelessWidget {
  const FriendScreen(this.app, this.friend, {super.key});
  final App app;
  final Friend friend;

  Future<void> _then(BuildContext context, Future<void> work) async {
    final nav = Navigator.of(context), bar = ScaffoldMessenger.of(context);
    try {
      await work;
      nav.pop();
    } on Refused catch (e) {
      bar.showSnackBar(SnackBar(content: Text(e.say)));
    }
  }

  @override
  Widget build(BuildContext context) => BarePage(title: friend.name, children: [
        KeyValue.text('races together', '${friend.played}'),
        KeyValue.text('you were ahead', '${friend.beatThem}'),
        KeyValue.text('${friend.name} was ahead', '${friend.beatYou}'),
        const SizedBox(height: 24),
        ConfirmButton('not friends anymore', 'remove ${friend.name}?', onConfirmed: () => _then(context, app.online.unfriend(friend.id))),
        ConfirmButton('report the name', 'tell us that this name is not ok?', onConfirmed: () => _then(context, app.online.report(friend.id))),
        ConfirmButton('block', 'never meet ${friend.name} again?', onConfirmed: () => _then(context, app.online.block(friend.id))),
      ]);
}

/// Your name, the last races, who you blocked, and the way to delete it all.
class AccountScreen extends StatefulWidget {
  const AccountScreen(this.app, {super.key});
  final App app;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  late final _name = TextEditingController(text: _online.me?.name);
  List<Map<String, Object?>>? _past;
  String _say = '';

  Online get _online => widget.app.online;

  @override
  void initState() {
    super.initState();
    _try(() async {
      _past = await _online.history();
      return '';
    });
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _try(Future<String> Function() work) async {
    String say;
    try {
      say = await work();
    } on Refused catch (e) {
      say = e.say;
    }
    if (mounted) setState(() => _say = say);
  }

  void _rename() => _try(() async {
        await _online.rename(_name.text.trim());
        return 'fine. you are ${_online.me?.name} now.';
      });

  static String _line(Map<String, Object?> m) {
    final at = DateTime.tryParse('${m['at']}')?.toLocal();
    final others = m['with'] is List ? (m['with']! as List).join(', ') : '';
    return '${at == null ? '' : '${at.day}.${at.month}. '}${others == '' ? 'with bots' : 'with $others'}';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _online,
        builder: (context, _) => BarePage(title: 'you', children: [
          if (_say != '') Padding(padding: const EdgeInsets.only(bottom: 14), child: Text(_say, style: const TextStyle(fontWeight: FontWeight.w700))),
          Field(_name, 'your name', length: 12, onDone: _rename),
          BlockButton('change name', onPressed: _rename),
          const SizedBox(height: 14),
          const Text('your last races', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          if (_past?.isEmpty ?? false) const Padding(padding: EdgeInsets.only(top: 8), child: Dim('none. that is one way not to lose.')),
          for (final m in (_past ?? const []).take(10)) KeyValue.text(_line(m), '${m['place']} of ${m['of']}'),
          if (_online.blocked.isNotEmpty) ...[
            const SizedBox(height: 24),
            const Text('blocked', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            for (final p in _online.blocked)
              _Row(p.name, [
                Small('unblock', () => _try(() async {
                      await _online.unblock(p.id);
                      return '';
                    }), about: p.name),
              ]),
          ],
          const SizedBox(height: 24),
          if (_online.accounts)
            BlockButton('sign out', onPressed: () => _try(() async {
                  await _online.signOut();
                  if (context.mounted) Navigator.pop(context);
                  return '';
                })),
          Row(children: [
            Small('the rules', () => widget.app.session.host.open('${_online.server}/terms')),
            const SizedBox(width: 20),
            Small('privacy', () => widget.app.session.host.open('${_online.server}/privacy')),
          ]),
          const SizedBox(height: 10),
          const Dim('deleting takes away your name, friends and scores for good. your levels stay.'),
          const SizedBox(height: 10),
          ConfirmButton('delete my account', 'delete it for good?', onConfirmed: () => _try(() async {
                await _online.deleteAccount();
                if (context.mounted) Navigator.pop(context);
                return '';
              })),
        ]),
      );
}

/// What somebody agrees to by going on.
class Legal extends StatelessWidget {
  const Legal(this.app, {super.key});
  final App app;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Dim('you need to be 13 or older. by going on you agree to the rules.'),
        Row(children: [
          Small('the rules', () => app.session.host.open('${app.online.server}/terms')),
          const SizedBox(width: 20),
          Small('privacy', () => app.session.host.open('${app.online.server}/privacy')),
        ]),
      ]);
}

class Field extends StatelessWidget {
  const Field(this.text, this.label, {super.key, this.length, this.capitals = false, this.onDone});
  final TextEditingController text;
  final String label;
  final int? length;
  final bool capitals;
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: text,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: capitals ? TextCapitalization.characters : TextCapitalization.none,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => onDone?.call(),
          inputFormatters: [if (length != null) LengthLimitingTextInputFormatter(length)],
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          cursorColor: white,
          decoration: InputDecoration(
            labelText: label,
            floatingLabelBehavior: FloatingLabelBehavior.never,
            labelStyle: const TextStyle(color: silver, fontWeight: FontWeight.w400),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
            enabledBorder: const OutlineInputBorder(borderRadius: BorderRadius.zero, borderSide: BorderSide(color: silver)),
            focusedBorder: const OutlineInputBorder(borderRadius: BorderRadius.zero, borderSide: BorderSide(color: white, width: 2)),
          ),
        ),
      );
}

/// A small button in a row. [about] tells screen readers whom it is about.
class Small extends StatelessWidget {
  const Small(this.label, this.onPressed, {super.key, this.strong = false, this.about});
  final String label;
  final String? about;
  final bool strong;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: EdgeInsets.symmetric(horizontal: strong ? 16 : 4),
          backgroundColor: strong ? white : null,
          foregroundColor: strong ? black : silver,
          shape: const RoundedRectangleBorder(),
        ),
        child: Text(label, semanticsLabel: about == null ? null : '$label, $about', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      );
}

class _Row extends StatelessWidget {
  const _Row(this.text, this.buttons, {this.sub});
  final String text;
  final String? sub;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 60),
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: charcoal))),
        child: Row(children: [
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              if (sub != null) Text(sub!, style: const TextStyle(fontSize: 14, color: silver)),
            ]),
          ),
          for (final b in buttons) ...[const SizedBox(width: 8), b],
        ]),
      );
}
