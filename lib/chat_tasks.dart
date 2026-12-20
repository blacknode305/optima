part of 'model.dart';

enum TaskRepeat {
  once,
  daily,
  weekly;

  int get step => switch (this) {
    once => 0,
    daily => 1,
    weekly => 7,
  };
}

enum TaskNoticeKind { reminder, started, completed }

class ChatTaskEvent {
  const ChatTaskEvent(this.kind, this.taskId, this.recipients);
  final TaskNoticeKind kind;
  final int taskId;
  final Set<Role>? recipients;

  bool visibleTo(Role role, Role author) =>
      recipients?.contains(role) != false || role == author;

  static ChatTaskEvent? parse(Object? value) {
    if (value is! Json) return null;
    final kind = TaskNoticeKind.values
        .where((item) => item.name == value['kind'])
        .firstOrNull;
    final taskId = value['taskId'];
    if (kind == null || taskId is! int || taskId <= 0) return null;
    final recipients = _taskRoles(value['recipients']);
    if (kind == TaskNoticeKind.completed
        ? value['recipients'] != null
        : recipients == null)
      return null;
    return ChatTaskEvent(kind, taskId, recipients);
  }
}

class TaskOccurrence {
  const TaskOccurrence(this.key, this.startsAt, this.dueAt, this.completedBy);
  final String key;
  final DateTime startsAt;
  final DateTime dueAt;
  final Role? completedBy;
}

class ChatTaskDraft {
  const ChatTaskDraft({
    required this.title,
    required this.details,
    required this.assignees,
    required this.repeat,
    required this.startsAt,
    required this.durationMinutes,
    this.endsAt,
  });

  final String title;
  final String details;
  final Set<Role> assignees;
  final TaskRepeat repeat;
  final DateTime startsAt;
  final int durationMinutes;
  final DateTime? endsAt;

  Json _toJson() => {
    'title': title.trim(),
    'details': details.trim(),
    'assignees': assignees.map((role) => role.name).toList(),
    'repeat': repeat.name,
    'startsAt': startsAt.millisecondsSinceEpoch,
    'durationMinutes': durationMinutes,
    'endsAt': endsAt?.millisecondsSinceEpoch,
    'completed': <String, String>{},
  };
}

class ChatTask {
  const ChatTask._(this.info, this.completed, this.announced);

  final ChatTaskDraft info;
  final Map<String, Role> completed;
  final String? announced;

  static ChatTask? parse(Object? value) {
    if (value is! Json) return null;
    final title = value['title'];
    final details = value['details'];
    final assignees = _taskRoles(value['assignees']);
    final repeat = TaskRepeat.values
        .where((item) => item.name == value['repeat'])
        .firstOrNull;
    final startsAt = _taskDate(value['startsAt']);
    final endsAt = _taskDate(value['endsAt']);
    final duration = value['durationMinutes'];
    final completed = value['completed'];
    final announced = value['announced'];
    if (title is! String ||
        !_validText(title, 100) ||
        details is! String ||
        !_validText(details, 1500, allowEmpty: true) ||
        assignees == null ||
        repeat == null ||
        startsAt == null ||
        duration is! int ||
        duration < 1 ||
        duration > 10080 ||
        (value['endsAt'] != null &&
            (endsAt == null ||
                endsAt.isBefore(startsAt) ||
                repeat == TaskRepeat.once)) ||
        completed is! Json ||
        (announced != null && !_validKey(repeat, announced))) {
      return null;
    }
    final completions = <String, Role>{};
    for (final entry in completed.entries) {
      final actor = parseRole(entry.value);
      if (!_validKey(repeat, entry.key) ||
          actor == null ||
          !assignees.contains(actor))
        return null;
      completions[entry.key] = actor;
    }
    return ChatTask._(
      ChatTaskDraft(
        title: title,
        details: details,
        assignees: assignees,
        repeat: repeat,
        startsAt: startsAt,
        durationMinutes: duration,
        endsAt: endsAt,
      ),
      completions,
      announced as String?,
    );
  }

  static bool _validKey(TaskRepeat rule, Object? value) =>
      value is String &&
      (rule == TaskRepeat.once
          ? value == 'once'
          : RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value));

  String _key(DateTime date) => info.repeat == TaskRepeat.once
      ? 'once'
      : '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  DateTime _shiftDay(DateTime date, int days) => DateTime(
    date.year,
    date.month,
    date.day + days,
    date.hour,
    date.minute,
    date.second,
    date.millisecond,
  );

  int _calendarDays(DateTime start, DateTime end) => DateTime.utc(
    end.year,
    end.month,
    end.day,
  ).difference(DateTime.utc(start.year, start.month, start.day)).inDays;

  TaskOccurrence _occurrence(DateTime start) {
    final key = _key(start);
    return TaskOccurrence(
      key,
      start,
      start.add(Duration(minutes: info.durationMinutes)),
      completed[key],
    );
  }

  TaskOccurrence? currentAt(DateTime time) {
    final now = time.toLocal();
    final start = info.startsAt.toLocal();
    if (now.isBefore(start)) return null;
    final step = info.repeat.step;
    if (step == 0) return _occurrence(start);
    final end = info.endsAt?.toLocal();
    final limit = end != null && end.isBefore(now) ? end : now;
    var offset = (_calendarDays(start, limit) ~/ step) * step;
    var run = _shiftDay(start, offset);
    if (run.isAfter(limit)) {
      offset -= step;
      if (offset < 0) return null;
      run = _shiftDay(start, offset);
    }
    return _occurrence(run);
  }

  DateTime? nextAfter(DateTime time) {
    final now = time.toLocal();
    final start = info.startsAt.toLocal();
    if (now.isBefore(start)) return start;
    final step = info.repeat.step;
    if (step == 0) return null;
    final current = currentAt(now);
    if (current == null) return null;
    final next = _shiftDay(
      start,
      _calendarDays(start, current.startsAt) + step,
    );
    final end = info.endsAt;
    if (!next.isAfter(now) || (end != null && next.isAfter(end))) return null;
    return next;
  }
}

Set<Role>? _taskRoles(Object? value) {
  if (value is! List || value.isEmpty || value.length > activeRoles.length)
    return null;
  final roles = <Role>{};
  for (final entry in value) {
    final role = parseRole(entry);
    if (role == null || !activeRoles.contains(role) || !roles.add(role))
      return null;
  }
  return roles;
}

DateTime? _taskDate(Object? value) {
  if (value is! int || value < 946684800000 || value >= 4133980800000)
    return null;
  return DateTime.fromMillisecondsSinceEpoch(value);
}

extension OptimaChatTasks on OptimaStore {
  bool canAssignChatTasks(Role actor) => _canAssign(_state, actor);

  Future<void> sendChatTask(Role actor, int roomId, ChatTaskDraft task) {
    final data = task._toJson();
    if (ChatTask.parse(data) == null) throw const OptimaError('taskInvalid');
    return _write((draft) {
      final room = _taskRoom(draft, actor, roomId);
      if (!_canAssign(draft, actor)) throw const OptimaError('noAccess');
      if (!room.participants.containsAll(task.assignees))
        throw const OptimaError('taskChooseAssignees');
      final list = (draft['messages']['$roomId'] ??= <dynamic>[]) as List;
      list.add({
        'id': OptimaStore._nextId(draft),
        'by': actor.name,
        'body': task.title.trim(),
        'sentAt': DateTime.now().millisecondsSinceEpoch,
        'task': data,
      });
    });
  }

  Future<void> remindChatTask(Role actor, int roomId, int taskId) =>
      _write((draft) {
        final room = _taskRoom(draft, actor, roomId);
        final (message, task) = _findTask(draft, roomId, taskId);
        if (message['by'] != actor.name) throw const OptimaError('noAccess');
        final now = DateTime.now();
        if (task.currentAt(now)?.completedBy != null &&
            task.nextAfter(now) == null) {
          throw const OptimaError('taskAlreadyCompleted');
        }
        final targets = task.info.assignees.intersection(room.participants);
        if (targets.isEmpty) throw const OptimaError('taskChooseAssignees');
        _taskNotice(
          draft,
          TaskNoticeKind.reminder,
          roomId,
          taskId,
          actor,
          task,
          now,
          targets,
        );
      });

  Future<void> completeChatTask(
    Role actor,
    int roomId,
    int taskId,
    String occurrence,
  ) => _write((draft) {
    _taskRoom(draft, actor, roomId);
    final (message, task) = _findTask(draft, roomId, taskId);
    if (!task.info.assignees.contains(actor))
      throw const OptimaError('noAccess');
    final now = DateTime.now();
    final current = task.currentAt(now);
    if (current == null || current.key != occurrence)
      throw const OptimaError('taskOccurrenceChanged');
    if (current.completedBy != null)
      throw const OptimaError('taskAlreadyCompleted');
    (message['task']['completed'] as Json)[current.key] = actor.name;
    _taskNotice(
      draft,
      TaskNoticeKind.completed,
      roomId,
      taskId,
      actor,
      task,
      now,
    );
  });

  Future<bool> announceChatTasks(Role viewer, {DateTime? at}) async {
    final now = at ?? DateTime.now();
    if (_dueTasks(_state, viewer, now).isEmpty) return false;
    var added = false;
    await _write((draft) {
      for (final due in _dueTasks(draft, viewer, now).toList()) {
        (due.message['task'] as Json)['announced'] = due.occurrence.key;
        _taskNotice(
          draft,
          TaskNoticeKind.started,
          due.roomId,
          due.message['id'] as int,
          parseRole(due.message['by'])!,
          due.task,
          now,
          due.targets,
        );
        added = true;
      }
    });
    return added;
  }
}

bool _canAssign(Json data, Role actor) {
  final rows = _directoryRecords(data);
  String? parent =
      rows.where((row) => row['role'] == actor.name).firstOrNull?['parent']
          as String?;
  final visited = <String>{};
  while (parent != null && visited.add(parent)) {
    if (parent == 'category-management') return true;
    parent =
        rows.where((row) => row['id'] == parent).firstOrNull?['parent']
            as String?;
  }
  return false;
}

ChatRoom _taskRoom(Json data, Role actor, int roomId) {
  final row = (data['rooms'] as List)
      .cast<Json>()
      .where((room) => room['id'] == roomId)
      .firstOrNull;
  if (row == null) throw const OptimaError('chatUnavailable');
  final room = ChatRoom.fromJson(row);
  if (!room.participants.contains(actor))
    throw const OptimaError('chatUnavailable');
  return room;
}

(Json, ChatTask) _findTask(Json data, int roomId, int taskId) {
  final list = (data['messages']['$roomId'] as List? ?? const []).cast<Json>();
  final message = list.where((entry) => entry['id'] == taskId).firstOrNull;
  final task = ChatTask.parse(message?['task']);
  if (message == null || task == null)
    throw const OptimaError('taskUnavailable');
  return (message, task);
}

typedef _DueTask = ({
  int roomId,
  Json message,
  ChatTask task,
  TaskOccurrence occurrence,
  Set<Role> targets,
});

Iterable<_DueTask> _dueTasks(Json data, Role viewer, DateTime now) sync* {
  for (final room in (data['rooms'] as List).cast<Json>().map(
    ChatRoom.fromJson,
  )) {
    if (!room.participants.contains(viewer)) continue;
    final history = (data['messages']['${room.id}'] as List? ?? const [])
        .cast<Json>();
    for (final message in history) {
      final task = ChatTask.parse(message['task']);
      if (task == null ||
          parseRole(message['by']) == null ||
          !task.info.assignees.contains(viewer))
        continue;
      final occurrence = task.currentAt(now);
      if (occurrence == null ||
          occurrence.key == task.announced ||
          occurrence.completedBy != null ||
          now.isAfter(occurrence.dueAt))
        continue;
      yield (
        roomId: room.id,
        message: message,
        task: task,
        occurrence: occurrence,
        targets: task.info.assignees.intersection(room.participants),
      );
    }
  }
}

void _taskNotice(
  Json draft,
  TaskNoticeKind kind,
  int roomId,
  int taskId,
  Role actor,
  ChatTask task,
  DateTime now, [
  Set<Role>? targets,
]) {
  final history = (draft['messages']['$roomId'] ??= <dynamic>[]) as List;
  history.add({
    'id': OptimaStore._nextId(draft),
    'by': actor.name,
    'sentAt': now.millisecondsSinceEpoch,
    'body': task.info.title,
    'taskEvent': {
      'kind': kind.name,
      'taskId': taskId,
      if (targets != null)
        'recipients': targets.map((role) => role.name).toList(),
    },
  });
}
