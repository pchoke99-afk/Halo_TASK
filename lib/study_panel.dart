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
              fontWeight: FontWeight.w600,
              color: timer.resting ? HaloColors.good : HaloColors.accent,
            ),
          ),
          Text(
            timer.label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 34,
              height: 1.15,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: FilledButton(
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
    const muted = TextStyle(color: HaloColors.muted, fontSize: 13);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          spacing: 10,
          children: [
            const RutgersMark(size: 52),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    semester.title,
                    style: const TextStyle(
                      fontSize: 28,
                      height: 1.1,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    semester.detail,
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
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

/// A scarlet block R. Same shape as #i-rutgers in web/index.html.
class RutgersMark extends StatelessWidget {
  const RutgersMark({super.key, required this.size});
  static const scarlet = Color(0xFFCC0033);
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Rutgers',
    child: CustomPaint(size: Size.square(size), painter: const _BlockR()),
  );
}

class _BlockR extends CustomPainter {
  const _BlockR();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100, size.height / 100);
    final letter = Path()
      ..fillType = PathFillType.evenOdd
      ..moveTo(6, 8)
      ..lineTo(64, 8)
      ..cubicTo(82, 8, 92, 18, 92, 34)
      ..cubicTo(92, 46, 86, 54, 76, 58)
      ..lineTo(86, 74)
      ..lineTo(95, 74)
      ..lineTo(95, 92)
      ..lineTo(68, 92)
      ..lineTo(50, 62)
      ..lineTo(42, 62)
      ..lineTo(42, 74)
      ..lineTo(52, 74)
      ..lineTo(52, 92)
      ..lineTo(6, 92)
      ..lineTo(6, 74)
      ..lineTo(16, 74)
      ..lineTo(16, 26)
      ..lineTo(6, 26)
      ..close()
      ..moveTo(42, 26)
      ..lineTo(60, 26)
      ..cubicTo(65, 26, 67, 29, 67, 34)
      ..cubicTo(67, 41, 65, 44, 60, 44)
      ..lineTo(42, 44)
      ..close();
    canvas
      ..drawPath(letter, Paint()..color = RutgersMark.scarlet)
      ..drawPath(
        letter,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = const Color(0xFFFFFFFF),
      );
  }

  @override
  bool shouldRepaint(_BlockR old) => false;
}
