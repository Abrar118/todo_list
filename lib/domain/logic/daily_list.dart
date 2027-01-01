import '../models/date_only.dart';
import '../models/task.dart';
import 'quiet_hours.dart';

/// The daily list: up to [limit] picked tasks that Nudge keeps reminding about
/// until each is completed or moved to another day. Pure Dart.
abstract final class DailyList {
  static const int limit = 3;

  /// When reminders go out: every two hours from 9 AM to 9 PM.
  static const List<int> slotMinutes = [
    9 * 60,
    11 * 60,
    13 * 60,
    15 * 60,
    17 * 60,
    19 * 60,
    21 * 60,
  ];

  static List<int> slots(QuietHours quietHours) => [
    for (final m in slotMinutes)
      if (!quietHours.contains(DateTime(2000, 1, 1, m ~/ 60, m % 60))) m,
  ];

  static bool _actionable(Task t) =>
      !t.isCompleted && t.kind != TaskKind.seriesTemplate;

  /// What is on the list on [today], including unfinished earlier picks.
  static List<Task> open(Iterable<Task> tasks, DateOnly today) =>
      [
        for (final t in tasks)
          if (_actionable(t) &&
              t.listDate != null &&
              !t.listDate!.isAfter(today))
            t,
      ]..sort((a, b) {
        final byDay = a.listDate!.compareTo(b.listDate!);
        return byDay != 0 ? byDay : a.sortIndex.compareTo(b.sortIndex);
      });

  /// Picks that were moved to a day after [today].
  static List<Task> later(Iterable<Task> tasks, DateOnly today) => [
    for (final t in tasks)
      if (_actionable(t) && (t.listDate?.isAfter(today) ?? false)) t,
  ];

  /// How many more tasks can be picked today.
  static int room(Iterable<Task> tasks, DateOnly today) {
    final left = limit - open(tasks, today).length;
    return left > 0 ? left : 0;
  }

  /// Tasks that can be picked: overdue first, then due today, then the rest
  /// by deadline, with undated ones last.
  static List<Task> candidates(Iterable<Task> tasks, DateTime now) {
    final today = DateOnly.fromDateTime(now);
    int rank(Task t) => t.isOverdue(now)
        ? 0
        : t.dueDate == today
        ? 1
        : t.dueDate != null
        ? 2
        : 3;
    return [
      for (final t in tasks)
        if (_actionable(t) &&
            (t.listDate == null || t.listDate!.isAfter(today)))
          t,
    ]..sort((a, b) {
      final byRank = rank(a).compareTo(rank(b));
      if (byRank != 0) return byRank;
      final ad = a.dueDate, bd = b.dueDate;
      if (ad != null && bd != null && ad != bd) return ad.compareTo(bd);
      return a.sortIndex.compareTo(b.sortIndex);
    });
  }
}
