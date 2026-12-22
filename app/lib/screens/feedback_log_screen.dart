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
  bool _confirming = false;

  Future<void> _copyAll() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.app.store.exportFeedback()));
      _copy = 'copied. paste it in the chat.';
    } on Exception {
      _copy = 'copying was blocked here';
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.app.store,
        builder: (context, _) {
          final records = widget.app.store.feedback;
          return BarePage(title: 'saved feedback', children: [
            if (records.isEmpty) const Dim('nothing yet. play a test, then "rate this one".'),
            if (records.isNotEmpty) ...[
              BlockButton(_copy, look: Look.primary, onPressed: _copyAll),
              BlockButton(_confirming ? 'really delete all ${records.length}?' : 'delete all', look: Look.quiet, onPressed: () {
                if (_confirming) widget.app.store.clearFeedback();
                setState(() => _confirming = !_confirming);
              }),
            ],
            for (final r in records.reversed)
              Container(
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.all(14),
                color: charcoal,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${widget.app.catalog.levelName('${r['level_id']}')} · ${r['mechanic_id']} v${r['mechanic_version']}',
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
