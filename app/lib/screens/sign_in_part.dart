import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart' show SignInWithAppleButton, SignInWithAppleButtonStyle;

import '../main.dart';
import '../online/api.dart';
import '../online/google_button.dart';
import '../online/sign_in.dart';
import '../ui.dart';
import 'friends_screen.dart';

/// Asks somebody new for an account, before their first level. No is fine.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen(this.app, {super.key});
  final App app;

  @override
  Widget build(BuildContext context) => BarePage(title: 'bring friends', children: [
        const Text('sign in and you can race them, all the way up, with things to throw.', style: TextStyle(fontSize: 17, height: 1.4)),
        const SizedBox(height: 24),
        SignInPart(app, onDone: () => Navigator.pop(context)),
        const SizedBox(height: 24),
        const Dim('the levels need no account.'),
        const SizedBox(height: 10),
        BlockButton('skip', onPressed: () => Navigator.pop(context)),
      ]);
}

/// The buttons, and then a name for whoever is new here.
class SignInPart extends StatefulWidget {
  const SignInPart(this.app, {super.key, required this.onDone, this.go = 'that is me'});
  final App app;
  final VoidCallback onDone;

  /// What the button under the name says.
  final String go;

  @override
  State<SignInPart> createState() => _SignInPartState();
}

class _SignInPartState extends State<SignInPart> {
  final _name = TextEditingController();
  StreamSubscription<String>? _button;

  /// Proof of who they are, while we ask for a name.
  (Way, String)? _proof;
  bool _busy = false;
  String _say = '';

  Online get _online => widget.app.online;

  @override
  void initState() {
    super.initState();
    // A sleeping server gets a head start while somebody picks an account.
    unawaited(_online.wake());
    _button = _online.signIn.fromButton.listen((token) => _enter((Way.google, token)), onError: (Object e) {
      debugPrint('$e');
      if (mounted) setState(() => _say = 'google did not answer. load the page again.');
    });
  }

  @override
  void dispose() {
    unawaited(_button?.cancel());
    _name.dispose();
    super.dispose();
  }

  Future<void> _do(Future<void> Function() work) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _say = '';
    });
    var say = '';
    try {
      await work();
    } on Refused catch (e) {
      say = e.say;
      if (e.code == 'bad_sign_in') _proof = null; // it ran out: start again
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _say = say;
      });
    }
    if (mounted && _online.known) widget.onDone();
  }

  void _ask(Way way) => _do(() async {
        final token = await _online.signIn.ask(way);
        if (token != null) await _send((way, token));
      });

  void _enter((Way, String) proof) => _do(() => _send(proof));

  Future<void> _send((Way, String) proof, [String? name]) async {
    if (!await _online.enter(proof.$1, proof.$2, name: name)) _proof = proof;
  }

  void _named() {
    final proof = _proof;
    if (proof != null) _do(() => _send(proof, _name.text.trim()));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _online,
        builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_busy || _say != '')
            Semantics(
              liveRegion: true,
              child: Container(
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.all(12),
                color: charcoal,
                child: Text(_busy ? (_online.waking ? 'the server was asleep. it needs about a minute.' : 'one moment.') : _say,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
            ),
          if (_proof == null)
            for (final way in _online.signIn.ways)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: switch (way) {
                  Way.google when kIsWeb => LayoutBuilder(builder: (_, box) => Center(child: SizedBox(height: 44, child: googleButton(box.maxWidth)))),
                  Way.google => _GoogleButton(_busy ? null : () => _ask(way)),
                  Way.apple => SignInWithAppleButton(
                      onPressed: _busy ? null : () => _ask(way),
                      text: 'Continue with Apple',
                      height: 52,
                      style: SignInWithAppleButtonStyle.white,
                      borderRadius: BorderRadius.zero),
                },
              )
          else ...[
            const Text('what do we call you?', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            Field(_name, 'your name', length: 12, onDone: _named),
            BlockButton(widget.go, look: Look.primary, onPressed: _busy ? null : _named),
          ],
          Legal(widget.app),
        ]),
      );
}

/// As Google wants it: their colors, their words.
class _GoogleButton extends StatelessWidget {
  const _GoogleButton(this.onPressed);
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 52,
        child: TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(backgroundColor: white, shape: const RoundedRectangleBorder()),
          child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Image(image: AssetImage('assets/google.png'), width: 20, height: 20, excludeFromSemantics: true),
            SizedBox(width: 10),
            Flexible(child: Text('Continue with Google', style: TextStyle(color: Color(0xFF1F1F1F), fontSize: 20, fontWeight: FontWeight.w500))),
          ]),
        ),
      );
}
