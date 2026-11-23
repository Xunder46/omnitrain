# The Wear OS App: the Start screen

> Split from [The Wear OS App](wear_os_app.md) on 2026-11-23 to keep that page under the indexing band; the three sections below moved whole.

## The Start screen on a small watch

On a screen shorter than 260 dp the Start screen is one scrolling list: the four modality buttons first, then the planned-workout button when there is one, then the routines, then `Sync`, `Log food`, `Diagnostics` (debug and profile builds) and the `Search on phone` hint, each row after the grid 40 dp tall with a 4 dp gap and 16 dp of room above the first and below the last item for the round bezel (`WatchStartScreen`, plan 296); the planned button is 40 dp there (S-31314 192x192) and the cells are 86 x 61.4 dp at 192 dp, 72 dp tall from 227 dp up (S-31411). On a taller screen the grid, a plan's button and the routines are one scrolling list there too, the grid cells 72 dp and the plan's button 56 dp, with the other buttons pinned under it (S-31411 800x600 the roomy cell and the list order, S-31411 300x300 the roomy layout with every button holds, `test/wear_modality_start_screen_test.dart`) (`test/wear_start_screen_compact_test.dart` for the rest).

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
on every routines answer and already reads the wrist's `session_started`
report that links the plan (both unchanged). The wrist stores the plans as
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
place; S-31405c an ended session does not hold the slot). Backing out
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

> **Doc freshness** — Derived from `lib/watch/start/` on 2026-11-23. If a claim here disagrees with
> the source, the source wins.
