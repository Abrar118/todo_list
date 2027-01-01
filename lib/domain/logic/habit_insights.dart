import '../models/date_only.dart';
import '../models/habit.dart';

/// What the last [windowDays] of a daily habit say. Pure Dart.
class HabitInsights {
  static const int windowDays = 30;

  /// Days that count, oldest first. Today only counts once it is done,
  /// because it is not missed until it is over.
  final List<DateOnly> days;
  final int done;

  /// The weekday (1 = Monday) missed most often for its share, or null while
  /// there is too little to say.
  final int? weakestWeekday;
  final int weakestMissed;
  final int weakestTotal;

  final String? topReason;
  final int topReasonCount;

  const HabitInsights({
    required this.days,
    required this.done,
    this.weakestWeekday,
    this.weakestMissed = 0,
    this.weakestTotal = 0,
    this.topReason,
    this.topReasonCount = 0,
  });

  factory HabitInsights.of(Habit habit, DateOnly today) {
    final earliest = today.addDays(1 - windowDays);
    var day = habit.createdOn.isAfter(earliest) ? habit.createdOn : earliest;
    final days = <DateOnly>[];
    while (day.isBefore(today)) {
      days.add(day);
      day = day.addDays(1);
    }
    if (habit.isCompletedOn(today)) days.add(today);

    var done = 0;
    final missed = List<int>.filled(8, 0);
    final total = List<int>.filled(8, 0);
    final reasons = <String, int>{};
    for (final d in days) {
      total[d.weekday]++;
      if (habit.isCompletedOn(d)) {
        done++;
        continue;
      }
      missed[d.weekday]++;
      final reason = habit.missReasons[d];
      if (reason != null) reasons[reason] = (reasons[reason] ?? 0) + 1;
    }

    // Two weeks and two misses on the same weekday, before naming it.
    int? weakest;
    if (days.length >= 14) {
      for (var w = 1; w <= 7; w++) {
        if (missed[w] < 2) continue;
        if (weakest == null ||
            missed[w] * total[weakest] > missed[weakest] * total[w]) {
          weakest = w;
        }
      }
    }

    String? top;
    for (final entry in reasons.entries) {
      if (top == null || entry.value > reasons[top]!) top = entry.key;
    }

    return HabitInsights(
      days: days,
      done: done,
      weakestWeekday: weakest,
      weakestMissed: weakest == null ? 0 : missed[weakest],
      weakestTotal: weakest == null ? 0 : total[weakest],
      topReason: top,
      topReasonCount: top == null ? 0 : reasons[top]!,
    );
  }
}
