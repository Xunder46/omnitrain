# The Wear OS App on a round watch

> Doc freshness — derived from source (`lib/watch/`), 2026-12-01. If a claim here disagrees with `lib/`, `lib/` wins.

A Wear OS watch is usually round; the Apple watch is not. The watch says whether its screen is round once, when the app starts (`isScreenRound`, read by `readWearScreenRound` and held by `WatchScreenShape`, plan 353a), and the screens below lay out for it. A square watch, and any screen that cannot say, keeps the square layout. The Start screen's diamond is described in [The Wear OS App: the Start screen](wear_os_app_start.md); the logging screen's header in [The Wear OS App](wear_os_app.md).

## Buttons and the rest line

The logging screen's `Log` / `Start` button and the rest screen's `Next` button are pulled in to the sides of the face's inscribed square, 28 dp from each edge on a 192 dp watch, so their corners are no longer cut by the circle; the rest screen's top line (`<exercise> · Set n done`) gets the same inset and wraps to its second line instead of being cut at both sides. A square or unknown screen keeps the full width (`WatchRoundInset`, plan 353b; `test/watch_rest_surface_test.dart` S-35310). Seen on the 192 dp emulator: no overflow on the set, hold and rest screens, and `Menu` under them is reachable.

## Lists and fitted screens

The exercise menu and its End / Discard questions, the workout summary, Diagnostics and the food screen keep at least 10 dp at the sides and 28 dp above and below (at 192 dp), so their first and last rows scroll fully inside the circle; the summary's `Done` is pulled in like `Log`. The effort-rating screen, which shrinks to fit, gets the same room and is centred, so the question, the five numbers and `Confirm` all sit inside the circle (plan 353c). The Start screen and the two pickers keep their own 16 dp bezel room from plan 296. A row's rounded corners can still touch the edge while it sits at the very top or bottom of a list; its words are not cut (`WatchRoundInset.listPadding`; `test/wear_round_lists_test.dart` S-35320..S-35322, drawn with Roboto, the watch's own font).
