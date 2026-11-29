# The Wear OS App: owner checks for the Apple-parity series

**Scope.** The checks a person with a real Wear OS watch makes for the plans that bring the Wear wrist level with the Apple Watch (parity sweep 2, 2026-11-27). They continue the numbered list in [The Wear OS App](wear_os_app.md) (checks 1 to 43). Each plan adds its own checks here when it lands, starting at 44; none is claimed as run until a person has run it on a watch. What the package tests can show without a watch is listed in [how the wrist is verified without a watch](wear_os_app_verification.md).

Checks 44 to 46 run on the plan 330b screen (the Start/Log button, the readout and the period line); the package tests cover its layout at 227 and 192 dp, and what they cannot show is how it feels on a real watch.

44. (owner) on a real Wear watch: a run. Open a cardio exercise on the wrist: the screen shows 0:00 and a Start button. Start begins the clock; Log saves the time since Start. A distance appears only outdoors with GPS; indoors there is none. Start while a rest is running ends the rest.

45. (owner) on a real Wear watch: a plank. Open an isometric hold on the wrist: the screen shows the Extra load row, then Start, then Log. While the hold runs, the menu is locked.

46. (owner) on a real Wear watch: a period. Open a sports period on the wrist: it shows its length and counts down after Start. One tap at zero; Log saves the period and returns to Start, and the next period needs Start again. The header names the next one (`Period 2`).

47. (owner) on a real Wear watch: kill. Start a run on the watch, force-stop the app from the watch's app list, reopen it: one workout carries on (the watch-face chip and the calories keep counting from the real start instead of restarting), and Health shows one workout. After finishing the session normally nothing is left running. This needs the Android build of the Kotlin change (test/wear_continue_on_kill_test.dart covers the Dart rule and guards the Kotlin text).

48. (owner) on a real Wear watch with GPS and an Android phone: finish an outdoor run on the watch with Write workouts on (switch it off and on once if it was on before this version, so Health Connect asks for distance). The run in Health Connect, or an app that reads it, shows the distance the watch measured; a lift, a hold or a run with no GPS shows none, and a distance typed on the phone is never written.

50. (owner) on a real Wear watch with GPS: a 10-minute outdoor walk beside an Apple watch reads the same distance within GPS noise, and standing still adds nothing (the filter is Apple's: `test/wear_distance_tracker_test.dart`; the real fixes are the part no test can show, and the Kotlin raw event needs an Android build on a machine with the SDK).

51. (owner) on a real Wear watch and phone: walk away from the phone with the watch app open (Start shows `Phone not reachable`), then come back: `Phone connected` returns and the routines refresh without a tap (change a routine on the phone first to see it). Write down how many seconds the watch takes to notice either way.

52. (owner) on a real Wear watch and phone: change the routines on the phone, then tap Sync on the watch: the `Syncing…` row shows and the new routines arrive even if the phone had said nothing changed. On a watch without Google Play services the Start screen ends with `Phone link unavailable. Restart the watch app.`

55. (owner) on a real Wear watch: the taps. Log a set, press Next on the rest screen, confirm Finish, let a round, a hold and a target countdown end, and wait for a rest ping: each is a different tap (a personal best taps differently from a normal log; the rest ping is a short burst of seven; Start taps nothing). A food log plays the same tap as a set log, as on the Apple watch. If the taps feel too faint, say so: a native vibration step follows. (the patterns are fixed in `test/wear_haptics_parity_test.dart`)

56. (owner) on a real Wear watch after weeks of use: launches stay quick and the watch keeps only the newest 20 finished workouts (this is optional: it needs weeks of use or a long-running test watch; the package tests cover the rule: `test/wear_store_prune_test.dart`).

57. (owner) on a real Wear watch with a fresh install: the prompts come before any workout — the first open asks heart rate, then physical activity, one after the other — and the first workout then starts with no heart-rate or activity prompt (only the notifications question at the first start and location at the first exercise that carries distance). Refuse heart rate and the Start screen ends with the Health line; switch the permission on in the watch's settings and reopen the app, and the line is gone. Refusing physical activity alone shows no line, and the workout has no calories. The line reads `Health access is off. Turn it on in the watch's settings.` (Apple's sentence with the place changed to where a Wear user turns it on). Nothing was seen on a real watch (the package tests are `test/wear_permissions_up_front_test.dart`) and the Kotlin is unchanged.

59. (owner) on a real Wear watch and an Android phone: the route stays in Health Connect. After a run with a route, switch the phone offline or close OmniTrain: the route is still in Health Connect in an app that reads routes, and in OmniTrain nothing shows it. Nothing in OmniTrain keeps a copy of the route any more — the copy is deleted once Health Connect has it (`test/wear_route_copy_dropped_test.dart`: `S-34101 a stored route attached at completion leaves no copy`); the only case that loses a map is a rewrite after the route was attached (the session's end later moving, or new measured energy arriving), which writes the workout without one (`test/wear_route_health_sync_test.dart`, group `S-32905 the rewrite paths after the route copy is dropped (plan 341)`: `a moved end deletes and writes, with no second attach`).

> **Doc freshness** — Derived from the parity sweep's findings (`.work/2026-11-27-parity-sweep/findings.md`) on 2026-11-27. If a claim here disagrees with the source, the source wins.
