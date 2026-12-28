import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pasteboard/pasteboard.dart';

import 'app_theme.dart';
import 'main.dart';
import 'reminder_format.dart';
import 'repeat.dart';
import 'task_files.dart';

typedef NewFile = ({String name, Uint8List bytes});

String _baseName(String path) => path.split(RegExp(r'[\\/]')).last;

/// Copied files first: Finder also offers their icon as an image.
Future<List<NewFile>> clipboardFiles() async {
  try {
    final paths = await Pasteboard.files();
    if (paths.isNotEmpty) {
      return [
        for (final path in paths)
          if (FileSystemEntity.isFileSync(path))
            (name: _baseName(path), bytes: await File(path).readAsBytes()),
      ];
    }
    final image = await Pasteboard.image;
    if (image == null || image.isEmpty) return [];
    final now = DateTime.now().toString().split('.').first;
    // Windows provides BMP data; everything else provides PNG.
    final type = image[0] == 0x42 && image[1] == 0x4D ? 'bmp' : 'png';
    return [
      (name: 'Screenshot ${now.replaceAll(':', '.')}.$type', bytes: image),
    ];
  } catch (error) {
    debugPrint('Clipboard unavailable: $error');
    return [];
  }
}

Future<List<NewFile>> _read(Iterable<XFile> files) async => [
  for (final file in files) (name: file.name, bytes: await file.readAsBytes()),
];

/// Sends pasted or dropped files to [onFiles]. Ordinary text still pastes normally.
class FileReceiver extends StatefulWidget {
  const FileReceiver({
    super.key,
    required this.onFiles,
    required this.child,
    this.readClipboard = clipboardFiles,
  });

  final ValueChanged<List<NewFile>> onFiles;
  final Future<List<NewFile>> Function() readClipboard;
  final Widget child;

  @override
  State<FileReceiver> createState() => _FileReceiverState();
}

class _FileReceiverState extends State<FileReceiver> {
  bool _dragging = false;

  // Every mounted drop target hears a drop, including ones behind a dialog.
  bool get _onTop => mounted && (ModalRoute.of(context)?.isCurrent ?? true);

  Future<void> _drop(DropDoneDetails details) async {
    setState(() => _dragging = false);
    if (!_onTop) return;
    try {
      final files = await _read(details.files);
      if (mounted && files.isNotEmpty) widget.onFiles(files);
    } on FileSystemException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Folders cannot be attached.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Actions(
      actions: {
        PasteTextIntent: _PasteFilesAction(
          read: widget.readClipboard,
          onFiles: (files) {
            if (mounted) widget.onFiles(files);
          },
        ),
      },
      child: DropTarget(
        onDragEntered: (_) => setState(() => _dragging = _onTop),
        onDragExited: (_) => setState(() => _dragging = false),
        onDragDone: _drop,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: _dragging
                ? Border.all(color: HaloColors.accent, width: 2)
                : null,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

class _PasteFilesAction extends Action<PasteTextIntent> {
  _PasteFilesAction({required this.read, required this.onFiles});

  final Future<List<NewFile>> Function() read;
  final ValueChanged<List<NewFile>> onFiles;

  @override
  Future<void> invoke(PasteTextIntent intent) async {
    // The text field's own paste, only reachable during this call.
    final pasteText = callingAction;
    final files = await read();
    if (files.isNotEmpty) {
      onFiles(files);
    } else {
      pasteText?.invoke(intent);
    }
  }
}

/// What the user chose in the editor. Nothing is saved until this is applied.
class TaskEdit {
  const TaskEdit({
    required this.title,
    required this.description,
    required this.priority,
    required this.remindAt,
    required this.repeat,
    required this.dueAt,
    required this.estimatedMinutes,
    required this.category,
    this.isNote = false,
    required this.added,
    required this.removed,
    this.delete = false,
  });

  final String title;
  final String description;
  final TaskPriority priority;
  final String remindAt;
  final String repeat;
  final String dueAt;
  final int estimatedMinutes;
  final String category;
  final bool isNote;
  final List<NewFile> added;
  final Set<String> removed;
  final bool delete;
}

class TaskEditor extends StatefulWidget {
  const TaskEditor({
    super.key,
    this.task,
    this.files = const [],
    this.initialFiles = const [],
    required this.ready,
    this.canRepeat = false,
    this.canNote = false,
    this.startAsNote = false,
    required this.readFile,
    required this.onOpenFile,
    this.readClipboard = clipboardFiles,
  });

  final AppTask? task;
  final List<TaskFile> files;
  final List<NewFile> initialFiles;

  /// Whether the server supports attachments and reminders.
  final bool ready;

  /// Whether the server can store repeating reminders.
  final bool canRepeat;

  /// Whether the server can store notes.
  final bool canNote;

  /// Whether something new begins as a note.
  final bool startAsNote;
  final Future<Uint8List> Function(TaskFile file) readFile;
  final ValueChanged<TaskFile> onOpenFile;
  final Future<List<NewFile>> Function() readClipboard;

  @override
  State<TaskEditor> createState() => _TaskEditorState();
}

class _TaskEditorState extends State<TaskEditor> {
  static const _scheduling = bool.fromEnvironment('TASK_SCHEDULING_ENABLED');

  late final _title = TextEditingController(text: widget.task?.title);
  late final _notes = TextEditingController(text: widget.task?.description);
  late final _minutes = TextEditingController(
    text: '${widget.task?.estimatedMinutes ?? 0}',
  );
  late final _category = TextEditingController(text: widget.task?.category);
  late var _priority = widget.task?.priority ?? TaskPriority.normal;
  late DateTime? _reminder = widget.task?.reminder;
  late String _repeat = parseRepeat(widget.task?.repeat ?? '') == null
      ? ''
      : widget.task!.repeat;
  late bool _note =
      widget.task?.isNote ?? (widget.canNote && widget.startAsNote);
  bool _customRepeat = false;
  int _reminderAsked = 0;
  final _every = TextEditingController();
  late DateTime? _due = DateTime.tryParse(widget.task?.dueAt ?? '')?.toLocal();
  final _added = <TaskFile>[];
  final _removed = <String>{};
  String? _error;

  @override
  void initState() {
    super.initState();
    _addFiles(widget.initialFiles);
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    _minutes.dispose();
    _category.dispose();
    _every.dispose();
    super.dispose();
  }

  List<TaskFile> get _files => [
    ...widget.files.where((file) => !_removed.contains(file.id)),
    ..._added,
  ];

  void _addFiles(List<NewFile> files) {
    _error = null;
    for (final file in files) {
      if (!widget.ready) {
        _error = 'Your server needs the attachments update before files can be saved.';
      } else if (file.bytes.isEmpty) {
        _error = '${file.name} is empty.';
      } else if (file.bytes.length > maxFileBytes) {
        _error = '${file.name} is larger than 10 MB.';
      } else if (_files.length >= maxFilesPerTask) {
        _error = 'A task can hold $maxFilesPerTask files.';
      } else {
        _added.add(
          TaskFile(
            id: newRecordId(),
            task: '',
            name: file.name,
            bytes: file.bytes,
          ),
        );
      }
    }
  }

  Future<void> _pickFiles() async {
    final files = await _read(await openFiles());
    if (mounted) setState(() => _addFiles(files));
  }

  Future<DateTime?> _pickDate(DateTime? current) async {
    final now = DateTime.now();
    final initial = current != null && current.isAfter(now)
        ? current
        : now.add(const Duration(hours: 1));
    final day = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: now,
      lastDate: DateTime(now.year + 10),
    );
    if (day == null || !mounted) return null;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null) return null;
    return DateTime(day.year, day.month, day.day, time.hour, time.minute);
  }

  void _save({bool delete = false}) {
    var title = _title.text.trim();
    if (title.isEmpty && _files.isNotEmpty) {
      title = _files.first.name.replaceFirst(RegExp(r'\.\w+$'), '');
    }
    final minutes = int.tryParse(_minutes.text);
    if (!delete) {
      if (title.isEmpty) {
        setState(
          () => _error = _note
              ? 'Write what the note is about.'
              : 'Give the task a name.',
        );
        return;
      }
      if (_scheduling && (minutes == null || minutes < 0 || minutes > 10080)) {
        setState(() => _error = 'Enter a duration from 0 to 10080 minutes.');
        return;
      }
    }
    // Keep the stored text when the time is unchanged, so it is not a new edit.
    final task = widget.task;
    final reminder = _note || _reminder == null
        ? null
        : alignToRepeat(_repeat, _reminder!);
    Navigator.of(context).pop(
      TaskEdit(
        title: title,
        description: _notes.text.trim(),
        priority: _priority,
        remindAt: reminder == task?.reminder
            ? task?.remindAt ?? ''
            : reminder?.toUtc().toIso8601String() ?? '',
        repeat: reminder == null ? '' : _repeat,
        dueAt: _due?.toUtc().toIso8601String() ?? '',
        estimatedMinutes: minutes ?? 0,
        category: _category.text.trim(),
        isNote: _note,
        added: [
          for (final file in _added) (name: file.name, bytes: file.bytes!),
        ],
        removed: _removed,
        delete: delete,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): _save,
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
      },
      child: Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: FileReceiver(
          readClipboard: widget.readClipboard,
          onFiles: (files) => setState(() => _addFiles(files)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${widget.task == null ? 'New' : 'Edit'} ${_note ? 'note' : 'task'}',
                                style: Theme.of(context)
                                    .dialogTheme
                                    .titleTextStyle,
                              ),
                            ),
                            if (widget.canNote) _kindSwitch(),
                          ],
                        ),
                        const SizedBox(height: 14),
                        _content(),
                        const SizedBox(height: 18),
                        if (_note && _reminder != null)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 12),
                            child: Text(
                              'Notes have no reminder, so saving removes the one you set.',
                              style: TextStyle(
                                color: HaloColors.muted,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        if (!_note) ..._reminderFields(now),
                        if (!_note && !widget.ready)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 12),
                            child: Text(
                              'Reminds you on this computer only. Your other devices and file attachments need the server update.',
                              style: TextStyle(
                                color: HaloColors.muted,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        if (!_note)
                          _FieldRow(
                            icon: Icons.flag_outlined,
                            label: 'Priority',
                            child: _priorityPicker(),
                          ),
                        if (_scheduling && !_note) ..._schedulingFields(now),
                      ],
                    ),
                  ),
                ),
                _footer(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _kindSwitch() => SegmentedButton<bool>(
    showSelectedIcon: false,
    style: SegmentedButton.styleFrom(
      visualDensity: VisualDensity.compact,
      selectedBackgroundColor: HaloColors.action,
      selectedForegroundColor: Colors.white,
    ),
    segments: const [
      ButtonSegment(value: false, label: Text('Task')),
      ButtonSegment(value: true, label: Text('Note')),
    ],
    selected: {_note},
    onSelectionChanged: (value) => setState(() => _note = value.single),
  );

  /// The task and its details in separate, labelled boxes, then the files.
  Widget _content() {
    Widget field(String label, TextField box) => MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          box,
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field(
          _note ? 'Note' : 'Task',
          TextField(
            controller: _title,
            autofocus: widget.task == null,
            maxLength: 200,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _save(),
            contextMenuBuilder: _contextMenu,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            decoration: InputDecoration(
              hintText: _note
                  ? 'What is this about?'
                  : 'What do you need to do?',
              counterText: '',
            ),
          ),
        ),
        const SizedBox(height: 14),
        field(
          'Details',
          TextField(
            controller: _notes,
            minLines: _note ? 7 : 3,
            maxLines: _note ? 14 : 8,
            maxLength: 4000,
            contextMenuBuilder: _contextMenu,
            decoration: InputDecoration(
              hintText: _note ? 'Write anything' : 'Add details (optional)',
              counterText: '',
            ),
          ),
        ),
        if (widget.ready) ..._attachments(),
      ],
    );
  }

  /// The usual menu, with a Paste that also takes images.
  Widget _contextMenu(BuildContext context, EditableTextState field) {
    final items = [
      for (final item in field.contextMenuButtonItems)
        if (item.type != ContextMenuButtonType.paste) item,
    ];
    final copy = items.indexWhere(
      (item) => item.type == ContextMenuButtonType.copy,
    );
    items.insert(
      copy + 1,
      ContextMenuButtonItem(
        type: ContextMenuButtonType.paste,
        onPressed: () async {
          field.hideToolbar();
          final files = await widget.readClipboard();
          if (!mounted) return;
          if (files.isEmpty) {
            await field.pasteText(SelectionChangedCause.toolbar);
          } else {
            setState(() => _addFiles(files));
          }
        },
      ),
    );
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: field.contextMenuAnchors,
      buttonItems: items,
    );
  }

  Future<void> _pasteImage() async {
    final files = await widget.readClipboard();
    if (!mounted) return;
    setState(() {
      _addFiles(files);
      if (files.isEmpty) _error = 'Copy an image or screenshot first.';
    });
  }

  Widget _priorityPicker() => SegmentedButton<TaskPriority>(
    showSelectedIcon: false,
    style: SegmentedButton.styleFrom(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      foregroundColor: HaloColors.muted,
      selectedForegroundColor: HaloColors.text,
      selectedBackgroundColor: const Color(0xFF2A2F3B),
    ),
    segments: const [
      ButtonSegment(value: TaskPriority.low, label: Text('Low')),
      ButtonSegment(value: TaskPriority.normal, label: Text('Normal')),
      ButtonSegment(value: TaskPriority.high, label: Text('High')),
    ],
    selected: {_priority},
    onSelectionChanged: (value) => setState(() => _priority = value.single),
  );

  /// Stays in view while the rest scrolls.
  Widget _footer() => Padding(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              _error!,
              style: const TextStyle(color: HaloColors.late),
            ),
          ),
        Row(
          children: [
            if (widget.task != null)
              TextButton(
                style: TextButton.styleFrom(foregroundColor: HaloColors.late),
                onPressed: () => _save(delete: true),
                child: const Text('Delete'),
              ),
            const Spacer(),
            OutlinedButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _save,
              child: Text(
                widget.task == null
                    ? (_note ? 'Add note' : 'Add task')
                    : 'Save',
              ),
            ),
          ],
        ),
      ],
    ),
  );

  List<Widget> _attachments() => [
    if (_files.isNotEmpty)
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final file in _files)
              SizedBox(
                width: 96,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Stack(
                      children: [
                        FileThumbnail(
                          key: ValueKey(file.id),
                          file: file,
                          size: const Size(96, 68),
                          read: widget.readFile,
                          onTap: () => widget.onOpenFile(file),
                        ),
                        Positioned(
                          top: 2,
                          right: 2,
                          child: IconButton(
                            tooltip: 'Remove ${file.name}',
                            iconSize: 13,
                            constraints: const BoxConstraints.tightFor(
                              width: 24,
                              height: 24,
                            ),
                            padding: EdgeInsets.zero,
                            style: IconButton.styleFrom(
                              backgroundColor: const Color(0xD90B0C0E),
                              foregroundColor: HaloColors.text,
                              shape: const CircleBorder(),
                            ),
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() {
                              if (!_added.remove(file)) _removed.add(file.id);
                            }),
                          ),
                        ),
                      ],
                    ),
                    // A picture speaks for itself; other files need their name.
                    if (!file.isImage)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          file.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: HaloColors.muted,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    const SizedBox(height: 12),
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (icon, label, action) in [
          (Icons.content_paste, 'Paste image', _pasteImage),
          (Icons.attach_file, 'Add file', _pickFiles),
        ])
          TextButton.icon(
            style: TextButton.styleFrom(
              backgroundColor: HaloColors.raised,
              foregroundColor: HaloColors.text,
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            onPressed: action,
            icon: Icon(icon, size: 16),
            label: Text(label),
          ),
      ],
    ),
  ];

  List<Widget> _reminderFields(DateTime now) {
    final presets = reminderPresets(now);
    return [
      _FieldRow(
        icon: Icons.notifications_none,
        label: 'Reminder',
        child: DropdownButtonFormField<int>(
          key: ValueKey('reminder $_reminder $_reminderAsked'),
          initialValue: _reminder == null ? -1 : -2,
          isExpanded: true,
          items: [
            const DropdownMenuItem(value: -1, child: Text('No reminder')),
            if (_reminder != null)
              DropdownMenuItem(
                value: -2,
                child: Text(formatReminder(_reminder!, now)),
              ),
            for (final (index, preset) in presets.indexed)
              DropdownMenuItem(value: index, child: Text(preset.label)),
            const DropdownMenuItem(
              value: -3,
              child: Text('Pick a date and time…'),
            ),
          ],
          onChanged: (value) async {
            if (value == -2) return;
            final date = switch (value!) {
              -1 => null,
              -3 => await _pickDate(_reminder) ?? _reminder,
              final index => presets[index].date,
            };
            if (!mounted) return;
            setState(() {
              // Shows the real answer again after a cancelled date picker.
              _reminderAsked++;
              _setReminder(date);
            });
          },
        ),
      ),
      if (widget.canRepeat && _reminder != null) ..._repeatFields(_reminder!),
    ];
  }

  void _setReminder(DateTime? date) {
    _reminder = date;
    _repeat = date == null ? '' : rebaseRepeat(_repeat, date);
    if (_repeat.isEmpty) _customRepeat = false;
  }

  List<Widget> _repeatFields(DateTime date) {
    const custom = 'custom';
    final choices = repeatChoices(date);
    if (!choices.any((choice) => choice.rule == _repeat)) {
      choices.add((rule: _repeat, label: formatRepeat(_repeat)));
    }
    return [
      _FieldRow(
        icon: Icons.repeat,
        label: 'Repeat',
        child: DropdownButtonFormField<String>(
          key: ValueKey('repeat $date $_repeat $_customRepeat'),
          initialValue: _customRepeat ? custom : _repeat,
          isExpanded: true,
          items: [
            for (final choice in choices)
              DropdownMenuItem(value: choice.rule, child: Text(choice.label)),
            const DropdownMenuItem(value: custom, child: Text('Custom…')),
          ],
          onChanged: (value) => setState(() {
            _customRepeat = value == custom;
            if (!_customRepeat) {
              _repeat = value!;
            } else if (_repeat.isEmpty) {
              _repeat = '1w:${date.weekday}';
            }
            if (_customRepeat) {
              final rule = parseRepeat(_repeat)!;
              _every.text =
                  '${_isYearly(rule) ? rule.every ~/ 12 : rule.every}';
            }
          }),
        ),
      ),
      if (_customRepeat)
        Padding(
          padding: const EdgeInsets.only(left: _FieldRow.indent, bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _customRepeatFields(date),
          ),
        ),
    ];
  }

  static bool _isYearly(RepeatRule rule) =>
      rule.unit == 'm' && rule.every % 12 == 0;

  List<Widget> _customRepeatFields(DateTime date) {
    final rule = parseRepeat(_repeat)!;
    final unit = _isYearly(rule) ? 'y' : rule.unit;
    void change(String unit, Iterable<int> days) {
      final typed = int.tryParse(_every.text) ?? 0;
      // Half-typed: keep the last complete answer.
      if (typed < 1) return;
      final every = typed.clamp(1, unit == 'y' ? 83 : 99);
      final sorted = days.toList()..sort();
      setState(
        () => _repeat = switch (unit) {
          'd' => '${every}d',
          'w' => '${every}w:${sorted.isEmpty ? date.weekday : sorted.join()}',
          'y' => '${every * 12}m:${date.day}',
          _ => '${every}m:${date.day}',
        },
      );
    }

    return [
      Row(
        children: [
          const Text('Every'),
          const SizedBox(width: 10),
          SizedBox(
            width: 72,
            child: TextField(
              controller: _every,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(2),
              ],
              onChanged: (_) => change(unit, rule.days),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue: unit,
              items: const [
                DropdownMenuItem(value: 'd', child: Text('days')),
                DropdownMenuItem(value: 'w', child: Text('weeks')),
                DropdownMenuItem(value: 'm', child: Text('months')),
                DropdownMenuItem(value: 'y', child: Text('years')),
              ],
              onChanged: (value) => change(value!, [date.weekday]),
            ),
          ),
        ],
      ),
      if (unit == 'w') ...[
        const SizedBox(height: 10),
        Wrap(
          spacing: 4,
          runSpacing: 6,
          children: [
            for (final (index, name) in repeatDays.indexed)
              FilterChip(
                label: Text(name),
                labelPadding: EdgeInsets.zero,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                showCheckmark: false,
                selected: rule.days.contains(index + 1),
                onSelected: (on) => change('w', {
                  ...rule.days.where((day) => day != index + 1),
                  if (on) index + 1,
                }),
              ),
          ],
        ),
      ],
    ];
  }

  List<Widget> _schedulingFields(DateTime now) => [
    const SizedBox(height: 16),
    Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () async {
              final date = await _pickDate(_due);
              if (date != null) setState(() => _due = date);
            },
            icon: const Icon(Icons.event_outlined, size: 17),
            label: Text(
              _due == null
                  ? 'Choose a due date'
                  : 'Due ${formatReminder(_due!, now)}',
            ),
          ),
        ),
        if (_due != null)
          IconButton(
            tooltip: 'Clear due date',
            icon: const Icon(Icons.close),
            onPressed: () => setState(() => _due = null),
          ),
      ],
    ),
    const SizedBox(height: 10),
    TextField(
      controller: _minutes,
      keyboardType: TextInputType.number,
      decoration: const InputDecoration(labelText: 'Estimated minutes'),
    ),
    const SizedBox(height: 10),
    TextField(
      controller: _category,
      maxLength: 80,
      decoration: const InputDecoration(labelText: 'Category', counterText: ''),
    ),
  ];
}

/// One setting: what it is on the left, its value on the right.
class _FieldRow extends StatelessWidget {
  const _FieldRow({
    required this.icon,
    required this.label,
    required this.child,
  });

  static const indent = 106.0;

  final IconData icon;
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        SizedBox(
          width: indent,
          child: Row(
            children: [
              Icon(icon, size: 18, color: HaloColors.muted),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ),
        ),
        Expanded(child: child),
      ],
    ),
  );
}

class FileThumbnail extends StatefulWidget {
  const FileThumbnail({
    super.key,
    required this.file,
    required this.size,
    required this.read,
    required this.onTap,
  });

  final TaskFile file;
  final Size size;
  final Future<Uint8List> Function(TaskFile file) read;
  final VoidCallback onTap;

  @override
  State<FileThumbnail> createState() => _FileThumbnailState();
}

class _FileThumbnailState extends State<FileThumbnail> {
  late final Future<Uint8List>? _bytes = widget.file.isImage
      ? widget.read(widget.file)
      : null;

  @override
  Widget build(BuildContext context) {
    Widget placeholder(IconData icon) =>
        Icon(icon, size: 18, color: HaloColors.muted);
    return Tooltip(
      message: widget.file.name,
      child: Material(
        color: HaloColors.raised,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(5),
          side: const BorderSide(color: HaloColors.lineStrong),
        ),
        child: InkWell(
          onTap: widget.onTap,
          child: SizedBox.fromSize(
            size: widget.size,
            child: _bytes == null
                ? placeholder(Icons.insert_drive_file_outlined)
                : FutureBuilder(
                    future: _bytes,
                    builder: (context, snapshot) => snapshot.hasData
                        ? Image.memory(
                            snapshot.data!,
                            fit: BoxFit.cover,
                            cacheWidth: 200,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) =>
                                placeholder(Icons.image_outlined),
                          )
                        : placeholder(Icons.image_outlined),
                  ),
          ),
        ),
      ),
    );
  }
}
