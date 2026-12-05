# Evidence — plan 316 (the Wear rest screen says what you just did and what comes next)

What changed: the pure rule `lib/watch/logging/watch_rest_labels.dart`
(`deriveRestLabels`, `WatchRestLabels`, `WatchRestLabelCopy`, words verbatim
from the Apple wrist), the shared kind resolver `WatchEffortKind.ofSlot` that
both the labels and `WatchLoggingState.effortKind` call, the state's derived
`restLabels` and `leaveRest` (the session moves first, the rest ends after),
the rest screen's two lines with the scaled clock block, and `wear_app.dart`
passing the menu's jump to the screen's Next.

The lead's observed verification: `flutter analyze` 174 issues, 0 errors;
`test/wear_rest_labels_test.dart` 29 tests green (Mock and Hive);
`test/wear_rest_labels_screen_test.dart` 10 tests green; the 8 reader files
`test/watch_rest_surface_test.dart`, `test/watch_logging_surfaces_test.dart`,
`test/wear_calories_test.dart`, `test/wear_pager_screen_test.dart`,
`test/wear_phone_settings_test.dart`, `test/wear_personal_record_banner_test.dart`,
`test/wear_logging_layout_test.dart`, `test/wear_menu_screen_test.dart` green,
two text finders changed to the new `now` line.

Deviations from the plan: the clock block scales down at 192x110 (a calories
test showed a 12 px overflow) and the compact Next button shrink-wraps like
`Log`.

Mutation pass: 34 mutants, 7 judged equivalent — an `isDone` arm that cannot
change a name-only line, a plan floor of 0 that reads as absent anyway, the
`max` floor that cannot be reached, a modulo-equivalent wrap,
`_slotPlansEfforts` which the pure rule already makes redundant, the
no-session name, and the default `advance`'s unobserved return value; all the
others killed after one tests-only round.

Not built (plans 318 and 319): the logging header's `Set k of N` and
plan-first starting values, the sensor notices. Not provable without
hardware: owner check 34 needs a real watch.
