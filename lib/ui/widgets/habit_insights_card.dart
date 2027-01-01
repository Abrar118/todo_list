import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_colors.dart';
import '../../core/app_tokens.dart';
import '../../core/formats.dart';
import '../../domain/logic/habit_insights.dart';
import '../../domain/models/date_only.dart';
import '../../domain/models/habit.dart';
import '../../state/habit_controller.dart';

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// The last 30 days of a daily habit: how often it happened, where it slips
/// and why. A missed day can be tapped to say what got in the way.
class HabitInsightsCard extends StatelessWidget {
  final Habit habit;
  final Color color;
  final DateOnly today;

  const HabitInsightsCard({
    super.key,
    required this.habit,
    required this.color,
    required this.today,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final insights = HabitInsights.of(habit, today);
    final days = insights.days;
    if (days.isEmpty) return const SizedBox.shrink();
    final last = days.last;
    final askAbout =
        !habit.isCompletedOn(last) && habit.missReasons[last] == null
        ? last
        : null;
    final muted = TextStyle(
      color: colors.textSecondary,
      fontSize: AppTypography.footnote,
    );

    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: ShapeDecoration(
        color: colors.card,
        shape: AppRadii.mediumShape,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Done ${insights.done} of the last ${days.length} days',
            style: const TextStyle(
              fontSize: AppTypography.callout,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          GridView.count(
            crossAxisCount: 7,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            children: [
              for (final date in days)
                _Day(
                  date: date,
                  done: habit.isCompletedOn(date),
                  explained: habit.missReasons.containsKey(date),
                  color: color,
                  onTap: habit.isCompletedOn(date)
                      ? null
                      : () => _askReason(context, habit, date),
                ),
            ],
          ),
          if (insights.weakestWeekday case final weekday?) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              'Weakest day: ${_weekdays[weekday - 1]}, missed '
              '${insights.weakestMissed} of ${insights.weakestTotal}',
              style: muted,
            ),
          ],
          if (insights.topReason case final reason?) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Top reason: $reason (${insights.topReasonCount})',
              style: muted,
            ),
          ],
          if (askAbout != null)
            TextButton(
              onPressed: () => _askReason(context, habit, askAbout),
              child: Text(
                '${Formats.relativeDate(askAbout)} was missed. Add why',
              ),
            ),
        ],
      ),
    );
  }
}

class _Day extends StatelessWidget {
  final DateOnly date;
  final bool done;
  final bool explained;
  final Color color;
  final VoidCallback? onTap;

  const _Day({
    required this.date,
    required this.done,
    required this.explained,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: onTap != null,
      label:
          '${Formats.relativeDate(date)}, ${done
              ? 'done'
              : explained
              ? 'missed, reason saved'
              : 'missed'}',
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        child: Center(
          child: Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: done ? color : colors.pressed,
              border: explained && !done
                  ? Border.all(color: colors.textSecondary, width: 1.5)
                  : null,
            ),
            child: done
                ? Icon(Icons.check_rounded, size: 16, color: colors.onAccent)
                : Text(
                    '${date.day}',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: AppTypography.caption,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

Future<void> _askReason(
  BuildContext context,
  Habit habit,
  DateOnly date,
) async {
  final controller = context.read<HabitController>();
  final reason = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) =>
        _ReasonSheet(date: date, initial: habit.missReasons[date] ?? ''),
  );
  if (reason != null) await controller.setMissReason(habit.id, date, reason);
}

class _ReasonSheet extends StatefulWidget {
  final DateOnly date;
  final String initial;

  const _ReasonSheet({required this.date, required this.initial});

  @override
  State<_ReasonSheet> createState() => _ReasonSheetState();
}

class _ReasonSheetState extends State<_ReasonSheet> {
  static const _quick = ['No time', 'Forgot', 'Low energy'];

  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'What got in the way? (${Formats.relativeDate(widget.date)})',
            style: const TextStyle(
              fontSize: AppTypography.callout,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.sm,
            children: [
              for (final reason in _quick)
                ActionChip(
                  label: Text(reason),
                  onPressed: () => Navigator.pop(context, reason),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _text,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            maxLength: 60,
            decoration: const InputDecoration(
              labelText: 'Or in your words',
              counterText: '',
            ),
            onSubmitted: (value) => Navigator.pop(context, value),
          ),
          const SizedBox(height: AppSpacing.md),
          FilledButton(
            onPressed: () => Navigator.pop(context, _text.text),
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}
