// Takes the pull request's screenshots on an iOS simulator. Every task, habit
// and goal here is made up. Not part of the app and not meant to be merged.
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:todo_list/data/app_settings.dart';
import 'package:todo_list/domain/models/date_only.dart';
import 'package:todo_list/domain/models/goal.dart';
import 'package:todo_list/domain/models/habit.dart';
import 'package:todo_list/domain/models/priority.dart';
import 'package:todo_list/domain/models/swatch.dart';
import 'package:todo_list/domain/models/task.dart';
import 'package:todo_list/main.dart';
import 'package:todo_list/services/home_widget_service.dart';
import 'package:todo_list/state/app_state.dart';
import 'package:todo_list/state/focus_timer_controller.dart';
import 'package:todo_list/state/goal_controller.dart';
import 'package:todo_list/state/habit_controller.dart';
import 'package:todo_list/state/settings_controller.dart';

import '../test/helpers/fakes.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('screenshots', (tester) async {
    // Already on main: each tab's iOS navigation bar has the same default hero
    // tag, which trips a debug-only assertion when a screen is pushed. Release
    // builds strip it, so it is let through here and nothing else is.
    final report = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exceptionAsString().contains('share the same tag')) return;
      report?.call(details);
    };
    final today = DateOnly.today();
    final now = DateTime.now();
    Task task(
      String id,
      String title, {
      DateOnly? due,
      DateOnly? listed,
      TaskPriority priority = TaskPriority.none,
      int order = 0,
    }) => Task(
      id: id,
      title: title,
      dueDate: due,
      listDate: listed,
      priority: priority,
      sortIndex: order,
      createdAt: now,
      updatedAt: now,
    );

    final repo = InMemoryTaskRepository();
    await repo.upsertAll([
      task(
        'report',
        'Send the quarterly report',
        due: today,
        listed: today,
        priority: TaskPriority.high,
      ),
      task('plumber', 'Call the plumber', due: today, listed: today, order: 1),
      task(
        'library',
        'Renew the library card',
        due: today.addDays(-3),
        order: 2,
      ),
      task('dentist', 'Book a dentist visit', due: today.addDays(-1), order: 3),
      task('plants', 'Water the plants', due: today, order: 4),
      task('gift', 'Buy a birthday gift', due: today.addDays(2), order: 5),
      task(
        'photos',
        'Sort the holiday photos',
        due: today.addDays(4),
        order: 6,
      ),
      task('bike', 'Fix the bike tyre', due: today.addDays(6), order: 7),
    ]);

    final notifications = FakeNotificationService();
    final settingsRepo = InMemorySettingsRepository()
      ..permissionRequested = true
      ..firstLaunch = false
      ..settings = const AppSettings(
        reduceMotion: true,
        themeMode: AppThemeMode.light,
      );
    final settings = SettingsController(settingsRepo, notifications);
    await settings.load();
    final state = AppState(repo, notifications, settings);
    await state.init();

    final start = today.addDays(-29);
    final read = [for (var i = 0; i < 30; i++) start.addDays(i)];
    // Missed on one weekday every week, plus one other day.
    final slipDay = today.addDays(-1).weekday;
    bool missed(DateOnly d) =>
        d == today || d.weekday == slipDay || d == today.addDays(-10);
    final slips = [
      for (final d in read)
        if (d != today && missed(d)) d,
    ];
    final habitRepo = InMemoryHabitRepository()
      ..store = [
        Habit(
          id: 'read',
          title: 'Read 20 pages',
          color: Swatch.moss,
          createdOn: start,
          completedDates: {
            for (final d in read)
              if (!missed(d)) d,
          },
          // The newest miss is left without a reason, so the card asks.
          missReasons: {
            for (var i = 0; i < slips.length - 1; i++)
              slips[i]: i.isEven ? 'No time' : 'Low energy',
          },
        ),
      ];
    final habits = HabitController(habitRepo);
    await habits.init();

    final goalRepo = InMemoryGoalRepository()
      ..store = [
        Goal(
          id: 'run',
          title: 'Run 5 km without stopping',
          description: 'Build up to it over a few weeks.',
          targetDate: today.addDays(24),
          createdOn: today.addDays(-30),
          color: Swatch.mist,
          checkpoints: [
            GoalCheckpoint(
              id: 'a',
              title: 'Run 1 km',
              isCompleted: true,
              completedOn: today.addDays(-23),
            ),
            GoalCheckpoint(
              id: 'b',
              title: 'Run 2 km',
              isCompleted: true,
              completedOn: today.addDays(-9),
            ),
            const GoalCheckpoint(id: 'c', title: 'Run 3 km'),
            const GoalCheckpoint(id: 'd', title: 'Run 4 km'),
            const GoalCheckpoint(id: 'e', title: 'Run 5 km'),
          ],
          history: [
            GoalPoint(today.addDays(-30), 0),
            GoalPoint(today.addDays(-23), 0.2),
            GoalPoint(today.addDays(-9), 0.4),
          ],
          lastProgressOn: today.addDays(-9),
        ),
      ];
    final goals = GoalController(goalRepo);
    await goals.init();

    await tester.pumpWidget(
      NudgeApp(
        appState: state,
        settingsController: settings,
        homeWidgets: HomeWidgetService(),
        focusTimer: FocusTimerController(state, settings, notifications),
        habitController: habits,
        goalController: goals,
      ),
    );

    // Fixed pumps, because a blinking text cursor never lets pumpAndSettle
    // finish.
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      // Let asset images decode before the picture is taken.
      await Future<void>.delayed(const Duration(milliseconds: 800));
      await tester.pump();
    }

    Future<void> shot(String name) async {
      await settle();
      debugPrint('shot $name');
      await binding.takeScreenshot(name);
    }

    Future<void> scroll(double by) async {
      await tester.dragFrom(const Offset(200, 500), Offset(0, -by));
      await settle();
    }

    await shot('01-focus-daily-list');
    await scroll(330);
    await shot('02-focus-behind-the-bar');
    await scroll(-900);

    await tester.tap(find.text('Add to the list'));
    await settle();
    await tester.tap(find.text('Renew the library card').last);
    await shot('03-pick-today');
    await tester.tapAt(const Offset(20, 80));
    await settle();

    await tester.tap(find.byTooltip('Move to another day').first);
    await settle();
    await tester.enterText(
      find.byKey(const ValueKey('move-reason-field')),
      'Waiting on the final numbers',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await shot('04-move-with-a-reason');
    await tester.tap(find.text('Tomorrow').last);
    await settle();
    // The confirmation toast leaves by itself after four seconds.
    await Future<void>.delayed(const Duration(seconds: 5));
    await settle();

    // The moved task now sits far down the list, so open it the way a
    // notification tap does.
    state.openTaskRequest.value = 'report';
    await shot('05-task-move-history');
    await tester.tap(find.text('Done'));
    await settle();

    await tester.tap(find.byIcon(CupertinoIcons.arrow_2_circlepath));
    await settle();
    await tester.tap(find.text('Read 20 pages'));
    await settle();
    await scroll(420);
    await shot('06-habit-last-30-days');
    await tester.tap(find.textContaining('was missed. Add why'));
    await shot('07-habit-reason');
    await tester.tap(find.text('Forgot'));
    await settle();
    await tester.pageBack();
    await settle();

    await tester.tap(find.byIcon(CupertinoIcons.flag));
    await settle();
    await tester.tap(find.text('Run 5 km without stopping'));
    await shot('08-goal-history');
    await scroll(420);
    await shot('09-goal-next-step');
    FlutterError.onError = report;
  });
}
