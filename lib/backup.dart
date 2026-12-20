part of 'model.dart';

const _backupLimit = 64 * 1024 * 1024;
const _databaseEditorFormat = 'optima-database-editor';
const _backupFields = [
  'profiles',
  'accounts',
  'roleDirectory',
  'rooms',
  'branches',
  'supplyCatalog',
  'messages',
  'read',
  'notified',
  'seq',
];
const _invalidBackup = OptimaError('backupInvalid');

class OptimaBackup {
  const OptimaBackup._(this._data, this._files);

  final Json _data;
  final Json _files;

  int get rooms => (_data['rooms'] as List).length;
  int get messages => (_data['messages'] as Json).values.cast<List>().fold(
    0,
    (count, list) => count + list.length,
  );
}

extension OptimaBackups on OptimaStore {
  Future<String> databaseEditorJson(Role actor) async {
    _checkDatabaseAccess(actor);
    await _queue;
    final data = {for (final field in _backupFields) field: _state[field]};
    return const JsonEncoder.withIndent('  ').convert({
      'format': _databaseEditorFormat,
      'version': 1,
      'database': data,
    });
  }

  Future<void> applyDatabaseEditorJson(Role actor, String source) async {
    _checkDatabaseAccess(actor);
    if (utf8.encode(source).length > _backupLimit) {
      throw const OptimaError('backupTooLarge');
    }
    try {
      final document = jsonDecode(source);
      if (document is! Json ||
          document['format'] != _databaseEditorFormat ||
          document['version'] != 1 ||
          document['database'] is! Json) {
        throw _invalidBackup;
      }
      final data = document['database'] as Json;
      data['branches'] ??= <dynamic>[];
      data['supplyCatalog'] ??= _initialSupplyCatalog();
      _ensureSupplyCatalog(data);
      data['roleDirectory'] ??= _defaultRoleDirectory();
      _validateDatabase(data);
      await _queue;
      final currentData = {
        for (final field in _backupFields) field: _state[field],
      };
      final currentFiles = _databaseAttachments(currentData);
      final editedFiles = _databaseAttachments(data);
      final filesMatch =
          currentFiles.length == editedFiles.length &&
          currentFiles.entries.every((entry) {
            final edited = editedFiles[entry.key];
            return edited != null &&
                jsonEncode(edited.toJson()) == jsonEncode(entry.value.toJson());
          });
      if (!filesMatch) throw const OptimaError('databaseEditorAttachments');
      await _write((draft) {
        final remembered = parseRole(draft['remembered']);
        if (remembered != null &&
            jsonEncode(_account(draft, remembered)) !=
                jsonEncode(_account(data, remembered))) {
          draft['remembered'] = null;
        }
        for (final field in _backupFields) {
          draft[field] = data[field];
        }
        _syncUnassignedBranchProducts(draft);
      });
    } on FormatException {
      throw _invalidBackup;
    }
  }

  Future<File> exportDatabase(
    Role actor,
    Directory staging,
    Directory media,
  ) async {
    _checkDatabaseAccess(actor);
    await _queue;
    final data = {for (final field in _backupFields) field: _state[field]};
    final files = _databaseAttachments(data);
    final header = jsonEncode({
      'format': 'optima-backup',
      'version': 1,
      'database': data,
    });
    final prefix = header.substring(0, header.length - 1) + ',"files":{';
    var length = utf8.encode(prefix).length + 2;
    for (final file in files.values) {
      length += file.storageKey.length + 6 + ((file.bytes + 2) ~/ 3) * 4;
    }
    if (length > _backupLimit) throw const OptimaError('backupTooLarge');
    await staging.create(recursive: true);
    final temporary = await staging.createTemp('export-');
    final output = File.fromUri(temporary.uri.resolve('Optima-backup.json'));
    try {
      final writer = await output.open(mode: FileMode.write);
      try {
        await writer.writeString(prefix);
        var first = true;
        for (final entry in files.values) {
          final source = File.fromUri(media.uri.resolve(entry.storageKey));
          if (!await source.exists() || await source.length() != entry.bytes) {
            throw const OptimaError('backupMissingFile');
          }
          await writer.writeString(
            '${first ? '' : ','}"${entry.storageKey}":"',
          );
          await for (final chunk in source.openRead().transform(
            base64.encoder,
          )) {
            await writer.writeString(chunk);
          }
          await writer.writeString('"');
          first = false;
        }
        await writer.writeString('}}');
        await writer.flush();
      } finally {
        await writer.close();
      }
      return output;
    } catch (_) {
      await _removeBackupTemp(temporary);
      rethrow;
    }
  }

  Future<OptimaBackup> inspectDatabase(Role actor, File source) async {
    _checkDatabaseAccess(actor);
    if (await source.length() > _backupLimit) {
      throw const OptimaError('backupTooLarge');
    }
    try {
      final backup = jsonDecode(await source.readAsString());
      if (backup is! Json ||
          backup['format'] != 'optima-backup' ||
          backup['version'] != 1 ||
          backup['database'] is! Json ||
          backup['files'] is! Json) {
        throw _invalidBackup;
      }
      final data = backup['database'] as Json;
      final files = backup['files'] as Json;
      data['branches'] ??= <dynamic>[];
      data['supplyCatalog'] ??= _initialSupplyCatalog();
      _ensureSupplyCatalog(data);
      data['roleDirectory'] ??= _defaultRoleDirectory();
      _validateDatabase(data);
      final attachments = _databaseAttachments(data);
      if (files.length != attachments.length) throw _invalidBackup;
      for (final file in attachments.values) {
        final value = files[file.storageKey];
        if (value is! String || base64Decode(value).length != file.bytes)
          throw _invalidBackup;
      }
      return OptimaBackup._(data, files);
    } on FormatException {
      throw _invalidBackup;
    }
  }

  Future<bool> importDatabase(
    Role actor,
    OptimaBackup backup,
    Directory media,
  ) async {
    _checkDatabaseAccess(actor);
    final data = jsonDecode(jsonEncode(backup._data)) as Json;
    final installed = <String, String>{};
    if (backup._files.isNotEmpty) await media.create(recursive: true);
    late Iterable<ChatAttachment> previous;
    try {
      for (final entry in backup._files.entries) {
        final hex = OptimaStore._newConferenceId();
        final extension = entry.key.contains('.')
            ? '.${entry.key.split('.').last}'
            : '';
        final newKey =
            '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
            '${hex.substring(16, 20)}-${hex.substring(20)}$extension';
        final destination = File.fromUri(media.uri.resolve(newKey));
        await destination.create(exclusive: true);
        installed[entry.key] = newKey;
        await destination.writeAsBytes(
          base64Decode(entry.value as String),
          flush: true,
        );
      }
      for (final file in _databaseAttachmentRecords(data)) {
        file['storageKey'] = installed[file['storageKey']]!;
      }
      await _write((draft) {
        previous = _databaseAttachments(draft).values;
        final remembered = parseRole(draft['remembered']);
        if (remembered != null &&
            data.containsKey('accounts') &&
            jsonEncode(_account(draft, remembered)) !=
                jsonEncode(_account(data, remembered))) {
          draft['remembered'] = null;
        }
        for (final field in _backupFields) {
          if (data.containsKey(field)) draft[field] = data[field];
        }
        _syncUnassignedBranchProducts(draft);
      });
    } catch (_) {
      await _removeMedia(media, installed.values);
      rethrow;
    }
    return _removeMedia(media, previous.map((file) => file.storageKey));
  }

  Future<bool> clearDatabase(Role actor, Directory media) async {
    _checkDatabaseAccess(actor);
    late Iterable<ChatAttachment> previous;
    await _write((draft) {
      previous = _databaseAttachments(draft).values;
      final empty = OptimaStore._defaults();
      for (final field in _backupFields) {
        if (field != 'accounts') draft[field] = empty[field];
      }
    });
    return _removeMedia(media, previous.map((file) => file.storageKey));
  }
}

void _checkDatabaseAccess(Role actor) {
  if (actor != Role.development) throw const OptimaError('noAccess');
}

Future<void> _removeBackupTemp(Directory temporary) async {
  try {
    await temporary.delete(recursive: true);
  } on FileSystemException {
    // The application cache can be purged by the device.
  }
}

Future<bool> _removeMedia(Directory media, Iterable<String> keys) async {
  var cleaned = true;
  for (final key in keys) {
    try {
      final file = File.fromUri(media.uri.resolve(key));
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      cleaned = false;
    }
  }
  return cleaned;
}

Iterable<Json> _databaseMessages(Json data) => (data['messages'] as Json).values
    .cast<List>()
    .expand((list) => list.cast<Json>());

Iterable<Json> _databaseAttachmentRecords(Json data) sync* {
  for (final message in _databaseMessages(data)) {
    yield* (message['attachments'] as List? ?? const []).whereType<Json>();
  }
  for (final declaration in _catalogRecords(data, 'declarations')) {
    yield* _supplyDocumentAttachmentRecords(declaration);
  }
}

Map<String, ChatAttachment> _databaseAttachments(Json data) {
  final files = <String, ChatAttachment>{};
  for (final record in _databaseAttachmentRecords(data)) {
    final file = ChatAttachment.parse(record);
    if (file == null) throw _invalidBackup;
    if (files[file.storageKey] case final ChatAttachment other
        when other.bytes != file.bytes) {
      throw _invalidBackup;
    }
    files[file.storageKey] = file;
  }
  return files;
}

void _validateDatabase(Json data) {
  final seq = data['seq'];
  final rooms = data['rooms'];
  final branches = data['branches'];
  final messages = data['messages'];
  final profiles = data['profiles'];
  final read = data['read'];
  final notified = data['notified'];
  if (seq is! int ||
      seq < 0 ||
      rooms is! List ||
      branches is! List ||
      messages is! Json ||
      profiles is! Json ||
      (data.containsKey('accounts') && !_validAccounts(data['accounts'])) ||
      !_validRoleDirectory(data['roleDirectory']) ||
      read is! Json ||
      notified is! Json)
    throw _invalidBackup;
  final ids = <int>{};
  final roomKeys = <String>{};
  final conferences = <String>{};
  bool validId(Object? id) => id is int && id > 0 && id <= seq && ids.add(id);
  for (final room in rooms) {
    if (room is! Json ||
        !validId(room['id']) ||
        !_validText(room['name'], 70) ||
        parseRole(room['createdBy']) == null ||
        room['participants'] is! List ||
        !_validChatCategories(data, room['categories']))
      throw _invalidBackup;
    final participants = room['participants'] as List;
    if (participants.isEmpty ||
        participants.any((role) => parseRole(role) == null) ||
        participants.length != participants.toSet().length)
      throw _invalidBackup;
    final conference = room['conferenceId'];
    if (conference != null &&
        (conference is! String ||
            !RegExp(r'^[a-f0-9]{32}$').hasMatch(conference) ||
            !conferences.add(conference))) {
      throw _invalidBackup;
    }
    roomKeys.add(room['id'].toString());
  }
  for (final branch in branches) {
    if (branch is! Json ||
        !validId(branch['id']) ||
        !_validSupplyBranch(branch)) {
      throw _invalidBackup;
    }
    final chatId = branch['chatId'];
    if (chatId != null &&
        (chatId is! int ||
            !_supplyChatMatches(data, chatId, parseRole(branch['role'])!)))
      throw _invalidBackup;
  }
  if (!_validSupplyCatalog(data, validId)) throw _invalidBackup;
  for (final entry in messages.entries) {
    final history = entry.value;
    if (!roomKeys.contains(entry.key) || history is! List) throw _invalidBackup;
    final tasks = <int, ChatTask>{};
    for (final message in history) {
      if (message is! Json ||
          !validId(message['id']) ||
          parseRole(message['by']) == null ||
          !_validText(message['body'], 2000, allowEmpty: true) ||
          !_validTimestamp(message['sentAt']) ||
          (message['editedAt'] != null &&
              !_validTimestamp(message['editedAt'])))
        throw _invalidBackup;
      final attachments = message['attachments'];
      if (attachments != null &&
          (attachments is! List ||
              attachments.any((data) => ChatAttachment.parse(data) == null)))
        throw _invalidBackup;
      if (message['task'] != null) {
        final task = ChatTask.parse(message['task']);
        if (task == null || message['taskEvent'] != null) throw _invalidBackup;
        tasks[message['id'] as int] = task;
      }
      if (message['taskEvent'] != null) {
        final event = ChatTaskEvent.parse(message['taskEvent']);
        final task = tasks[event?.taskId];
        if (event == null ||
            task == null ||
            !task.info.assignees.containsAll(event.recipients ?? const {})) {
          throw _invalidBackup;
        }
      }
    }
  }
  for (final entry in profiles.entries) {
    final profile = entry.value;
    if (parseRole(entry.key) == null ||
        profile is! Json ||
        (profile['name'] != null &&
            !_validText(profile['name'], 70, allowEmpty: true)))
      throw _invalidBackup;
    final photo = profile['photo'];
    if (profile['phone'] != null &&
        !_validOptionalProfilePhone(profile['phone'])) {
      throw _invalidBackup;
    }
    final whatsapp = profile['whatsapp'];
    if (whatsapp != null &&
        (whatsapp is! String ||
            (whatsapp.isNotEmpty && whatsappContactUri(whatsapp) == null))) {
      throw _invalidBackup;
    }
    if (photo != null &&
        (photo is! String ||
            photo.length > 301000 ||
            base64Decode(photo).isEmpty ||
            base64Decode(photo).length > 220 * 1024))
      throw _invalidBackup;
  }
  bool validCursor(Object? value) => value is int && value >= 0 && value <= seq;
  for (final entry in read.entries) {
    final cursors = entry.value;
    if (parseRole(entry.key) == null ||
        cursors is! Json ||
        cursors.entries.any(
          (cursor) =>
              !roomKeys.contains(cursor.key) || !validCursor(cursor.value),
        ))
      throw _invalidBackup;
  }
  if (notified.entries.any(
    (entry) => parseRole(entry.key) == null || !validCursor(entry.value),
  ))
    throw _invalidBackup;
}

bool _validText(Object? text, int limit, {bool allowEmpty = false}) =>
    text is String &&
    text.length <= limit &&
    (allowEmpty || text.trim().isNotEmpty);

bool _validTimestamp(Object? value) =>
    value is int && value.abs() <= 8640000000000000;
