# Evidence — plan 317 P4 (docs keeper, 2026-11-23)

- What changed: the position echo rule in both engines (Dart `lib/watch/session/watch_session_engine.dart`, Swift `watch/watchos/Sources/WatchSessionEngine/WatchSessionEngine.swift`), one shared contract table `watch/contract/watch_position_echo_contract.json` (11 cases run by both stacks), the `position_kept kept=<slot> echo=<slot>` diagnostics note on both wrists, and the Wear engine's `diagnostics` parameter wired in `wear_main.dart`.
- Lead's observed verification: `flutter analyze` 174 issues, 0 errors (baseline); `test/wear_position_echo_test.dart` 36 tests green; Swift `WatchPositionEchoTests` 11 tests and `WatchHoldSlotAfterJumpTests` 9 tests (V3b green), the whole Swift package 1621 tests, 0 failures.
- Readers changed by the rule: `test/watch_dialled_per_exercise_test.dart` (the phone's pick in the helper now comes after the 10 s window), `test/wear_diagnostics_shell_test.dart` (the engine takes the diagnostics log: 3 occurrences) and Swift `WatchEngineSerialisationTests.testS6502...` (the pick is held against the echo: index 1).
- The other watch/wear Dart readers green; the Hive `test/wear_exercise_list_down_test.dart` S-31220/S-31221 failed once in the batch and pass alone (the known flaky pair).
- Mutation pass by the lead: 14 Wear and 15 Apple mutants, all killed after one tests-only round (five tests added per stack).
- Deviations from the plan: none.
- The Wear `S-31711` asserts the next LOGGED hold (the Wear wrist has no work clock).
- Not built: a wire change, the phone-side symmetric rule, persisting moves across relaunch; owner check 33 needs a real watch.
