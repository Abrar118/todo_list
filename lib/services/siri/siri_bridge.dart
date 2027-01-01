import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/app_database.dart';
import '../../data/goal_repository.dart';
import '../../data/habit_repository.dart';
import '../../data/settings_repository.dart';
import '../../data/task_repository.dart';
import '../../state/app_state.dart';
import '../../state/goal_controller.dart';
import '../../state/habit_controller.dart';
import '../../state/settings_controller.dart';
import '../home_widget_service.dart';
import '../local_notification_service.dart';
import 'siri_actions.dart';

/// Channel shared with `ios/Runner/SiriIntents.swift`.
const _channel = MethodChannel('nudge/siri');

/// A screen or task Siri asked the running app to show. The home shell
/// listens, and clears it once handled.
final siriUiRequest = ValueNotifier<({SiriScreen screen, String? taskId})?>(
  null,
);

/// Answers Siri from the running app, so the screens update at once. iOS
/// only.
Future<void> attachSiri(SiriActions actions) async {
  if (!Platform.isIOS) return;
  _channel.setMethodCallHandler((call) async {
    // A widget button or notification action may have written in the
    // background; never act on a stale copy.
    await actions.appState.onAppResumed();
    return actions.handle(
      call.method,
      (call.arguments as Map<Object?, Object?>?) ?? const {},
    );
  });
  await _announceReady();
}

/// Entry point of the windowless engine `SiriIntents.swift` starts when the
/// app has no UI. Controllers are rebuilt for every call, so nothing stale is
/// ever written back over newer data.
@pragma('vm:entry-point')
Future<void> siriMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  Future<Object?> queue = Future.value();
  _channel.setMethodCallHandler((call) {
    // One at a time: two writes to the same list would drop one.
    final result = queue.then(
      (_) => _runHeadless(
        call.method,
        (call.arguments as Map<Object?, Object?>?) ?? const {},
      ),
    );
    queue = result.then<Object?>((_) => null, onError: (_) => null);
    return result;
  });
  await _announceReady();
}

Future<Map<String, Object?>> _runHeadless(
  String method,
  Map<Object?, Object?> args,
) async {
  // This engine caches its own copy of the preferences.
  await (await SharedPreferences.getInstance()).reload();

  final notifications = LocalNotificationService();
  await notifications.init();
  final settings = SettingsController(PrefsSettingsRepository(), notifications);
  await settings.load();
  final db = await AppDatabase.open();
  final appState = AppState(SqfliteTaskRepository(db), notifications, settings);
  await appState.init();
  final habits = HabitController(
    PrefsHabitRepository(),
    reminders: notifications,
  );
  await habits.init();
  final goals = GoalController(PrefsGoalRepository());
  await goals.init();

  try {
    final reply = await SiriActions(
      appState: appState,
      settings: settings,
      habits: habits,
      goals: goals,
    ).handle(method, args);
    if (!method.startsWith('list')) {
      try {
        await HomeWidgetService.pushSnapshot(appState.allTasks);
      } catch (_) {
        // Widget refresh is best-effort.
      }
    }
    return reply;
  } finally {
    appState.dispose();
    habits.dispose();
    goals.dispose();
  }
}

Future<void> _announceReady() async {
  try {
    await _channel.invokeMethod<void>('ready');
  } on MissingPluginException {
    // A build without the Siri code.
  }
}
