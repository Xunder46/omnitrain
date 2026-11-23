/// The choice between today's planned workouts (plan 313; the Apple
/// `WatchPlannedPickerView`): their names and nothing else, in the order
/// [WatchSessionStartPaths.startablePlannedSessions] already sorted them.
///
/// Pushed as a route that returns the picked plan; backing out returns null and
/// starts nothing. Under 260 dp the list keeps the Start screen's room above
/// the first row and below the last for the round bezel, at the compact row
/// height (plan 296, plan 312b).
library;

import 'package:flutter/material.dart';

import '../widgets/watch_controls.dart';
import 'watch_planned_catalog.dart';
import 'watch_start_screen.dart';

class WatchPlannedPickerScreen extends StatelessWidget {
  const WatchPlannedPickerScreen({super.key, required this.plans});

  /// Today's startable plans, already in the order to show.
  final List<WatchPlannedSession> plans;

  /// The screen's title (the Apple `plannedPickerTitle`).
  static const String title = 'Planned workouts';

  @override
  Widget build(BuildContext context) {
    final compact = WatchLayout.isCompact(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: WatchStartScreen.surfaceInset,
            vertical: WatchStartScreen.surfaceInsetCompact,
          ),
          child: ListView.separated(
            padding: EdgeInsets.symmetric(
              vertical: compact ? WatchStartScreen.compactEdgeInset : 0,
            ),
            itemCount: plans.length + 1,
            separatorBuilder: (context, index) =>
                const SizedBox(height: WatchStartScreen.rowGap),
            itemBuilder: (context, index) {
              if (index == 0) {
                return Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleSmall,
                    textAlign: TextAlign.center,
                  ),
                );
              }
              final plan = plans[index - 1];
              return WatchUtilityButton(
                label: plan.name,
                compact: compact,
                onPressed: () => Navigator.of(context).pop(plan),
              );
            },
          ),
        ),
      ),
    );
  }
}
