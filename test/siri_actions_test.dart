import 'package:flutter_test/flutter_test.dart';
import 'package:todo_list/data/task_json_codec.dart';
import 'package:todo_list/domain/models/date_only.dart';
import 'package:todo_list/domain/models/habit.dart';
import 'package:todo_list/domain/models/swatch.dart';
import 'package:todo_list/services/siri/siri_actions.dart';
import 'package:todo_list/state/app_state.dart';
import 'package:todo_list/state/goal_controller.dart';
import 'package:todo_list/state/habit_controller.dart';
import 'package:todo_list/state/settings_controller.dart';

import 'helpers/fakes.dart';

void main() {
  // A Saturday morning.
  final now = DateTime(2027, 1, 2, 9);
  late AppState state;
  late HabitController habits;
  late GoalController goals;
  late SiriActions siri;

  setUp(() async {
    final notifications = FakeNotificationService();
    final settings = SettingsController(
      InMemorySettingsRepository(),
      notifications,
    );
    await settings.load();
    state = AppState(InMemoryTaskRepository(), notifications, settings);
    await state.init();
    habits = HabitController(InMemoryHabitRepository());
    await habits.init();
    goals = GoalController(InMemoryGoalRepository());
    await goals.init();
    siri = SiriActions(
      appState: state,
      settings: settings,
      habits: habits,
      goals: goals,
      now: () => now,
    );
  });

  Future<Map<String, Object?>> call(
    String method, [
    Map<String, Object?> args = const {},
  ]) => siri.handle(method, args);

  test('adds a task using the quick-add wording', () async {
    final reply = await call('addTask', {
      'text': 'call mom tomorrow 5pm #home',
    });

    expect(reply['message'], 'Added call mom for tomorrow.');
    final task = state.allTasks.single;
    expect(task.dueDate, const DateOnly(2027, 1, 3));
    expect(task.dueMinutes, 17 * 60);
    expect(task.tags, ['home']);
  });

  test('lists, completes and restores a task', () async {
    await call('addTask', {'text': 'water plants'});
    final listed = (await call('listTasks'))['items'] as List;
    final id = (listed.single as Map)['id'] as String;

    expect((await call('completeTask', {'id': id}))['ok'], isTrue);
    expect((await call('completeTask', {'id': id}))['ok'], isFalse);
    expect((await call('restoreTask', {'id': id}))['ok'], isTrue);
    expect(state.taskById(id)!.isCompleted, isFalse);
  });

  test('a task that is gone is reported, not invented', () async {
    final reply = await call('completeTask', {'id': 'nope'});
    expect(reply['ok'], isFalse);
    expect(state.allTasks, isEmpty);
  });

  test('checks off a habit once, including its checkpoints', () async {
    await habits.addHabit(title: 'Stretch', color: Swatch.moss);
    final Habit habit = habits.habits.single;
    await habits.addCheckpoint(habit.id, title: 'Neck');
    await habits.addCheckpoint(habit.id, title: 'Back');

    await call('checkHabit', {'id': habit.id});
    await call('checkHabit', {'id': habit.id});

    expect(
      habits.habits.single.isCompletedOn(const DateOnly(2027, 1, 2)),
      isTrue,
    );
  });

  test('goal checkpoints need one clear match', () async {
    await call('addGoal', {'title': 'Ship', 'date': '2027-03-01'});
    final id = goals.goals.single.id;
    await call('addGoalCheckpoint', {'id': id, 'title': 'Write tests'});
    await call('addGoalCheckpoint', {'id': id, 'title': 'Write docs'});

    final vague = await call('completeGoalCheckpoint', {
      'id': id,
      'title': 'write',
    });
    expect(vague['ok'], isFalse);

    final exact = await call('completeGoalCheckpoint', {
      'id': id,
      'title': 'docs',
    });
    expect(exact['ok'], isTrue);
    expect(goals.goals.single.completedCheckpointCount, 1);
  });

  test('export returns a backup the app can read', () async {
    await call('addTask', {'text': 'Pay rent'});

    final reply = await call('exportData');
    final backup = const TaskJsonCodec().decode(reply['data']! as String);

    expect(backup.tasks.single.title, 'Pay rent');
  });
}
