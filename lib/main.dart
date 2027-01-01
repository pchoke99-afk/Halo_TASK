import 'package:flutter/material.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:pocketbase/pocketbase.dart';

import 'dart:async';
import 'dart:io' show FileSystemException;
import 'dart:math';

import 'app_theme.dart';
import 'assistant_rings.dart';
import 'session.dart';
import 'task_files.dart';
import 'task_progress.dart';
import 'task_screen.dart';

const pocketBaseUrl = String.fromEnvironment(
  'POCKETBASE_URL',
  defaultValue: 'http://100.117.123.116:8090',
);
const tasksCollection = 'tasks';
const usersCollection = 'users';
const tasksCacheBoxName = 'tasks_cache';
const pendingChangesBoxName = 'pending_changes';

late final PocketBase pb;

String newRecordId() {
  const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
  final random = Random.secure();
  return List.generate(15, (_) => chars[random.nextInt(chars.length)]).join();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await HaloBackdrop.load();
  try {
    await openTaskStorage();
  } catch (error) {
    debugPrint('Task storage unavailable: $error');
    runApp(
      const StartupProblem(
        'Halo could not open your saved tasks. Another copy of Halo may still be open. Close it, then try again. Your tasks are safe.',
      ),
    );
    return;
  }

  AuthStore authStore;
  try {
    authStore = await createAuthStore();
  } catch (_) {
    runApp(
      const StartupProblem(
        'Secure sign-in storage could not be opened. Unlock your device and try again. Your task data has been preserved.',
      ),
    );
    return;
  }

  pb = PocketBase(pocketBaseUrl, authStore: authStore);
  runApp(const SyncTaskApp());
}

/// Opens the tasks saved on this computer. Only one copy of Halo can hold them,
/// so a copy that is just closing gets a moment to let go.
Future<void> openTaskStorage({
  Future<void> Function()? open,
  Duration wait = const Duration(milliseconds: 500),
}) async {
  for (var tries = 5; ; tries--) {
    try {
      return await (open ?? _openBoxes)();
    } on FileSystemException {
      if (tries <= 1) rethrow;
      await Future<void>.delayed(wait);
    }
  }
}

Future<void> _openBoxes() async {
  await Hive.initFlutter();
  await Hive.openBox(tasksCacheBoxName);
  await Hive.openBox(pendingChangesBoxName);
  await Hive.openBox(taskFilesBoxName);
}

/// Says what went wrong before Halo could start, instead of a blank window.
class StartupProblem extends StatelessWidget {
  const StartupProblem(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: appTheme,
    home: Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(message, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton(onPressed: main, child: const Text('Try again')),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class SyncTaskApp extends StatelessWidget {
  const SyncTaskApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Halo Sync',
      debugShowCheckedModeBanner: false,
      theme: appTheme,
      home: SessionGate(
        client: pb,
        signedIn: const TaskScreen(),
        signedOut: const LoginScreen(),
      ),
    );
  }
}

enum TaskPriority {
  high,
  normal,
  low;

  String get label {
    switch (this) {
      case TaskPriority.high:
        return 'High priority';
      case TaskPriority.normal:
        return 'Normal priority';
      case TaskPriority.low:
        return 'Low priority';
    }
  }

  int get sortOrder {
    switch (this) {
      case TaskPriority.high:
        return 0;
      case TaskPriority.normal:
        return 1;
      case TaskPriority.low:
        return 2;
    }
  }

  static TaskPriority fromString(String value) {
    return TaskPriority.values.firstWhere(
      (priority) => priority.name == value,
      orElse: () => TaskPriority.normal,
    );
  }
}

class AppTask {
  const AppTask({
    required this.id,
    required this.title,
    required this.description,
    required this.priority,
    required this.isCompleted,
    required this.completedAt,
    required this.createdAt,
    this.dueAt = '',
    this.estimatedMinutes = 0,
    this.category = '',
    this.scheduledAt = '',
    this.remindAt = '',
    this.repeat = '',
    this.isNote = false,
  });

  final String id;
  final String title;
  final String description;
  final TaskPriority priority;
  final bool isCompleted;
  final String completedAt;
  final String createdAt;
  final String dueAt;
  final int estimatedMinutes;
  final String category;
  final String scheduledAt;
  final String remindAt;

  /// See repeat.dart. Empty for a task that happens once.
  final String repeat;

  /// A note is never due or done, and is kept until it is deleted.
  final bool isNote;

  DateTime? get reminder => DateTime.tryParse(remindAt)?.toLocal();

  AppTask copyWith({
    String? id,
    String? title,
    String? description,
    TaskPriority? priority,
    bool? isCompleted,
    String? completedAt,
    String? createdAt,
    String? dueAt,
    int? estimatedMinutes,
    String? category,
    String? scheduledAt,
    String? remindAt,
    String? repeat,
    bool? isNote,
  }) {
    return AppTask(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      priority: priority ?? this.priority,
      isCompleted: isCompleted ?? this.isCompleted,
      completedAt: completedAt ?? this.completedAt,
      createdAt: createdAt ?? this.createdAt,
      dueAt: dueAt ?? this.dueAt,
      estimatedMinutes: estimatedMinutes ?? this.estimatedMinutes,
      category: category ?? this.category,
      scheduledAt: scheduledAt ?? this.scheduledAt,
      remindAt: remindAt ?? this.remindAt,
      repeat: repeat ?? this.repeat,
      isNote: isNote ?? this.isNote,
    );
  }

  factory AppTask.fromRecord(RecordModel record) {
    return AppTask(
      id: record.id,
      title: record.getStringValue('title'),
      description: record.getStringValue('description'),
      priority: TaskPriority.fromString(record.getStringValue('priority')),
      isCompleted: record.getBoolValue('is_completed'),
      completedAt: record.getStringValue('completed_at'),
      createdAt: record.getStringValue('created'),
      dueAt: record.getStringValue('due_at'),
      estimatedMinutes: record.getIntValue('estimated_minutes'),
      category: record.getStringValue('category'),
      scheduledAt: record.getStringValue('scheduled_at'),
      remindAt: record.getStringValue('remind_at'),
      repeat: record.getStringValue('repeat'),
      isNote: record.getBoolValue('is_note'),
    );
  }

  factory AppTask.fromMap(Map<String, dynamic> map) {
    return AppTask(
      id: map['id']?.toString() ?? '',
      title: map['title']?.toString() ?? '',
      description: map['description']?.toString() ?? '',
      priority: TaskPriority.fromString(
        map['priority']?.toString() ?? 'normal',
      ),
      isCompleted: map['is_completed'] == true,
      completedAt: map['completed_at']?.toString() ?? '',
      createdAt: map['created_at']?.toString() ?? '',
      dueAt: map['due_at']?.toString() ?? '',
      estimatedMinutes: (map['estimated_minutes'] as num?)?.toInt() ?? 0,
      category: map['category']?.toString() ?? '',
      scheduledAt: map['scheduled_at']?.toString() ?? '',
      remindAt: map['remind_at']?.toString() ?? '',
      repeat: map['repeat']?.toString() ?? '',
      isNote: map['is_note'] == true,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'description': description,
      'priority': priority.name,
      'is_completed': isCompleted,
      'completed_at': completedAt,
      'created_at': createdAt,
      'remind_at': remindAt,
      'repeat': repeat,
      'is_note': isNote,
      ...schedulingBody(),
    };
  }

  Map<String, dynamic> schedulingBody() => {
    'due_at': dueAt,
    'estimated_minutes': estimatedMinutes,
    'category': category,
    'scheduled_at': scheduledAt,
  };

  Map<String, dynamic> toServerBody(String userId) {
    return {
      'title': title,
      'description': description,
      'priority': priority.name,
      'is_completed': isCompleted,
      'completed_at': completedAt,
      'remind_at': remindAt,
      'repeat': repeat,
      'is_note': isNote,
      'user': userId,
      if (const bool.fromEnvironment('TASK_SCHEDULING_ENABLED'))
        ...schedulingBody(),
    };
  }
}

class TaskRepository {
  TaskRepository() : userId = pb.authStore.record?.id;
  final String? userId;
  final Box _cacheBox = Hive.box(tasksCacheBoxName);
  final Box _pendingBox = Hive.box(pendingChangesBoxName);
  Future<void> _queue = Future<void>.value();
  String get _cacheKey => 'tasks:$userId';
  String get _progressKey => 'daily-progress:$userId';
  String _key(String id) => '$userId:$id';

  DailyTaskProgress loadProgress() =>
      DailyTaskProgress(_cacheBox.get(_progressKey));

  // Study mode and the graduation date belong to this computer.
  Object? loadSetting(String name) => _cacheBox.get('setting:$name');
  Future<void> saveSetting(String name, Object? value) =>
      _cacheBox.put('setting:$name', value);

  Future<void> saveProgress(DailyTaskProgress progress) =>
      _cacheBox.put(_progressKey, progress.toMap());

  void _checkSession() {
    if (userId == null || pb.authStore.record?.id != userId) {
      throw StateError('Session changed.');
    }
  }

  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _queue.then((_) {
      _checkSession();
      return action();
    });
    _queue = result.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return result;
  }

  Future<T> _network<T>(Future<T> Function() action) async {
    _checkSession();
    try {
      final result = await action().timeout(const Duration(seconds: 12));
      _checkSession();
      return result;
    } on ClientException catch (error) {
      if (error.statusCode == 401) pb.authStore.clear();
      rethrow;
    }
  }

  List<AppTask> _loadCache() {
    final raw = _cacheBox.get(_cacheKey);
    if (raw is! List) return [];
    return raw
        .whereType<Map>()
        .map((m) => AppTask.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }

  Future<void> _saveCache(List<AppTask> tasks) =>
      _cacheBox.put(_cacheKey, tasks.map((t) => t.toMap()).toList());

  Future<void> _upsert(AppTask task) async {
    final tasks = _loadCache();
    final index = tasks.indexWhere((t) => t.id == task.id);
    if (index < 0) {
      tasks.add(task);
    } else {
      tasks[index] = task;
    }
    await _saveCache(tasks);
  }

  String get _repeatKey => 'repeat-ready:$userId';

  /// Whether the server has been seen to store repeating reminders.
  bool get canRepeat => _cacheBox.get(_repeatKey) == true;

  String get _notesKey => 'notes-ready:$userId';

  /// Whether the server has been seen to store notes.
  bool get canNote => _cacheBox.get(_notesKey) == true;

  String get _localRemindersKey => 'local-reminders:$userId';

  /// A server without the reminders update drops them, so this device keeps its
  /// own. They are queued for upload once the server can store them.
  Future<Map<String, AppTask>> _withReminders(List<RecordModel> records) async {
    final cached = {for (final task in _loadCache()) task.id: task.remindAt};
    final local = {
      ...?(_cacheBox.get(_localRemindersKey) as List?)?.whereType<String>(),
    };
    final kept = <String>[];
    final merged = <String, AppTask>{};
    for (final record in records) {
      var task = AppTask.fromRecord(record);
      final mine = cached[task.id] ?? '';
      if (mine.isNotEmpty && !record.data.containsKey('remind_at')) {
        task = task.copyWith(remindAt: mine);
        kept.add(task.id);
      } else if (mine.isNotEmpty &&
          task.remindAt.isEmpty &&
          local.contains(task.id)) {
        task = task.copyWith(remindAt: mine);
        if (!_pendingBox.containsKey(_key(task.id))) {
          await _pendingBox.put(_key(task.id), {
            'owner': userId,
            'type': 'update',
            'task': task.toMap(),
          });
        }
      }
      merged[task.id] = task;
    }
    if (kept.isNotEmpty || local.isNotEmpty) {
      await _cacheBox.put(_localRemindersKey, kept);
    }
    return merged;
  }

  Iterable<MapEntry<dynamic, Map<String, dynamic>>> _changes() sync* {
    for (final key in List<dynamic>.from(_pendingBox.keys)) {
      final raw = _pendingBox.get(key);
      if (raw is Map && raw['owner'] == userId) {
        yield MapEntry(key, Map<String, dynamic>.from(raw));
      }
    }
  }

  Future<void> _recoverLegacy(List<RecordModel> records) async {
    final owned = {for (final record in records) record.id: record};
    final cached = _cacheBox.get('tasks');
    final legacyCache = cached is List
        ? cached
              .whereType<Map>()
              .map((m) => AppTask.fromMap(Map<String, dynamic>.from(m)))
              .toList()
        : <AppTask>[];
    // Only online-verified server records and explicitly user-tagged creates are migrated.
    // The old shared boxes remain intact as a recovery backup.
    for (final key in List<dynamic>.from(_pendingBox.keys)) {
      final raw = _pendingBox.get(key);
      if (raw is! Map || raw.containsKey('owner')) continue;
      final marker = 'legacy:$userId:$key';
      if (_pendingBox.get(marker) == true) continue;
      final change = Map<String, dynamic>.from(raw);
      final oldId = (change['temp_id'] ?? change['task_id'] ?? key).toString();
      AppTask? task;
      if (change['type'] == 'create' && change['user'] == userId) {
        final idKey = 'legacy-id:$userId:$key';
        final id = _pendingBox.get(idKey) as String? ?? newRecordId();
        await _pendingBox.put(idKey, id);
        task = AppTask.fromMap({
          ...change,
          'id': id,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
      } else if (['update', 'delete'].contains(change['type']) &&
          owned.containsKey(oldId)) {
        final record = owned[oldId]!;
        task = AppTask.fromMap({
          ...AppTask.fromRecord(record).toMap(),
          ...change,
          'id': oldId,
        });
      }
      if (task == null) continue;
      // Do not replace edits already made with this version of the app.
      if (!_pendingBox.containsKey(_key(task.id))) {
        await _pendingBox.put(_key(task.id), {
          'owner': userId,
          'type': change['type'],
          'task': task.toMap(),
        });
        if (change['type'] != 'delete') await _upsert(task);
      }
      await _pendingBox.put(marker, true);
    }
    for (final task in legacyCache) {
      if (owned.containsKey(task.id) &&
          !_pendingBox.containsKey(_key(task.id))) {
        await _upsert(task);
      }
    }
  }

  Future<List<AppTask>> loadTasks() => _serial(() async {
    try {
      final records = await _network(
        () => pb
            .collection(tasksCollection)
            .getFullList(
              filter: pb.filter('user = {:user}', {'user': userId}),
              sort: '-created',
            ),
      );
      await _recoverLegacy(records);
      if (!canRepeat && records.any((r) => r.data.containsKey('repeat'))) {
        await _cacheBox.put(_repeatKey, true);
      }
      if (!canNote && records.any((r) => r.data.containsKey('is_note'))) {
        await _cacheBox.put(_notesKey, true);
      }
      final merged = await _withReminders(records);
      for (final entry in _changes()) {
        final change = entry.value;
        final task = AppTask.fromMap(
          Map<String, dynamic>.from(change['task'] as Map),
        );
        if (change['type'] == 'delete') {
          merged.remove(task.id);
        } else {
          merged[task.id] = task;
        }
      }
      final tasks = merged.values.toList();
      await _saveCache(tasks);
      return tasks;
    } catch (_) {
      _checkSession();
      return _loadCache();
    }
  });

  Future<AppTask> createTask({
    required String title,
    required String description,
    required TaskPriority priority,
    String dueAt = '',
    int estimatedMinutes = 0,
    String category = '',
    String scheduledAt = '',
    String remindAt = '',
    String repeat = '',
    bool isNote = false,
    String? id,
  }) => _serial(() async {
    final task = AppTask(
      id: id ?? newRecordId(),
      title: title,
      description: description,
      priority: priority,
      isCompleted: false,
      completedAt: '',
      createdAt: DateTime.now().toUtc().toIso8601String(),
      dueAt: dueAt,
      estimatedMinutes: estimatedMinutes,
      category: category,
      scheduledAt: scheduledAt,
      remindAt: remindAt,
      repeat: repeat,
      isNote: isNote,
    );
    await _upsert(task);
    await _pendingBox.put(_key(task.id), {
      'owner': userId,
      'type': 'create',
      'task': task.toMap(),
    });
    await _sync();
    return _loadCache().firstWhere((t) => t.id == task.id, orElse: () => task);
  });

  Future<void> updateTask(AppTask task) => _serial(() async {
    await _upsert(task);
    final existing = _pendingBox.get(_key(task.id));
    await _pendingBox.put(_key(task.id), {
      'owner': userId,
      'type': existing is Map && existing['type'] == 'create'
          ? 'create'
          : 'update',
      'task': task.toMap(),
    });
    await _sync();
  });

  Future<void> deleteTask(AppTask task) => _serial(() async {
    await _saveCache(_loadCache()..removeWhere((t) => t.id == task.id));
    // A lost create response may have left a server record. Always reconcile a deletion.
    await _pendingBox.put(_key(task.id), {
      'owner': userId,
      'type': 'delete',
      'task': task.toMap(),
    });
    await _sync();
  });

  int get waiting => _changes().length;

  Future<void> syncPendingChanges() => _serial(_sync);

  Future<void> _sync() async {
    for (final entry in _changes().toList()) {
      final task = AppTask.fromMap(
        Map<String, dynamic>.from(entry.value['task'] as Map),
      );
      final body = task.toServerBody(userId!);
      // Edits queued by a version without these must not clear them.
      for (final field in const ['remind_at', 'repeat', 'is_note']) {
        if (!(entry.value['task'] as Map).containsKey(field)) {
          body.remove(field);
        }
      }
      try {
        RecordModel? remote;
        try {
          remote = await _network(
            () => pb.collection(tasksCollection).getOne(task.id),
          );
        } on ClientException catch (error) {
          if (error.statusCode != 404) rethrow;
        }
        if (remote != null && remote.getStringValue('user') != userId) {
          throw StateError('Task ownership mismatch.');
        }
        switch (entry.value['type']) {
          case 'create':
            if (remote == null) {
              remote = await _network(
                () => pb
                    .collection(tasksCollection)
                    .create(body: {'id': task.id, ...body}),
              );
            } else {
              // Stable record IDs make a retry after a lost response idempotent.
              remote = await _network(
                () =>
                    pb.collection(tasksCollection).update(task.id, body: body),
              );
            }
            final saved = AppTask.fromRecord(remote!);
            await _upsert(
              remote.data.containsKey('remind_at')
                  ? saved
                  : saved.copyWith(remindAt: task.remindAt),
            );
            break;
          case 'update':
            if (remote == null) {
              throw StateError(
                'Task was deleted on another device; pending edit retained.',
              );
            }
            await _network(
              () => pb.collection(tasksCollection).update(task.id, body: body),
            );
            break;
          case 'delete':
            if (remote != null) {
              await _network(
                () => pb.collection(tasksCollection).delete(task.id),
              );
            }
            break;
          default:
            throw StateError('Unknown pending change.');
        }
        await _pendingBox.delete(entry.key);
      } catch (error) {
        // Retain rejected and offline changes. Never silently discard unsynchronized data.
        _checkSession();
        if (error is TimeoutException ||
            (error is ClientException &&
                (error.statusCode == 0 || error.statusCode >= 500))) {
          break;
        }
      }
    }
  }
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _isLoading = false;
  String _message = '';

  Future<void> _login() async {
    if (_isLoading) return;

    setState(() {
      _isLoading = true;
      _message = '';
    });

    try {
      await pb
          .collection(usersCollection)
          .authWithPassword(
            _emailController.text.trim(),
            _passwordController.text,
          );

      if (!mounted) return;
    } catch (error) {
      debugPrint('Login error: $error');
      if (!mounted) return;

      setState(() {
        _message = error is ClientException && error.statusCode == 0
            ? 'Could not reach your server. Check that Tailscale is connected.'
            : 'That email and password did not match. Try again.';
      });
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 376),
            child: Container(
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: const Color(0xF213151B),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: HaloColors.lineStrong),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: AssistantRings(size: 52),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Sign in to Halo',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _emailController,
                    autofocus: true,
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(labelText: 'Email'),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _passwordController,
                    obscureText: true,
                    onSubmitted: (_) => _login(),
                    decoration: const InputDecoration(labelText: 'Password'),
                  ),
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: _isLoading ? null : _login,
                    child: _isLoading
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Sign in'),
                  ),
                  const SizedBox(height: 14),
                  if (_message.isNotEmpty)
                    Text(
                      _message,
                      style: const TextStyle(color: HaloColors.late),
                    )
                  else
                    const Text(
                      'Halo runs on your home server, so Tailscale must be connected.',
                      style: TextStyle(color: HaloColors.muted, fontSize: 13),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
