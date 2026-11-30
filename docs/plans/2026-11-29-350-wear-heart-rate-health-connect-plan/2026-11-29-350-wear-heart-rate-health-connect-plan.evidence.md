# Plan 350 evidence

Built and verified 2026-11-29 (base `fe9fdf6f`); the lead appends counts and
mutants below.

## What was built (the lead's facts)

1. **What the user sees** (Android, "Write workouts to Health" on): after a
   Wear run the heart-rate line is written to Health Connect for the
   workout's span; one more permission sheet ("heart rate" write) after the
   workout and route ones; declining it keeps everything else and writes no
   line; someone who already had the toggle on must switch it off and on
   once; iPhone unchanged (the Apple watch saves its own heart rate).
   Nothing is drawn in OmniTrain.
2. **Gateway** (`lib/core/services/health_platform_gateway_io.dart`,
   `HealthHeartRateSink` in `health_platform_service.dart`): `writeHeartRate`
   writes one Health Connect record per reading, sequentially (the plugin
   makes one record with one sample per call), value rounded to a whole bpm,
   each record spans one second from its reading, with the deterministic id
   `omnitrain-hr-<sessionId>-<index>` and version 1 so a repeated write
   updates in place; the first failure stops the rest; fewer than 2 points
   and iOS write nothing; `deleteHeartRate(start, end)` deletes this app's
   heart-rate records of the span. Permission: a third Android-only request
   for `HEART_RATE` write after the route one, never deciding the toggle;
   manifest `WRITE_HEART_RATE`. Held by
   `test/wear_heart_rate_health_gateway_test.dart` (`S-35001 writeHeartRate
   over the channel mock`, `S-35002 deleteHeartRate over the channel mock`,
   `S-35003 requestWritePermission asks the heart rate third`).
3. **Service** (`lib/core/services/health_sync_service.dart`):
   `onSessionCompleted` writes a stored series after the workout (and the
   route); `onHeartRateAttached(session)` writes one that arrives later when
   the ledger names the session as written by this phone, once, never two at
   the same time; points outside the session's window are dropped and fewer
   than 2 left writes nothing; after a successful write the stored copy is
   deleted (a failed write keeps it); `onSessionDeleted` also deletes the
   heart-rate records of the span; a rewrite of the workout (the end moved,
   energy arrived) does not write the series again, since the copy is gone
   and the records stay. Inbox
   (`lib/state/watch/watch_session_inbox.dart`):
   `if (pass.heartRateAttached)` runs
   `unawaited(_sendHeartRateToHealth(sessionId))` after the route block, so
   up to 360 plugin calls never hold the pass. Held by
   `test/wear_heart_rate_health_sync_test.dart` and
   `test/wear_heart_rate_health_inbox_test.dart` (`S-35004`..`S-35007`).
4. **Adapted on purpose**: the two request-count assertions,
   `test/wear_health_write_test.dart` (`Android asks the workout and its
   calories with one access each, then the route`) and
   `test/health_effort_native_test.dart` (`Android (not iOS) never calls the
   effort channel`), plus the route gateway test's count in
   `test/wear_route_health_gateway_test.dart`.
5. **Not proven**: Health Connect accepting 360 one-second records, the
   speed of 360 sequential plugin calls, the heart-rate chart in an app that
   reads it, and the manifest in a build (no Android SDK here): owner check
   49. The Kotlin is unchanged.

## Lead's counts and mutants

(appended by the lead)

## Observed output (lead, 2026-11-29, base `fe9fdf6f`)

- Gateway, service, inbox and neighbouring Health tests: `+102` on the eight touched files; the three request-count assertions adapted on purpose (2 to 3 asks).
- New files: `test/wear_heart_rate_health_gateway_test.dart` (S-35001..S-35003), `test/wear_heart_rate_health_sync_test.dart` (15 tests: S-35004, S-35005, S-35007 and the review's delete-during-write case), `test/wear_heart_rate_health_inbox_test.dart` (S-35006).
- Mutation pass: 24 one-line mutants over the gateway, the manifest line, the service and the inbox: 21 killed at once, one equivalent (the already-attached early return, shadowed by the deleted stored copy), two killed after two tests were added (two back-to-back calls and the toggle turned off after the ledger names the session); the review's fix added two more, both killed.
- Full suite `+10632 ~4: All tests passed!`; `flutter analyze` 174 issues (baseline); docs contract tests to run before the commit. Manifest edit kept CRLF.
- Not seen: Health Connect accepting 360 one-second heart-rate records, the speed of 360 sequential plugin calls, the chart in an app that reads it (owner check 49), and the manifest in a build.
