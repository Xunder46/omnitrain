# Review: plan 318 (the Wear logging header's "Set k of N" and plan-first starting values) · P1–P4 · 81b9a6aa..working tree

Verdict: APPROVE
Counts (the governor's run, per the brief — the brief says run no test): `flutter analyze` 174 issues, 0 errors (baseline 174); `test/wear_planned_set_values_test.dart` 34 tests green (Mock and Hive); `test/wear_set_caption_screen_test.dart` 12 tests green; the nine reader files green with no edit; mutation pass 20 mutants (13 on the state, 7 on the header), 1 equivalent (a non-object plan row the wire schema refuses), the rest killed after one tests-only addition each; `plan-lint after` clean. No individual RED AT verdicts were given to this review; the red-reason analysis in §4 is my own reading of each guard.
Diff vs Predicted Files: conforms — all 6 files are the plan's predicted set (2 production, 2 new test files, 2 docs); nothing outside scope.

## 1. Parity with the Apple rule — OK

`_plannedSets`/`_setsHeld`/`setCaption`/`_initialValue`'s `default:` arm against `WatchLoggingState.swift` 810-841, 975-1005, 355-371, rule for rule:

- **Effort-kind gate**: Apple's `effortKind == .set` over its resolver ≡ Dart's `effortKind != WatchEffortKind.set → null` over `WatchEffortKind.ofSlot` (resolver parity was plan 316's ruling; unchanged). A declared hold/timed/round slot keeps the key unread on both stacks. ✓ (S-31802 ×4 pin each foreign kind.)
- **Non-empty rule**: `!planned.isEmpty` ≡ `planned is! List || planned.isEmpty → null`. ✓ Note only: Apple's `as? [[String: Any]]` rejects the WHOLE plan when one row is not a map; Dart maps such a row to `{}` (reps → old chain, weight → 0). The lead's mutation pass judged that mutant equivalent — `envelope.schema.json` 192-194 pins rows as `type: object`, so a conforming phone cannot send it.
- **Held sets**: Apple counts `observations.filter kind == .set`; Dart counts `_observations` (current slot only) with `payload['kind'] == WatchObservationKind.set` ('set', `watch_records.dart:59`) — the phone's entries and the wrist's own unconfirmed ones alike. ✓ (wrist arm: S-31801's own `log()`; phone arm: the snapshot steps in S-31801 and S-31809.)
- **`max(planned, held+1)`**: `planned.length > next ? planned.length : next` ≡ `max(planned.count, setsHeld + 1)`; past the plan N reads k itself (`Set 4 of 4`, `Set 5 of 5`, S-31801; Apple's S-3627 twin). ✓
- **`held < planned.length` boundary**: inside the plan the row decides (S-31803/S-31804); at and past it the old chain stands (S-31805). ✓
- **Reps fallback**: Apple `if let reps = (row["reps"] as? NSNumber)?.doubleValue` else falls through to `lastLogged ?? target` ≡ Dart `if (reps is num) return reps.toDouble()` else falls out of the plan block to `_lastLogged ?? _targetFor` (S-31806, against a live twin, not a hardcoded default). A non-num `reps` is unreachable from a conforming phone (schema pins `integer ≥ 1`); the fall-through is the same defensive arm Apple has. ✓
- **Weight-zero rule**: Apple `(row["loadKg"] as? NSNumber)?.doubleValue ?? 0` ≡ Dart `load is num ? load.toDouble() : 0` — a row with no `loadKg` is a planned 0, never the last logged (S-31804 pins 0.0 against a last logged 42.5), and a Dart int (JSON `40`) doubles fine. ✓
- **Which keys the arm applies to**: Apple's plan arm handles `reps` and `weight` only (`default: break`); Dart's is reached only by `WatchMetricKey.reps`/`weight` — for a set effort `_metricKeys` is exactly `[reps, weight]` minus the weight row without the `load` capability (`EffortDefaults.getPrimaryMetrics('set')`), and `extraWeight` belongs to timed/drill kinds only, whose `_plannedSets` is null, so it falls to the untouched chain exactly as Apple's `default:` does. `_initialValue` is called only from `_field`, which only iterates `_metricKeys`. ✓
- **Caption words**: `Set \(k) of \(N)` verbatim; the Dart status-line separator is the file's own `'  ·  '` (D-31805 says so; Apple's model uses `" · "`) — deliberate, note only.

One user-visible parity difference, documented and out of scope: Apple's S-8104 plans `loadKg` on a bodyweight pushup and shows a Load row; Dart's `_capabilityFor(weight) = load` gives a bodyweight set no weight row at all (S-31813 pins it; D-31806/A-4, candidate plan 320). No new difference a user can see from this change.

## 2. Interplay with existing behaviour — OK

- **Dialled-per-slot (S-6410/S-6411 style)**: `_dialled[_dialledKey]` is keyed by `sessionExerciseId`; the plan-first value only fills the un-dialled `_dialled[key] ?? _initialValue` slot, and `log()` removes the dial for the logged slot only (`watch_logging_state.dart:841`). S-31807 (dial wins, then dies at the log) and S-31812 (Alpha's dial survives a Bravo round trip; Bravo reads its own plan) pin it; the S-6410..S-6415 reader file is green untouched. ✓
- **Apple S-8105's analogue**: with no plan (or past it) the next set still starts at the weight just logged — `_lastLogged ?? _targetFor` is the same chain, and S-31805 pins the carry-over past a plan (45.0 → set 4). With a plan, plan-first replaces the carry-over inside it, which is the owner's A-1 answer. ✓
- **Untouched `log()`**: `log()` reads `_valueOf` → `_field`'s `_dialled ?? _initialValue`, so an untouched set carries the planned `reps` and `loadKg` — stored entry and emitted `observations_up` both (S-31811 pins 8 / 40.0 on both paths). ✓
- **Zero planned load on the wire**: no path logs `loadKg: 0` — `_metricPayload`'s pre-existing `if (load != null && load != 0)` omits it (S-31813 pins the absent key for a bodyweight slot; a zero-valued row with a weight field hits the same omission, same unchanged line). A negative assist plan (schema-valid ≥ -200) flows: plan arm takes the num, display prints it signed, `_metricPayload` emits it with its sign, stepping clamps at the wire floor — no mishandling; untested, unclaimed (note only).
- **Absent weight row (bodyweight)**: the planned reps are still used and the logged set carries no `loadKg` (S-31813). ✓

## 3. Header layout — OK with one Minor

- The compact merged line gains the caption at the head of the pre-existing countdown+sensors join; the roomy arm swaps `sensors` for `status` (caption+readings) in the same `bodySmall` slot. Colours, styles and sizes all come from the theme; no raw piece, no hex, no new allowlist entry. ✓
- **192 dp worst realistic string** (`Set 10 of 12  ·  188 bpm  ·  12.3 km  ·  4:55 /km`, ~49 chars in `maxWidth` 144, `maxLines: 1`): the ellipsis cuts the tail, and the caption is the head, so the readings degrade first; the caption alone (~12 chars) fits 144 with room for triple digits. The 144 `compactSensorMaxWidth` and the single-line ellipsis are pre-existing (plan 301); the change only lengthens the string it constrains. The S-31808 rect assertions pin the tested string inside the view at all three sizes. ✓

1. [Minor] lib/watch/logging/watch_logging_screen.dart:243-247 — the new comment (and D-31805's rationale) claims "a set effort has no countdown, so the caption never meets one", but the round timer is global: `selectExercise` (`watch_session_engine.dart:422`) does not stop a running round countdown, so a set slot reached from a round slot can draw `Set 1 of 3  ·  0:58 left  ·  130 bpm`. The join stays coherent (caption first, readings last) and countdown-on-a-set-slot is pre-existing, but the claim is false and that three-part arm has no test. Fix: soften the comment/decision rationale, or pin the three-part join in the screen test. Guard: that test.

## 4. Tests — OK

- **S-31801's phone-entry arm**: the caption moves both from the wrist's own `log()` and from a phone `session_snapshot` carrying a set entry, each asserted. Both `_setsHeld` arms covered. ✓
- **S-31805's 45.0**: the test computes detents from the live `stepFor` (`(45.0 - 42.5) / step`, round) and asserts exactly 45.0 — `_quantize` kills float dust, so it passes for the right reason, not by luck of the default 2.5 kg step. ✓
- **S-31806's twin**: the default reps are read off a real planless twin session, not a constant, so an `EffortDefaults` drift fails the test. ✓
- **S-31809's snapshot**: both snapshots are asserted applied (`applied, isTrue`) with incremented revisions and the same session — the caption moves because the entries moved, not because a stale/foreign snapshot was refused. ✓
- **S-31810**: a genuinely NEW engine over the same store (Mock: the same store instance; Hive: the same box name), `restore()`, then caption + both values asserted; both groups run the whole file. ✓
- **S-31812**: per-slot plan and per-slot dial both asserted on the round trip. ✓
- **Screen sizes**: 800, 227 and 192 for the join/alone/hold arms, plus the round join and the no-line arms at 192 and 800 — 12 tests, matching the plan's S-31808. Rect assertions (inside the view, name above) would fail without the header change. ✓
- **Red-without-change**: the caption and value guards fail on values the old code cannot produce (last-logged 12 vs planned 6; target 10 vs planned 8; 42.5 vs 0.0; absent caption), not on restated constants; the screen guards fail on absent text.
- **Arms without a test**: the caption+countdown+readings join (Minor 1 above). Every other arm of the gate, the caption, the plan block and the header join has one.

## 5. Docs — OK

- All five cited test names exist verbatim, including the interpolated `S-31808 192 the caption joins the reading`; every behaviour sentence in the new `docs/wear_os_app.md` paragraph is pinned: the counting and N rule (S-31801), the shared status line (S-31808), the plan-first values with the zero rule, the dial rule and the canonical-kilogram reading (S-31803/S-31804/S-31807), the past-the-plan carry-over and the caption-less hold (owner check 35, backed by S-31805/S-31802/S-31808). The hardware-only claims are inside check 35 and marked `(owner)`. The verification entries' claims map one-to-one onto the 34 + 12 tests. ✓
- **Unproven claims**: none unmarked. The 192-dp status-line fit is pinned for the tested string and the wider claim lives in the owner check; the unit conversion of the planned load is claimed only as canonical kilograms (pinned) — the display-through-saved-unit conversion is pre-existing `_displayValueFor` behaviour the doc does not newly claim.
- **Band**: the new paragraph is 15 dense lines; no sentence is dead weight (the tightest, "the load read as the row's kilograms", is what pins D-31804's canonical-unit semantics — keep it).

## Assumption Log rulings

- A-1 (copy Apple exactly, plan-first even over the last-logged carry) — **ratify**: the words and the branch structure match `WatchLoggingState.swift` line for line.
- A-2 (slot maps carry `plannedSets` unchanged) — **ratify**: S-31810 restores a plan and its values over Mock and Hive.
- A-3 (scope budget) — **ratify**: 6 files, all predicted; the two test files dominate.
- A-4 (bodyweight added-weight/assist gap, candidate plan 320) — **ratify**: confirmed in code (`_capabilityFor`); it is the one user-visible Apple difference this plan leaves (Apple's S-8104 shows a planned load Wear cannot row).
- A-5 (owner check numbering) — outside this review; not checked.

## Docs delta

- `docs/wear_os_app.md` ADDED (The logging header counts the sets the phone planned) -> applied
- `docs/wear_os_app.md` ADDED (35. (owner) on a real Wear watch paired with a phone) -> applied
- `docs/wear_os_app_verification.md` ADDED (`test/wear_planned_set_values_test.dart`) -> applied
- `docs/wear_os_app_verification.md` ADDED (`test/wear_set_caption_screen_test.dart`) -> applied
- Doc edit the table does not name: none — the diff touches only these four hunks.

## Scenario coverage

S-31801 -> `test/wear_planned_set_values_test.dart` `S-31801 the caption counts the sets the slot holds` (Mock + Hive) | S-31802 -> six S-31802 tests (no key, empty, hold, timed, round, no exercise) | S-31803 -> `S-31803 a planned set starts from its row…` | S-31804 -> `S-31804 a row with no loadKg is a planned load of 0` | S-31805 -> `S-31805 past the planned rows the old chain stands` | S-31806 -> `S-31806 a row with no reps keeps the kind default for reps` | S-31807 -> `S-31807 a dialled value wins…` | S-31808 -> 12 tests in `test/wear_set_caption_screen_test.dart` | S-31809 -> `S-31809 the caption and the values are derived on read` | S-31810 -> `S-31810 the plan keys survive the store after a restore` (both groups) | S-31811 -> `S-31811 the planned values reach the wire stored and emitted` | S-31812 -> `S-31812 each slot reads its own plan; the dial stays with its slot` | S-31813 -> `S-31813 a bodyweight set has a caption and reps, no weight row`. None MISSING.

## Outside scope, and owner-visible changes

- Outside the plan's scope in the diff: nothing.
- Hidden owner-visible changes: none — the plan-first rule, the zero-load rule and the past-the-plan carry-over are all stated in `docs/wear_os_app.md`. To carry to the owner with check 35: the documented gap that a bodyweight set's planned added load/assist has no row on Wear (A-4, candidate plan 320), where Apple's S-8104 shows one.

## Overall

APPROVE — no blocker, no major; one Minor: the "the caption never meets a countdown" comment/decision rationale is not strictly true (a lingering round countdown joins a set slot's compact line) and that three-part join arm has no test. All five brief questions answered OK; stack notes (whole-plan vs per-row malformed-row handling, the separator's double spaces) are unreachable from a conforming phone.
