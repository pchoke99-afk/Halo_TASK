import 'dart:async';

import 'package:flutter/foundation.dart';

/// Focus and break countdown. It stores when the phase ends instead of
/// counting ticks, so sleep and restarts cannot make it drift.
class StudyTimer extends ChangeNotifier {
  StudyTimer(
    Object? saved, {
    required this.onSave,
    this.onSchedule,
    this.onFinished,
    this.clock = DateTime.now,
  }) {
    if (saved is Map) {
      open = saved['open'] == true;
      focus = _minutes(saved['focus'], 25, maxFocus);
      rest = _minutes(saved['rest'], 5, maxRest);
      resting = saved['resting'] == true;
      final left = saved['left'];
      if (left is int && left > 0 && left <= _length.inSeconds) {
        _left = Duration(seconds: left);
      }
      _endsAt = DateTime.tryParse('${saved['endsAt']}');
    }
    if (_endsAt != null) {
      if (_endsAt!.isAfter(clock())) {
        _run();
        onSchedule?.call(_endsAt, resting);
      } else {
        // It ended while Halo was closed; the system already said so.
        _next();
      }
    }
  }

  static const maxFocus = 180, maxRest = 60;

  final void Function(Map<String, Object?>) onSave;

  /// Asks the system to announce the end, or to forget it when null.
  final void Function(DateTime? endsAt, bool resting)? onSchedule;
  final void Function(bool wasResting)? onFinished;
  final DateTime Function() clock;

  bool open = false;
  bool resting = false;
  int focus = 25, rest = 5;
  Duration? _left;
  DateTime? _endsAt;
  Timer? _ticker;

  static int _minutes(Object? value, int fallback, int most) =>
      value is int && value >= 1 && value <= most ? value : fallback;

  Duration get _length => Duration(minutes: resting ? rest : focus);
  bool get running => _endsAt != null;

  /// Nothing has started, so the lengths can be changed.
  bool get fresh => !running && _left == null;

  Duration get remaining {
    if (_endsAt == null) return _left ?? _length;
    final left = _endsAt!.difference(clock());
    return left.isNegative ? Duration.zero : left;
  }

  String get label {
    final seconds = (remaining.inMilliseconds / 1000).ceil();
    return '${(seconds ~/ 60).toString().padLeft(2, '0')}:'
        '${(seconds % 60).toString().padLeft(2, '0')}';
  }

  void toggleOpen() {
    open = !open;
    // Closing study mode must not leave a hidden timer running.
    if (!open && running) return pause();
    _changed();
  }

  void setLengths({int? focus, int? rest}) {
    this.focus = _minutes(focus, this.focus, maxFocus);
    this.rest = _minutes(rest, this.rest, maxRest);
    _changed();
  }

  void start() {
    if (running) return;
    _endsAt = clock().add(remaining);
    _left = null;
    _run();
    onSchedule?.call(_endsAt, resting);
    _changed();
  }

  void pause() {
    if (!running) return;
    final left = remaining;
    _stop();
    _left = left > Duration.zero ? left : null;
    onSchedule?.call(null, resting);
    _changed();
  }

  void reset() {
    _stop();
    _left = null;
    resting = false;
    onSchedule?.call(null, resting);
    _changed();
  }

  /// Ends this phase early.
  void skip() {
    _next();
    onSchedule?.call(null, resting);
    _changed();
  }

  void _run() =>
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) => tick());

  @visibleForTesting
  void tick() {
    if (running && remaining == Duration.zero) {
      final was = resting;
      _next();
      _changed();
      onFinished?.call(was);
    } else {
      notifyListeners();
    }
  }

  void _next() {
    _stop();
    _left = null;
    resting = !resting;
  }

  void _stop() {
    _ticker?.cancel();
    _endsAt = null;
  }

  void _changed() {
    onSave({
      'open': open,
      'focus': focus,
      'rest': rest,
      'resting': resting,
      'left': _left?.inSeconds,
      'endsAt': _endsAt?.toIso8601String(),
    });
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }
}
