import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../build_info.dart';
import '../data/catalog.dart';
import '../main.dart';
import '../ui.dart';

/// Pops true for "play again", false for "done".
class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen(this.app,
      {super.key, this.mechanic, required this.levelId, this.params = const {}, this.metrics});

  final App app;

  /// Null when the level was played as part of a world.
  final Mechanic? mechanic;
  final String levelId;
  final Map<String, Object?> params;
  final Map<String, Object?>? metrics;

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  static const _questions = {
    'fun': 'fun',
    'clear': 'clear: did you understand the rule?',
    'unfair': 'unfair: did it feel cheap?',
    'clever': 'clever: did the trick get you?',
  };

  final _ratings = <String, int>{};
  bool? _replay;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _save({required bool again}) async {
    final m = widget.mechanic;
    final session = widget.app.session;
    await widget.app.store.addFeedback({
      'at': DateTime.now().toUtc().toIso8601String(),
      'app_build': appBuild,
      'runtime_version': session.runtimeVersion,
      'godot_version': session.godotVersion,
      'platform': kIsWeb ? 'web on ${defaultTargetPlatform.name}' : defaultTargetPlatform.name,
      'mechanic_id': m?.id ?? 'campaign',
      'mechanic_version': m?.version,
      'level_id': widget.levelId,
      'params': widget.params,
      'ratings': Map.of(_ratings),
      'would_replay': _replay,
      'note': _note.text.trim(),
      'metrics': widget.metrics,
    });
    if (mounted) Navigator.pop(context, again);
  }

  @override
  Widget build(BuildContext context) => BarePage(title: 'how was that?', children: [
        Dim('${[if (widget.mechanic case final m?) '${m.name} v${m.version}', widget.app.catalog.levelName(widget.levelId)].join(' · ')}\n'
            '1 is not at all, 5 is very. skip what you like.'),
        for (final q in _questions.entries) ...[
          const SizedBox(height: 18),
          Text(q.value, style: const TextStyle(fontSize: 16)),
          const SizedBox(height: 6),
          Row(children: [
            for (var n = 1; n <= 5; n++) ...[
              if (n > 1) const SizedBox(width: 6),
              Expanded(child: _choice('$n', '${q.key} $n', _ratings[q.key] == n, () => _ratings[q.key] = n)),
            ]
          ]),
        ],
        const SizedBox(height: 18),
        const Text('would you play it again?', style: TextStyle(fontSize: 16)),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(child: _choice('yes', 'replay yes', _replay ?? false, () => _replay = true)),
          const SizedBox(width: 6),
          Expanded(child: _choice('no', 'replay no', _replay == false, () => _replay = false)),
        ]),
        const SizedBox(height: 18),
        TextField(
          controller: _note,
          minLines: 3,
          maxLines: 6,
          decoration: const InputDecoration(
              hintText: 'what felt good, confusing, broken or boring?',
              hintStyle: TextStyle(color: silver),
              border: OutlineInputBorder(borderRadius: BorderRadius.zero)),
        ),
        const SizedBox(height: 18),
        BlockButton('save · play again', look: Look.primary, onPressed: () => _save(again: true)),
        BlockButton('save · done', onPressed: () => _save(again: false)),
      ]);

  Widget _choice(String label, String semantics, bool on, VoidCallback pick) => Semantics(
        label: semantics,
        button: true,
        selected: on,
        excludeSemantics: true,
        child: InkWell(
          onTap: () => setState(pick),
          child: Container(
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: on ? white : black, border: Border.all(color: on ? white : silver)),
            child: Text(label, style: TextStyle(fontSize: 16, color: on ? black : white, fontWeight: FontWeight.w700)),
          ),
        ),
      );
}
