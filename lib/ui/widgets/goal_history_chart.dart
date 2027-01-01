import 'package:flutter/material.dart';

import '../../domain/models/date_only.dart';
import '../../domain/models/goal.dart';

/// Progress as it was actually recorded, as steps from left to right, against
/// a dashed even pace from the start to the target date.
class GoalHistoryPainter extends CustomPainter {
  final Goal goal;
  final DateOnly today;
  final Color color;
  final Color gridColor;

  /// The centre of the progress marker, punched through to the page.
  final Color holeColor;

  const GoalHistoryPainter({
    required this.goal,
    required this.today,
    required this.color,
    required this.gridColor,
    required this.holeColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 10.0;
    final width = size.width - inset * 2;
    final top = size.height * .12;
    final bottom = size.height * .9;

    var start = goal.createdOn;
    if (goal.history.isNotEmpty && goal.history.first.date.isBefore(start)) {
      start = goal.history.first.date;
    }
    final end = goal.targetDate.isAfter(today) ? goal.targetDate : today;
    final span = end.differenceInDays(start);

    double x(DateOnly date) =>
        inset +
        (span <= 0 ? width : width * date.differenceInDays(start) / span);
    double y(double progress) =>
        bottom - (bottom - top) * progress.clamp(0.0, 1.0);

    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var i = 0; i < 3; i++) {
      final line = top + (bottom - top) / 2 * i;
      canvas.drawLine(Offset(0, line), Offset(size.width, line), grid);
    }

    // The even pace that would land on the target date.
    final from = Offset(x(goal.createdOn), bottom);
    final to = Offset(x(goal.targetDate), top);
    const dashes = 24;
    for (var i = 0; i < dashes; i += 2) {
      canvas.drawLine(
        Offset.lerp(from, to, i / dashes)!,
        Offset.lerp(from, to, (i + 1) / dashes)!,
        Paint()
          ..color = color.withValues(alpha: .45)
          ..strokeWidth = 2,
      );
    }

    final now = Offset(x(today), y(goal.progress));
    if (goal.history.isNotEmpty) {
      final first = goal.history.first;
      final path = Path()..moveTo(x(first.date), y(first.progress));
      var level = y(first.progress);
      for (final point in goal.history.skip(1)) {
        path.lineTo(x(point.date), level);
        level = y(point.progress);
        path.lineTo(x(point.date), level);
      }
      path
        ..lineTo(now.dx, level)
        ..lineTo(now.dx, now.dy);
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas.drawCircle(now, 9, Paint()..color = color);
    canvas.drawCircle(now, 3.5, Paint()..color = holeColor);
  }

  @override
  bool shouldRepaint(GoalHistoryPainter old) =>
      old.goal != goal ||
      old.today != today ||
      old.color != color ||
      old.gridColor != gridColor ||
      old.holeColor != holeColor;
}
