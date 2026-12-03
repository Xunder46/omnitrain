# Plan 355: a stale heart rate shows "--" on both watches

Status: seeded 2026-12-02 by the lead. Base commit `a68424bf` (branch `claude_develop`).
Scope of THIS plan: the live heart-rate number only. The effort-rating screen that closed after End is
plan 356, held until the owner answers two questions (see Assumption Log A-2).

## Goal and acceptance

The owner walked with the Apple Watch and the heart rate sat on one number for a long time. Nothing in
either watch app ever marks a beat as old: the logging header prints the newest stored beat forever.

After this plan, on the Apple Watch and on Wear OS, the live heart rate on the logging screen reads
`--` (so the header line reads `-- bpm`) once the newest stored beat is more than 15 seconds old, and
reads the number again as soon as a new beat arrives. A session that never stored a beat shows no heart
rate at all, as today (permission refused, no sensor). Nothing else changes: the stored beats, the
summary average, the wire series and the Health write still use every beat.

Acceptance:
1. Swift: S-35501..S-35505 pass in `swift test --filter WatchSessionEngineTests` (whole target, because the
   append-only source guard only runs there).
2. Dart: S-35506..S-35510 pass under `flutter test`.
3. Every existing test that advanced the clock past 15 s and still expected the old number is updated to
   store a fresh beat first (its intent kept), listed in the evidence file.
4. `flutter analyze` issue count not above the baseline; the invariant grep is empty.

## Decision Ledger

| ID | Decision | Why / code |
|---|---|---|
| D-35501 | Stale after strictly more than 15 s (`WatchSensorReadings.heartRateFreshSeconds = 15`); exactly 15 s is still fresh. Lead's default; the owner can change the number. | Apple Watch measures about every 5 s while a workout runs, so 15 s is three missed beats; Health Services on Wear OS delivers about 1 per second. |
| D-35502 | Age is measured from the instant the recorder STORED the beat (`WatchSensorSampleRecord.recordedAt`, stamped `clock()` at `WatchSensorRecording.swift:285`, Dart `watch_sensor_recording.dart:460`), against the logging state's own `clock`. No new timer: the logging screen already rebuilds every second (`WatchLoggingModel.swift:87-90`, `watch_logging_screen.dart:215`) and `sensorLabels` is a computed property, so the label flips to `--` on the next tick with no new reading. | Scout sheet `scout-hr.md` Q1/Q2. |
| D-35503 | `WatchSensorReadings` gains `heartRateAt: Date?` / `DateTime?` (default nil), filled by `WatchSensorRecorder.readings` from the newest beat's `recordedAt`. A readings value with a beat but no `heartRateAt` (hand-built in tests) counts as fresh. A beat stamped in the future (clock moved back) counts as fresh. | Keeps every existing call site and test fixture compiling. |
| D-35504 | The label decision lives in `WatchLoggingState.sensorLabels` (Swift and Dart), in one new private helper per language (`heartRateText(for:)` / `_heartRateTextFor`). `WatchLoggingModel.sensorLine` and `watch_logging_screen.dart _sensorLine` are NOT changed: they print `"\(beats) bpm"`, so the stale line is `-- bpm`. | Scout sheet Q3: display-only readers are exactly these two. |
| D-35505 | `--` when the beat is stale; `nil` (nothing shown) when no beat was ever stored. A stale beat never falls back to nil. | Owner asked to SEE that the reading stopped, not to lose the field. |
| D-35506 | Not changed: Wear OS `onAvailabilityChanged` stays empty, the Apple 3 s pull stays. The age rule covers both (acquiring, off-wrist and a walking-arm gap all end in "no new beat"). | Scout sheet Q4: no availability event reaches Dart; adding one is a wire/channel change for no extra user-visible result. |
| D-35507 | Spoken text: no change in this plan. The header's accessibility value reads the same line, so VoiceOver reads `-- bpm`. | Lead decision; small and visible; the owner can ask for "heart rate unavailable". |

## Scenarios

Swift (`WatchSessionEngineTests`, new file `WatchHeartRateStaleTests.swift`, harness clock `harness.clock`):

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-35501 | running engine, recorder with `clock: harness.clock.call`, `source.beat(143)`, `eventually { recorder.readings.heartRate == 143 }`, state built with the same clock, `harness.clock.advance(15)` | `state.sensorLabels.heartRate == "143"` | guards the boundary: a `>=` mutant turns it red; without the change it is green, so it is the boundary guard, not the fix guard |
| S-35502 | same, `advance(16)` | `state.sensorLabels.heartRate == "--"` and `model.statusLine` contains `"-- bpm"` | the label stays "143" forever today |
| S-35503 | after S-35502's state, `source.beat(151)`, `eventually { recorder.readings.heartRate == 151 }` | label `"151"` | proves a new beat clears the stale mark; today it is green only because nothing is ever stale, the mutant "stale latches" turns it red |
| S-35504 | recorder started, no `source.beat`, `advance(60)` | `sensorLabels.heartRate == nil` and `statusLine` has no `bpm` | guards D-35505: a mutant that returns `--` for "no beat" turns it red |
| S-35505 | recorder as S-35501, note `let stored = harness.clock.call()` just before `source.beat(143)`, then `advance(16)` | `recorder.readings.heartRateAt == stored` (the store instant, not the read instant) | `heartRateAt` does not exist today (compile failure) |

Dart (`test/watch_heart_rate_stale_test.dart`, fake clock as `watch_sensor_recording_test.dart` does):

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-35506 | recorder + `WatchLoggingState` with one injected clock, beat 143 stored, `advance 15 s` | `sensorLabels.heartRate == '143'` | boundary guard, as S-35501 |
| S-35507 | same, `advance 16 s` | `sensorLabels.heartRate == '--'` and `heartRateLabel == '--'` | the label stays '143' forever today |
| S-35508 | after S-35507, a new beat 151 | `'151'` | new beat clears the stale mark |
| S-35509 | no beat, `advance 60 s` | `sensorLabels.heartRate == null` | guards D-35505 |
| S-35510 | the screen: pump `WatchLoggingScreen` (helper block of `test/wear_sensors_shell_test.dart:173`), beat 143, advance the fake clock 16 s and `pump(Duration(seconds: 1))` | the header text contains `-- bpm` and not `143 bpm` | the screen prints '143 bpm' forever today; proves the 1 s tick redraws without a new beat |

Added after the lead's mutation pass (both `abs(...)` mutants of the age survived the first ten):

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-35511 | Swift bench of S-35501, beat 143 stored, `harness.clock.advance(-20)` | `sensorLabels.heartRate == "143"` | the `abs()` mutant reads the 20 s negative age as old and prints `--` |
| S-35512 | Dart state of S-35506, beat 143, `clock.advance(const Duration(seconds: -20))` | `sensorLabels.heartRate == '143'` | same `.abs()` mutant in Dart |

Existing tests that pin the old premise (a beat shown after a long clock advance): `WatchLoggingStatusTests.swift:285-300`
(advances 120 s, expects "143" and a status line containing `"143 bpm · "`), and any hit of
`grep -rn "advance(" watch/watchos/Tests | grep -n` near a `heartRate`/`bpm` assertion; Dart
`test/watch_sensor_recording_test.dart:319`, `test/wear_sensors_shell_test.dart:173`. The builder re-reads
each, and where the clock moves more than 15 s before the beat assertion it stores a fresh beat first.

## Input-reality checklist (crew-rules)

- Writers and units: beats are bpm doubles stored by the recorder; time is the wrist clock when stored. A
  beat the Apple feed pulls after the wrist comes back up is stamped when stored, not when sampled, so an old
  HealthKit beat can read as fresh for up to 15 s (known limit, no worse than today; recorded in A-1).
- Lifecycle: no beat since start shows nothing; after End the header is gone; a new session starts empty.
- Settings changing while open: none read.
- Time edges: exactly 15 s fresh; clock moved back (negative age) fresh; the app suspended with the wrist
  down shows `--` on the first tick after wake until a beat arrives, which is true.
- Load cost: one date subtraction per 1 s tick, on a value already resolved once per rebuild.
- Wording: `--` and `-- bpm`.
- Slot competition: none; the label is one field of the existing status line.
- Waiting readers: none; nothing sends or waits on this value.

## Phases

| Phase | Owner agent | Write scope | Parallel | Items |
|---|---|---|---|---|
| P1 Swift | crew-builder-watch | `watch/watchos/Sources/WatchSessionEngine/WatchSensorRecording.swift`, `.../WatchLoggingState.swift`, `watch/watchos/Tests/WatchSessionEngineTests/WatchHeartRateStaleTests.swift`, `.../WatchLoggingStatusTests.swift`, `.../WatchSensorCoordinatorTests.swift` and any other Swift test the whole-target run shows red | with P2 (disjoint) | 1 `heartRateFreshSeconds` + `heartRateAt`; 2 recorder fills it; 3 `heartRateText(for:)` in `sensorLabels`; 4 new tests; 5 fix premise tests; 6 `swift test --filter WatchSessionEngineTests` |
| P2 Dart | crew-builder-watch | `lib/watch/sensors/watch_sensor_recording.dart`, `lib/watch/logging/watch_logging_state.dart`, `test/watch_heart_rate_stale_test.dart`, `test/watch_sensor_recording_test.dart`, `test/wear_sensors_shell_test.dart` and any other Dart test the touched-file run shows red | with P1 | same items for Dart; no full suite |
| P3 Docs | crew-docs-keeper | `docs/state_management/watch_sensors.md`, `docs/wear_os_app_sensors.md`, `docs/watch-app-qa-wrist-logging.md`, the plan evidence | after P1+P2 | the Docs delta rows |

The lead then runs: `flutter analyze`, full `flutter test` (900 s), `swift test` whole package, the invariant
grep, an isolated-copy mutation pass (boundary `>` to `>=`, remove the `--` branch, latch, wrong default for
a missing `heartRateAt`), and `plan-lint after`. No prover run: the seeds carry exact code and the lead's
mutation pass replaces it.

## Exact code

Swift, `WatchSensorRecording.swift`, struct `WatchSensorReadings` (currently `heartRate`, `distanceMeters`,
`activeEnergyKcal`): add after `heartRate`:

```swift
    /// A beat older than this many seconds is shown as "--" (plan 355 D-35501).
    public static let heartRateFreshSeconds: TimeInterval = 15

    /// When the newest beat was stored, or nil when none has been or the
    /// readings were built without one.
    public let heartRateAt: Date?
```

and the init gains `heartRateAt: Date? = nil` right after `heartRate: Double? = nil`, assigned
`self.heartRateAt = heartRateAt`. In `WatchSensorRecorder.readings` (`:162-170`):

```swift
            heartRate: newest[WatchSensorKind.heartRate]?.value,
            heartRateAt: newest[WatchSensorKind.heartRate]?.recordedAt,
```

`WatchLoggingState.swift` (`:417-425`): replace the `heartRate:` argument with `heartRate: heartRateText(for: readings),` and add below `sensorLabels`:

```swift
    /// The beat as the wrist prints it: "--" once it is older than
    /// `WatchSensorReadings.heartRateFreshSeconds`, nil when none was stored
    /// (plan 355 D-35501, D-35505). Hand-built readings without a stamp, and a
    /// stamp in the future, count as fresh.
    private func heartRateText(for readings: WatchSensorReadings) -> String? {
        guard let beats = readings.heartRate else { return nil }
        if let stored = readings.heartRateAt,
           clock().timeIntervalSince(stored) > WatchSensorReadings.heartRateFreshSeconds {
            return "--"
        }
        return String(Int(beats.rounded()))
    }
```

(The module's append-only guard bans new function names that start with or are the verbs update, delete, remove, replace, edit, overwrite, write, clear, purge, wipe, reset, drop, truncate, erase, forget, modify, mutate, destroy, set: `heartRateText` is fine. `WatchLoggingState` already has `private let clock` at `:223`.)

Dart, `lib/watch/sensors/watch_sensor_recording.dart` class `WatchSensorReadings`: constructor gains `this.heartRateAt,`
after `this.heartRate,`; add

```dart
  /// A beat older than this is shown as `--` (plan 355 D-35501).
  static const Duration heartRateFresh = Duration(seconds: 15);

  /// When the newest beat was stored, or null when none has been or the
  /// readings were built without one.
  final DateTime? heartRateAt;
```

and in `WatchSensorRecorder.readings` (`:237-244`): `heartRateAt: newest[WatchSensorKind.heartRate]?.recordedAt,`
(check the field name in `lib/watch/session/watch_records.dart:587-604` before writing it).
`lib/watch/logging/watch_logging_state.dart` (`:601-609`): `heartRate: _heartRateTextFor(readings),` and

```dart
  /// The beat as the wrist prints it: `--` once it is older than
  /// [WatchSensorReadings.heartRateFresh], null when none was stored (plan 355).
  String? _heartRateTextFor(WatchSensorReadings readings) {
    final beats = readings.heartRate;
    if (beats == null) return null;
    final stored = readings.heartRateAt;
    if (stored != null &&
        _clock().difference(stored) > WatchSensorReadings.heartRateFresh) {
      return '--';
    }
    return beats.round().toString();
  }
```

## Docs delta

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/state_management/watch_sensors.md` | MODIFIED | the exercise screen's live heart-rate line reads the newest | a beat older than 15 s shows as -- | D-35501 |
| `docs/wear_os_app_sensors.md` | ADDED | - | a beat older than 15 s shows as -- | D-35501 |
| `docs/watch-app-qa-wrist-logging.md` | ADDED | - | 54. **A stale heart rate shows | S-35502 |

Stale-term sweep: `grep -rIn "newest beat\|live heart" docs | grep -v "docs/plans\|docs/history\|docs/releases"` returned only
`docs/state_management/watch_sensors.md:57` (the row above) and `docs/docs-audit-2026-07-26.md:262` (history-style audit, left alone).
QA step 54 (owner): walk or swing the arm with a workout running; when the number stops moving for about
15 s it turns to `--` and returns on the next beat; on both watches. Add it as the new last step of the
numbered list that ends at step 53 in `docs/watch-app-qa-wrist-logging.md`.

## Progress

- [x] Seed and scouts (scout sheets `.work/crew/2026-12-02-355/scout-hr.md`, `scout-rating.md`)
- [ ] P1 Swift, P2 Dart
- [ ] P3 Docs
- [ ] Lead verification, mutation pass, review

## Assumption Log

- A-1: the age is time since the beat was STORED. A beat HealthKit delivers late (pull on wrist raise) is stamped on arrival.
- A-2 (plan 356, not in this plan): the effort screen's closing is unproven. Code reading finds exactly two ways it can close within seconds of End: the phone's rating arriving as a snapshot (S-4310), or a tap on the small Skip. A watchOS return to the clock leaves the prompt stored, so reopening the app shows it again. Owner questions: was the phone unlocked and open, and what did the watch show after (watch face or the app's Start screen)?
- A-3: threshold 15 s is the lead's default (D-35501); the owner may change it.
