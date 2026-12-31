import '../../data/task_json_codec.dart';
import '../../domain/logic/quick_add_parser.dart';
import '../../domain/models/date_only.dart';
import '../../domain/models/goal.dart';
import '../../domain/models/habit.dart';
import '../../domain/models/priority.dart';
import '../../domain/models/reminders.dart';
import '../../domain/models/subtask.dart';
import '../../domain/models/swatch.dart';
import '../../domain/models/task.dart';
import '../../state/app_state.dart';
import '../../state/goal_controller.dart';
import '../../state/habit_controller.dart';
import '../../state/settings_controller.dart';

/// Screens Siri and Shortcuts can open. The names match the Swift `AppEnum`.
enum SiriScreen {
  focus,
  calendar,
  habits,
  goals,
  quickAdd,
  completed,
  search,
  settings,
}

/// Everything Siri, Shortcuts and on-device models can do, on top of the same
/// controllers the screens use. The Swift side (`SiriIntents.swift`) only
/// passes parameters in and speaks the returned message.
///
/// Every reply is `{ok: bool, message: String, items: List<Map>}`.
class SiriActions {
  final AppState appState;
  final SettingsController settings;
  final HabitController habits;
  final GoalController goals;

  /// Only set when the app has a UI; screen and timer actions need it.
  final void Function(SiriScreen screen)? onOpenScreen;
  final void Function(Task task)? onStartFocus;

  final DateTime Function() _now;

  SiriActions({
    required this.appState,
    required this.settings,
    required this.habits,
    required this.goals,
    this.onOpenScreen,
    this.onStartFocus,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static const _listLimit = 50;
  static const _spokenLimit = 5;

  DateOnly get _today => DateOnly.fromDateTime(_now());

  Future<Map<String, Object?>> handle(
    String method,
    Map<Object?, Object?> args,
  ) async {
    if (appState.hasStorageError) {
      return _fail('Nudge could not read your tasks. Open the app.');
    }
    String text(String key) => (args[key] as String? ?? '').trim();
    final id = text('id');

    switch (method) {
      // A copy of the data for the user's own reports.
      case 'exportData':
        return {
          ..._ok('Exported your Nudge data.'),
          'data': const TaskJsonCodec().encode(
            appState.allTasks,
            habits: habits.habits,
            goals: goals.goals,
          ),
        };

      // Lists, used by Siri to offer choices.
      case 'listTasks':
        return _items(_matchingTasks(text('query'), completed: false));
      case 'listCompletedTasks':
        return _items(_matchingTasks(text('query'), completed: true));
      case 'listHabits':
        return _items([
          for (final h in habits.habits)
            if (_matches(h.title, text('query'))) _item(h.id, h.title),
        ]);
      case 'listGoals':
        return _items([
          for (final g in goals.goals)
            if (_matches(g.title, text('query'))) _item(g.id, g.title),
        ]);

      // Tasks
      case 'addTask':
        return _addTask(text('text'), text('priority'));
      case 'completeTask':
        return _withTask(id, (task) async {
          await appState.completeTask(task, completeSubtasks: true);
          return _ok('Done: ${task.title}.');
        });
      case 'restoreTask':
        return _withTask(id, completed: true, (task) async {
          await appState.restoreTask(task);
          return _ok('${task.title} is back on your list.');
        });
      case 'snoozeTask':
        final minutes = (args['minutes'] as num?)?.toInt() ?? 15;
        if (minutes <= 0) return _fail('Snooze needs at least one minute.');
        return _withTask(id, (task) async {
          await appState.snoozeTask(task, Duration(minutes: minutes));
          return _ok('Snoozed ${task.title} for $minutes minutes.');
        });
      case 'deferTask':
        final date = DateOnly.tryParse(text('date')) ?? _today.addDays(1);
        return _withTask(id, (task) async {
          await appState.deferTask(task, date);
          return _ok('Moved ${task.title} to ${_dayName(date)}.');
        });
      case 'deleteTask':
        return _withTask(id, (task) async {
          await appState.deleteTask(task);
          return _ok('Deleted ${task.title}.');
        });
      case 'editTask':
        return _editTask(id, args);
      case 'addSubtask':
        final title = text('title');
        if (title.isEmpty) return _fail('The subtask needs a name.');
        return _withTask(id, (task) async {
          await appState.updateTask(
            task.copyWith(
              subtasks: [
                ...task.subtasks,
                Subtask(
                  id: 'siri-${_now().microsecondsSinceEpoch}',
                  title: title,
                  sortIndex: task.subtasks.length,
                  createdAt: _now(),
                ),
              ],
            ),
          );
          return _ok('Added "$title" under ${task.title}.');
        });
      case 'completeSubtask':
        return _withTask(id, (task) async {
          final open = [
            for (final s in task.subtasks)
              if (!s.isCompleted) s,
          ];
          final found = _pick(open, text('title'), (s) => s.title);
          if (found == null) {
            return _fail('No single open subtask matches on ${task.title}.');
          }
          await appState.toggleSubtask(task, found);
          return _ok('Ticked ${found.title}.');
        });
      case 'agenda':
        return _agenda();
      case 'searchTasks':
        final query = text('query');
        if (query.isEmpty) return _fail('Tell me what to search for.');
        final found = _matchingTasks(query, completed: false);
        return _ok(
          found.isEmpty
              ? 'No open task matches "$query".'
              : _spoken([for (final t in found) t['title']!]),
          found,
        );

      // Habits
      case 'addHabit':
        final title = text('title');
        if (title.isEmpty) return _fail('The habit needs a name.');
        await habits.addHabit(
          title: title,
          color: Swatch.values[habits.habits.length % Swatch.values.length],
        );
        return _ok('Added the habit $title.');
      case 'checkHabit':
        return _withHabit(id, _checkHabit);
      case 'startHabitTimer':
        return _withHabit(id, (habit) async {
          if (habit.type != HabitType.timer) {
            return _fail('${habit.title} is not a timer habit.');
          }
          await habits.startTimer(habit.id);
          return _ok('Timer started for ${habit.title}.');
        });
      case 'pauseHabitTimer':
        return _withHabit(id, (habit) async {
          if (habit.timerStartedAt == null) {
            return _fail('No timer is running for ${habit.title}.');
          }
          await habits.pauseTimer(habit.id);
          return _ok('Timer paused for ${habit.title}.');
        });
      case 'habitStatus':
        return _habitStatus();

      // Goals
      case 'addGoal':
        final title = text('title');
        final date = DateOnly.tryParse(text('date'));
        if (title.isEmpty) return _fail('The goal needs a name.');
        if (date == null) return _fail('The goal needs a target date.');
        await goals.addGoal(
          title: title,
          targetDate: date,
          color: Swatch.values[goals.goals.length % Swatch.values.length],
        );
        return _ok('Added the goal $title.');
      case 'setGoalProgress':
        final percent = (args['percent'] as num?)?.toInt();
        if (percent == null || percent < 0 || percent > 100) {
          return _fail('Progress is a number from 0 to 100.');
        }
        return _withGoal(id, (goal) async {
          if (goal.checkpoints.isNotEmpty) {
            return _fail(
              '${goal.title} is measured by its checkpoints. Tick one instead.',
            );
          }
          await goals.updateProgress(goal.id, percent);
          return _ok('${goal.title} is at $percent percent.');
        });
      case 'addGoalCheckpoint':
        final title = text('title');
        if (title.isEmpty) return _fail('The checkpoint needs a name.');
        return _withGoal(id, (goal) async {
          await goals.addCheckpoint(goal.id, title: title);
          return _ok('Added "$title" to ${goal.title}.');
        });
      case 'completeGoalCheckpoint':
        return _withGoal(id, (goal) async {
          final open = [
            for (final c in goal.checkpoints)
              if (!c.isCompleted) c,
          ];
          final found = _pick(open, text('title'), (c) => c.title);
          if (found == null) {
            return _fail('No single open checkpoint matches on ${goal.title}.');
          }
          await goals.toggleCheckpoint(goal.id, found.id);
          return _ok('Ticked ${found.title}.');
        });
      case 'goalStatus':
        return _ok(
          goals.goals.isEmpty
              ? 'You have no goals yet.'
              : [
                  for (final g in goals.goals.take(_spokenLimit))
                    '${g.title} ${(g.progress * 100).round()} percent',
                ].join(', '),
        );

      // App
      case 'openScreen':
        final screen = SiriScreen.values
            .where((s) => s.name == text('screen'))
            .firstOrNull;
        if (screen == null || onOpenScreen == null) {
          return _fail('Open Nudge to do that.');
        }
        onOpenScreen!(screen);
        return _ok('Opening Nudge.');
      case 'startFocus':
        if (onStartFocus == null) return _fail('Open Nudge to do that.');
        return _withTask(id, (task) async {
          onStartFocus!(task);
          return _ok('Focus timer started for ${task.title}.');
        });
    }
    return _fail('Nudge does not know how to do that.');
  }

  // -------------------------------------------------------------------

  Future<Map<String, Object?>> _addTask(String input, String priority) async {
    if (input.isEmpty) return _fail('Tell me what to add.');
    // Same parsing and defaults as the quick-add sheet.
    final parsed = QuickAddParser.parse(input, _now());
    final due = parsed.dueDate;
    final task = await appState.createTask(
      title: parsed.title,
      dueDate: due,
      dueMinutes: due == null ? null : parsed.dueMinutes,
      priority: priority.isEmpty ? null : TaskPriority.fromName(priority),
      reminders: settings.settings.defaultReminderEnabled && due != null
          ? [
              ReminderEntry.before(
                settings.settings.defaultReminderOffsetMinutes,
              ),
            ]
          : const [],
      tags: parsed.tags,
    );
    final when = task.dueDate == null ? '' : ' for ${_dayName(task.dueDate!)}';
    return _ok('Added ${task.title}$when.');
  }

  Future<Map<String, Object?>> _editTask(
    String id,
    Map<Object?, Object?> args,
  ) {
    final title = (args['title'] as String? ?? '').trim();
    final priority = (args['priority'] as String? ?? '').trim();
    final date = DateOnly.tryParse(args['date'] as String?);
    return _withTask(id, (task) async {
      if (title.isEmpty && priority.isEmpty && date == null) {
        return _fail('Nothing to change.');
      }
      final updated = task.copyWith(
        title: title.isEmpty ? null : title,
        priority: priority.isEmpty ? null : TaskPriority.fromName(priority),
        dueDate: date,
      );
      await appState.updateTask(updated);
      return _ok('Updated ${updated.title}.');
    });
  }

  Map<String, Object?> _agenda() {
    final sections = appState.focusSections(now: _now());
    final due = [...sections.spotlight, ...sections.overdue, ...sections.today];
    if (due.isEmpty) {
      return sections.upcoming.isEmpty
          ? _ok('Nothing is waiting.')
          : _ok(
              'Nothing is due today. Next is ${sections.upcoming.first.title}.',
            );
    }
    return _ok(_spoken([for (final t in due) t.title]), [
      for (final t in due) _taskItem(t),
    ]);
  }

  Future<Map<String, Object?>> _checkHabit(Habit habit) async {
    if (habit.isCompletedOn(_today)) {
      return _ok('${habit.title} is already done today.');
    }
    if (habit.checkpoints.isEmpty) {
      await habits.toggleDate(habit.id, _today);
    } else {
      for (final c in habit.checkpoints) {
        if (!c.isCompletedOn(_today)) {
          await habits.toggleCheckpoint(habit.id, c.id, _today);
        }
      }
    }
    return _ok('Checked off ${habit.title}.');
  }

  Map<String, Object?> _habitStatus() {
    if (habits.habits.isEmpty) return _ok('You have no habits yet.');
    final left = [
      for (final h in habits.habits)
        if (!h.isCompletedOn(_today)) h.title,
    ];
    return _ok(
      left.isEmpty
          ? 'All habits are done today.'
          : 'Still to do: ${_spoken(left)}',
    );
  }

  /// Open tasks in Focus-screen order, or completed ones newest first.
  List<Map<String, String>> _matchingTasks(
    String query, {
    required bool completed,
  }) {
    final List<Task> tasks;
    if (completed) {
      tasks = appState.completedTasks;
    } else {
      tasks =
          [
            for (final t in appState.allTasks)
              if (!t.isCompleted && t.kind != TaskKind.seriesTemplate) t,
          ]..sort((a, b) {
            final left = a.dueDate;
            final right = b.dueDate;
            if (left == null || right == null) {
              if (left != null) return -1;
              if (right != null) return 1;
              return a.sortIndex.compareTo(b.sortIndex);
            }
            return left.compareTo(right);
          });
    }
    return [
      for (final t in tasks)
        if (_matches(t.title, query)) _taskItem(t),
    ].take(_listLimit).toList();
  }

  Map<String, String> _taskItem(Task t) =>
      _item(t.id, t.title, t.dueDate == null ? '' : _dayName(t.dueDate!));

  Future<Map<String, Object?>> _withTask(
    String id,
    Future<Map<String, Object?>> Function(Task task) run, {
    bool completed = false,
  }) async {
    final task = appState.taskById(id);
    if (task == null || task.kind == TaskKind.seriesTemplate) {
      return _fail('That task no longer exists.');
    }
    if (task.isCompleted != completed) {
      return _fail(
        completed
            ? '${task.title} is not completed.'
            : '${task.title} is already done.',
      );
    }
    return run(task);
  }

  Future<Map<String, Object?>> _withHabit(
    String id,
    Future<Map<String, Object?>> Function(Habit habit) run,
  ) async {
    final habit = habits.habitById(id);
    return habit == null ? _fail('That habit no longer exists.') : run(habit);
  }

  Future<Map<String, Object?>> _withGoal(
    String id,
    Future<Map<String, Object?>> Function(Goal goal) run,
  ) async {
    final goal = goals.goalById(id);
    return goal == null ? _fail('That goal no longer exists.') : run(goal);
  }

  /// The one item whose name matches [query]: exactly, or else as the only
  /// partial match. Null when nothing or several match.
  static T? _pick<T>(List<T> items, String query, String Function(T) name) {
    if (query.isEmpty) return null;
    final q = query.toLowerCase();
    final exact = items.where((i) => name(i).toLowerCase() == q).toList();
    if (exact.isNotEmpty) return exact.first;
    final partial = items
        .where((i) => name(i).toLowerCase().contains(q))
        .toList();
    return partial.length == 1 ? partial.first : null;
  }

  static bool _matches(String value, String query) =>
      query.isEmpty || value.toLowerCase().contains(query.toLowerCase());

  String _dayName(DateOnly date) {
    final days = date.differenceInDays(_today);
    if (days == 0) return 'today';
    if (days == 1) return 'tomorrow';
    if (days == -1) return 'yesterday';
    return date.toString();
  }

  static String _spoken(List<String> names) {
    final shown = names.take(_spokenLimit).join(', ');
    final more = names.length - _spokenLimit;
    return more > 0 ? '$shown, and $more more.' : '$shown.';
  }

  static Map<String, String> _item(
    String id,
    String title, [
    String subtitle = '',
  ]) => {'id': id, 'title': title, 'subtitle': subtitle};

  static Map<String, Object?> _items(List<Map<String, String>> items) =>
      _ok('', items);

  static Map<String, Object?> _ok(
    String message, [
    List<Map<String, String>> items = const [],
  ]) => {'ok': true, 'message': message, 'items': items};

  static Map<String, Object?> _fail(String message) => {
    'ok': false,
    'message': message,
    'items': const <Map<String, String>>[],
  };
}
