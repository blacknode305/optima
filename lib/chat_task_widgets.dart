import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'role_directory_page.dart';
import 'strings.dart';

String chatTaskNoticeText(String language, ChatMessage message) {
  final key = switch (message.taskEvent?.kind) {
    TaskNoticeKind.reminder => 'taskNoticeReminder',
    TaskNoticeKind.started => 'taskNoticeStarted',
    TaskNoticeKind.completed => 'taskNoticeCompleted',
    null => 'taskNoticeNew',
  };
  return translate(language, key, {'title': message.body});
}

String _repeatKey(TaskRepeat repeat) => switch (repeat) {
  TaskRepeat.once => 'taskOnce',
  TaskRepeat.daily => 'taskDaily',
  TaskRepeat.weekly => 'taskWeekly',
};

String _formatStart(BuildContext context, DateTime date) {
  final locale = MaterialLocalizations.of(context);
  final day = locale.formatCompactDate(date.toLocal());
  final time = locale.formatTimeOfDay(
    TimeOfDay.fromDateTime(date.toLocal()),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  return '$day · $time';
}

class ChatTaskEditor extends StatefulWidget {
  const ChatTaskEditor({
    required this.store,
    required this.actor,
    required this.room,
    super.key,
  });

  final OptimaStore store;
  final Role actor;
  final ChatRoom room;

  @override
  State<ChatTaskEditor> createState() => _ChatTaskEditorState();
}

class _ChatTaskEditorState extends State<ChatTaskEditor> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _details = TextEditingController();
  final _duration = TextEditingController(text: '60');
  late final _assignees = widget.room.participants.difference({widget.actor});
  final _opened = DateTime.now();
  late DateTime _day = DateUtils.dateOnly(_opened);
  late TimeOfDay _time = TimeOfDay.fromDateTime(_opened);
  TaskRepeat _repeat = TaskRepeat.once;
  DateTime? _endDay;
  String? _error;

  String t(String key) => translate(widget.store.language, key);

  @override
  void dispose() {
    _title.dispose();
    _details.dispose();
    _duration.dispose();
    super.dispose();
  }

  Future<void> _pickDay({bool end = false}) async {
    final first = end ? _day : DateUtils.dateOnly(_opened);
    final last = DateTime(first.year + 5, first.month, first.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: end ? _endDay ?? first : _day,
      firstDate: first,
      lastDate: last,
    );
    if (!mounted || picked == null) return;
    setState(() {
      if (end) {
        _endDay = picked;
      } else {
        _day = picked;
        if (_endDay?.isBefore(picked) == true) _endDay = null;
      }
    });
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time);
    if (mounted && picked != null) setState(() => _time = picked);
  }

  void _setWeekday(int? day) {
    if (day == null) return;
    final base = DateUtils.dateOnly(_opened);
    final offset = (day - base.weekday + 7) % 7;
    setState(() {
      _day = DateTime(base.year, base.month, base.day + offset);
      if (_endDay?.isBefore(_day) == true) _endDay = null;
    });
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    if (_assignees.isEmpty) {
      setState(() => _error = 'taskChooseAssignees');
      return;
    }
    final start = DateTime(
      _day.year,
      _day.month,
      _day.day,
      _time.hour,
      _time.minute,
    );
    final day = _endDay;
    Navigator.pop(
      context,
      ChatTaskDraft(
        title: _title.text.trim(),
        details: _details.text.trim(),
        assignees: {..._assignees},
        repeat: _repeat,
        startsAt: start,
        durationMinutes: int.parse(_duration.text),
        endsAt: _repeat == TaskRepeat.once || day == null
            ? null
            : DateTime(
                day.year,
                day.month,
                day.day + 1,
              ).subtract(const Duration(milliseconds: 1)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final locale = MaterialLocalizations.of(context);
    return AlertDialog(
      title: Text(t('taskNew')),
      scrollable: true,
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      content: SizedBox(
        width: 480,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _title,
                maxLength: 100,
                decoration: InputDecoration(
                  labelText: t('taskTitle'),
                  counterText: '',
                ),
                validator: (value) =>
                    value?.trim().isNotEmpty == true ? null : t('taskInvalid'),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _details,
                minLines: 2,
                maxLines: 4,
                maxLength: 1500,
                decoration: InputDecoration(
                  labelText: t('taskDetails'),
                  counterText: '',
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<TaskRepeat>(
                initialValue: _repeat,
                isExpanded: true,
                decoration: InputDecoration(labelText: t('taskRepeat')),
                items: [
                  for (final value in TaskRepeat.values)
                    DropdownMenuItem(
                      value: value,
                      child: Text(t(_repeatKey(value))),
                    ),
                ],
                onChanged: (value) =>
                    setState(() => _repeat = value ?? TaskRepeat.once),
              ),
              if (_repeat == TaskRepeat.weekly) ...[
                const SizedBox(height: 16),
                DropdownButtonFormField<int>(
                  key: ValueKey('task-weekday-${_day.weekday}'),
                  initialValue: _day.weekday,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: t('taskWeekday')),
                  items: [
                    for (var day = 1; day <= 7; day++)
                      DropdownMenuItem(
                        value: day,
                        child: Text(t('weekday$day')),
                      ),
                  ],
                  onChanged: _setWeekday,
                ),
              ],
              const SizedBox(height: 10),
              Text(
                t('taskFirstStart'),
                style: Theme.of(context).textTheme.labelLarge,
              ),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _pickDay,
                    icon: const Icon(Icons.calendar_today_outlined, size: 17),
                    label: Text(locale.formatCompactDate(_day)),
                  ),
                  OutlinedButton.icon(
                    onPressed: _pickTime,
                    icon: const Icon(Icons.schedule, size: 17),
                    label: Text(locale.formatTimeOfDay(_time)),
                  ),
                ],
              ),
              if (_repeat != TaskRepeat.once)
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton.icon(
                      onPressed: () => _pickDay(end: true),
                      icon: const Icon(Icons.event_outlined, size: 17),
                      label: Text(
                        _endDay == null
                            ? t('taskEndOptional')
                            : '${t('taskEndOptional')}: ${locale.formatCompactDate(_endDay!)}',
                      ),
                    ),
                    if (_endDay != null)
                      IconButton(
                        tooltip: t('clearFilter'),
                        onPressed: () => setState(() => _endDay = null),
                        icon: const Icon(Icons.close_rounded),
                      ),
                  ],
                ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _duration,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                maxLength: 5,
                decoration: InputDecoration(
                  labelText: t('taskDuration'),
                  counterText: '',
                ),
                validator: (raw) {
                  final value = int.tryParse(raw ?? '');
                  return value != null && value >= 1 && value <= 10080
                      ? null
                      : t('taskDurationInvalid');
                },
              ),
              const SizedBox(height: 14),
              Text(
                t('taskAssignees'),
                style: Theme.of(context).textTheme.labelLarge,
              ),
              for (final role in activeRoles.where(
                widget.room.participants.contains,
              ))
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(roleTitle(widget.store, role)),
                  value: _assignees.contains(role),
                  onChanged: (checked) => setState(() {
                    if (checked == true)
                      _assignees.add(role);
                    else
                      _assignees.remove(role);
                    _error = null;
                  }),
                ),
              if (_error case final error?)
                Text(
                  t(error),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('cancel')),
        ),
        FilledButton(onPressed: _submit, child: Text(t('send'))),
      ],
    );
  }
}

class ChatTaskCard extends StatelessWidget {
  const ChatTaskCard({
    required this.task,
    required this.store,
    required this.clock,
    required this.viewer,
    required this.onComplete,
    required this.onRemind,
    super.key,
  });

  final ChatTask task;
  final OptimaStore store;
  final ValueListenable<DateTime> clock;
  final Role viewer;
  final ValueChanged<String>? onComplete;
  final VoidCallback? onRemind;

  String t(String key, [Map<String, Object> fields = const {}]) =>
      translate(store.language, key, fields);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<DateTime>(
    valueListenable: clock,
    builder: (context, now, _) {
      final current = task.currentAt(now);
      final next = task.nextAfter(now);
      final by = current?.completedBy;
      final due = current?.dueAt;
      final canComplete =
          current != null && by == null && task.info.assignees.contains(viewer);
      final label = by != null
          ? t('taskCompletedBy', {'person': roleTitle(store, by)})
          : due == null
          ? t('taskWaiting')
          : due.isAfter(now)
          ? t('taskTimeLeft', {'time': _timer(due.difference(now))})
          : t('taskOverdue');
      final colors = Theme.of(context).colorScheme;
      final statusColor = by != null
          ? colors.primary
          : due != null && !due.isAfter(now)
          ? colors.error
          : colors.onSurfaceVariant;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(Icons.task_alt_rounded, color: colors.primary, size: 19),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  task.info.title,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          if (task.info.details.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: SelectableText(task.info.details),
            ),
          const SizedBox(height: 7),
          Text(
            task.info.repeat == TaskRepeat.weekly
                ? '${t(_repeatKey(task.info.repeat))} · ${t('weekday${task.info.startsAt.weekday}')}'
                : t(_repeatKey(task.info.repeat)),
          ),
          Text(
            t('taskAssignedTo', {
              'people': task.info.assignees
                  .map((role) => roleTitle(store, role))
                  .join(', '),
            }),
          ),
          if (current != null)
            Text(
              t('taskCurrentAt', {
                'date': _formatStart(context, current.startsAt),
              }),
            ),
          if (next != null)
            Text(t('taskNextAt', {'date': _formatStart(context, next)})),
          Text(
            label,
            style: TextStyle(color: statusColor, fontWeight: FontWeight.w600),
          ),
          if (onRemind != null || canComplete)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 7,
              children: [
                if (canComplete)
                  FilledButton.tonalIcon(
                    onPressed: onComplete == null
                        ? null
                        : () => onComplete!(current.key),
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: Text(t('taskMarkCompleted')),
                  ),
                if (onRemind != null && (by == null || next != null))
                  IconButton(
                    onPressed: onRemind,
                    tooltip: t('taskRemind'),
                    icon: const Icon(Icons.alarm_rounded),
                  ),
              ],
            ),
        ],
      );
    },
  );

  String _timer(Duration duration) {
    final total = (duration.inMilliseconds + 999) ~/ 1000;
    String pad(int value) => value.toString().padLeft(2, '0');
    return '${pad(total ~/ 3600)}:${pad(total ~/ 60 % 60)}:${pad(total % 60)}';
  }
}
