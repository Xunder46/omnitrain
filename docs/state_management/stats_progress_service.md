# `StatsProgressService`

**Scope.** The Stats screen's aggregation service: all-time totals, trends, personal bests and the signals it feeds.

> Part of [State Management & Services](../state_management.md), split from
> [Service & Utility Classes](services_and_utils.md) on 2026-11-27 to keep that page under
> the size band. Nothing was dropped: the section below moved verbatim.

### `StatsProgressService`

**File**: `lib/core/services/stats_progress_service.dart`

The read-side aggregation service behind the Stats screen. It depends only on
the `WorkoutRepository` interface, and it caches one history snapshot per
instance, so a screen calling several `compute*` methods pays for the bulk
reads once instead of re-walking the history per figure. That cache is also why
a caller that needs fresh data after a write constructs a new instance.

`computeTotals()` is the all-time headline pair — completed sessions and their
duration. A rolling session counts as a completed session but contributes no
time, and the streak is deliberately not computed here because
`CalendarState.streakDays` owns that rule. Verified by
`test/stats_screens_widget_test.dart`.

`computeExerciseMetrics({fromMs, toMs})` returns one summary per exercise
trained inside the range that holds a readable value on at least one day (an exercise added and never done has none and is left out, plan 221), carrying the section it sits in and the value that
section is read by; null bounds mean all history. Two of its rules are the ones
`computeProgressData` and `SessionSummaryBuilder` already own, and it exists so
they cannot drift:

- **The axis is a property of the exercise, not of the range or the day.** An
  exercise is on the reps axis when its bodyweight sets outnumber its loaded sets across its
  history, so a range holding only loaded sets does not move it onto the weight
  axis and one series never mixes metrics. A tie reads Est. 1RM and a single
  stray weightless set never moves a lift off it. Verified by
  `test/est_1rm_cap_and_axis_test.dart` (`S-15805 a tie of zero-weight and
  loaded sets reads Est. 1RM`, `S-15803 one stray zero-weight set leaves Squat
  on Est. 1RM`).
- **The round predicate is `SessionSummaryBuilder`'s** — finished, started, and
  with an end stamp — rather than the stored `completed` flag, because a round
  stopped early still happened.

Verified by `test/exercise_metric_service_test.dart` (S-904 … S-911).

`getAllTimeBestE1RM(exerciseId)` and `getAllTimeBestReps(exerciseId)` are the
standing-best reads the PR surfaces compare a set against — the Epley estimate
in kilograms for a loaded exercise, the rep count for a bodyweight one — and
`getAllTimeBests()` is the same pair for every exercise in one pass over the
cached history, which is what the wrist's `bests_down` frame is built from; a
caller needing all of them would otherwise re-walk the whole history once per
exercise. Epley counts at most 12 reps of a set, so a 30-rep set reads like a 12-rep set at the same weight (plan 157b); the wrist's copy of the formula caps the same way. The cap is verified by
`test/est_1rm_cap_and_axis_test.dart` (`S-15801 epley1RM counts at most 12 reps
of a set`, `S-15802 a 100 kg x 30 set reads 140.0 on both best reads`).
An exercise appears in the bulk map only when one of its axes is
above zero, and an in-progress session contributes nothing, exactly as in the
two per-exercise walks. Verified by `test/stats_bests_builder_test.dart`, group
`StatsProgressService.getAllTimeBests`, the parity test `S-87a-5 parity: every
exercise equals getAllTimeBestE1RM and getAllTimeBestReps`.

`progressionSamples()` returns one sample per completed session and exercise that
logged a `set` effort in it — whatever the session's modality, so a set logged in
a Cardio session still counts — ordered by exercise and then by session start,
valued by the same native-value rule and axis classification
`computeExerciseMetrics` uses and served from the same cached snapshot, so the
Progression Rate costs no extra repository read. An exercise-session whose value
is the axis's zero fallback is returned like any other; excluding it from the
rate is the pure math's rule, not the walk's.

Verified by `test/progression_samples_service_test.dart`.

`completedSessionStarts({required DateTime now})` returns the start of every
completed session at or before `now`, oldest first, served from the service's
cached history snapshot, so it makes no repository read of its own. The
Consistency and Training Gap adapters reach it through
`completedSessionStarts(SignalContext)` in
`lib/core/services/signals/session_history.dart`. Verified by
`test/stats_load_single_read_test.dart` (groups `S-18103
completedSessionStarts — Mock` and `S-18103 completedSessionStarts — Hive` ›
`oldest first, no open session, no future one, the one at now in`).

`computeInstrumentSections({required StatsWindow window})` returns the window's
sections and rows, built from two `computeExerciseMetrics` calls — the window
itself, and the immediately preceding range of the same calendar length, so a
row's change compares like with like. It is the window's sections-and-rows read,
and nothing it produces is persisted. One service instance builds a window's
sections once:
a second call for the same window returns the first call's sections
and a caller needing fresh data constructs a new service. Verified by
`test/stats_load_single_read_test.dart` (group `S-18104 the Instruments
sections are built once per window` › `a second ask for the same window is the
first list; a new window rebuilds`).

- **Section order is by work done, not by declaration.** A section's rank is the
  number of distinct days in the window on which an effort of that kind was
  logged, descending; ties keep `ExerciseSection`'s declaration order. This
  supersedes `computeProgressData`'s fixed order for this list only.
- **Row order** is the count of days carrying a readable value, descending, then
  name, then id. A row appears for every exercise the window yields, including one
  whose value is the zero fallback; that row carries no readable value, so its
  rank is zero and it sorts last.
- **The change indicator** is the difference against the same exercise's value in
  the preceding range. It is absent when that range has no summary for the
  exercise, or holds a different metric — an exercise whose value is read a
  different way is not comparable. The preceding range is calendar arithmetic on
  the window's own day count, never a duration, so a DST transition cannot change
  its length.
- **Cadence and heart rate** come from the window's `SensorSummary` rows. Cadence
  is the summed steps over the timed instances that carry a step count, divided
  by those instances' summed minutes (Cardio only). Heart rate is the mean over
  the timed (Cardio) or round (Sports) instance summaries that carry a reading.
  Neither figure is produced when no summary carries it, and Resistance and
  Isometric rows never carry a heart rate.

The change a row shows is rendered by
`formatNativeChange(metric, delta, settings)` in
`lib/features/stats/widgets/native_value_format.dart`: an arrow and the signed
magnitude, or `'—'` when the delta is zero. The sign is the raw numeric sign of
the delta for every metric but pace; for pace the arrow says better (`↑`, a
smaller seconds-per-kilometre) or worse (`↓`) and the magnitude carries no sign,
through `nativeChangeGain(metric, delta)` in the same file, which the chip also
reads for its colour. The magnitude is formatted by the same per-metric rule as
`formatNativeMetric`, so a change and the figure above it read in one unit. `nativeSecondaryLabel` in the same file is the single source of
a secondary figure's name, so it cannot read two ways.

Verified by `test/instrument_list_service_test.dart` (S-1005, S-1007, S-1008,
S-1009, S-1010) and `test/instrument_change_format_test.dart`.

`computeMixLayer({required StatsWindow window, required DateTime now, required
String startOfWeek})` returns the Mix layer's whole payload — the measure, the
window's bar, the baseline's segments, the two counts, the weekly strip and the
last completed session's day (`lastSessionDay`, the day the empty-strip line
names) — or `null` when the window holds no time at all. It is the only history walk behind
those figures: the window, the baseline and the strip are all served from the
one cached snapshot, so the surface pays for no extra repository read.

- **The measure is load only when the window has at least
  `kTrainingLoadMinRatedWeeks` rated weeks and its unrated share of time is at
  most `kTrainingLoadMaxUnratedShare`**; otherwise it is time. `ratedWeeks`
  counts the 12 seven-day weeks ending at the payload's end day, current ones
  included, that hold a rated completed session; the baseline's ratedness gates
  nothing. The baseline's segments are built in the load measure only, and only
  when the baseline's total load is above zero.
- **The baseline is the 12 calendar blocks before the window's start day** and
  never uses the start-of-week setting; that setting moves the strip's weeks and
  nothing else. The blocks are calendar arithmetic, so a DST transition cannot
  shift a boundary.
- **The strip is the 8 weeks ending with the week containing `now`**, oldest
  first, with the last week marked in progress. An empty week is present with a
  zero measure rather than dropped, a session belongs to the week it started in,
  and the strip is selected against each week's own bounds rather than the
  window, so changing the window moves the bar and leaves the strip alone.
- **The effort-to-modality mapping is the service's own** — the same
  `_sectionForKind` the Instruments list uses — so the two reads can never
  disagree about which modality an effort belongs to.

The rules themselves live in `lib/core/models/training_load.dart` and are
documented in [Training Load & Mix Definitions](../training_load.md).

Verified by `test/mix_layer_service_test.dart` (S-1501, S-1502, S-1503, S-1505,
S-1509, S-1510 A–E, S-1511 and its start-of-week twin, S-1513 and its
Sunday-start twin, S-1514, S-1515, S-1516, S-1517, and the Mock/Hive
value-for-value parity group) and by `test/stats_rated_weeks_service_test.dart`
(`S-17101 rated sessions in four different current weeks count 4`).

`computeMixPeriod({required DateTime fromMs, required DateTime toMs})` returns
the same payload shape for an arbitrary period rather than a `StatsWindow`, and
is the entry point the Modality Mix Shift rule reads. It shares the one history
walk with `computeMixLayer` — the period, its baseline and the strip are served
from the same cached snapshot — and it carries no weekly strip, because the
period is not anchored to a week.

- **The period's bounds are the two instants it is given**, and its baseline is
  the `kTrainingLoadBaselineWeeks` calendar blocks before the period's start
  day, exactly as the window's is. The two reads therefore agree about the
  measure, the bar and the baseline for the same range.
- **The measure gate is the same one** — load only when the period has at least
  `kTrainingLoadMinRatedWeeks` rated weeks and its unrated share of time is at
  most `kTrainingLoadMaxUnratedShare`, otherwise time. The rated weeks are the
  12 seven-day weeks ending at the period's end day, current ones included, that
  hold a rated completed session; the baseline's ratedness gates nothing.

Verified by `test/modality_mix_period_service_test.dart` (S-1904a, S-1907,
S-1913, over both repository implementations) and by
`test/stats_rated_weeks_service_test.dart` (`S-17105 the period counts weeks
anchored at its own end day`).

`startOfWeekSetting()` is the saved start-of-week preference, normalized the way
`SettingsState` normalizes it when it writes, so the weeks the service returns
are the user's own calendar weeks.

`weeklyLoads({required DateTime now})` returns one `WeeklyLoad` per completed
calendar week, oldest first, and is the entry point the Sustained High Load rule
reads. It is one walk of the same cached history snapshot the Mix reads use, so
it costs no extra repository read.

- **A week's load is the Mix layer's own figure.** Each completed session is
  bucketed by the week of its own start and the week's load is the sum of the
  session split's load components, so the weekly load is shared and never
  re-derived.
- **The weeks run from the earliest completed session's week through the week
  before `now`'s, with empty weeks present** as zero load and no rated session.
  The week containing `now` is never returned, whatever it holds, and an empty
  history yields an empty list.
- **Each entry also says whether the week held any session** (`hasSessions`); a week with sessions but no rated one is unrated, its zero load is unknown, and the Sustained High Load baseline leaves it out (plan 157c).
- **The boundaries follow the saved start-of-week setting**, so a week here is
  the user's own week rather than an always-Monday one.

Verified by `test/sustained_high_load_service_test.dart` (`D-1702 an empty week
between sessions is present`, `D-1703 no completed session yields an empty
list`, `S-2401 the service returns the seventeen completed weeks`, `S-2411 the
incomplete current week is never counted`, `S-2411 the current week holding
nothing changes nothing`, `S-2413 the saved start-of-week moves the boundaries`,
`S-2413 SettingsState writes the value the service reads`, `S-2414 Hive and Mock
return identical week lists`, over both repository implementations), and by
`test/sustained_high_load_unrated_weeks_test.dart` (`S-15906 …: weeklyLoads
marks which weeks held sessions` — as `S-15906 ${harness.name}` over both
harnesses — and `S-15901 unrated weeks are left out of the baseline divisor`).

`interferenceSessions()` returns one `InterferenceSession` per completed session
in the cached history, ordered by start and then by id — the signal layer's only
read. Each carries the session's rating, its Sports load in load minutes,
whether it holds a Resistance effort, and the best each exercise reached.

- **The Sports load is the Mix layer's own figure.** The per-session time and
  load split is one private helper that `computeMixLayer`, `computeMixPeriod`
  and this walk all call, so a session's Sports load cannot read two ways.
- **The per-exercise bests use the existing native-value rule and axis
  classification**, so a best here is the same number the Instruments list
  reports for that exercise.
- **One pass over the cached history index** — no second repository read.

Verified by `test/interference_sessions_service_test.dart` (D-1316, S-2005,
S-2005(b), S-2009, S-2011, S-2012, over both repository implementations).

`nutritionSeries({required DateTime fromMs, required DateTime toMs})` is the
per-day nutrition read for bounds a caller owns. It is the same walk
`computeNutritionTrend` makes: one private helper aggregates the range's
`ConsumedFood` rows into one `NutritionTrendPoint` per day, and both reads
delegate to it, so no second aggregation of `ConsumedFood` rows exists (D-1402).
`computeNutritionTrend` keeps its real-clock anchor and resolves its own bounds
from `days` before delegating; the period read resolves nothing and reads no
clock, which is what lets a period carry its own `now`.

- **Both bounds are inclusive and compared against the row's day key**, so a
  caller whose `toMs` falls mid-day still sees that day's row, and two abutting
  periods partition the rows between them with no gap and no overlap.
- **A day with no row is absent**, never zero-filled — the same rule the trend
  read applies.

Verified by `test/nutrition_series_service_test.dart` (`the new read equals
computeNutritionTrend for the equivalent span`, `the logged days are the rows'
own days`, `a day without a row is absent`, `Mock and Hive give the same
points`, `S-2112 the 21-day period equals the equivalent window call`, `S-2112
the two periods abut and the boundary rows land in the right period`).

`proteinTargetsByDay({required DateTime fromMs, required DateTime toMs})`,
`resistanceSessionCount({required DateTime fromMs, required DateTime toMs})` and
`latestBodyWeightKg()` are the protein-consistency reads; the window's nutrition
series is `nutritionSeries` above.

- **A day inherits the most recent stored target on or before it**, resolved one
  local calendar day at a time through the repository's existing
  `getNutritionTargetForDate` — no repository method was added for it — and keyed
  by local midnight, the key the protein rule uses. A day before any stored
  target is absent, never zero-filled.
- **The count takes completed sessions only**, starting inside the range and
  holding at least one Resistance effort by the same `_sectionForKind` rule
  `interferenceSessions` applies. A session with only cardio, isometric or sports
  efforts, an in-progress session, and a session starting outside the range are
  all excluded.
- **The bodyweight is null unless its unit is the canonical `unit-kg`**, so a
  measurement in any other unit yields no figure rather than a converted one.

Verified by `test/protein_consistency_service_test.dart` (`proteinTargetsByDay
inherits the last stored target forward`, `a day before any stored target is
absent`, `only completed resistance sessions in the range are counted`, `a
session with only timed efforts is not counted`, `an in-progress session is not
counted`, `a session starting before the range is not counted`, `the latest
bodyweight is the newest by recordedAtMs`, `no measurement on file yields null`,
`a non-kg measurement yields null`, `S-2214 Mock and Hive give the same figures
for all four reads`).

`cardioEfforts({required DateTime fromMs, required DateTime toMs})` returns one
`CardioEffort` per eligible cardio effort whose instance started in the range,
ordered by start and then by instance id, and is the entry point the Cardio
Efficiency Drift rule reads. It is one walk of the same cached history snapshot
the other reads use, so it costs no extra repository read.

- **Eligibility is the service's, the span is the caller's.** An effort is
  eligible when its session is completed, its effort kind is `timed`, its
  instance is finished with a measured duration above zero, its paired distance
  is above zero and its stored source is not the watch's estimate, and its own
  instance-scope sensor summary carries an average heart rate above zero. The
  method applies no window decision of its own beyond the span it is given, so
  the rule owns the boundaries.
- **The distance pairing is the shipped one.** Distances pair with instances
  through `DistancePairing.forEntries`, the same pairing the Stats pace uses —
  never a second pairing — and the heart rate comes from the shipped
  `timed_instance` sensor summary, never a second sensor index.
- **A row with no stored source is eligible**; only the watch's own estimate is
  excluded, so an effort becomes eligible when a correction changes its stored
  source.

Verified by `test/cardio_efficiency_service_test.dart` (`Mock — cardioEfforts` ›
`the eligibility table` › `a estimated distance with a heart rate`, `S-2504 a
correction to entered makes the effort eligible`, `S-2504 a gps row and a row
with no source stay eligible`, `S-2505 no instance summary is never eligible`,
`S-2508 the span is the caller's, ordered by start`, `S-2512 Hive and Mock
return identical eligible efforts`).

---

---

> **Doc freshness** — Last reconciled against source: 2026-09-20. This page is one part of [State Management & Services](../state_management.md); see that index for the full class list. If a claim here disagrees with `lib/`, `lib/` wins.
