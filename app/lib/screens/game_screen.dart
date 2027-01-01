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
  const GameScreen(this.app,
      {super.key, required this.levels, this.start = 0, this.mechanic, this.params = const {}, this.exitLabel = 'done'});

  final App app;

  /// Played in order: "next" goes to the following one.
  final List<String> levels;
  final int start;

  /// Set when the levels are tests of one mechanic in the lab.
  final Mechanic? mechanic;
  final String exitLabel;
  final Map<String, Object?> params;

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> {
  late int _at = widget.start;
  late final StreamSubscription<String> _nav;
  bool _leaving = false;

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
        widget.levels[_at],
        params: widget.params,
        help: widget.mechanic == null,
        canSkip: widget.levels[_at] != widget.app.catalog.order.last,
        nav: [
          if (_at + 1 < widget.levels.length) const NavChoice('next', 'next', primary: true),
          if (labEnabled) const NavChoice('feedback', 'rate this one'),
          NavChoice('exit', widget.exitLabel, primary: _at + 1 == widget.levels.length),
        ],
      );

  /// The runtime's card stays up until it has been hidden, so on a slow phone
  /// "world map" can be pressed several times. Only the first press counts.
  Future<void> _go(String target) async {
    if (_leaving) return;
    switch (target) {
      case 'next' when _at + 1 < widget.levels.length:
        _at++;
        _play();
      case 'feedback':
        _leaving = true;
        await _session.leave();
        if (!mounted) return;
        final again = await Navigator.push<bool>(
          context,
          MaterialPageRoute(builder: (_) => FeedbackScreen(widget.app, mechanic: widget.mechanic,
              levelId: widget.levels[_at], params: widget.params, metrics: _session.lastMetrics)),
        );
        if (!mounted) return;
        if (again ?? false) {
          _leaving = false;
          _play();
        } else {
          _close();
        }
      default:
        _leaving = true;
        await _session.leave();
        if (mounted) _close();
    }
  }

  /// Takes away this screen and never another one. With every screen gone the
  /// app is black and nothing can be pressed.
  void _close() {
    final route = ModalRoute.of(context)!;
    route.isCurrent ? Navigator.pop(context) : Navigator.removeRoute(context, route);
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
                    // Not once it runs: this would flash by when the game leaves.
                    ? Dim(_session.ready ? '' : 'loading')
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
