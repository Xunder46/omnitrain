# Plan 357 evidence

Base commit `a951f940` (branch `claude_develop`). What was built and the check output the lead saw, phase by phase. The full `flutter test` suite, the mutation pass and the code review are not yet recorded; the lead adds them here.

## P1 — the transport carries and replaces `planned_down`

Built: `lib/core/platform/watch_transport.dart` — `_queueable` and `_replaceable` gained `'planned_down'`, and `_withdrawSuperseded` matches a `planned_down` on type alone (D-35701, D-35702); the wire format did not change.

Checks the lead saw:

- `flutter test test/watch_transport_test.dart`: 69 passed, 0 failed — including the new group `S-35705/35706/35710 the plans list over a link that queues` (S-35705, S-35706, S-35710).
- `flutter analyze` on the two changed files: 0 issues.

## P2 — the push class, with its tests

Built: `lib/state/watch/watch_planned_push.dart` (new) — `WatchPlannedPush` listens to the calendar and routine states through a `Listenable`, debounces 400 ms, rebuilds the `planned_down` frame with `WatchReferenceSync.buildPlannedDown`, and sends only when the plans list differs from the one last handed to the radio (D-35703..D-35707).

Checks the lead saw:

- `flutter analyze` on the new class: 0 issues.
- `flutter test test/watch_planned_push_test.dart` (separate run after the class existed): 16 passed, 0 failed — S-35701..S-35704, S-35707..S-35709 and S-35711.

## P3 — the wiring

Built: `lib/state/watch/watch_sync_wiring.dart` — `WatchSyncGraph` gains `plannedPush`, built in `createWatchSync` from the repository, the resolved transport, `clock`, `onFailure` and `diagnostics` (`plannedPush: plannedPush,`). `lib/main.dart` — `watchSync?.plannedPush.bind(Listenable.merge([calendarState, routineState]));`.

Checks the lead saw: `flutter analyze` on the two files — 0 issues.

## Watch behaviour

No watch code (Swift or Dart) was edited; both wrists already apply an unsolicited `planned_down` (D-35708). Owner checks 1–3 in the plan are not yet run.

## Lead verification (2026-12-02)

- Full suite: `flutter test` finished `+10786 ~2: All tests passed!` (about 5 min 52 s).
- `flutter analyze`: 173 issues, the same count as before the change (0 errors, all pre-existing info notices).
- Boundary grep (`hive_workout_repository` under lib/state, features, widgets, core): no matches.
- Mutation pass, 12 mutants, all killed: queueable and replaceable sets without `planned_down` (S-35705, S-35706/35710); the any-workout match removed (first survived, because a held copy with no session id equals the new one; S-35706 now holds a copy with a different session id and kills it); early return on a missing session id; list compare dropped (S-35703); undelivered remembered and queued not remembered (S-35707); no second pass (S-35704); debounce not restarted (S-35704); failure not reported (S-35709); bind line removed and routine state dropped from the bind (S-35711 and S-35702).
- Docs: `plan-lint after` clean (11 scenarios, 4 docs-delta rows). Old markers were moved to text that is gone after the edit (the original markers were substrings of the new text).
- Not done by the lead: a Wear OS or Apple Watch device run (owner checks 1-3).
