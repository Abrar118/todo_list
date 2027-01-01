import 'date_only.dart';

/// One time a task was put on another day, with the reason when one was given.
class TaskMove {
  /// The day it was moved off; null when the task had no date yet.
  final DateOnly? from;
  final DateOnly to;
  final String? reason;
  final DateTime at;

  const TaskMove({this.from, required this.to, this.reason, required this.at});

  Map<String, dynamic> toJson() => {
    if (from != null) 'from': from.toString(),
    'to': to.toString(),
    if (reason != null) 'reason': reason,
    'at': at.toUtc().toIso8601String(),
  };

  /// Null when the entry has no readable target day.
  static TaskMove? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final to = DateOnly.tryParse(json['to'] as String?);
    if (to == null) return null;
    return TaskMove(
      from: DateOnly.tryParse(json['from'] as String?),
      to: to,
      reason: json['reason'] as String?,
      at:
          DateTime.tryParse(json['at'] as String? ?? '')?.toLocal() ??
          to.toDateTime(),
    );
  }
}
