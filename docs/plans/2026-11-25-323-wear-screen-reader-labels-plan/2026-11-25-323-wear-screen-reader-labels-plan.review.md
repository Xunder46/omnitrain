# Review: plan 323
Verdict: APPROVE

Reviewed: working tree vs `9d3e0d3a`, `git diff 9d3e0d3a --stat -- lib test docs` — 17 files, +1465/−92, all within the plan's predicted files (7 lib screens + new helper, 3 test files, 5 docs, the plan file itself, `wear_app.dart` doc comment). No command beyond reads and the scoped diff was run, per the brief; test counts are the brief's established facts (18 + 14 new, 313 in the reader set, analyze 174/0 errors), not re-run.

## Findings

1. [Minor] `test/wear_screen_reader_labels_test.dart:853` — the negative half of S-32305 arranges `pageLabel: null` explicitly (`_pumpPager(tester, exercises: 1, pageLabel: null)`), so it pins the screen's behaviour for a null label, not the plan's scenario "with one exercise no page node": a future change that made the real derivation (`lib/watch/logging/watch_pager_state.dart:54`, pre-existing, returns null for ≤1 exercises) yield `1/1` for a single exercise would not fail this test. A maintainer would see a `1/1` node ship unguarded. Fix: pass the label through `WatchPagerState(...).pageLabel` for the one-exercise session, or add one assertion on that getter. Guard: an assertion that one exercise gives `pageLabel == null`.
2. [Minor] `docs/wear_os_app.md:539-540` — check 16 reads "no word of the first line is / line is clipped by the bezel": "line is" is duplicated. Pre-existing (540 is unchanged context), but the diff rewrites the sentence's first half on 539, so the keeper touching this line should delete one "line is". One-word fix, no behaviour claim affected.

No Blockers, no Majors.

## The brief's four questions

**1. `excludeSemantics` on the row / clock / page text — anything hidden, staleness?** No.
- Row: `lib/watch/logging/watch_logging_screen.dart:424-426` — `label: '${field.label} ${field.displayValue} ${field.unitLabel}'.trim(), excludeSemantics: true` wraps only the centre `Column` of three `Text`s. Both `WatchStepButton`s (`Less Load` / `More Load`) are siblings inside the `Row`, so their nodes survive; the crown `Listener` and drag `GestureDetector` wrap the whole `Row` above the `Semantics` and carry no semantics actions a reader needs (the "not built" increase/decrease actions are D-32309). Verified by the test: the buttons are still found by tooltip and still step the value.
- Clock: `lib/watch/logging/watch_rest_screen.dart:152-157` — `label: 'Rest time'`, `value: WatchSpokenText.duration(seconds: widget.state.restElapsedSeconds() ?? 0)` wraps only the clock `Text`. The calories node (`_burned`, lines 205-227, its own pre-existing `Semantics` with `excludeSemantics` at 213) is a sibling in the same `Column`, outside the clock's node. No staleness: `_elapsed()` (231-232) and the spoken value both read `restElapsedSeconds()` inside the same build, and the screen rebuilds every second (`Timer.periodic` → `setState`, lines 75-78), so value and text move together.
- Page text: `lib/watch/logging/watch_logging_screen.dart:272-273` wraps a bare `Text(label)`. Nothing hidden.

**2. `_FoodRow` Semantics.** No disabled case: `onPressed` is `final VoidCallback onPressed`, required, non-nullable (`lib/watch/nutrition/watch_nutrition_screen.dart:233`); the only call site (lines 122-129) always passes a closure. The screen reader's tap reaches the same handler: `onTap: onPressed` (line 244) is the identical closure the `OutlinedButton` gets (line 261), and the test drives `tester.semantics.tap` on the node and the flags flip. Nothing else wraps `_FoodRow` (single call site, bare in the `ListView.separated` itemBuilder); `excludeSemantics: true` collapses the inner button + two `Text` nodes into one, asserted by `find.bySemanticsLabel(RegExp('Oatmeal'))` finding exactly one node.

**3. Weak tests.** Both new files assert exact literals against an anchored `RegExp(r'^(\d+)/(\d+)$')` helper; no loosened assertion. The S-28509 edit (`test/wear_effort_rating_screen_test.dart:911-927`) loosens nothing — per-label `findsOneWidget` plus `isSelected`/`isFalse` remain. Arrange literals cannot equal defaults: load 0→60.0 via 24 detents asserted first (`contains('60.0')`), reps 10→8, rest 0 s → 65 s → 125 s via an explicit clock, the 1-kcal Celery food added by the test itself. The one soft spot is finding 1 above (the negative S-32305 half arranges the null it asserts). The source-scan guard `S-32306 guard: the rest screen carries no liveRegion` can fail (whole-file string scan) and duplicates the behavioural `isLiveRegion` assertions in S-32306.

**4. Docs.** Every quoted test name exists: all ten S-3230x group/test names in `test/wear_screen_reader_labels_test.dart` and `test/wear_spoken_text_test.dart` were read this run; `S-28509 the numbers are named for a screen reader` at `test/wear_effort_rating_screen_test.dart:904`; the S-28137 title still says "Log food" (`test/wear_app_test.dart:235`), so the plan's decision to keep `docs/wear_os_app.md:100` as-is stays true. No stale "Log food" left in the live Wear docs outside that quoted title; the "N of 5" marker is fixed. No sentence claims more than the code: the start.md screen-reader section ties each sentence to a named group or test that exists, and check 40 is marked (owner). The plan's own text no longer says `Weight`/`lb` where the code says `Load`/`lbs` — the remaining `Weight 60 kg` (plan line 9) quotes Apple's sentence and the `lb` occurrences are unit enumerations, both correct.

## Docs delta

- `docs/wear_os_app_start.md` then Sync/Nutrition/Diagnostics -> applied
- `docs/wear_os_app_start.md` plus Sync, Nutrition, Diagnostics and the phone hint -> applied
- `docs/wear_os_app_start.md` ADDED "What a screen reader says" -> applied
- `docs/wear_os_app_water_and_bests.md` bottom of the Nutrition screen -> applied
- `docs/wear_os_app_phone_settings.md` named "Rating N of 5" -> applied
- `docs/wear_os_app.md` Nutrition; the bar sits at the bottom (check 11) -> applied
- `docs/wear_os_app.md` `Nutrition` can be scrolled to and pressed (check 16) -> applied (leaves the pre-existing "line is" duplication, finding 2)
- `docs/wear_os_app.md` ADDED check 40 -> applied
- `docs/wear_os_app_verification.md` ADDED `test/wear_screen_reader_labels_test.dart` -> applied
- `docs/wear_os_app_verification.md` ADDED `test/wear_spoken_text_test.dart` -> applied

No doc edit outside the table was found that the change implicates; `lib/watch/app/wear_app.dart`'s doc-comment word ("the Nutrition screen") is applied production-side, matching the plan.

## Scenario coverage

- S-32301 -> `test/wear_screen_reader_labels_test.dart` · `S-32301 the food button reads Nutrition at 300x300` and `at 192x192`
- S-32302 -> `test/wear_spoken_text_test.dart` · group `WatchSpokenText.duration (S-32302)` (9 cases incl. 0, −5, 7325)
- S-32303 -> `test/wear_spoken_text_test.dart` · group `WatchSpokenText.rating and .page (S-32303)` (9 cases incl. all four plan refusals + `'2/'` and `' 2/3'`)
- S-32304 -> `test/wear_screen_reader_labels_test.dart` · `S-32304 the value rows speak one phrase at 390x844` / `at 192x192` / `the rows speak the phone's pounds unit`
- S-32305 -> `test/wear_screen_reader_labels_test.dart` · `S-32305 the page count reads Exercise 2 of 3` / `one exercise shows no page node and no 1/1` (negative half weak, finding 1)
- S-32306 -> `test/wear_screen_reader_labels_test.dart` · `S-32306 the rest clock is named and speaks its duration`, `the calories node is separate and not a live region`, guard `the rest screen carries no liveRegion`
- S-32307 -> `test/wear_screen_reader_labels_test.dart` · `S-32307 the numbers, the pick and the Confirm hint` + `test/wear_effort_rating_screen_test.dart:904` · `S-28509 the numbers are named for a screen reader`
- S-32308 -> `test/wear_screen_reader_labels_test.dart` · `S-32308 the Finish question title is a heading` / `the Discard question title is a heading`
- S-32309 -> `test/wear_screen_reader_labels_test.dart` · `S-32309 the chosen row is a selected, named button` (includes the semantics tap and the singular)

No scenario of the reviewed phases is without a test that would fail without the change.

## Open questions

- None blocking. Choice made: finding 2 reports a pre-existing typo because the diff rewrites the first half of that sentence (check 16); the reviewer rules exclude untouched code, so it is Minor, not a gate.

## Governor actions

- None. All work stayed inside the review file and read-only commands.

## Assumption Log rulings

- A-1..A-5: ratify. A-2's wording change (`Nutrition`) is consistent across code, tests and docs; A-3's not-a-live-region decision is guarded both behaviourally and by source scan; A-4's scope held (17 files, all predicted); A-5's ids remain unique.
