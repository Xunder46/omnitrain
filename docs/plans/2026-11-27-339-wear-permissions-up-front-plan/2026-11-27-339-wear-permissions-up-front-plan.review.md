# Review: plan 339

Verdict: APPROVE

Counts: blocker 0 · major 0 · minor 4 · tests: not run — the brief forbids running any test and states the targeted and full suites pass and the lead's 23-mutant pass was killed (S-33913, S-33914 added)

Diff vs Predicted Files: conforms with notes — `lib/watch/sensors/watch_sensor_recording.dart` and the two adapted test files are not in P1's literal file list, but S-33907/S-33911 and the Fixtures row name the recorder and the existing rigs; `test/day_key_repair_test.dart` is the owner's (ignored per brief). Nothing else outside scope. "The preferences store" of P1 was dropped by D-33905; no store change is correct.

## Answers to the brief's questions

1. `_boot`/`_askHealthAccess` (`lib/watch/app/wear_app.dart:333`, `:358`). Nothing is blocked: `unawaited(_askHealthAccess())` runs after the `finally` that sets `_ready` (the first frame is already scheduled) and is not awaited before `await widget.transport.start()` — the transport starts while the question is open. It cannot run twice: `_boot`'s only caller is `initState` (`wear_app.dart:264`), and `_askedHealthAccess` is set synchronously before any await, including on the skip path. Skipping a restored ACTIVE session is right: the `finally`'s `_syncTicker` → `_syncSensors` starts that session's sensors, whose `_startHeartRate`/`_startActiveEnergy` put both questions (`heartCalls == 1`, asserted by S-33908); restored sessions are only active/completed/abandoned, so a non-active restore still asks. A session starting while the system prompt is open: the native half merges waiting callers (brief's established fact), both Dart callers then write the same merged answer into `_heartRateAccess`, and the `_heartRateRefused`/`_energyRefused` latches take the same value from both — no split-brain state. `setState` after the answer is guarded by `mounted`.
2. No overwrite found. The launch question runs once, at boot, before any session this process has; a session's own `start` resets `_heartRateAccess = null` and re-sets it from the channel or the latch (`watch_sensor_recording.dart:267`, `:338`), and the only readers are the summary's `heartRateOff` (`wear_app.dart:171`) and the Start line — both want exactly "was heart rate refused". Stale after a settings grant without a restart: the user keeps seeing the Health line and, worse, any workout begun in that run gets no platform workout and no heart rate, because `WearPlatformWorkoutStore.begin` reads denied from the latch and returns. This is the documented D-33905 trade-off (the latch doc comment and check 57 both say a reopen finds the grant), so acceptable — but note the line offers no "restart the app" hint and the Apple wrist needs none, since HealthKit is read live.
3. No dependents on a repeated heart-rate question in one run: `sessionChanged` is location-only (`watch_sensor_recording.dart:291`); `begin` reads the permission to decide, and the latch only spares it a second prompt; the recorder's `_startHeartRate` asks per session start and the latch makes a refused run silent. "Denied" for a held permission happens only within a run where the user answered denied and then flipped the setting (D-33905's accepted case); a real refused answer is the only thing that sets the latch, `unavailable` (missing plugin, no hardware) is never remembered, and `granted` is never cached — so no false denial beyond the accepted one.
4. The line is its own list item in both layouts, after the status, problem and entries-waiting lines: last item of the roomy list (`watch_start_screen.dart:266-275`) and of the compact list (`:363-366`), where only the `SearchOnPhoneHint` can follow it. Key `wear-start-health-access` is unique and set in both. No slot competition — every line is a separate item in a scrollable list, so 192 dp reaches it by scrolling (S-33912 scrolls it into view at 192×192; compact is `height < 260`, `watch_controls.dart:19`). Wording: on Wear OS the body-sensors/activity permissions are toggled in the watch's system settings, not "the phone's Health settings" — the sentence names a place that does not exist on the device where the prompt appeared. Check 57 already reserves this for the owner ("which the owner may want to change for a watch"); finding 2 below.
5. All 14 scenarios have tests and every test name quoted in the five docs exists verbatim in `test/wear_permissions_up_front_test.dart`. S-33902's ordering guard is real: the `atLaunch` snapshot plus `[...atLaunch, 'notification']` fails without the change (the heart/activity prompts would first appear at begin). S-33910's source scans pin exactly the wiring the plan asks for. The two adapted tests are right: S-29701 builds one source per answer because a denied answer now latches; the three shell ask counts 1 → 2 count `heartRatePermission` calls and the extra one is the launch's. No live doc sentence still says begin asks heart rate or activity first (sweep hits only `docs/plans/` history and the Apple-side sentence at `docs/state_management/watch_sensors.md` ~109, which is the watch target's own behaviour and stays).

## Findings

1. [Minor] `docs/wear_os_app_start.md:201` — "the Start screen ends its list with [the Health line] … in both layouts" is exact for the roomy list but not for the compact list when the phone is reachable: `SearchOnPhoneHint` follows inside the same list (`watch_start_screen.dart:366`). Fix: "…after the status, problem and entries-waiting lines, with only the Search-on-phone hint after it in the compact layout". Guard: none needed (doc precision; S-33912 asserts reachability, not lastness).
2. [Minor] `lib/watch/sensors/watch_sensor_notice_copy.dart:16` — the pinned sentence points a Wear user at "the phone's Health settings", a place that does not exist on the device showing the prompt (BODY_SENSORS/ACTIVITY_RECOGNITION are re-enabled in the watch's system settings). Deliberate per D-33902 and flagged for the owner in check 57, so no surprise; fix is an owner wording decision, then the const and the S-33905 pin change together. Guard: S-33905.
3. [Minor] `docs/plans/2026-11-27-339-wear-permissions-up-front-plan/2026-11-27-339-wear-permissions-up-front-plan.md:45` — S-33903's expectation still says "after a restart the line still shows (the preference)", but D-33905 removed the stored preference; the test correctly asserts a fresh launch asking again with a new source. Fix: drop "(the preference)" from the plan row. Guard: the S-33903 test itself.
4. [Minor] `test/wear_permissions_up_front_test.dart:4-19`, `docs/wear_os_app_verification.md:95`, plan Docs delta row — the ID enumeration stops at S-33912 while the file ships S-33913 and S-33914 (added by the lead's mutation pass); the evidence file already says S-33901..S-33914. A reader checking the range finds the two late-answer tests unlisted. Fix: change the two ranges (and the test header's list) to S-33901..S-33914. Guard: none needed (comment/range accuracy).

## Assumption Log rulings

- A-1 (Android may ask while an Activity is in front; only when changes) — ratified; matches the unchanged Kotlin's ask-whenever-not-held behaviour.
- A-2 (count drops to two before the first workout, plus location and, by default, notifications) — ratified; S-33901 and S-33902 assert exactly this.
- A-3 (S-33901..S-33906 and D-33901..D-33904 were unused) — ratified (historical grep claim; nothing in the diff contradicts it).

## Scenario coverage

S-33901 → `wear_permissions_up_front_test.dart` · `S-33901 a first launch asks heart rate then activity`
S-33902 → same file · `S-33902 begin asks only notifications after both were granted`
S-33903 → same file · `S-33903 a heart-rate refusal shows the line, launch after launch`
S-33904 → same file · `S-33904 heart rate granted: no Health line`
S-33905 → same file · `S-33905 the Start screen sentence is the pinned copy` and `the pinned sentence is on screen exactly once`
S-33906 → same file · `S-33906 an activity-only refusal skips the calories, not the beat`
S-33907 → same file · `S-33907 the real source remembers a refusal and not an unavailable`
S-33908 → same file · `S-33908 a launch restoring an active session asks nothing of its own`
S-33909 → same file · `a heart-rate question that never answers leaves the launch standing` and `a source that throws leaves the launch standing`
S-33910 → same file · `S-33910 the launch wiring asks the questions before the transport starts`
S-33911 → same file · `S-33911 the recorder keeps the heart-rate answer and still asks activity`
S-33912 → same file · `S-33912 the Health line is reachable in both layouts`
S-33913 → same file · `S-33913 a late refusal draws the Health line by itself`
S-33914 → same file · `S-33914 an up-front question that throws leaves the app standing`

None missing. S-33904 passes before and after by design (the plan says so in its own row); it can fail if a grant ever showed the line.

## Docs delta

`docs/wear_os_app_calories.md` MODIFIED -> applied
`docs/wear_os_app_sensors.md` ADDED (## Health access is asked when the app opens (plan 339)) -> applied
`docs/wear_os_app_start.md` ADDED (## The Health line (plan 339)) -> applied
`docs/wear_os_app_verification.md` ADDED (bullet for the new test file) -> applied
`docs/wear_os_app_parity_checks.md` ADDED (check 57) -> applied

No doc edit outside the table: the diff touches only these five docs plus the plan and evidence files (plan artifacts).
