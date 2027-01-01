import 'package:flutter_test/flutter_test.dart';
import 'package:todo_list/data/goal_repository.dart';
import 'package:todo_list/domain/logic/goal_pace.dart';
import 'package:todo_list/domain/logic/habit_insights.dart';
import 'package:todo_list/domain/models/date_only.dart';
import 'package:todo_list/domain/models/goal.dart';
import 'package:todo_list/domain/models/habit.dart';
import 'package:todo_list/domain/models/swatch.dart';
import 'package:todo_list/domain/models/task.dart';
import 'package:todo_list/state/goal_controller.dart';

class _Goals implements GoalRepository {
  List<Goal> stored = [];

  @override
  Future<List<Goal>> loadAll() async => List.of(stored);

  @override
  Future<void> saveAll(List<Goal> goals) async => stored = List.of(goals);

  @override
  Future<void> deleteAll() async => stored.clear();
}

void main() {
  // A Friday.
  const today = DateOnly(2026, 7, 31);

  Habit habit({
    required DateOnly createdOn,
    bool Function(DateOnly day)? done,
    Map<DateOnly, String> reasons = const {},
  }) => Habit(
    id: 'h',
    title: 'Read',
    color: Swatch.moss,
    createdOn: createdOn,
    completedDates: {
      for (var i = 0; i <= today.differenceInDays(createdOn); i++)
        if (done?.call(createdOn.addDays(i)) ?? false) createdOn.addDays(i),
    },
    missReasons: reasons,
  );

  test('an unfinished today is not counted as missed', () {
    final insights = HabitInsights.of(
      habit(createdOn: today.addDays(-3), done: (d) => d != today),
      today,
    );

    expect(insights.done, 3);
    expect(insights.days.length, 3);
  });

  test('names the weakest weekday and the most common reason', () {
    final insights = HabitInsights.of(
      habit(
        createdOn: today.addDays(-60),
        done: (d) => d.weekday != DateTime.friday,
        reasons: {
          today.addDays(-7): 'No time',
          today.addDays(-14): 'No time',
          today.addDays(-21): 'Forgot',
        },
      ),
      today,
    );

    // Today is an open Friday, so the 29 days before it are counted.
    expect(insights.days.length, HabitInsights.windowDays - 1);
    expect(insights.weakestWeekday, DateTime.friday);
    expect(insights.weakestMissed, insights.weakestTotal);
    expect(insights.topReason, 'No time');
    expect(insights.topReasonCount, 2);
  });

  test('says nothing about weekdays before two weeks', () {
    final insights = HabitInsights.of(
      habit(createdOn: today.addDays(-10)),
      today,
    );

    expect(insights.weakestWeekday, isNull);
    expect(insights.topReason, isNull);
  });

  test('a miss reason survives a save', () {
    final saved = habit(
      createdOn: today.addDays(-2),
      reasons: {today.addDays(-1): 'Forgot'},
    );

    expect(Habit.fromJson(saved.toJson()), saved);
  });

  test('pace projects the finish from progress so far', () {
    Goal goal(int percent, int ageDays) => Goal(
      id: 'g',
      title: 'Book',
      targetDate: today.addDays(30),
      createdOn: today.addDays(-ageDays),
      color: Swatch.sage,
      manualProgress: percent,
    );

    expect(GoalPace.finishDate(goal(25, 10), today), today.addDays(30));
    expect(GoalPace.finishDate(goal(0, 10), today), isNull);
    expect(GoalPace.finishDate(goal(100, 10), today), isNull);
    expect(GoalPace.finishDate(goal(50, 1), today), isNull);
  });

  test('records progress by day and when it last rose', () async {
    final controller = GoalController(_Goals());
    await controller.init();
    await controller.addGoal(
      title: 'Book',
      targetDate: today,
      color: Swatch.sage,
      createdOn: today.addDays(-5),
    );
    final id = controller.goals.single.id;
    await controller.updateProgress(id, 40);
    await controller.updateProgress(id, 60);

    final goal = controller.goals.single;
    expect(goal.history.map((p) => p.progress), [0, .6]);
    expect(goal.lastProgressOn, DateOnly.today());
    expect(Goal.fromJson(goal.toJson()), goal);
  });

  test('finishing the task a step was sent to ticks the step', () async {
    final controller = GoalController(_Goals());
    await controller.init();
    await controller.addGoal(
      title: 'Book',
      targetDate: today,
      color: Swatch.sage,
    );
    final id = controller.goals.single.id;
    await controller.addCheckpoint(id, title: 'Chapter one');
    await controller.addCheckpoint(id, title: 'Chapter two');
    final steps = controller.goals.single.checkpoints;
    await controller.linkStepTask(id, steps[0].id, 'done-task');
    await controller.linkStepTask(id, steps[1].id, 'deleted-task');

    await controller.syncStepTasks([
      Task(
        id: 'done-task',
        title: 'Chapter one',
        isCompleted: true,
        completedAt: DateTime.now(),
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    ]);

    final after = controller.goals.single.checkpoints;
    expect(after.map((c) => c.isCompleted), [true, false]);
    expect(after.map((c) => c.taskId), [null, null]);
    expect(after.first.completedOn, DateOnly.today());
  });
}
