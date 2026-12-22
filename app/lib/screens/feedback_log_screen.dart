import 'dart:collection';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../main.dart';
import '../ui.dart';

class FeedbackLogScreen extends StatefulWidget {
  const FeedbackLogScreen(this.app, {super.key});
  final App app;

  @override
  State<FeedbackLogScreen> createState() => _FeedbackLogScreenState();
}

class _FeedbackLogScreenState extends State<FeedbackLogScreen> {
  String _copy = 'copy all as text';

  Future<void> _copyAll() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.app.store.exportFeedback()));
      _copy = 'copied. paste it in the chat.';
    } on Exception {
      _copy = 'copying was blocked here';
    }
    if (mounted) setState(() {});
  }

  /// Level id to tries, falls and seconds.
  Map<String, (num, num, num)> _perLevel(Iterable<Map<String, Object?>> plays) {
    num of(Map<String, Object?> p, String key) => switch (p[key]) { final num n => n, _ => 0 };
    final out = SplayTreeMap<String, (num, num, num)>();
    for (final p in plays) {
      out.update('${p['level_id']}', (v) => (v.$1 + of(p, 'attempts'), v.$2 + of(p, 'fails'), v.$3 + of(p, 'seconds_played')),
          ifAbsent: () => (of(p, 'attempts'), of(p, 'fails'), of(p, 'seconds_played')));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.app.store,
        builder: (context, _) {
          final records = widget.app.store.feedback;
          final plays = widget.app.store.plays;
          return BarePage(title: 'saved feedback', children: [
            if (records.isEmpty && plays.isEmpty) const Dim('nothing yet. play something.'),
            if (records.isNotEmpty || plays.isNotEmpty) ...[
              BlockButton(_copy, look: Look.primary, onPressed: _copyAll),
              ConfirmButton('delete all', 'really delete all of it?', onConfirmed: widget.app.store.clearPlaytest),
              const Dim('tries, falls and minutes per level. the copy has every run.'),
              const SizedBox(height: 6),
            ],
            for (final e in _perLevel(plays).entries)
              KeyValue.text(widget.app.catalog.levelName(e.key),
                  '${e.value.$1} · ${e.value.$2} · ${(e.value.$3 / 60).toStringAsFixed(1)} min'),
            for (final r in records.reversed)
              Container(
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.all(14),
                color: charcoal,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${widget.app.catalog.levelName('${r['level_id']}')} · ${r['mechanic_id']}${r['mechanic_version'] == null ? '' : ' v${r['mechanic_version']}'}',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text([
                    for (final e in (r['ratings'] as Map? ?? {}).entries) '${e.key} ${e.value}',
                    if (r['would_replay'] != null) r['would_replay'] == true ? 'would replay' : 'would not replay',
                  ].join(' · ')),
                  if ('${r['note'] ?? ''}'.isNotEmpty) Text('${r['note']}'),
                  Dim('${r['at']} · build ${r['app_build']} · ${r['platform']}'),
                ]),
              ),
          ]);
        },
      );
}
