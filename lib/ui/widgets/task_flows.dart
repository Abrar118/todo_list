import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_tokens.dart';
import '../../core/app_colors.dart';
import '../../core/formats.dart';
import '../../domain/logic/daily_list.dart';
import '../../domain/models/date_only.dart';
import '../../domain/models/task.dart';
import '../../services/notification_service.dart';
import '../../state/app_state.dart';
import '../../state/settings_controller.dart';
import 'common.dart';

/// Shared interaction flows used by Focus, Calendar and the editor so
/// completion, snoozing, deletion and the permission prompt behave
/// identically everywhere.

Future<void> completeTaskFlow(
  BuildContext context,
  AppState state,
  Task task,
) async {
  if (task.isCompleted) {
    await state.restoreTask(task);
    return;
  }

  var completeSubtasks = false;
  final incomplete = task.subtasks.where((s) => !s.isCompleted).length;
  if (incomplete > 0) {
    final choice = await showAdaptiveDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (context) => AlertDialog.adaptive(
        title: const Text('Incomplete subtasks'),
        content: const Text(
          'This task still has incomplete subtasks. Complete everything?',
        ),
        actions: [
          dialogAction(
            context,
            label: 'Cancel',
            onPressed: () => Navigator.pop(context),
          ),
          dialogAction(
            context,
            label: 'Only this task',
            onPressed: () => Navigator.pop(context, 'parent'),
          ),
          dialogAction(
            context,
            label: 'Complete everything',
            isDefault: true,
            onPressed: () => Navigator.pop(context, 'all'),
          ),
        ],
      ),
    );
    if (choice == null) return;
    completeSubtasks = choice == 'all';
  }

  await state.completeTask(task, completeSubtasks: completeSubtasks);
  // Completion is the app's core moment and was silent. Here rather than at
  // each call site so every path — row, editor, calendar — feels the same.
  unawaited(HapticFeedback.lightImpact());
  if (context.mounted) {
    showAppSnackBar(
      context,
      'Completed "${task.title}"',
      actionLabel: 'Undo',
      onAction: state.undoLastCompletion,
    );
  }
}

Future<void> snoozeFlow(BuildContext context, AppState state, Task task) async {
  final duration = await showModalBottomSheet<Duration>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Snooze reminders',
                style: TextStyle(
                  fontSize: AppTypography.callout,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          for (final (label, minutes) in [
            ('5 minutes', 5),
            ('15 minutes', 15),
            ('30 minutes', 30),
            ('1 hour', 60),
          ])
            ListTile(
              leading: const Icon(Icons.snooze),
              title: Text(label),
              onTap: () => Navigator.pop(context, Duration(minutes: minutes)),
            ),
          ListTile(
            leading: const Icon(Icons.more_time),
            title: const Text('Custom…'),
            onTap: () async {
              final time = await showTimePicker(
                context: context,
                initialTime: TimeOfDay.fromDateTime(
                  DateTime.now().add(const Duration(hours: 1)),
                ),
                helpText: 'Snooze until',
              );
              if (time != null && context.mounted) {
                final now = DateTime.now();
                var target = DateTime(
                  now.year,
                  now.month,
                  now.day,
                  time.hour,
                  time.minute,
                );
                if (!target.isAfter(now)) {
                  target = target.add(const Duration(days: 1));
                }
                Navigator.pop(context, target.difference(now));
              }
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (duration == null) return;
  await state.snoozeTask(task, duration);
  if (context.mounted) {
    final until = DateTime.now().add(duration);
    showAppSnackBar(context, 'Snoozed until ${Formats.timeOf(until)}');
  }
}

/// "Not today": moves the task to another day instead of letting it rot in
/// the overdue section (or forcing a dishonest completion), with room to say
/// why. Counts as a deferral so a repeatedly pushed task escalates.
Future<void> deferFlow(BuildContext context, AppState state, Task task) async {
  final picked = await showModalBottomSheet<(DateOnly, String)>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _MoveSheet(listed: task.listDate != null),
  );
  if (picked == null) return;
  final (date, reason) = picked;
  // The sheet can outlive an edit from a notification, so move what is stored
  // now.
  final current = state.taskById(task.id);
  if (current == null || current.isCompleted) return;
  await state.deferTask(current, date, reason: reason);
  if (context.mounted) {
    showAppSnackBar(context, 'Moved to ${Formats.relativeDate(date)}');
  }
}

class _MoveSheet extends StatefulWidget {
  /// A task on the daily list only comes off it by going to a later day.
  final bool listed;

  const _MoveSheet({required this.listed});

  @override
  State<_MoveSheet> createState() => _MoveSheetState();
}

class _MoveSheetState extends State<_MoveSheet> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _pick(DateOnly date) => Navigator.pop(context, (date, _reason.text));

  Future<void> _pickDate() async {
    final today = DateOnly.today();
    final tomorrow = today.addDays(1).toDateTime();
    final date = await showDatePicker(
      context: context,
      initialDate: tomorrow,
      firstDate: widget.listed ? tomorrow : today.toDateTime(),
      lastDate: today.addDays(365 * 5).toDateTime(),
    );
    if (date != null && mounted) _pick(DateOnly.fromDateTime(date));
  }

  @override
  Widget build(BuildContext context) {
    final tomorrow = DateOnly.today().addDays(1);
    final nextWeek = DateOnly.today().addDays(7);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Move deadline',
                  style: TextStyle(
                    fontSize: AppTypography.callout,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: TextField(
                key: const ValueKey('move-reason-field'),
                controller: _reason,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                maxLength: 120,
                decoration: const InputDecoration(
                  labelText: 'Reason (optional)',
                  hintText: 'Waiting on a reply',
                  counterText: '',
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.wb_sunny_outlined),
              title: const Text('Tomorrow'),
              onTap: () => _pick(tomorrow),
            ),
            ListTile(
              leading: const Icon(Icons.next_week_outlined),
              title: Text('Next week (${Formats.relativeDate(nextWeek)})'),
              onTap: () => _pick(nextWeek),
            ),
            ListTile(
              leading: const Icon(Icons.calendar_month_outlined),
              title: const Text('Pick a date…'),
              onTap: _pickDate,
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

/// Picks tasks for today's list. Nothing is added until the button is
/// pressed, because a picked task only comes off by being done or moved.
Future<void> pickDailyTasksFlow(BuildContext context, AppState state) async {
  final now = DateTime.now();
  final room = DailyList.room(state.allTasks, DateOnly.fromDateTime(now));
  final candidates = DailyList.candidates(state.allTasks, now);
  if (room == 0 || candidates.isEmpty) return;

  final ids = await showModalBottomSheet<Set<String>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _PickSheet(candidates: candidates, room: room),
  );
  if (ids == null || ids.isEmpty || !context.mounted) return;
  // The list is useless without reminders, so this is the moment to ask.
  await ensureNotificationPermission(context);
  await state.addToDailyList([
    for (final t in candidates)
      if (ids.contains(t.id)) ?state.taskById(t.id),
  ]);
}

class _PickSheet extends StatefulWidget {
  final List<Task> candidates;
  final int room;

  const _PickSheet({required this.candidates, required this.room});

  @override
  State<_PickSheet> createState() => _PickSheetState();
}

class _PickSheetState extends State<_PickSheet> {
  final _picked = <String>{};

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.75,
      ),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.room == 1
                        ? 'Pick one more'
                        : 'Pick up to ${widget.room}',
                    style: const TextStyle(
                      fontSize: AppTypography.callout,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    'Nudge reminds you until each is done or moved.',
                    style: TextStyle(
                      fontSize: AppTypography.footnote,
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final task in widget.candidates)
                    CheckboxListTile(
                      value: _picked.contains(task.id),
                      title: Text(task.title),
                      subtitle: task.dueDate == null
                          ? null
                          : Text(
                              Formats.deadline(task.dueDate!, task.dueMinutes),
                            ),
                      onChanged:
                          _picked.contains(task.id) ||
                              _picked.length < widget.room
                          ? (on) => setState(() {
                              if (on ?? false) {
                                _picked.add(task.id);
                              } else {
                                _picked.remove(task.id);
                              }
                            })
                          : null,
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: FilledButton(
                onPressed: _picked.isEmpty
                    ? null
                    : () => Navigator.pop(context, _picked),
                child: const Text("Add to today's list"),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The opt-in permission flow: explains why before showing the OS dialog,
/// and explains what to do when the OS permission is denied. Returns true
/// when notifications are usable.
Future<bool> ensureNotificationPermission(BuildContext context) async {
  final settings = context.read<SettingsController>();
  final appState = context.read<AppState>();
  await settings.refreshPermissionState();
  if (settings.permission == NotificationPermission.granted) return true;
  if (!context.mounted) return false;

  if (settings.permission == NotificationPermission.notRequested) {
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Enable reminders'),
        content: const Text(
          'Allow Nudge to remind you about tasks and habits, even when the '
          'app is not open.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(
              'Not now',
              style: TextStyle(color: context.colors.textSecondary),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (proceed != true) return false;
    final result = await settings.requestPermission();
    if (result == NotificationPermission.granted) return true;
  }

  if (context.mounted) {
    showAppSnackBar(
      context,
      'Device notifications are disabled. Your reminder is saved and will '
      'show inside the app; enable notifications in system settings to get '
      'alerts.',
      actionLabel: 'Settings',
      onAction: appState.notificationsServiceOpenSettings,
    );
  }
  return false;
}

Future<void> deleteTaskFlow(
  BuildContext context,
  AppState state,
  Task task,
) async {
  if (task.kind == TaskKind.occurrence && state.templateOf(task) != null) {
    final scope = await showSeriesScopeSheet(
      context,
      title: 'Delete recurring task',
      thisLabel: 'Delete this occurrence',
      futureLabel: 'Delete this and future occurrences',
      allLabel: 'Delete entire series',
    );
    if (scope == null) return;
    await state.deleteOccurrence(task, scope);
    if (context.mounted) showAppSnackBar(context, 'Deleted "${task.title}"');
    return;
  }
  final confirmed = await confirmDialog(
    context,
    title: 'Delete task?',
    message: '"${task.title}" will be permanently deleted.',
  );
  if (!confirmed) return;
  await state.deleteTask(task);
  if (context.mounted) showAppSnackBar(context, 'Deleted "${task.title}"');
}

Future<SeriesEditScope?> showSeriesScopeSheet(
  BuildContext context, {
  required String title,
  String thisLabel = 'This occurrence only',
  String futureLabel = 'This and future occurrences',
  String allLabel = 'Entire series',
  bool allowThisOnly = true,
}) {
  return showModalBottomSheet<SeriesEditScope>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: AppTypography.callout,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          if (allowThisOnly)
            ListTile(
              leading: const Icon(Icons.looks_one_outlined),
              title: Text(thisLabel),
              onTap: () =>
                  Navigator.pop(context, SeriesEditScope.thisOccurrence),
            ),
          ListTile(
            leading: const Icon(Icons.fast_forward_outlined),
            title: Text(futureLabel),
            onTap: () => Navigator.pop(context, SeriesEditScope.thisAndFuture),
          ),
          ListTile(
            leading: const Icon(Icons.all_inclusive),
            title: Text(allLabel),
            onTap: () => Navigator.pop(context, SeriesEditScope.entireSeries),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}
