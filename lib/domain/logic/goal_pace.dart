import '../models/date_only.dart';
import '../models/goal.dart';

/// When a goal is likely to be done at its average pace so far. Pure Dart.
abstract final class GoalPace {
  /// Days a goal must be old before its pace means anything.
  static const int minDays = 3;

  /// Null with nothing done, nothing left, a goal too new to judge, or a
  /// finish more than ten years off.
  static DateOnly? finishDate(Goal goal, DateOnly today) {
    final done = goal.progress;
    final elapsed = today.differenceInDays(goal.createdOn);
    if (done <= 0 || done >= 1 || elapsed < minDays) return null;
    // The small allowance stops rounding noise adding a day.
    final left = (elapsed * (1 - done) / done - 1e-9).ceil();
    return left > 3650 ? null : today.addDays(left);
  }
}
