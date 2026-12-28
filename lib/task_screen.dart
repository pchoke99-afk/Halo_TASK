import 'dart:async';
import 'dart:math' as math;

import 'package:confetti/confetti.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'assistant.dart';
import 'assistant_rings.dart';
import 'main.dart';
import 'reminder_format.dart';
import 'repeat.dart';
import 'reminders.dart';
import 'study.dart';
import 'study_panel.dart';
import 'task_files.dart';
import 'task_input.dart';
import 'task_progress.dart';

enum TaskView {
  tasks(
    'Tasks',
    Icons.format_list_bulleted,
    'Nothing to do',
    'Add a task, or paste a screenshot to start one.',
  ),
  notes(
    'Notes',
    Icons.sticky_note_2_outlined,
    'No notes yet',
    "Keep anything here that isn't a task. Notes stay until you delete them.",
  ),
  reminders(
    'Reminders',
    Icons.notifications_none,
    'No reminders',
    'Open a task and choose a reminder to see it here.',
  ),
  completed(
    'Completed',
    Icons.check_circle_outline,
    'Nothing completed yet',
    'Finished tasks stay here for a week.',
  );

  const TaskView(this.label, this.icon, this.empty, this.emptyDetail);
  final String label;
  final IconData icon;
  final String empty;
  final String emptyDetail;
}

typedef TaskGroup = ({String name, List<AppTask> tasks});

/// Open tasks in the order they need attention, plus today's completions.
List<TaskGroup> groupTasks(List<AppTask> tasks, TaskView view, DateTime now) {
  final overdue = <AppTask>[], today = <AppTask>[], anytime = <AppTask>[];
  final upcoming = <AppTask>[], done = <AppTask>[];
  final notes = <AppTask>[];
  for (final task in tasks) {
    final reminder = task.reminder;
    if (task.isNote) {
      notes.add(task);
    } else if (task.isCompleted) {
      done.add(task);
    } else if (reminder == null) {
      anytime.add(task);
    } else if (!reminder.isAfter(now)) {
      overdue.add(task);
    } else if (daysBetween(now, reminder) == 0) {
      today.add(task);
    } else {
      upcoming.add(task);
    }
  }
  for (final list in [overdue, today, upcoming]) {
    list.sort((a, b) => a.reminder!.compareTo(b.reminder!));
  }
  done.sort((a, b) => b.completedAt.compareTo(a.completedAt));
  notes.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  final timed = [
    (name: 'Overdue', tasks: overdue),
    (name: 'Today', tasks: today),
  ];
  final groups = switch (view) {
    TaskView.notes => [(name: '', tasks: notes)],
    TaskView.completed => [(name: '', tasks: done)],
    TaskView.reminders => [...timed, (name: 'Upcoming', tasks: upcoming)],
    TaskView.tasks => [
      ...timed,
      (name: overdue.isEmpty && today.isEmpty ? '' : 'Anytime', tasks: anytime),
      (name: 'Upcoming', tasks: upcoming),
      (
        name: 'Completed today',
        tasks: done.where((task) {
          final date = DateTime.tryParse(task.completedAt)?.toLocal();
          return date != null && daysBetween(now, date) == 0;
        }).toList(),
      ),
    ],
  };
  return groups.where((group) => group.tasks.isNotEmpty).toList();
}

class TaskScreen extends StatefulWidget {
  const TaskScreen({super.key, this.readClipboard = clipboardFiles});

  final Future<List<NewFile>> Function() readClipboard;

  @override
  State<TaskScreen> createState() => _TaskScreenState();
}

class _TaskScreenState extends State<TaskScreen> with WidgetsBindingObserver {
  static const _taskTopic = '$tasksCollection/*';

  final _repository = TaskRepository();
  final _files = TaskFileRepository();
  final _reminders = ReminderScheduler.instance;
  final _confetti = ConfettiController(
    duration: const Duration(milliseconds: 400),
  );
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  late final DailyTaskProgress _progress = _repository.loadProgress();
  late final _study = StudyTimer(
    _repository.loadSetting('study'),
    onSave: (value) =>
        unawaited(_repository.saveSetting('study', value).catchError((_) {})),
    onSchedule: (endsAt, resting) =>
        unawaited(_reminders.scheduleStudy(endsAt, resting: resting)),
    onFinished: (wasResting) {
      if (mounted) {
        _message(wasResting ? 'Break over' : 'Focus done. Time for a break.');
      }
    },
  );
  late DateTime? _graduation = DateTime.tryParse(
    '${_repository.loadSetting('graduation')}',
  );
  late final StreamSubscription<String> _opened;
  late final Timer _syncTimer;

  List<AppTask> _tasks = [];
  Map<String, List<TaskFile>> _filesByTask = {};
  final _deleting = <String>{};
  TaskView _view = TaskView.tasks;
  bool _loading = true;
  bool _syncing = false;
  bool _subscribed = false;
  bool _offline = false;
  String? _fileProblem;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _filesByTask = _files.byTask();
    _opened = _reminders.opened.listen(_openFromNotification);
    _syncTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _synchronize(),
    );
    _synchronize();
  }

  @override
  void dispose() {
    _syncTimer.cancel();
    _opened.cancel();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_unsubscribe());
    // Signed out: this account's reminders must not appear for the next one.
    unawaited(_reminders.update(const []));
    if (_study.running) _study.pause();
    _study.dispose();
    _confetti.dispose();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _synchronize();
  }

  Future<void> _synchronize() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      await _repository.syncPendingChanges();
      await _reload();
      // Files attach to tasks, so tasks must reach the server first.
      final refused = await _files.sync();
      _offline = false;
      _fileProblem = refused.isEmpty
          ? null
          : '${refused.first} could not be uploaded. It is still saved on this device.';
      if (mounted && !_subscribed) {
        try {
          await pb.realtime.subscribe(_taskTopic, _onRemoteChange);
          _subscribed = true;
          if (!mounted) await _unsubscribe();
        } catch (_) {
          // The SDK registers the callback before it connects.
          await _unsubscribe();
        }
      }
    } catch (_) {
      _offline = true;
    } finally {
      _syncing = false;
      if (mounted) {
        setState(() {
          _loading = false;
          _filesByTask = _files.byTask();
        });
      }
    }
  }

  void _onRemoteChange(Object? _) {
    if (mounted) unawaited(_reload());
  }

  Future<void> _unsubscribe() => pb.realtime
      .unsubscribeByTopicAndListener(_taskTopic, _onRemoteChange)
      .catchError((_) {});

  Future<void> _reload() async {
    final List<AppTask> tasks;
    try {
      tasks = await _repository.loadTasks();
    } catch (_) {
      return;
    }
    if (mounted) _show(tasks);
  }

  void _show(List<AppTask> tasks) {
    final changed = _progress.observe(
      tasks.map(
        (task) => (
          id: task.id,
          // A repeating task stays open; its last completion still counts.
          completed: task.isCompleted || task.repeat.isNotEmpty,
          completedAt: task.completedAt,
        ),
      ),
      DateTime.now(),
    );
    if (changed) {
      unawaited(_repository.saveProgress(_progress).catchError((_) {}));
    }
    tasks.sort((a, b) {
      final priority = a.priority.sortOrder.compareTo(b.priority.sortOrder);
      return priority != 0 ? priority : b.createdAt.compareTo(a.createdAt);
    });
    setState(() {
      _tasks = tasks;
      _loading = false;
    });
    unawaited(
      _reminders.update(tasks.where((task) => !_deleting.contains(task.id))),
    );
  }

  void _replace(AppTask task) =>
      _show([..._tasks.where((item) => item.id != task.id), task]);

  void _message(String text, {String? action, VoidCallback? onAction}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          width: 380,
          content: Text(text),
          duration: const Duration(seconds: 6),
          persist: false,
          action: action == null
              ? null
              : SnackBarAction(label: action, onPressed: onAction!),
        ),
      );
  }

  Future<void> _edit({AppTask? task, List<NewFile> files = const []}) async {
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final edit = await showDialog<TaskEdit>(
      context: context,
      builder: (_) => TaskEditor(
        task: task,
        files: _filesByTask[task?.id] ?? const [],
        initialFiles: files,
        ready: _files.ready,
        canRepeat: _repository.canRepeat,
        canNote: _repository.canNote,
        startAsNote: _view == TaskView.notes,
        readFile: (file) => _files.read(file, preview: true),
        onOpenFile: _openFile,
        readClipboard: widget.readClipboard,
      ),
    );
    if (edit == null || !mounted) return;
    if (edit.delete) {
      await _delete(task!);
      return;
    }
    // A sync may have changed other fields while the editor was open.
    final current = _tasks.where((item) => item.id == task?.id).firstOrNull;
    final converted = task != null && edit.isNote != task.isNote;
    final updated =
        (current ??
                task ??
                AppTask(
                  id: newRecordId(),
                  title: '',
                  description: '',
                  priority: TaskPriority.normal,
                  isCompleted: false,
                  completedAt: '',
                  createdAt: DateTime.now().toUtc().toIso8601String(),
                ))
            .copyWith(
              title: edit.title,
              description: edit.description,
              priority: edit.priority,
              remindAt: edit.remindAt,
              repeat: edit.repeat,
              dueAt: edit.dueAt,
              estimatedMinutes: edit.estimatedMinutes,
              category: edit.category,
              isNote: edit.isNote,
              // A finished task would otherwise still count, or be cleared away.
              isCompleted: converted ? false : null,
              completedAt: converted ? '' : null,
            );
    try {
      for (final file in edit.added) {
        await _files.add(
          TaskFile(
            id: newRecordId(),
            task: updated.id,
            name: file.name,
            bytes: file.bytes,
          ),
        );
      }
      for (final id in edit.removed) {
        await _files.remove(id);
      }
    } catch (_) {
      if (mounted) _message('Files could not be saved. Check your disk space.');
    }
    if (!mounted) return;
    _filesByTask = _files.byTask();
    _replace(updated);
    final save = task == null
        ? _repository.createTask(
            id: updated.id,
            title: updated.title,
            description: updated.description,
            priority: updated.priority,
            remindAt: updated.remindAt,
            repeat: updated.repeat,
            dueAt: updated.dueAt,
            estimatedMinutes: updated.estimatedMinutes,
            category: updated.category,
            isNote: updated.isNote,
          )
        : _repository.updateTask(updated);
    if (converted) {
      _message(edit.isNote ? 'Moved to Notes' : 'Moved to Tasks');
    }
    if (edit.remindAt.isNotEmpty && edit.remindAt != task?.remindAt) {
      unawaited(_checkPermission());
    }
    await save;
    if (mounted) await _synchronize();
  }

  Future<void> _checkPermission() async {
    if (!_reminders.isSupported) return;
    if (!await _reminders.requestPermission() && mounted) {
      _message(
        'Reminder saved, but notifications are off for Halo in system settings.',
      );
    } else if (mounted) {
      await _reminders.update(_tasks);
    }
  }

  Future<void> _setCompleted(
    AppTask task,
    bool completed, {
    AppTask? restore,
  }) async {
    final now = DateTime.now();
    final before = _progress.completedOn(now);
    final reminder = task.reminder;
    // Finishing a repeating task moves it on to its next time.
    final next = completed && reminder != null
        ? nextRepeat(
            task.repeat,
            reminder,
            reminder.isAfter(now) ? reminder : now,
          )
        : null;
    final updated =
        restore ??
        task.copyWith(
          isCompleted: completed && next == null,
          completedAt: completed ? now.toUtc().toIso8601String() : '',
          remindAt: next?.toUtc().toIso8601String(),
        );
    _replace(updated);
    if (completed) {
      const goal = DailyTaskProgress.goal;
      final reachedGoal =
          before < goal && _progress.completedOn(DateTime.now()) >= goal;
      final today = DateTime.now();
      final caughtUp = _tasks.every((item) {
        final done = DateTime.tryParse(item.completedAt)?.toLocal();
        return item.isNote ||
            item.isCompleted ||
            item.repeat.isNotEmpty &&
                done != null &&
                daysBetween(done, today) == 0;
      });
      if ((reachedGoal || caughtUp) &&
          !MediaQuery.disableAnimationsOf(context)) {
        _confetti
          ..stop()
          ..play();
      }
      _message(
        reachedGoal
            ? 'Daily goal met'
            : caughtUp
            ? 'Everything is done'
            : next != null
            ? 'Done. Next: ${formatReminder(next, DateTime.now())}'
            : 'Task completed',
        action: 'Undo',
        onAction: () =>
            _setCompleted(updated, false, restore: next == null ? null : task),
      );
    }
    await _repository.updateTask(updated);
  }

  Future<void> _delete(AppTask task) async {
    if (!_deleting.add(task.id)) return;
    _show(_tasks);
    final bar = (ScaffoldMessenger.of(context)..hideCurrentSnackBar())
        .showSnackBar(
          SnackBar(
            width: 380,
            content: Text(task.isNote ? 'Note deleted' : 'Task deleted'),
            duration: const Duration(seconds: 6),
            persist: false,
            action: SnackBarAction(label: 'Undo', onPressed: () {}),
          ),
        );
    final undone = await bar.closed == SnackBarClosedReason.action;
    if (!undone) {
      await _files.forgetTask(task.id);
      await _repository.deleteTask(task);
      if (mounted) _tasks.removeWhere((item) => item.id == task.id);
    }
    _deleting.remove(task.id);
    if (mounted) _show(_tasks);
  }

  Future<void> _openFile(TaskFile file) async {
    try {
      final bytes = await _files.read(file);
      if (!mounted) return;
      if (!file.isImage) {
        await _saveCopy(file.name, bytes);
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          insetPadding: const EdgeInsets.all(16),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(file.name, overflow: TextOverflow.ellipsis),
                    ),
                    IconButton(
                      tooltip: 'Save a copy',
                      icon: const Icon(Icons.file_download_outlined),
                      onPressed: () => _saveCopy(file.name, bytes),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Flexible(child: InteractiveViewer(child: Image.memory(bytes))),
              ],
            ),
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        _message('Could not open ${file.name}. Check your connection.');
      }
    }
  }

  Future<void> _saveCopy(String name, Uint8List bytes) async {
    final location = await getSaveLocation(suggestedName: name);
    if (location == null) return;
    await XFile.fromData(bytes, name: name).saveTo(location.path);
  }

  Future<void> _openFromNotification(String id) async {
    final task = _tasks.where((item) => item.id == id).firstOrNull;
    if (task != null && mounted) await _edit(task: task);
  }

  Future<void> _openAssistant() async {
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 440,
          height: (MediaQuery.sizeOf(context).height - 48).clamp(240.0, 680.0),
          child: AssistantScreen(client: AssistantClient(pb)),
        ),
      ),
    );
    if (mounted) await _synchronize();
  }

  Future<void> _startStudy() async {
    _study.start();
    if (_reminders.isSupported && await _reminders.requestPermission()) {
      // The first request may have been answered after the timer started.
      _study.reschedule();
    }
  }

  Future<void> _pickGraduation() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      helpText: 'Graduation date',
      initialDate: _graduation ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (date == null || !mounted) return;
    setState(() => _graduation = date);
    await _repository.saveSetting('graduation', date.toIso8601String());
  }

  Future<void> _testNotification() async {
    try {
      await _reminders.test();
    } catch (_) {
      if (mounted) {
        _message('Allow notifications for Halo in your system settings.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _tasks.where((task) => !_deleting.contains(task.id));
    final open = visible.where((task) => !task.isCompleted && !task.isNote);
    final counts = {
      TaskView.tasks: open.length,
      TaskView.notes: visible.where((task) => task.isNote).length,
      TaskView.reminders: open.where((task) => task.reminder != null).length,
    };
    return CallbackShortcuts(
      bindings: {
        for (final mac in [true, false]) ...{
          SingleActivator(LogicalKeyboardKey.keyN, meta: mac, control: !mac):
              _edit,
          SingleActivator(LogicalKeyboardKey.keyF, meta: mac, control: !mac):
              _searchFocus.requestFocus,
        },
      },
      child: FileReceiver(
        readClipboard: widget.readClipboard,
        onFiles: (files) => _edit(files: files),
        child: Focus(
          autofocus: true,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 720;
              final list = _list(visible.toList(), wide);
              return Stack(
                children: [
                  const Positioned.fill(child: HaloBackdrop()),
                  Scaffold(
                    backgroundColor: Colors.transparent,
                    body: SafeArea(
                      child: wide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _Sidebar(
                                  views: _views,
                                  view: _view,
                                  counts: counts,
                                  completed: _progress.completedOn(
                                    DateTime.now(),
                                  ),
                                  onView: _changeView,
                                  onAssistant: _openAssistant,
                                  study: _study,
                                  onStudy: _startStudy,
                                  graduation: _graduation,
                                ),
                                Expanded(child: list),
                              ],
                            )
                          : list,
                    ),
                    floatingActionButtonLocation: wide
                        ? FloatingActionButtonLocation.endFloat
                        : FloatingActionButtonLocation.centerFloat,
                    floatingActionButton: wide
                        ? _NewTaskButton(
                            note: _view == TaskView.notes,
                            onPressed: _edit,
                          )
                        : Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Row(
                              children: [
                                _assistantButton(),
                                const Spacer(),
                                _NewTaskButton(
                                  note: _view == TaskView.notes,
                                  onPressed: _edit,
                                ),
                              ],
                            ),
                          ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Align(
                        alignment: const Alignment(0, -0.2),
                        child: ConfettiWidget(
                          confettiController: _confetti,
                          blastDirectionality: BlastDirectionality.explosive,
                          numberOfParticles: 24,
                          emissionFrequency: 0.1,
                          gravity: 0.25,
                          colors: const [
                            HaloColors.accent,
                            HaloColors.good,
                            HaloColors.flag,
                            HaloColors.text,
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// Notes appear once the server can store them.
  List<TaskView> get _views => [
    for (final view in TaskView.values)
      if (view != TaskView.notes || _repository.canNote) view,
  ];

  void _changeView(TaskView view) => setState(() {
    _view = view;
    _search.clear();
  });

  Widget _assistantButton() => Tooltip(
    message: 'Ask Halo',
    child: Material(
      key: const ValueKey('ask-halo'),
      color: HaloColors.raised,
      shape: const CircleBorder(side: BorderSide(color: HaloColors.lineStrong)),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: _openAssistant,
        child: const Padding(
          padding: EdgeInsets.all(4),
          child: AssistantRings(size: 40, animateOnHover: true),
        ),
      ),
    ),
  );

  Widget _list(List<AppTask> tasks, bool wide) {
    final now = DateTime.now();
    final query = _search.text.trim().toLowerCase();
    final groups = query.isEmpty
        ? groupTasks(tasks, _view, now)
        : [
            (
              name: 'Results',
              tasks: tasks
                  .where(
                    (task) => '${task.title}\n${task.description}'
                        .toLowerCase()
                        .contains(query),
                  )
                  .toList(),
            ),
          ].where((group) => group.tasks.isNotEmpty).toList();
    final waiting = _repository.waiting + _files.waiting;
    final changes = '$waiting ${waiting == 1 ? 'change' : 'changes'}';
    final status = _offline
        ? waiting == 0
              ? 'Offline. You can keep working.'
              : 'Offline. $changes will sync when you reconnect.'
        : waiting > 0 && !_syncing
        ? '$changes waiting to sync.'
        : null;
    final side = wide ? 40.0 : 16.0;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(side, wide ? 32 : 20, side, 0),
              sliver: SliverList.list(
                children: [
                  if (!wide) ...[
                    SegmentedButton<TaskView>(
                      showSelectedIcon: false,
                      segments: [
                        for (final view in _views)
                          ButtonSegment(value: view, label: Text(view.label)),
                      ],
                      selected: {_view},
                      onSelectionChanged: (value) => _changeView(value.single),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      spacing: 14,
                      children: [
                        _Goal(completed: _progress.completedOn(now), size: 84),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const _GoalCaption(),
                              const SizedBox(height: 8),
                              SemesterCard(now: now, graduation: _graduation),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Center(
                      child: StudyPanel(timer: _study, onStart: _startStudy),
                    ),
                    const SizedBox(height: 16),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _view.label,
                              style: const TextStyle(
                                fontSize: 28,
                                height: 1.2,
                                letterSpacing: -.7,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              formatDay(now),
                              style: const TextStyle(color: HaloColors.muted),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: wide ? 190 : 130,
                        child: TextField(
                          controller: _search,
                          focusNode: _searchFocus,
                          style: const TextStyle(fontSize: 14),
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            hintText: 'Search',
                            fillColor: HaloColors.glass,
                            prefixIcon: Icon(Icons.search, size: 17),
                            prefixIconConstraints: BoxConstraints(minWidth: 34),
                            contentPadding: EdgeInsets.symmetric(vertical: 9),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: 'Sync now',
                        onPressed: _syncing ? null : _synchronize,
                        icon: const Icon(Icons.sync),
                      ),
                      PopupMenuButton<VoidCallback>(
                        tooltip: 'More',
                        icon: const Icon(Icons.more_horiz),
                        onSelected: (action) => action(),
                        itemBuilder: (_) => [
                          if (_reminders.isSupported)
                            PopupMenuItem(
                              value: _testNotification,
                              child: const Text('Send a test notification'),
                            ),
                          PopupMenuItem(
                            value: _pickGraduation,
                            child: const Text('Set graduation date'),
                          ),
                          PopupMenuItem(
                            value: pb.authStore.clear,
                            child: const Text('Sign out'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  if (status != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        status,
                        style: const TextStyle(
                          color: HaloColors.muted,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  if (_fileProblem != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        _fileProblem!,
                        style: const TextStyle(color: HaloColors.late),
                      ),
                    ),
                ],
              ),
            ),
            if (groups.isEmpty)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(side, 28, side, 0),
                sliver: SliverToBoxAdapter(
                  child: _loading
                      ? const Text(
                          'Loading',
                          style: TextStyle(color: HaloColors.muted),
                        )
                      : _Empty(
                          title: query.isEmpty ? _view.empty : 'No matches',
                          detail: query.isEmpty
                              ? _view.emptyDetail
                              : 'Try a different word.',
                        ),
                ),
              ),
            for (final group in groups)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(side, 28, side, 0),
                sliver: SliverList.builder(
                  itemCount: group.tasks.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return group.name.isEmpty
                          ? const SizedBox.shrink()
                          : _GroupHeader(group);
                    }
                    final task = group.tasks[index - 1];
                    return _TaskRow(
                      key: ValueKey(task.id),
                      task: task,
                      files: _filesByTask[task.id] ?? const [],
                      now: now,
                      first: index == 1,
                      last: index == group.tasks.length,
                      readFile: (file) => _files.read(file, preview: true),
                      onOpenFile: _openFile,
                      onChanged: (value) => _setCompleted(task, value),
                      onOpen: () => _edit(task: task),
                      onDelete: () => _delete(task),
                    );
                  },
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 96)),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.title, required this.detail});
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
    decoration: BoxDecoration(
      color: HaloColors.glass,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: HaloColors.glassLine),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        Text(detail, style: const TextStyle(color: HaloColors.muted)),
      ],
    ),
  );
}

class _NewTaskButton extends StatelessWidget {
  const _NewTaskButton({required this.note, required this.onPressed});
  final bool note;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    key: const ValueKey('new-task'),
    style: FilledButton.styleFrom(
      minimumSize: const Size(0, 42),
      padding: const EdgeInsets.symmetric(horizontal: 18),
    ),
    onPressed: onPressed,
    icon: const Icon(Icons.add, size: 18),
    label: Text(note ? 'New note' : 'New task'),
  );
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.views,
    required this.view,
    required this.counts,
    required this.completed,
    required this.onView,
    required this.onAssistant,
    required this.study,
    required this.onStudy,
    required this.graduation,
  });

  final List<TaskView> views;
  final TaskView view;
  final Map<TaskView, int> counts;
  final int completed;
  final ValueChanged<TaskView> onView;
  final VoidCallback onAssistant;
  final StudyTimer study;
  final VoidCallback onStudy;
  final DateTime? graduation;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 248,
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
      decoration: const BoxDecoration(
        color: Color(0xD90C0E14),
        border: Border(right: BorderSide(color: HaloColors.glassLine)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              SizedBox(width: 4),
              AssistantRings(size: 30),
              SizedBox(width: 6),
              Text(
                'Halo',
                style: TextStyle(
                  fontSize: 16,
                  letterSpacing: -.2,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          for (final item in views)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  backgroundColor: item == view
                      ? const Color(0x12FFFFFF)
                      : null,
                  foregroundColor: item == view
                      ? HaloColors.text
                      : HaloColors.muted,
                ),
                onPressed: () => onView(item),
                child: Row(
                  children: [
                    Icon(item.icon, size: 18),
                    const SizedBox(width: 10),
                    Expanded(child: Text(item.label)),
                    if ((counts[item] ?? 0) > 0)
                      Text(
                        '${counts[item]}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: HaloColors.muted,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, space) => SingleChildScrollView(
                padding: const EdgeInsets.only(top: 14),
                child: Column(
                  children: [
                    // The ring gives way in a short window, so Start stays in view.
                    if (space.maxHeight >= 314) ...[
                      _Goal(
                        completed: completed,
                        size: (space.maxHeight - 242).clamp(72, 148),
                      ),
                      const SizedBox(height: 8),
                      const _GoalCaption(),
                      const SizedBox(height: 14),
                    ],
                    StudyPanel(timer: study, onStart: onStudy),
                  ],
                ),
              ),
            ),
          ),
          const Divider(color: HaloColors.glassLine, height: 25),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: SemesterCard(now: DateTime.now(), graduation: graduation),
          ),
          const SizedBox(height: 18),
          OutlinedButton.icon(
            key: const ValueKey('ask-halo'),
            style: OutlinedButton.styleFrom(
              backgroundColor: HaloColors.raised,
              minimumSize: const Size(0, 44),
            ),
            onPressed: onAssistant,
            icon: const AssistantRings(size: 28),
            label: const Text('Ask Halo'),
          ),
        ],
      ),
    );
  }
}

/// Today's completed tasks as a ring that fills towards the daily goal.
class _Goal extends StatelessWidget {
  const _Goal({required this.completed, this.size = 148});
  final int completed;
  final double size;

  @override
  Widget build(BuildContext context) {
    const goal = DailyTaskProgress.goal;
    final met = completed >= goal;
    return Semantics(
      label: 'Daily goal',
      value: '$completed of $goal done today',
      excludeSemantics: true,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: math.min(completed / goal, 1)),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 500),
        curve: Curves.easeOutCubic,
        builder: (context, value, _) => CustomPaint(
          painter: _GoalPainter(value, met: met),
          child: SizedBox.square(
            dimension: size,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '${(value * 100).round()}%',
                  style: TextStyle(
                    fontSize: size * .2,
                    height: 1.15,
                    letterSpacing: size * -.007,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '$completed/$goal',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: HaloColors.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GoalCaption extends StatelessWidget {
  const _GoalCaption();

  @override
  Widget build(BuildContext context) => const Text(
    'Tasks done today',
    style: TextStyle(color: HaloColors.muted, fontSize: 13),
  );
}

class _GoalPainter extends CustomPainter {
  const _GoalPainter(this.value, {required this.met});
  final double value;
  final bool met;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.shortestSide * .075;
    final ring = (Offset.zero & size).deflate(width / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = HaloColors.glassLine;
    canvas.drawOval(ring, paint);
    if (value <= 0) return;
    paint
      ..color = met ? HaloColors.good : HaloColors.ring
      ..strokeCap = value < 1 ? StrokeCap.round : StrokeCap.butt;
    canvas.drawArc(ring, -math.pi / 2, math.pi * 2 * value, false, paint);
  }

  @override
  bool shouldRepaint(_GoalPainter old) => old.value != value || old.met != met;
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader(this.group);
  final TaskGroup group;

  @override
  Widget build(BuildContext context) {
    final color = group.name == 'Overdue' ? HaloColors.late : HaloColors.muted;
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 10),
      child: Text.rich(
        TextSpan(
          text: group.name,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: color,
          ),
          children: [
            TextSpan(
              text: '  ${group.tasks.length}',
              style: const TextStyle(fontWeight: FontWeight.w400),
            ),
          ],
        ),
      ),
    );
  }
}

class _TaskRow extends StatefulWidget {
  const _TaskRow({
    super.key,
    required this.task,
    required this.files,
    required this.now,
    required this.first,
    required this.last,
    required this.readFile,
    required this.onOpenFile,
    required this.onChanged,
    required this.onOpen,
    required this.onDelete,
  });

  final AppTask task;
  final List<TaskFile> files;
  final DateTime now;
  final bool first;
  final bool last;
  final Future<Uint8List> Function(TaskFile file) readFile;
  final ValueChanged<TaskFile> onOpenFile;
  final ValueChanged<bool> onChanged;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  State<_TaskRow> createState() => _TaskRowState();
}

class _TaskRowState extends State<_TaskRow> {
  bool _active = false;

  Widget _detail(IconData icon, String text, [Color color = HaloColors.muted]) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Text(text, style: TextStyle(fontSize: 12.5, color: color)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final note = task.isNote;
    final done = task.isCompleted && !note;
    final reminder = done ? null : task.reminder;
    final due = DateTime.tryParse(task.dueAt)?.toLocal();
    final scheduled = DateTime.tryParse(task.scheduledAt)?.toLocal();
    final details = [
      if (reminder != null)
        _detail(
          Icons.notifications_none,
          formatReminder(reminder, widget.now),
          reminder.isAfter(widget.now) ? HaloColors.muted : HaloColors.late,
        ),
      if (reminder != null && formatRepeat(task.repeat).isNotEmpty)
        _detail(Icons.repeat, formatRepeat(task.repeat)),
      if (widget.files.isNotEmpty)
        _detail(
          Icons.attach_file,
          '${widget.files.length} ${widget.files.length == 1 ? 'file' : 'files'}',
        ),
      if (due != null)
        _detail(Icons.event_outlined, 'Due ${formatReminder(due, widget.now)}'),
      if (scheduled != null)
        _detail(
          Icons.event_outlined,
          'Planned ${formatReminder(scheduled, widget.now)}',
        ),
      if (task.estimatedMinutes > 0)
        _detail(Icons.schedule, '${task.estimatedMinutes} min'),
      if (task.category.isNotEmpty) _detail(Icons.label_outline, task.category),
    ];
    final picture = widget.files.where((file) => file.isImage).firstOrNull;
    return Material(
      color: _active ? HaloColors.glassActive : HaloColors.glass,
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(widget.first ? 12 : 0),
        bottom: Radius.circular(widget.last ? 12 : 0),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onOpen,
        onHover: (value) => setState(() => _active = value),
        onFocusChange: (value) => setState(() => _active = value),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: widget.last
              ? null
              : const BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: HaloColors.glassLine),
                  ),
                ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (note)
                const SizedBox(
                  width: 48,
                  height: 46,
                  child: Icon(
                    Icons.sticky_note_2_outlined,
                    size: 18,
                    color: HaloColors.muted,
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Semantics(
                    label: 'Complete ${task.title}',
                    child: Checkbox(
                      value: done,
                      shape: const CircleBorder(),
                      side: const BorderSide(
                        color: Color(0xFF6B6F7A),
                        width: 1.5,
                      ),
                      activeColor: HaloColors.good,
                      checkColor: HaloColors.background,
                      onChanged: (value) => widget.onChanged(value ?? false),
                    ),
                  ),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text.rich(
                        TextSpan(
                          children: [
                            if (!note && task.priority == TaskPriority.high)
                              const WidgetSpan(
                                alignment: PlaceholderAlignment.middle,
                                child: Padding(
                                  padding: EdgeInsets.only(right: 6),
                                  child: Icon(
                                    Icons.flag,
                                    size: 15,
                                    color: HaloColors.flag,
                                    semanticLabel: 'High priority',
                                  ),
                                ),
                              ),
                            TextSpan(text: task.title),
                          ],
                        ),
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.45,
                          letterSpacing: -.15,
                          fontWeight: FontWeight.w500,
                          color:
                              done || !note && task.priority == TaskPriority.low
                              ? HaloColors.muted
                              : HaloColors.text,
                          decoration: done ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      if (task.description.isNotEmpty)
                        Text(
                          task.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            height: 1.5,
                            color: HaloColors.muted,
                          ),
                        ),
                      if (details.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Wrap(
                            spacing: 12,
                            runSpacing: 2,
                            children: details,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (picture != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 0, 8),
                  child: FileThumbnail(
                    key: ValueKey(picture.id),
                    file: picture,
                    size: const Size(56, 40),
                    read: widget.readFile,
                    onTap: () => widget.onOpenFile(picture),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 3, left: 4),
                child: Opacity(
                  opacity: _active ? 1 : 0,
                  child: IconButton(
                    tooltip: 'Delete',
                    onPressed: widget.onDelete,
                    icon: const Icon(Icons.delete_outline),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
