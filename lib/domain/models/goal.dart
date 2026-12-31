import 'date_only.dart';
import 'swatch.dart';

const _keep = Object();

class GoalCheckpoint {
  final String id;
  final String title;
  final bool isCompleted;

  /// The day it was ticked; null when open, or ticked before dates were kept.
  final DateOnly? completedOn;

  /// The task this step was sent to, until that task is done.
  final String? taskId;

  const GoalCheckpoint({
    required this.id,
    required this.title,
    this.isCompleted = false,
    this.completedOn,
    this.taskId,
  });

  GoalCheckpoint copyWith({
    String? title,
    bool? isCompleted,
    Object? completedOn = _keep,
    Object? taskId = _keep,
  }) => GoalCheckpoint(
    id: id,
    title: title ?? this.title,
    isCompleted: isCompleted ?? this.isCompleted,
    completedOn: identical(completedOn, _keep)
        ? this.completedOn
        : completedOn as DateOnly?,
    taskId: identical(taskId, _keep) ? this.taskId : taskId as String?,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'isCompleted': isCompleted,
    if (completedOn != null) 'completedOn': completedOn.toString(),
    if (taskId != null) 'taskId': taskId,
  };

  factory GoalCheckpoint.fromJson(Map<String, dynamic> json) => GoalCheckpoint(
    id: json['id'] as String,
    title: json['title'] as String,
    isCompleted: json['isCompleted'] as bool? ?? false,
    completedOn: DateOnly.tryParse(json['completedOn'] as String?),
    taskId: json['taskId'] as String?,
  );

  @override
  bool operator ==(Object other) =>
      other is GoalCheckpoint &&
      other.id == id &&
      other.title == title &&
      other.isCompleted == isCompleted &&
      other.completedOn == completedOn &&
      other.taskId == taskId;

  @override
  int get hashCode => Object.hash(id, title, isCompleted, completedOn, taskId);
}

/// How far a goal stood at the end of [date], from 0 to 1.
class GoalPoint {
  final DateOnly date;
  final double progress;

  const GoalPoint(this.date, this.progress);

  Map<String, Object?> toJson() => {
    'date': date.toString(),
    'progress': progress,
  };

  factory GoalPoint.fromJson(Map<String, dynamic> json) => GoalPoint(
    DateOnly.parse(json['date'] as String),
    (json['progress'] as num).toDouble(),
  );

  @override
  bool operator ==(Object other) =>
      other is GoalPoint && other.date == date && other.progress == progress;

  @override
  int get hashCode => Object.hash(date, progress);
}

class Goal {
  final String id;
  final String title;
  final String description;
  final DateOnly targetDate;
  final DateOnly createdOn;
  final Swatch color;
  final int manualProgress;
  final List<GoalCheckpoint> checkpoints;

  /// One point per day the progress changed, oldest first.
  final List<GoalPoint> history;

  /// The last day progress went up.
  final DateOnly? lastProgressOn;

  const Goal({
    required this.id,
    required this.title,
    this.description = '',
    required this.targetDate,
    required this.createdOn,
    required this.color,
    this.manualProgress = 0,
    this.checkpoints = const [],
    this.history = const [],
    this.lastProgressOn,
  });

  int get completedCheckpointCount =>
      checkpoints.where((checkpoint) => checkpoint.isCompleted).length;

  double get progress => checkpoints.isNotEmpty
      ? completedCheckpointCount / checkpoints.length
      : manualProgress.clamp(0, 100) / 100;

  bool get isCompleted => progress >= 1;

  Goal copyWith({
    String? title,
    String? description,
    DateOnly? targetDate,
    Swatch? color,
    int? manualProgress,
    List<GoalCheckpoint>? checkpoints,
    List<GoalPoint>? history,
    DateOnly? lastProgressOn,
  }) => Goal(
    id: id,
    title: title ?? this.title,
    description: description ?? this.description,
    targetDate: targetDate ?? this.targetDate,
    createdOn: createdOn,
    color: color ?? this.color,
    manualProgress: (manualProgress ?? this.manualProgress).clamp(0, 100),
    checkpoints: List.unmodifiable(checkpoints ?? this.checkpoints),
    history: List.unmodifiable(history ?? this.history),
    lastProgressOn: lastProgressOn ?? this.lastProgressOn,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'description': description,
    'targetDate': targetDate.toString(),
    'createdOn': createdOn.toString(),
    'color': color.name,
    'manualProgress': manualProgress,
    'checkpoints': checkpoints
        .map((checkpoint) => checkpoint.toJson())
        .toList(),
    if (history.isNotEmpty)
      'history': history.map((point) => point.toJson()).toList(),
    if (lastProgressOn != null) 'lastProgressOn': lastProgressOn.toString(),
  };

  factory Goal.fromJson(Map<String, dynamic> json) => Goal(
    id: json['id'] as String,
    title: json['title'] as String,
    description: json['description'] as String? ?? '',
    targetDate: DateOnly.parse(json['targetDate'] as String),
    createdOn: DateOnly.parse(json['createdOn'] as String),
    color: swatchFromJson(json['color'], legacyGoalSwatches) ?? Swatch.sage,
    manualProgress: (json['manualProgress'] as num?)?.toInt() ?? 0,
    checkpoints: List.unmodifiable(
      (json['checkpoints'] as List<dynamic>? ?? const []).whereType<Map>().map(
        (value) => GoalCheckpoint.fromJson(Map<String, dynamic>.from(value)),
      ),
    ),
    history: List.unmodifiable(
      (json['history'] as List<dynamic>? ?? const []).whereType<Map>().map(
        (value) => GoalPoint.fromJson(Map<String, dynamic>.from(value)),
      ),
    ),
    lastProgressOn: DateOnly.tryParse(json['lastProgressOn'] as String?),
  );

  @override
  bool operator ==(Object other) =>
      other is Goal &&
      other.id == id &&
      other.title == title &&
      other.description == description &&
      other.targetDate == targetDate &&
      other.createdOn == createdOn &&
      other.color == color &&
      other.manualProgress == manualProgress &&
      _listEquals(other.checkpoints, checkpoints) &&
      _listEquals(other.history, history) &&
      other.lastProgressOn == lastProgressOn;

  @override
  int get hashCode => Object.hash(
    id,
    title,
    description,
    targetDate,
    createdOn,
    color,
    manualProgress,
    Object.hashAll(checkpoints),
  );
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
