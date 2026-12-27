import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'semester.dart';
import 'study.dart';

class StudyPanel extends StatelessWidget {
  const StudyPanel({super.key, required this.timer, required this.onStart});
  final StudyTimer timer;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: timer,
    builder: (context, _) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            timer.resting ? 'Break' : 'Focus',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: timer.resting ? HaloColors.good : HaloColors.accent,
            ),
          ),
          Text(
            timer.label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 38,
              height: 1.2,
              letterSpacing: -1.3,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: HaloColors.neutral,
                    foregroundColor: HaloColors.text,
                  ),
                  onPressed: timer.running ? timer.pause : onStart,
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
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        ExcludeSemantics(
          child: Text(
            widget.label,
            style: const TextStyle(fontSize: 12, color: HaloColors.muted),
          ),
        ),
        Semantics(
          label: '${widget.label} minutes',
          child: TextField(
            controller: _text,
            style: const TextStyle(fontSize: 14),
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(3),
            ],
            onChanged: _changed,
            decoration: const InputDecoration(
              suffixText: 'min',
              suffixStyle: TextStyle(fontSize: 13, color: HaloColors.muted),
              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            ),
          ),
        ),
      ],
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
    const muted = TextStyle(color: HaloColors.muted, fontSize: 13);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          spacing: 14,
          children: [
            const RutgersMark(size: 52),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    semester.title,
                    style: const TextStyle(
                      fontSize: 26,
                      height: 1.15,
                      letterSpacing: -.8,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(semester.detail, style: muted),
                ],
              ),
            ),
          ],
        ),
        if (semester.progress > 0)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: LinearProgressIndicator(
              value: semester.progress,
              minHeight: 6,
              borderRadius: BorderRadius.circular(3),
              color: RutgersMark.scarlet,
              backgroundColor: HaloColors.glassLine,
              semanticsLabel: 'Semester progress',
            ),
          ),
        for (final line in [semester.note, ?graduating])
          if (line.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(line, style: muted),
            ),
      ],
    );
  }
}

/// The Rutgers R. Same shape as in web/index.html.
class RutgersMark extends StatelessWidget {
  const RutgersMark({super.key, required this.size});
  static const scarlet = Color(0xFFCC0033);
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Rutgers',
    child: CustomPaint(
      size: Size(size, size * 1133 / 1280),
      painter: const _BlockR(),
    ),
  );
}

class _BlockR extends CustomPainter {
  const _BlockR();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 1280);
    final letter = Path()
      ..fillType = PathFillType.evenOdd
      ..moveTo(19, 20)
      ..lineTo(765, 20)
      ..cubicTo(1000, 20, 1164, 150, 1164, 326)
      ..cubicTo(1164, 450, 1085, 542, 933, 598)
      ..lineTo(1151, 930)
      ..lineTo(1260, 930)
      ..lineTo(1260, 1113)
      ..lineTo(695, 1113)
      ..lineTo(695, 930)
      ..lineTo(798, 930)
      ..lineTo(612, 634)
      ..lineTo(455, 634)
      ..lineTo(455, 930)
      ..lineTo(543, 930)
      ..lineTo(543, 1113)
      ..lineTo(19, 1113)
      ..lineTo(19, 930)
      ..lineTo(103, 930)
      ..lineTo(103, 204)
      ..lineTo(19, 204)
      ..close()
      ..moveTo(455, 204)
      ..lineTo(643, 204)
      ..cubicTo(735, 204, 804, 255, 804, 328)
      ..cubicTo(804, 405, 735, 458, 605, 458)
      ..lineTo(455, 458)
      ..close();
    canvas
      ..drawPath(letter, Paint()..color = RutgersMark.scarlet)
      ..drawPath(
        letter,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 29
          ..color = const Color(0xFF000000),
      );
  }

  @override
  bool shouldRepaint(_BlockR old) => false;
}
