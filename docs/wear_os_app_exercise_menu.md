# The Wear OS App: the exercise menu

> Doc freshness — derived from source (`lib/watch/`), 2026-12-01. If a claim here disagrees with `lib/`, `lib/` wins.

This page was the "The exercise menu" section of [The Wear OS App](wear_os_app.md); it moved whole, unchanged, to keep that page under the docs size ceiling.

`WatchMenuScreen` (`lib/watch/logging/watch_menu_screen.dart`) is the wrist's
session menu, the Dart counterpart of the Apple client's `WatchMenuView`, built
on `WatchMenuState` in the same directory. It lists one row per exercise in
ladder order — the exercise's name, with `N logged` under it when N is above
zero and never a `0 logged` — and marks the current exercise, which the screen
draws as the prominent row (`test/wear_menu_screen_test.dart`
`S-28122b the current exercise is the prominent row`); the rows and counts are
`WatchMenuState.rows` (verified by `test/watch_menu_state_test.dart`
`S-28110 rows are the ladder in order, with the position and the counts`).
There is no remove control: a removal arrives only when the phone removes an
exercise, and the row is gone within a second
(`test/wear_menu_screen_test.dart`
`S-28122 the menu lists the ladder, the actions, and no remove control`,
`S-28133 a slot the phone removed vanishes, and its stale row tap does nothing`,
`S-28135 a session whose only slot was removed keeps its actions`). The
menu's End
ends through the effort-rating state when the shell wires one (D-28503).
It ends the session and asks the question when one is owed
(`test/wear_effort_rating_screen_test.dart`
`S-28513 the menu's End goes through the rating state`).

While a hold, a round or a timed (elapsed) work clock runs, the exercise rows
are disabled and the caption `An effort is running` says why; a running rest
never locks them, and the three actions are never disabled (the lock's halves
by `test/watch_menu_state_test.dart`
`S-28112a a running elapsed clock locks the menu`,
`S-28112b a running hold locks the menu`,
`S-28112c a running round locks the menu`,
`S-28112d a running rest never locks the menu`,
`S-28112e a stopped work clock never locks the menu`; on the screen by
`test/wear_menu_screen_test.dart`
`S-28127 a running hold shows the caption, locks the rows, spares the actions`,
`S-28127b once the hold stops the menu refreshes and the rows work`).

A tap on a row jumps to that exercise and closes the menu
(`test/wear_menu_screen_test.dart`
`S-28126 tapping a row jumps and closes the menu`; the engine move by
`test/watch_session_menu_engine_test.dart`
`S-28101 selectExercise moves to the named slot and announces it once`).
`Add Exercise` opens the exercise list; the pick is appended at the END of the
ladder and the user stays on the exercise they were on
(`test/wear_menu_screen_test.dart`
`S-28128 Add Exercise appends at the end and keeps the position`; the engine
call by `test/watch_session_menu_engine_test.dart`
`S-28103 addExerciseToEnd appends last and keeps the position`), and the list
ignores a second tap inside the same frame (`S-28134 a double-tap in the Add
list adds exactly one slot`, `S-28134b two picks raced inside one frame add
exactly one slot`: the second tap must not pop the menu under the list either).
The picker's default, which the start screen's free-workout list uses, is
unchanged: its pick still moves to the new exercise (`S-28131 the picker
default follows the pick on a live session`, `S-28131b a keepPosition pick
never moves the session`; the start screen's own call site is not pinned by a
test).

End Session asks Finish Workout? only when a logged effort or a running work clock is there
(verified by `test/wear_menu_screen_test.dart`
`S-28123 End with a logged effort asks Finish, cancels, then finishes`); with
neither it asks the discard question instead (`S-28124 End with nothing logged
asks the discard question`), and the rule's two halves are `hasWorkToSave`
(`test/watch_menu_state_test.dart`
`S-28118a one logged effort gives End something to save`,
`S-28118b a running work clock gives End something to save`,
`S-28118c an untouched session has nothing to save`).
A clock the phone started is not logged by the wrist's End
— the Wear wrist starts no work clock of its own — but a running one still
counts as work to save, so a wrist Discard cannot abandon the phone's copy
(`S-28118b ...` above; the entries a Discard keeps by
`S-28117 Discard abandons the session and keeps the entries`).
`Discard Session` asks `Discard session?` and abandons the session, and the
entries already logged stay in history
(`test/wear_menu_screen_test.dart`
`S-28125 Discard asks first, cancels without change, then abandons`).
The Finish and Discard questions are a full-screen page
rather than a centred dialog, which did not fit a watch (the screen tests above
exercise both questions and their cancel-and-confirm halves; the page is as big
as the app and not a centred dialog: `S-28123c the Finish question is a
full-screen page, not a dialog`; dismissing one
without a button confirms nothing: `S-28123b dismissing the Finish question is
not confirming it`; a phone ending the session closes the question page too:
`S-28129b the phone ending the session closes the question page too`).

The menu closes by the system back gesture, a successful jump, Finish or
Discard, and it closes by itself when the session stops being active — the
phone ended it — after which, and after a Finish or a Discard, the start
surface shows. A refresh once a second is what notices a clock the phone
stopped, a slot the phone removed, or a session the phone ended
(`test/wear_menu_screen_test.dart`
`S-28129 the phone ending the session closes the menu by itself`,
`S-28127b ...`, `S-28133 ...` above).

On a screen under 260 dp tall the logging surface takes a compact look
(the 192 dp and 227 dp watches); a larger screen — the phone-sized
desktop harness, tests at 800x600 — keeps the old layout exactly
(`S-28207 the large layout is unchanged at 800x600`). The compact look:
the value rows are tighter — smaller numerals, step buttons 36 dp, and
the unit joins its label on one line (`Load · kg`,
`S-28208 a compact row joins its label and unit`); the countdown line
and the sensor line share one line (`S-28204 the worst compact header
fits 192x160`); the one button (`Start`, then `Log`) is 40 dp tall (large: 56) and the
shell's `Menu` button 32 dp (the large look: at least 48), with 2 dp
between them (`S-28202 <kind> at <size> dp: Log and Menu are on
screen`, run for all four effort kinds at 227 and 192 dp); if a
crowded header still leaves the rows too little room they scale down
instead of overflowing, the rows never taking the drag away from the
crown or a swipe (`S-28204b the rows scale down inside their space
when the header is crowded`). Nothing overflows on any of the four
effort kinds at 227 or 192 dp
(`S-28201 <kind> at <size> dp lays out without overflow`), `Log` still
logs one set (`S-28206 tapping Log logs exactly one set at 192x192`),
the step buttons and the crown still dial
(`S-28205 the compact rows stay dialable: tap and crown`), and the
rest surface (Next, Menu) fits both sizes
(`S-28207b the rest surface fits at <size> dp`). The compact controls
sit below the 48 dp Wear touch guideline (`Log` 40, `Menu` 32, the
step buttons 36), and the round bezel clips the corners of a
full-width button; both are owner checks on a real watch (item 5 of
"Checks on a watch" below)
(decisions D-28201..D-28207 in plan 282; guarded by
`test/wear_logging_layout_test.dart`). To see the menu without a watch,
`flutter run -d macos -t lib/watch/debug/wear_menu_debug_main.dart`
opens a 227x227 round-clipped window over a running three-exercise session on
an in-memory store, with a Back button and Esc standing in for the watch's
swipe-back; the radio fails quietly there (no native link). It shows layout
and flow, not the round bezel or the watch's pixel density
(verified by `test/wear_os_config_test.dart`, group
`S-28132 the Wear menu harness`,
`is a QA entry point no production file imports`).
