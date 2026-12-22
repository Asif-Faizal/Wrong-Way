import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../build_info.dart';
import '../data/catalog.dart';
import '../game_session.dart';
import '../main.dart';
import '../ui.dart';
import 'feedback_screen.dart';

/// The route underneath the Godot surface. While a level is up the runtime
/// covers this completely; it is only seen while loading or if hosting fails.
class GameScreen extends StatefulWidget {
  const GameScreen(this.app, {super.key, required this.mechanic, this.test = 0, this.params = const {}});

  final App app;
  final Mechanic mechanic;
  final int test;
  final Map<String, Object?> params;

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> {
  late int _test = widget.test;
  late final StreamSubscription<String> _nav;

  GameSession get _session => widget.app.session;

  @override
  void initState() {
    super.initState();
    _nav = _session.navigation.listen(_go);
    WidgetsBinding.instance.addPostFrameCallback((_) => _play());
  }

  @override
  void dispose() {
    _nav.cancel();
    super.dispose();
  }

  void _play() => _session.play(
        widget.mechanic.tests[_test],
        params: widget.params,
        nav: [
          if (_test + 1 < widget.mechanic.tests.length) const NavChoice('next', 'next', primary: true),
          if (labEnabled) const NavChoice('feedback', 'rate this one'),
          const NavChoice('exit', 'done'),
        ],
      );

  Future<void> _go(String target) async {
    switch (target) {
      case 'next' when _test + 1 < widget.mechanic.tests.length:
        _test++;
        _play();
      case 'feedback':
        await _session.leave();
        if (!mounted) return;
        final again = await Navigator.push<bool>(
          context,
          MaterialPageRoute(builder: (_) => FeedbackScreen(widget.app, mechanic: widget.mechanic,
              levelId: widget.mechanic.tests[_test], params: widget.params, metrics: _session.lastMetrics)),
        );
        if (!mounted) return;
        if (again ?? false) {
          _play();
        } else {
          Navigator.pop(context);
        }
      default:
        await _session.leave();
        if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          // Back pauses while playing. From a card, or before the start, it leaves.
          if (_session.playing && _session.error == null) {
            _session.pause();
          } else {
            _go('exit');
          }
        },
        child: Scaffold(
          body: ListenableBuilder(
            listenable: _session,
            builder: (context, _) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: _session.error == null
                    ? const Dim('loading')
                    : Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(_session.error!, textAlign: TextAlign.center),
                        const SizedBox(height: 20),
                        BlockButton('back', onPressed: () => _go('exit')),
                      ]),
              ),
            ),
          ),
        ),
      );
}
