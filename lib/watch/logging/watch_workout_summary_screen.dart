/// The Wear wrist's end-of-workout summary screen: the title, the rows the state
/// built, and Done.
///
/// Plan: `docs/plans/2026-11-22-292-wear-workout-summary-plan/2026-11-22-292-wear-workout-summary-plan.md`
/// (D-29204). The Dart counterpart of the Apple client's
/// `WatchWorkoutSummaryView`. Every decision behind what it shows is
/// `WatchWorkoutSummaryState`'s; this screen binds to the built summary and
/// nothing else. The body scrolls, so a short screen never overflows.
library;

import 'package:flutter/material.dart';

import '../../core/constants/omni_theme.dart';
import '../widgets/watch_controls.dart';
import 'watch_workout_summary.dart';

class WatchWorkoutSummaryScreen extends StatelessWidget {
  const WatchWorkoutSummaryScreen({
    super.key,
    required this.summary,
    required this.onDone,
    this.note,
  });

  final WatchWorkoutSummary summary;
  final VoidCallback onDone;

  /// The line under the rows that says why there is no heart rate, or null (plan
  /// 319, D-31907).
  final String? note;

  static const Key doneKey = Key('watch_workout_summary_done');
  static const Key noteKey = Key('watch_workout_summary_note');

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final styles = Theme.of(context).textTheme;
    final compact = WatchLayout.isCompact(context);
    final padding = WatchRoundInset.listPadding(
      context,
      base: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    );

    return Scaffold(
      backgroundColor: scheme.surface,
      body: SafeArea(
        child: ListView(
          padding: padding,
          children: [
            Semantics(
              header: true,
              child: Text(
                WatchWorkoutSummaryCopy.title,
                style: styles.titleMedium,
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 6),
            for (final row in summary.rows)
              Semantics(
                container: true,
                excludeSemantics: true,
                label: row.label,
                value: row.value,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        row.label,
                        style: styles.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        row.value,
                        style: styles.bodySmall?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (note != null) ...[
              const SizedBox(height: 4),
              Text(
                note!,
                key: noteKey,
                style: styles.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 6),
            // Inside the circle on a round watch (plan 353c).
            WatchRoundInset(
              alreadyInset: padding.left,
              child: FilledButton(
                key: doneKey,
                style: ButtonStyle(
                  shape: WidgetStateProperty.all(
                    RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        OmniTheme.buttonBorderRadius,
                      ),
                    ),
                  ),
                  minimumSize: WidgetStateProperty.all(
                    Size.fromHeight(
                      compact
                          ? WatchLayout.compactButtonHeight
                          : OmniTheme.buttonPrimaryHeight,
                    ),
                  ),
                  tapTargetSize: compact
                      ? MaterialTapTargetSize.shrinkWrap
                      : null,
                ),
                onPressed: onDone,
                child: const Text(WatchWorkoutSummaryCopy.done),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
