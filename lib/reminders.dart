import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import 'main.dart';

/// Hands reminders to macOS or Windows, which deliver them even after Halo quits.
class ReminderScheduler {
  ReminderScheduler._();
  static final instance = ReminderScheduler._();

  // macOS keeps at most 64 pending notifications for each app.
  static const _limit = 60;
  static const _details = NotificationDetails(
    macOS: DarwinNotificationDetails(),
    windows: WindowsNotificationDetails(),
  );

  final _plugin = FlutterLocalNotificationsPlugin();
  final _scheduled = <int, String>{};
  final _opened = StreamController<String>.broadcast();
  Future<bool>? _ready;
  Future<void> _queue = Future.value();

  /// Task IDs from notifications the user clicked.
  Stream<String> get opened => _opened.stream;

  bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows);

  /// Stable across launches, unlike [Object.hashCode].
  static int notificationId(String task) => task.codeUnits.fold(
    0x11c9dc5,
    (hash, unit) => ((hash ^ unit) * 16777619) & 0x7fffffff,
  );

  Future<bool> _initialize() => _ready ??= () async {
    if (!isSupported) return false;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          macOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestSoundPermission: false,
            requestBadgePermission: false,
          ),
          windows: WindowsInitializationSettings(
            appName: 'Halo',
            appUserModelId: 'Halo.Tasks.Desktop',
            guid: '6f3b0c5e-2d0a-4a43-9c37-5b7a1f0e8d24',
            groupName: 'reminders',
          ),
        ),
        onDidReceiveNotificationResponse: (response) {
          final task = response.payload;
          if (task != null && task.isNotEmpty) _opened.add(task);
        },
      );
      // Start from the current tasks instead of trusting what an earlier run left.
      for (final old in await _plugin.pendingNotificationRequests()) {
        await _plugin.cancel(id: old.id);
      }
      return true;
    } catch (error) {
      debugPrint('Notifications unavailable: $error');
      return false;
    }
  }();

  /// Asks macOS for permission the first time. Windows needs none.
  Future<bool> requestPermission() async {
    if (!await _initialize()) return false;
    if (defaultTargetPlatform != TargetPlatform.macOS) return true;
    return await _plugin
            .resolvePlatformSpecificImplementation<
              MacOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, sound: true, badge: true) ??
        false;
  }

  /// Makes the system's schedule match [tasks], changing only what differs.
  Future<void> update(Iterable<AppTask> tasks) {
    final wanted = remindersToSchedule(tasks, DateTime.now());
    return _queue = _queue.then((_) => _apply(wanted)).catchError((
      Object error,
    ) {
      debugPrint('Could not update reminders: $error');
    });
  }

  Future<void> _apply(List<AppTask> wanted) async {
    if (wanted.isEmpty && _scheduled.isEmpty && _ready != null) return;
    if (!await _initialize()) return;
    final target = {for (final task in wanted) notificationId(task.id): task};
    for (final id in _scheduled.keys.toList()) {
      final task = target[id];
      if (task != null && _scheduled[id] == _signature(task)) continue;
      // Leave a notification that is already on screen alone.
      final passed =
          DateTime.tryParse(_scheduled[id]!.split('\n').first)
              ?.isBefore(DateTime.now()) ??
          false;
      if (task != null || !passed) await _plugin.cancel(id: id);
      _scheduled.remove(id);
    }
    for (final entry in target.entries) {
      if (_scheduled.containsKey(entry.key)) continue;
      final date = DateTime.parse(entry.value.remindAt);
      if (!date.isAfter(DateTime.now())) continue;
      await _plugin.zonedSchedule(
        id: entry.key,
        title: entry.value.title,
        body: 'Reminder',
        payload: entry.value.id,
        scheduledDate: tz.TZDateTime.from(date, tz.UTC),
        notificationDetails: _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
      _scheduled[entry.key] = _signature(entry.value);
    }
  }

  static const _studyId = 2;

  /// Announces the end of a study phase, or cancels that when [endsAt] is null.
  Future<void> scheduleStudy(DateTime? endsAt, {required bool resting}) =>
      _queue = _queue
          .then((_) async {
            if (!await _initialize()) return;
            await _plugin.cancel(id: _studyId);
            if (endsAt == null || !endsAt.isAfter(DateTime.now())) return;
            await _plugin.zonedSchedule(
              id: _studyId,
              title: resting ? 'Break over' : 'Focus done',
              body: resting ? 'Ready for the next round?' : 'Time for a break.',
              scheduledDate: tz.TZDateTime.from(endsAt, tz.UTC),
              notificationDetails: _details,
              androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
            );
          })
          .catchError((Object error) {
            debugPrint('Could not schedule the study timer: $error');
          });

  Future<void> test() async {
    if (!await requestPermission()) {
      throw StateError('Notifications are off for Halo in system settings.');
    }
    await _plugin.show(
      id: 1,
      title: 'Halo',
      body: 'Notifications are working.',
      notificationDetails: _details,
    );
  }

  static String _signature(AppTask task) => '${task.remindAt}\n${task.title}';

  static List<AppTask> remindersToSchedule(
    Iterable<AppTask> tasks,
    DateTime now,
  ) {
    final upcoming = tasks.where((task) {
      final date = DateTime.tryParse(task.remindAt);
      return !task.isCompleted && date != null && date.isAfter(now);
    }).toList()..sort((a, b) => a.reminder!.compareTo(b.reminder!));
    return upcoming.take(_limit).toList();
  }
}
