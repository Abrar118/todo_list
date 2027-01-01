import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../data/goal_repository.dart';
import '../domain/models/swatch.dart';
import '../domain/models/date_only.dart';
import '../domain/models/goal.dart';
import '../domain/models/task.dart';

class GoalController extends ChangeNotifier {
  final GoalRepository _repository;
  final Uuid uuid;
  final List<Goal> _goals = [];
  bool _isLoaded = false;
  bool _hasStorageError = false;

  GoalController(this._repository, {this.uuid = const Uuid()});

  UnmodifiableListView<Goal> get goals => UnmodifiableListView(_goals);
  bool get isLoaded => _isLoaded;
  bool get hasStorageError => _hasStorageError;

  Goal? goalById(String id) {
    final index = _goals.indexWhere((goal) => goal.id == id);
    return index == -1 ? null : _goals[index];
  }

  Future<void> init() async {
    try {
      _goals
        ..clear()
        ..addAll(await _repository.loadAll());
      _hasStorageError = false;
    } catch (_) {
      _hasStorageError = true;
    } finally {
      _isLoaded = true;
      notifyListeners();
    }
  }

  Future<void> addGoal({
    required String title,
    String description = '',
    required DateOnly targetDate,
    required Swatch color,
    DateOnly? createdOn,
  }) async {
    final cleaned = title.trim();
    if (cleaned.isEmpty) return;
    _goals.add(
      Goal(
        id: uuid.v4(),
        title: cleaned,
        description: description.trim(),
        targetDate: targetDate,
        createdOn: createdOn ?? DateOnly.today(),
        color: color,
        history: [GoalPoint(createdOn ?? DateOnly.today(), 0)],
      ),
    );
    await _changed();
  }

  Future<void> updateGoal(
    String id, {
    required String title,
    required String description,
    required DateOnly targetDate,
    required Swatch color,
  }) async {
    final index = _indexOf(id);
    final cleaned = title.trim();
    if (index == -1 || cleaned.isEmpty) return;
    _goals[index] = _goals[index].copyWith(
      title: cleaned,
      description: description.trim(),
      targetDate: targetDate,
      color: color,
    );
    await _changed();
  }

  Future<void> updateProgress(String id, int percent) async {
    final index = _indexOf(id);
    if (index == -1) return;
    _apply(index, _goals[index].copyWith(manualProgress: percent));
    await _changed();
  }

  Future<void> addCheckpoint(String goalId, {required String title}) async {
    final index = _indexOf(goalId);
    final cleaned = title.trim();
    if (index == -1 || cleaned.isEmpty) return;
    final checkpoints = List<GoalCheckpoint>.of(_goals[index].checkpoints)
      ..add(GoalCheckpoint(id: uuid.v4(), title: cleaned));
    _apply(index, _goals[index].copyWith(checkpoints: checkpoints));
    await _changed();
  }

  Future<void> toggleCheckpoint(String goalId, String checkpointId) async {
    final index = _indexOf(goalId);
    if (index == -1) return;
    final checkpoints = _goals[index].checkpoints
        .map(
          (checkpoint) => checkpoint.id == checkpointId
              ? checkpoint.copyWith(
                  isCompleted: !checkpoint.isCompleted,
                  completedOn: checkpoint.isCompleted ? null : DateOnly.today(),
                  taskId: null,
                )
              : checkpoint,
        )
        .toList(growable: false);
    _apply(index, _goals[index].copyWith(checkpoints: checkpoints));
    await _changed();
  }

  Future<void> deleteCheckpoint(String goalId, String checkpointId) async {
    final index = _indexOf(goalId);
    if (index == -1) return;
    _apply(
      index,
      _goals[index].copyWith(
        checkpoints: _goals[index].checkpoints
            .where((checkpoint) => checkpoint.id != checkpointId)
            .toList(growable: false),
      ),
    );
    await _changed();
  }

  /// Remembers the task a step was sent to.
  Future<void> linkStepTask(
    String goalId,
    String checkpointId,
    String taskId,
  ) async {
    final index = _indexOf(goalId);
    if (index == -1) return;
    _goals[index] = _goals[index].copyWith(
      checkpoints: [
        for (final c in _goals[index].checkpoints)
          c.id == checkpointId ? c.copyWith(taskId: taskId) : c,
      ],
    );
    await _changed();
  }

  /// Ticks each step whose task is now done, and forgets deleted tasks.
  Future<void> syncStepTasks(List<Task> tasks) async {
    final byId = {for (final t in tasks) t.id: t};
    var changed = false;
    for (var i = 0; i < _goals.length; i++) {
      var goalChanged = false;
      DateOnly? doneOn;
      final checkpoints = <GoalCheckpoint>[];
      for (final c in _goals[i].checkpoints) {
        final task = c.taskId == null ? null : byId[c.taskId];
        if (c.taskId == null || (task != null && !task.isCompleted)) {
          checkpoints.add(c);
          continue;
        }
        goalChanged = true;
        if (task == null) {
          checkpoints.add(c.copyWith(taskId: null));
          continue;
        }
        final at = task.completedAt;
        doneOn = at == null ? DateOnly.today() : DateOnly.fromDateTime(at);
        checkpoints.add(
          c.copyWith(isCompleted: true, completedOn: doneOn, taskId: null),
        );
      }
      if (!goalChanged) continue;
      _apply(i, _goals[i].copyWith(checkpoints: checkpoints), on: doneOn);
      changed = true;
    }
    if (changed) await _changed();
  }

  /// Stores [next], noting the day when its progress differs.
  void _apply(int index, Goal next, {DateOnly? on}) {
    final before = _goals[index].progress;
    final after = next.progress;
    if (after == before) {
      _goals[index] = next;
      return;
    }
    final day = on ?? DateOnly.today();
    _goals[index] = next.copyWith(
      history: [
        for (final point in next.history)
          if (point.date.isBefore(day)) point,
        GoalPoint(day, after),
      ],
      lastProgressOn: after > before ? day : null,
    );
  }

  Future<void> deleteGoal(String id) async {
    _goals.removeWhere((goal) => goal.id == id);
    await _changed();
  }

  /// Swaps in a backup's goals.
  Future<void> replaceAll(List<Goal> goals) async {
    _goals
      ..clear()
      ..addAll(goals);
    await _changed();
  }

  Future<void> deleteAll() async {
    _goals.clear();
    try {
      await _repository.deleteAll();
      _hasStorageError = false;
    } catch (_) {
      _hasStorageError = true;
    }
    notifyListeners();
  }

  int _indexOf(String id) => _goals.indexWhere((goal) => goal.id == id);

  Future<void> _changed() async {
    notifyListeners();
    try {
      await _repository.saveAll(_goals);
      _hasStorageError = false;
    } catch (_) {
      _hasStorageError = true;
      notifyListeners();
    }
  }
}
