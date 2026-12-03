# The Wear OS App: the Start screen

> Split from [The Wear OS App](wear_os_app.md) on 2026-11-23 to keep that page under the indexing band; the three sections below moved whole.

## The Start screen on a small watch

On a screen shorter than 260 dp the Start screen is one scrolling list: the four modality buttons first, then the planned-workout button when there is one, then the routines, then `Nutrition`, a divider, `Sync`, the status lines, `Diagnostics` (debug and profile builds) and the `Search on phone` hint, each row after the grid 40 dp tall with a 4 dp gap and 16 dp of room above the first and below the last item for the round bezel (`WatchStartScreen`, plan 296); the planned button is 40 dp there (S-31314 192x192) and the cells are 86 x 61.4 dp at 192 dp, 72 dp tall from 227 dp up (S-31411). On a taller screen the grid, a plan's button and the routines are one scrolling list there too, the grid cells 72 dp and the plan's button 56 dp, with every other button after it in the same list (S-31411 800x600 the roomy cell and the list order, S-31411 300x300 the roomy layout with every button holds, `test/wear_modality_start_screen_test.dart`) (`test/wear_start_screen_compact_test.dart` for the rest).

While the shell is restoring what it holds, the Start screen is on screen
at once — no spinner, no `OmniTrain` loading label — and taps are ignored
until the restore ends
(`test/wear_start_restore_shell_test.dart`: `S-34014 a held restore paints
the Start screen, ignores a tap, then the same tap opens the picker`).

The same rule holds for
the exercise picker on a screen shorter than 260 dp: one scrolling
list, 40 dp rows, 16 dp clear above and below the rows for the bezel,
a 4 dp gap, the `Search on phone` hint last; a taller screen keeps
its look; an empty list keeps both. The bezel clearance is unproven
on a round screen (owner check 28) (`S-31228 <size>dp the compact
picker is one scrolling list of 40 dp rows, the hint last`, 192 and
227 dp; `S-31229 regression guard 800x600 the roomy picker keeps its
56 dp rows and the pinned hint below them`; `S-31230 192dp no
exercises: the empty sentence and the hint stay in their Column`).

## The planned workout

The phone already sends the wrist the plans it can start as `planned_down`
on every routines answer and whenever a plan changes, and already reads
the wrist's `session_started`
report that links the plan (the report is unchanged). The wrist stores the plans as
a `planned_catalog` row: the newest row wins at restore, a message older
than the stored one is dropped, an equal stamp is accepted and an empty
list replaces a non-empty one (S-31301). An unchanged list is NOT stored
again (S-31302) — the one deliberate difference from the Apple wrist,
which appends each time: plans ride every routines answer and the store
is append-only.

Startable today = scheduled in the wrist's own local calendar day and
either a free plan or one whose routine the wrist holds, ordered by
scheduled time, then name, then id, derived on every read (S-31303). The
Start screen shows the planned-workout button first among the routines —
one startable plan: its name; several: `Planned` and a `Planned workouts`
picker listing them in that order; none: no button (S-31310, S-31311,
S-31312). A start creates the session like a routine start or, for a free
plan, an empty session followed by the exercise picker, and sends one
durable `session_started` naming the plan (S-31304, S-31313); a start
refused because a session with exercises is live changes nothing and
reports nothing, a start that fills the empty waiting session reports
once (S-31306a, S-31306b); a report the protocol refuses is dropped and
the start still happens (S-31309b). A start whose plan or routine left
the watch since the screen drew shows `That routine is no longer on the
watch. Tap Sync.` — the routine buttons show the same now, where they
threw unhandled before (S-31315). The three sentences are the Apple
wrist's words word for word (`Planned`, `Planned workouts`, the
missing-routine sentence: S-31317).
And backing out of the exercise picker abandons the empty session
(S-31414a backing out of a free plan abandons the empty session,
`test/wear_modality_start_screen_test.dart`). Not built: the plan's
modality, plans of other days.

The missing-routine sentence clears by itself when anything arrives from
the phone — a change of the screen's `revision` clears it, and the shell
bumps that one counter after every frame the orchestrator receives — with
no tap (`test/wear_start_order_test.dart`: `S-34013 the notice clears on an
arrival, in either direction`; through the shell,
`test/wear_start_restore_shell_test.dart`: `S-34013 a frame from the phone
clears the missing-routine sentence, through the shell`).

## The modality start buttons

The Start screen opens with four buttons in a 2 x 2 grid: `Cardio` (green),
`Resistance` (blue), `Sports` (red), `Isometric` (orange) — the phone's
home-tile order and colours, held to
`watch/contract/watch_modality_start_contract.json`, each with the spoken
name `Start <Label> workout` (S-31401 the cells are the contract's rows,
`test/wear_modality_start_test.dart`; on screen, S-31410 800x600 the four
cells, their colours and their semantics,
`test/wear_modality_start_screen_test.dart`). A tap creates nothing — no
session, no frame — and opens the exercise picker (S-31403 a tap creates
nothing; S-31412 tapping Sports starts nothing until a pick). The pick
starts a session that carries the modality and logs the pick as the
modality's kind — Cardio `timed`, Resistance `set`, Isometric `drill`,
Sports `round` (S-31402 forModality names each modality's kind; S-31404
the pick starts a session that carries the modality (cardio_endurance),
the other three keys likewise). A pick while a session is live adds to it
and keeps its modality; an empty live session is filled in place and an
ended one is not (S-31405a a live session with an exercise takes the pick
and keeps its modality; S-31405b an empty live session is filled in
place; S-31405c an ended session does not hold the slot; a tap on the
workout's own row in the Start picker adds nothing and moves to it
instead, `S-34003 a tap on the workout's own row moves to it and adds
nothing`). Backing out
without a pick leaves nothing behind (S-31413 tapping Cardio and backing
out leaves nothing behind); the free plan's picker does the same — its
empty session is abandoned and the shell returns to the Start screen,
while a session that already holds an exercise is never touched
(S-31414a backing out of a free plan abandons the empty session; S-31414b
a pick keeps the free session alive; S-31414c a session that grew while
the picker was open is kept; the shell's return, S-31416 backing out of a
picker that left an empty session returns the shell to the Start screen,
`test/wear_app_test.dart`); back is refused while a pick is being stored,
so a quick back cannot abandon the session the pick is about to join
(S-31417a, S-31417b). An exercise added to a workout with a
modality logs as that modality's kind; a workout with none adds exactly
as before (S-31407a an added exercise takes the session modality's kind;
S-31407b a no-modality session's slot names no kind). The grid is the
first item of the scrolling list in both layouts, the cells 86 x 61.4 dp
at 192 dp and capped at 72 dp (S-31411 192x192 the cell size, the gaps
and the inset; S-31411 227x227 the cell height is capped at 72), and
there is no `Free workout` button (S-31415 800x600 no Free workout
button). The list a modality button opens puts the phone's recommendation for that modality first
(`Recommended` then `Other`, described in the `What the wrist shows` section
of [The Wear OS App](wear_os_app.md); S-31510). Not built:
a modality for a free planned
workout, a Free-training button.

### On a round watch: the diamond (plan 353a)

A round watch lays the same four buttons out as a diamond instead of the
grid, so no corner is cut by the circle: each button is round, `Cardio` on
top, `Resistance` left, `Sports` right, `Isometric` at the bottom (the grid's
reading order), with the same colours, spoken names and taps. The buttons
are a third of the screen width across (64 dp on a 192 dp watch), their
centres 49 dp from the diamond's centre at 192 dp and scaled with the width,
so each stays inside the circle with a gap between neighbours; a label
shrinks to fit the button. The watch says whether its screen is round once,
when the app starts (`isScreenRound`, read by `readWearScreenRound` and held
by `WatchScreenShape`); a square watch, and any screen that cannot say,
keeps the grid (`test/wear_round_start_test.dart`: S-35301 at 192 and 227 dp
the diamond inside the circle, S-35302 each button picks its own modality,
S-35303 the spoken names, S-35304 square or unknown keeps the grid, S-35305
unknown or a failed read is square). The rest of the Start list still
scrolls under the diamond. Not built: fitting the other Wear screens to a
round face.

## Connection feedback on the Start screen

The Start screen says whether the phone is connected with one status line —
`Phone connected` or `Phone not reachable` — shown only once the platform has
answered, because a failed read leaves the answer unknown and unknown is silent
(S-32201 `test/wear_phone_reachability_test.dart`: `a fresh transport is
unknown`, `a failed read leaves it unknown`, `the first answer is news even
when it is false`; the two sentences S-32202, `unknown says nothing, an answer
says the Apple words`). The transport's reachability is three-state — unknown
until the first successful read or event, then the answer — and the shell
redraws the Start screen on a change rather than on a once-a-second ticker: an
idle Start screen keeps `isTicking` false (S-32201 `an event flips it and a
repeat is silent`, `a state event carries the answer too, and a repeat is
silent`; shell S-32202 `test/wear_start_connection_shell_test.dart`: `a cold
start that has heard nothing says nothing`, `the first answer shows its line`,
`a change redraws the idle Start screen, no ticker`; the plan 281 ticker rule,
`test/wear_start_screen_compact_test.dart` and the `isTicking` readers).

While a sync waits for the phone's replies,
a `Syncing…` row in place of the Sync button carries a small progress mark;
the wait ends once the routines have arrived and the replies were quiet for
2 s, or at a 20 s cap
(S-32203/S-32204 `test/wear_sync_progress_test.dart`: `a routines reply alone
ends the sync two seconds later (S-8502)`, `a sync with no reply at all ends
at the cap (S-8504)`, `catchUp begins the window only when the phone is
reachable`; the row itself S-32205 `test/wear_start_connection_screen_test.dart`,
group `S-32205 the Syncing row and the no-answer line (plan 322b)`). A launch
catch-up of a wrist with no catalog yet opens the same window, so the row shows
for it (shell S-32206: `a launch catch-up never says no answer`); a catch-up of
a wrist that already holds a catalog opens none, as on the Apple wrist (plan
335, S-33505: `reconnect true opens no window, the default does`, `a launch with
a catalog held shows no Syncing row`, `a first launch with none shows it`); a
resume catch-up runs the same `catchUp` path (by code identity; no test drives a
resume). After a manual Sync that got no reply of any kind — the cap
ran out without the routines — the screen says `No answer from your phone.
Open OmniTrain on it and try again.`; any sync reply clears it, and a new Sync
clears it at once (progress `endedWithoutAnswer: true only after the cap with
no routines`; shell S-32206: `a Sync with no reply: spinner, then the
no-answer line`, `a reply ends the wait and no line is shown`, `any reply
clears the no-answer line`, `a new Sync clears the line at once`). The 500 ms
tick that drives the row runs only while a sync waits, so an idle Start screen
still runs no timer (shell S-32206: `the sync tick runs only while a sync
waits`, `the idle surface runs no ticker once the window ends`).

The wrist also counts the entries waiting for your phone:
`N entries waiting for your phone` (`1 entry waiting for your phone`), shown
at once when the phone is not reachable, otherwise only when the oldest logged
entry has waited 90 s; a rest window is neither counted nor aged, and the
workout's own end is an observation like a set and waits the same way until
the phone receipts it, as on the Apple wrist (S-32207
`test/wear_sync_notice_test.dart`: `an unreachable phone is told at once, with
the count`, `the exact grace boundary shows, a second short of it does not`,
`a pending list holding only a rest window says nothing`, `a rest window
beside one set is not counted among the waiting entries`, `a rest window older
than the set does not move the deadline`; the engine's rows, group `S-32207
the engine counts the unconfirmed`, `lib/watch/session/
watch_session_engine.dart` `unconfirmedObservations`). One one-shot timer is
set for the 90 s instant, re-armed when the pending set or the reachability
can change, never a periodic ticker (deadline rule `the deadline is the oldest
recordedAt plus the grace`; shell S-32208: `a reachable phone waits out the
grace first`, `a reachability change re-arms the grace timer`, `a frame
arrival re-arms the grace timer`, `the receipt for the set clears the line`).

The three lines — status, problem, waiting — are ordinary text items at the
END of the one scrolling list in both the roomy and the compact layouts
(screen S-32202: `300dp the status line is the last list item of the roomy
layout`, `192dp status line plus Sync, Log food, Diagnostics and the phone
hint; the line is above the hint and Sync still taps`; S-32205: `everything
at once, 192dp, no overflow`; S-32208: `300dp the line reads the count and
sits after the problem line`, `192dp the line fits with everything at once`,
`test/wear_start_connection_screen_test.dart`).

The words are the Apple wrist's, copied verbatim (plan 322; the rules are the
Apple plans' — the 90 s grace and the rest-window rule from plan 51d, the
quiet-2 s / cap-20 s window from plan 55, the no-answer sentence from plan 60).
What is NOT built here: the same notice on the exercise menu, and the owner
check on a real watch — whether a real Wear watch reports the phone going away
within seconds is [check 39](wear_os_app.md).

**Staying connected like the Apple wrist (plan 335).** With the app open, the
phone coming back in range catches the wrist up by itself: the shell runs the
same gated catch-up the resume path runs, not awaited (`test/wear_connection_parity_test.dart`,
S-33501: `with no catalog: one request for everything and the Syncing row`,
`with a catalog: one request for what changed, no Syncing row`, `the phone
going out of reach asks for nothing`). The Sync button asks for everything (no
`since`: the way out when the phone's "nothing changed" answer is wrong), while
the automatic catch-ups of a wrist holding a catalog ask only for what changed
(S-33502 `a held catalog, the tap carries no since`, S-33503 `the launch
catch-up with a catalog carries since`). When the platform says its phone link
is unsupported (the data layer's `supported: false`, no Google Play services)
the Start screen says `Phone link unavailable. Restart the watch app.`, which
outranks the no-answer line, and the log notes `link_problem`
(`S-33504 supported false shows the Apple sentence`, `the link line outranks a
Sync that got no answer`; transport `S-33504 the link problem follows the
platform status`). Owner checks 51 and 52 are in
[the parity checks](wear_os_app_parity_checks.md).

## The Health line (plan 339)

When heart rate access was refused at the up-front question the Start
screen ends its list with `Health access is off. Turn it on in the
watch's settings.` (`WatchSensorNoticeCopy.healthAccessOff`,
key `wear-start-health-access`, read from
`WatchSessionSensors.healthAccessOff`) after the status, problem and
entries-waiting lines, in both layouts
(`test/wear_permissions_up_front_test.dart`: S-33903 `a heart-rate
refusal shows the line, launch after launch`, S-33912 `the Health line
is reachable in both layouts`, the sentence S-33905 `the Start screen
sentence is the pinned copy`). It hides when heart rate is granted,
unavailable on the hardware, or refused only as physical activity —
that refusal only skips the calories (S-33906 `an activity-only refusal
skips the calories, not the beat`); a refusal answered after the screen
is up draws the line by itself (S-33913 `a late refusal draws the
Health line by itself`).

## What a screen reader says

A screen reader on the wrist hears the Start screen's food button as
`Nutrition` in both layouts (the constant `WatchStartScreen.logFoodLabel`;
group `S-32301 the Start screen's food button reads Nutrition`, test
`test/wear_screen_reader_labels_test.dart`). In a workout each logging value
is one phrase — `Load 60.0 kg`, `Reps 8` — beside its unchanged `Less Load` /
`More Load` buttons (group `S-32304 the logging rows speak one phrase`, also
in pounds: `S-32304 the rows speak the phone's pounds unit`). The rest clock
reads `Rest time` with the elapsed time in words — hours, minutes, seconds,
singular for 1, `0 seconds` at 0 — built by `WatchSpokenText.duration`
(group `WatchSpokenText.duration (S-32302)`, `test/wear_spoken_text_test.dart`;
on screen, group `S-32306 the rest clock speaks`); the burned calories are a
separate node and the clock is not a live region, so it does not announce
every second (tests `S-32306 the calories node is separate and not a live
region` and the source guard `S-32306 guard: the rest screen carries no
liveRegion`; the food and rest-burned sentences are built beside their
widgets). The logging header's page count reads `Exercise 2 of 3`
(`WatchSpokenText.page`, group `WatchSpokenText.rating and .page (S-32303)`;
on screen, test `S-32305 the page count reads Exercise 2 of 3`). Each rating
number reads `Rating 3 of 5` with the picked one selected and Confirm's hint
is `Saves your rating` (group `S-32307 the rating speaks`;
`test/wear_effort_rating_screen_test.dart` `S-28509 the numbers are named for
a screen reader` reads the new words). The Finish and Discard question titles
are headings (group `S-32308 the question titles are headings`). Each food row
is one button — `Oatmeal, 285 kilocalories`, `1 kilocalorie` for one —
selected when chosen (group `S-32309 the food rows speak`). The words Apple's
wrist has, Wear says the same: `Rest time`, `Rating n of 5`, `Saves your
rating`, the question headings and `Nutrition`; the page-count sentence and
the food-row sentences are ours. How to hear all of it on a real watch is
[check 40](wear_os_app.md). Not built: screen-reader actions to step a value,
an accessible swipe between exercises; the menu reaches every exercise.

## The menu and rest wording matches the Apple watch (plan 340, group A)

The session menu's exercise list keeps a divider between the exercise rows
and `Add Exercise` (`test/wear_menu_screen_test.dart`: `S-34002 a divider
sits between the exercise rows and Add Exercise`). The rest screen shows a
small `Rest` caption above the effort name — in the ordinary look and in
the always-on look, the caption in the muted colour when the screen is not
dimmed (`test/wear_ambient_screen_test.dart`: `S-34002 the rest screen
shows the Rest caption above the effort name`, `S-34002 the Rest caption
stays in the always-on look`, `S-34002 the caption colour is the muted one
when not dimmed`). The Add Exercise list opened from the menu says, when
empty, `No exercises yet. Sync with your phone.`, while the Start picker
keeps `No exercises yet. Search on the phone and send one over.`
(`test/wear_menu_screen_test.dart`: `S-34015 the Add list, empty, says to
sync with the phone`). The Finish and Discard Session questions list the
action button above `Cancel` (`test/wear_menu_screen_test.dart`: `S-34016
the Finish question lists Finish above Cancel`, `S-34016 the Discard
question lists Discard above Cancel`). The menu still opens from Wear's
own bottom `Menu` button, not Apple's top list icon — a Wear-only keep, a
round screen with the clock in the corner (`test/wear_app_test.dart`:
`S-28120 an active session shows the logging surface with the Menu
button`).

## The picker over a running workout (plan 340, group B)

When the Start exercise picker opens over a workout that already holds
exercises, its first rows are those exercises in the workout's own order,
one row per slot — a superset's second slot has its own row — in the
primary (filled) button style; a tap on one moves the workout to that
exercise and adds nothing, and hands the session back like any pick
(`test/wear_picker_session_rows_test.dart`: `S-34003 the picker lists the
workout's own rows first and never re-offers one`, `S-34003 a tap on the
workout's own row moves to it and adds nothing`, `S-34017 a superset keeps
a row per slot`; a quick double tap on one of those rows moves once,
`S-34003 two taps on the workout's own row inside one frame move once`).
Below them the usual A-to-Z list runs without the exercises the workout
already holds, grouped `Recommended` / `Other` as before (`S-34017 the
session's ladder is the leading rows and the list loses what the ladder
holds`), and a ladder holding the whole list still shows its own rows
instead of the empty-list sentence (`S-34003 a ladder holding the whole
list still shows its own rows, not the empty-list sentence`). With no live
workout — a finished one lends no rows either — there are no leading rows
and the whole list is offered (`S-34017 no running workout: no leading
rows, the whole list`), and a tap on an available row still appends it and
follows (`S-34003 a tap on an available row still appends and follows`).
The menu's Add Exercise list is unchanged: it offers the whole list and a
pick appends a slot at the end, so a superset can still be built
(`S-34018 the Add list offers the whole list and appends at the end`). The
paths behind it are `WatchSessionStartPaths.inSessionRows`,
`availablePickerExercises` and `selectExercise(slotId)`
(`lib/watch/start/watch_session_start_paths.dart`), the screen is
`WatchExercisePickerScreen` (`lib/watch/start/watch_exercise_picker.dart`),
and the jump refuses a slot that is gone (`S-34017 selectExercise moves to
a held slot and refuses a gone one`); this is Apple's
`WatchExercisePickerView` behaviour. The older order test keeps its title
and changed its body on purpose: `test/wear_exercise_picker_order_test.dart`
`S-31227 800x600 the picker lists the whole list A to Z, the recent and the
phone's order decide nothing` now reads the ladder's own Charlie leading as
a prominent row with the A-to-Z list below it no longer offering Charlie
again.

## The dial and the portion buttons (plan 340, group C)

The Wear drag and rotary turn now takes Apple's fine step: one turn that
completes a detent moves a weight (and an extra weight) by one kilogram or
one pound, and a duration row by one second, the way one Crown click does on
Apple, while the minus and plus buttons keep the quick step (2.5 kg, 5 lb,
5 s) and counts and distance keep their one step
(`WatchMetricStepping.fineStepFor` with the constants `fineKilogramsPerDetent`,
`finePoundsPerDetent` and `fineSecondsPerDetent`,
`lib/watch/logging/watch_metric_stepping.dart`; the `fine` flag on
`WatchLoggingState.adjust` and `_turnField` in
`lib/watch/logging/watch_logging_screen.dart`). Held by
`test/wear_dial_fine_step_test.dart` (`S-34004 the fine step is one unit of
the digit`, `S-34004 the quick step is unchanged`,
`S-34004 adjust takes the fine step only when asked`,
`S-34004 a turn on the weight row moves one kilogram, the buttons move 2.5`,
`S-34004 a turn on a duration row moves one second, the buttons five` — the
period-length row of a sports workout is the one duration row the wrist
dials; holds and timed efforts have none).

Each turn that completes a detent plays one selection click
(`WatchHaptics.playDetent`, whose `SystemWatchHaptics.playDetent` is one
`HapticFeedback.selectionClick`) on the logging rows and on the food
portion; a turn too short for a detent plays nothing, and the buttons play
nothing (`test/wear_dial_fine_step_test.dart`: `S-34005 a turn that
completes a detent ticks once, half a detent does not`,
`S-34005 the buttons do not tick`, `S-34005 the food portion ticks per
detent too`, `S-34005 SystemWatchHaptics.playDetent is one selection
click`). Apple's Crown clicks come from SwiftUI's own Crown haptics. How
Wear's selection click feels against Apple's Crown click is owner check 58;
if it is too faint, a native vibration step follows.

The food portion step buttons are named `Less` and `More` — their tooltip
and the name the screen reader speaks — Apple's words, where Wear read
`Less food` and `More food` (`test/wear_dial_fine_step_test.dart`:
`S-34006 the portion buttons are named Less and More`). The portion screen
stays inline on Wear where Apple pushes a screen: a Wear-only keep.

Two items are not built (D-34009, owner to confirm). The New PR banner's
text stays Wear's black-or-white by accent where Apple's is always black:
on the accents the wrist wears whose luminance is below 0.18 black text
reads 3.0 to 4.6:1 and white 4.6 to 7:1, so matching Apple would lower
legibility, and the design system forbids relaxing a contrast rule to
match; the existing banner tests guard it
(`test/wear_personal_record_banner_test.dart`). The pager already fades instead of sliding when the system's
reduce-motion flag is on (`test/wear_pager_screen_test.dart`:
`S-28720 with reduced motion the new page only fades`), so the sweep's row
was stale; nothing was changed.

> **Doc freshness** — Derived from `lib/watch/start/` on 2026-11-25. If a claim here disagrees with
> the source, the source wins.
