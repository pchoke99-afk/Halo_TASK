import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'semester.dart';
import 'study.dart';

class StudyPanel extends StatelessWidget {
  const StudyPanel({super.key, required this.timer});
  final StudyTimer timer;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: timer,
    builder: (context, _) => Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: HaloColors.glass,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HaloColors.glassLine),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            timer.resting ? 'Break' : 'Focus',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: timer.resting ? HaloColors.good : HaloColors.accent,
            ),
          ),
          Text(
            timer.label,
            style: const TextStyle(
              fontSize: 40,
              height: 1.2,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: timer.running ? timer.pause : timer.start,
                  child: Text(
                    timer.running
                        ? 'Pause'
                        : timer.fresh
                        ? 'Start'
                        : 'Resume',
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Start over',
                onPressed: timer.fresh && !timer.resting ? null : timer.reset,
                icon: const Icon(Icons.replay),
              ),
              IconButton(
                tooltip: timer.resting ? 'Skip break' : 'Skip to break',
                onPressed: timer.skip,
                icon: const Icon(Icons.skip_next),
              ),
            ],
          ),
          if (timer.fresh) ...[
            const SizedBox(height: 10),
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: _Minutes(
                    label: 'Focus',
                    value: timer.focus,
                    most: StudyTimer.maxFocus,
                    onChanged: (value) => timer.setLengths(focus: value),
                  ),
                ),
                Expanded(
                  child: _Minutes(
                    label: 'Break',
                    value: timer.rest,
                    most: StudyTimer.maxRest,
                    onChanged: (value) => timer.setLengths(rest: value),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    ),
  );
}

class _Minutes extends StatefulWidget {
  const _Minutes({
    required this.label,
    required this.value,
    required this.most,
    required this.onChanged,
  });
  final String label;
  final int value, most;
  final ValueChanged<int> onChanged;

  @override
  State<_Minutes> createState() => _MinutesState();
}

class _MinutesState extends State<_Minutes> {
  late final _text = TextEditingController(text: '${widget.value}');

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _changed(String text) {
    final typed = int.tryParse(text);
    if (typed == null || typed < 1) return;
    final value = typed.clamp(1, widget.most);
    if (value != typed) _text.text = '$value';
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) => Focus(
    skipTraversal: true,
    // Left empty: show the length still in use.
    onFocusChange: (focused) {
      if (!focused) _text.text = '${widget.value}';
    },
    child: TextField(
      controller: _text,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(3),
      ],
      onChanged: _changed,
      decoration: InputDecoration(
        labelText: widget.label,
        suffixText: 'min',
        floatingLabelBehavior: FloatingLabelBehavior.always,
      ),
    ),
  );
}

class SemesterCard extends StatelessWidget {
  const SemesterCard({super.key, required this.now, this.graduation});
  final DateTime now;
  final DateTime? graduation;

  @override
  Widget build(BuildContext context) {
    final semester = semesterCountdown(now);
    final graduating = graduationCountdown(graduation, now);
    const muted = TextStyle(color: HaloColors.muted, fontSize: 12);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            semester.title,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          Text(semester.detail, style: muted),
          if (semester.progress > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: LinearProgressIndicator(
                value: semester.progress,
                minHeight: 4,
                borderRadius: BorderRadius.circular(2),
                backgroundColor: HaloColors.glassLine,
                semanticsLabel: 'Semester progress',
              ),
            ),
          if (graduating != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(graduating, style: muted),
            ),
        ],
      ),
    );
  }
}
