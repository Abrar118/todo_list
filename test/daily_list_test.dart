import 'package:flutter_test/flutter_test.dart';
import 'package:todo_list/domain/logic/daily_list.dart';
import 'package:todo_list/domain/logic/notification_planner.dart';
import 'package:todo_list/domain/logic/quiet_hours.dart';
import 'package:todo_list/domain/logic/recurrence_engine.dart';
import 'package:todo_list/domain/logic/task_mutations.dart';
import 'package:todo_list/domain/models/date_only.dart';
import 'package:todo_list/domain/models/task.dart';

final now = DateTime(2026, 7, 11, 10);
final today = DateOnly.fromDateTime(now);

Task makeTask(
  String id, {
  DateOnly? listDate,
  DateOnly? due,
  bool completed = false,
}) => Task(
  id: id,
  title: 'Task $id',
  listDate: listDate,
  dueDate: due,
  isCompleted: completed,
  createdAt: now,
  updatedAt: now,
);

List<PlannedNotification> daily(
  List<Task> tasks, {
  QuietHours quiet = const QuietHours(),
}) => NotificationPlanner(
  quietHours: quiet,
).plan(tasks, now).where((n) => n.kind == PlannedKind.daily).toList();

void main() {
  const mutations = TaskMutations(engine: RecurrenceEngine(), newId: _newId);

  test('an unfinished pick from an earlier day stays on the list', () {
    final tasks = [
      makeTask('old', listDate: today.addDays(-3)),
      makeTask('done', listDate: today, completed: true),
      makeTask('later', listDate: today.addDays(1)),
      makeTask('never'),
    ];

    expect(DailyList.open(tasks, today).map((t) => t.id), ['old']);
    expect(DailyList.room(tasks, today), 2);
  });

  test('picks take turns over the day and repeat daily', () {
    final plan = daily([
      makeTask('a', listDate: today),
      makeTask('b', listDate: today),
    ]);

    expect(plan, hasLength(DailyList.slotMinutes.length));
    expect(plan.every((n) => n.repeatsDaily), isTrue);
    expect(plan.map((n) => n.id).toSet(), hasLength(plan.length));
    expect(plan.map((n) => n.taskId).toSet(), {'a', 'b'});
    // 9 AM has passed, so that slot starts tomorrow and 11 AM is next.
    expect(plan.first.fireAt, DateTime(2026, 7, 11, 11));
    expect(plan.last.fireAt, DateTime(2026, 7, 12, 9));
  });

  test('slots inside quiet hours are skipped', () {
    final plan = daily(
      [makeTask('a', listDate: today)],
      quiet: const QuietHours(
        enabled: true,
        startMinutes: 18 * 60,
        endMinutes: 10 * 60,
      ),
    );

    expect(plan.map((n) => n.fireAt.hour).toSet(), {11, 13, 15, 17});
  });

  test('an emptied list asks for a new pick only once it has been used', () {
    expect(daily([makeTask('a')]), isEmpty);

    final plan = daily([
      makeTask('a'),
      makeTask('done', listDate: today, completed: true),
    ]);

    expect(plan.single.taskId, NotificationPlanner.pickPromptId);
    expect(plan.single.fireAt, DateTime(2026, 7, 12, 9));
  });

  test('a moved pick starts reminding on its new day', () {
    final plan = daily([makeTask('a', listDate: today.addDays(2))]);
    final forTask = plan.where((n) => n.taskId == 'a').toList();

    expect(forTask.first.fireAt, DateTime(2026, 7, 13, 9));
    expect(forTask.every((n) => !n.repeatsDaily), isTrue);
  });

  test('moving keeps the reason and takes the pick to the new day', () {
    final task = makeTask('a', listDate: today, due: today);

    final moved = mutations
        .defer(task, today.addDays(1), now, reason: '  Waiting on Sam  ')
        .upserts
        .single;

    expect(moved.listDate, today.addDays(1));
    expect(moved.dueDate, today.addDays(1));
    expect(moved.moves.single.from, today);
    expect(moved.moves.single.reason, 'Waiting on Sam');
    expect(DailyList.open([moved], today), isEmpty);
    expect(Task.fromJson(moved.toJson()).moves.single.reason, 'Waiting on Sam');
    expect(Task.fromJson(moved.toJson()).listDate, today.addDays(1));
  });

  test('a later deadline does not move with the pick', () {
    final task = makeTask('a', listDate: today, due: today.addDays(5));

    final moved = mutations
        .defer(task, today.addDays(1), now, reason: ' ')
        .upserts
        .single;

    expect(moved.dueDate, today.addDays(5));
    expect(moved.listDate, today.addDays(1));
    expect(moved.moves.single.reason, isNull);
  });

  test('a restored task does not return to the list', () {
    final task = makeTask('a', listDate: today, completed: true);

    expect(mutations.restore(task, now).upserts.single.listDate, isNull);
  });
}

String _newId() => 'new';
