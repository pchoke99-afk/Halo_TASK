import 'dart:async';
import 'dart:typed_data';

import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:pocketbase/pocketbase.dart';

import 'main.dart';

const taskFilesCollection = 'task_files';
const taskFilesBoxName = 'task_files';
const maxFileBytes = 10 * 1024 * 1024;
const maxFilesPerTask = 10;

final _viewable = RegExp(r'\.(png|jpe?g|gif|webp|bmp)$', caseSensitive: false);

class TaskFile {
  const TaskFile({
    required this.id,
    required this.task,
    required this.name,
    this.file = '',
    this.bytes,
  });

  factory TaskFile.fromMap(Map<dynamic, dynamic> map) => TaskFile(
    id: map['id'] as String,
    task: map['task'] as String,
    name: map['name'] as String,
    file: map['file'] as String? ?? '',
    bytes: map['bytes'] as Uint8List?,
  );

  final String id;
  final String task;
  final String name;

  /// The stored name on the server. Empty until uploaded.
  final String file;

  /// Present while the file still waits on this device.
  final Uint8List? bytes;

  bool get isImage => _viewable.hasMatch(name);

  Map<String, dynamic> toMap() => {
    'id': id,
    'task': task,
    'name': name,
    'file': file,
    if (bytes != null) 'bytes': bytes,
  };
}

/// Attachments for the signed-in account. Uploads and removals wait until the
/// server is reachable, and survive restarts.
class TaskFileRepository {
  TaskFileRepository() : userId = pb.authStore.record?.id;

  final String? userId;
  final Box _box = Hive.box(taskFilesBoxName);
  final _previews = <String, Future<Uint8List>>{};
  Future<void>? _running;
  ({DateTime at, Future<String> value})? _token;

  String get _filesKey => 'files:$userId';
  String get _removalsKey => 'removals:$userId';
  String get _readyKey => 'ready:$userId';
  String get _uploadPrefix => 'upload:$userId:';

  /// False until the server is known to have the attachments and reminders update.
  bool get ready => _box.get(_readyKey) == true;

  List<TaskFile> get _files => [
    for (final map in _box.get(_filesKey) as List? ?? [])
      TaskFile.fromMap(map as Map),
  ];
  Set<String> get _removals =>
      (_box.get(_removalsKey) as List? ?? []).cast<String>().toSet();
  List<TaskFile> get _uploads => [
    for (final key in _box.keys)
      if (key is String && key.startsWith(_uploadPrefix))
        TaskFile.fromMap(_box.get(key) as Map),
  ];

  int get waiting => _uploads.length + _removals.length;

  Map<String, List<TaskFile>> byTask() {
    final uploads = _uploads;
    final hidden = {..._removals, for (final file in uploads) file.id};
    final result = <String, List<TaskFile>>{};
    for (final file in [
      ..._files.where((file) => !hidden.contains(file.id)),
      ...uploads,
    ]) {
      (result[file.task] ??= []).add(file);
    }
    return result;
  }

  Future<void> _saveFiles(Iterable<TaskFile> files) =>
      _box.put(_filesKey, [for (final file in files) file.toMap()]);

  Future<void> add(TaskFile file) =>
      _box.put('$_uploadPrefix${file.id}', file.toMap());

  Future<void> remove(String id) async {
    // Queue the server removal too: an upload may have landed without a response.
    await _box.put(_removalsKey, {..._removals, id}.toList());
    await _box.delete('$_uploadPrefix$id');
  }

  /// The server deletes stored files with their task. Drop copies still waiting here.
  Future<void> forgetTask(String task) => _box.deleteAll([
    for (final file in _uploads)
      if (file.task == task) '$_uploadPrefix${file.id}',
  ]);

  void _checkSession() {
    if (userId == null || pb.authStore.record?.id != userId) {
      throw StateError('Session changed.');
    }
  }

  /// Returns the names of files the server refused. They stay on this device.
  Future<List<String>> sync() async {
    if (_running != null) {
      await _running;
      return [];
    }
    final result = _sync();
    _running = result.then<void>((_) {}, onError: (_) {});
    try {
      return await result;
    } finally {
      _running = null;
    }
  }

  Future<List<String>> _sync() async {
    _checkSession();
    final collection = pb.collection(taskFilesCollection);
    final List<RecordModel> records;
    try {
      records = await collection.getFullList().timeout(
        const Duration(seconds: 20),
      );
    } on ClientException catch (error) {
      if (error.statusCode != 404) rethrow;
      await _box.put(_readyKey, false);
      return [];
    }
    _checkSession();
    await _box.put(_readyKey, true);
    var files = [
      for (final record in records)
        if (record.getStringValue('user') == userId) _fromRecord(record),
    ];
    for (final id in _removals) {
      if (files.any((file) => file.id == id)) {
        try {
          await collection.delete(id).timeout(const Duration(seconds: 20));
        } on ClientException catch (error) {
          if (error.statusCode != 404) rethrow;
        }
        files = files.where((file) => file.id != id).toList();
      }
      await _box.put(_removalsKey, _removals.difference({id}).toList());
    }
    await _saveFiles(files);
    final refused = <String>[];
    for (final upload in _uploads) {
      if (!files.any((file) => file.id == upload.id)) {
        _checkSession();
        try {
          final record = await collection
              .create(
                body: {
                  'id': upload.id,
                  'user': userId,
                  'task': upload.task,
                  'name': upload.name,
                },
                files: [
                  http.MultipartFile.fromBytes(
                    'file',
                    upload.bytes!,
                    filename: upload.name,
                  ),
                ],
              )
              .timeout(const Duration(minutes: 2));
          files.add(_fromRecord(record));
          await _saveFiles(files);
        } on ClientException catch (error) {
          // One refused file must not hold up the others.
          if (error.statusCode != 400) rethrow;
          refused.add(upload.name);
          continue;
        }
      }
      await _box.delete('$_uploadPrefix${upload.id}');
    }
    return refused;
  }

  TaskFile _fromRecord(RecordModel record) => TaskFile(
    id: record.id,
    task: record.getStringValue('task'),
    name: record.getStringValue('name'),
    file: record.getStringValue('file'),
  );

  Future<Uint8List> read(TaskFile file, {bool preview = false}) async {
    if (file.bytes != null) return file.bytes!;
    if (preview) {
      final cached = _previews[file.id] ??= _download(file, preview: true);
      try {
        return await cached;
      } catch (_) {
        unawaited(_previews.remove(file.id));
        rethrow;
      }
    }
    return _download(file, preview: false);
  }

  Future<Uint8List> _download(TaskFile file, {required bool preview}) async {
    _checkSession();
    // File tokens last about two minutes.
    var token = _token;
    if (token == null ||
        DateTime.now().difference(token.at) > const Duration(minutes: 1)) {
      token = _token = (at: DateTime.now(), value: pb.files.getToken());
    }
    final String value;
    try {
      value = await token.value;
    } catch (_) {
      _token = null;
      rethrow;
    }
    final url = pb.buildURL(
      '/api/files/$taskFilesCollection/${file.id}/${Uri.encodeComponent(file.file)}',
      {'token': value, if (preview) 'thumb': '160x160'},
    );
    final client = pb.httpClientFactory();
    try {
      final response = await client
          .get(url)
          .timeout(const Duration(minutes: 2));
      if (response.statusCode != 200) {
        throw ClientException(url: url, statusCode: response.statusCode);
      }
      return response.bodyBytes;
    } finally {
      client.close();
    }
  }
}
