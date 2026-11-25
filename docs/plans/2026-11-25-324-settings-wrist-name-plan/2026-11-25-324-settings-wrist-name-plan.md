# Plan 324 — The phone's Settings names the watch it talks to: `Wear OS watch` on Android, `Apple Watch` on iOS (series 310-314 follow-up, audit item 9)

Status: built, reviewed and committed 2026-11-25 (seeded 2026-11-25), one builder run. Base commit: `3550a253` (the seed; code base `a1fe59a1`). Analyze baseline: 174 issues, 0 errors (re-measure before the build). Owner default taken 2026-11-25 ("Settings label"): label by platform, the Android words being `Wear OS watch` (row) and `WEAR OS WATCH` (section title). This is a user-visible wording change on Android only; the owner confirms the words at acceptance.

## What the audit found

Settings has one read-only row for the watch, under a section titled `APPLE WATCH` (`settings_screen.dart` 177) with the row label `Apple Watch` (1057). Since plan 280 the Android build has a real watch link too (`platform_watch_transport_factory.dart`: iOS and Android get a transport, the same `WatchLinkState` feeds the row), so an Android phone with a Wear OS watch shows `APPLE WATCH` / `Apple Watch` / `Connected`. Nothing else on the phone's screens names the watch by brand: the other Settings strings say just "watch" (`Periodic reminder during rest, on phone and watch`, the rest-ping sound line), and the status words (`Connected`, `Not reachable`, `Not paired`, `Watch app not installed`) are neutral. So the section title and the row label are the only two strings to change. The phone can only ever have one kind of wrist: an iPhone talks to an Apple Watch and an Android phone to a Wear OS watch, so the platform decides (the same rule as the transport factory), with no need to ask the watch.

## Goal and acceptance

On an Android phone Settings shows the section `WEAR OS WATCH` with the row `Wear OS watch`, its status and last-synced lines unchanged; on an iPhone it still shows `APPLE WATCH` / `Apple Watch`. Platforms that have no link state show no section, as today.

Acceptance: S-32401 and S-32402 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; the settings and watch-link readers green; Docs delta applied. Not provable here: owner check 41 (an Android phone with a paired Wear OS watch).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-32401 | `WatchLinkState` gains an optional constructor parameter `TargetPlatform? platform` (default `defaultTargetPlatform`, read once) and two getters: `String get wristName` = `'Wear OS watch'` for `TargetPlatform.android`, else `'Apple Watch'` (iOS and every other platform keep today's wording); `String get sectionTitle` = `wristName.toUpperCase()`. The state already describes "where the watch stands", so the name lives with it; the screen stays free of platform checks. | `watch_link_state.dart` 15-30, 56-62; `platform_watch_transport_factory.dart` 29-45 |
| D-32402 | `SettingsScreen`: the section title is `OmniCardHeader(title: widget.watchLinkState!.sectionTitle)` (no longer `const`), the row label is `widget.state.wristName`. The `// ── APPLE WATCH ──` banner comment and the doc comment at line 43 say "the watch's status row". | `settings_screen.dart` 43, 177, 1025, 1057 |
| D-32403 | Technical, stated not asked: the three existing test helpers that build a `WatchLinkState` and then assert `APPLE WATCH` / `Apple Watch` pass `platform: TargetPlatform.iOS`, because Flutter's test default platform is Android and those tests pin the iOS wording; no other test is touched. The Android wording is asserted in a new file. | `test/settings_watch_status_test.dart` 118-124; `test/settings_diagnostics_test.dart` 273-280 |
| D-32404 | Not in this plan, recorded: on Android the plugin reports `paired` and `appInstalled` both as "a peer node that has our capability exists" (`OmniTrainWatchLinkPlugin.kt` 240-248), so a Wear watch without the OmniTrain app reads `Not paired`, never `Watch app not installed`; the comments in `app.dart`, `home_screen.dart` and `watch_sync_wiring.dart` that say "APPLE WATCH section" are doc comments and stay. The Apple QA doc `docs/watch-app-setup-and-qa.md` 854 describes the iPhone row and stays. | `OmniTrainWatchLinkPlugin.kt` 240-248 |

## Input-reality checklist

- **Writers/units.** None: a constant per process, derived from the platform. No stored value, no unit.
- **Lifecycle.** `defaultTargetPlatform` cannot change while the app runs; it is read once at construction. The state is built in `watch_sync_wiring.dart` 462 with no platform argument, so production follows the real platform.
- **Settings changing while open.** None.
- **Time edges.** None.
- **Load cost.** Two string getters.
- **Wording.** Android: `WEAR OS WATCH` (section, upper case like every section title) and `Wear OS watch` (row). The status and last-synced words are shared and neutral. "Wear OS" is Google's own name for the platform and already appears in the repo's Wear docs. The new title is 13 characters against `APPLE WATCH`'s 11; the test checks it at 360 dp for overflow.
- **Slot competition.** The section sits between WORKOUT and HEALTH and carries the Diagnostics row under it (S-6913, S-14315): the order is unchanged and re-asserted on Android.

## Scenarios

Fixtures: `test/settings_watch_status_test.dart`'s `_Source`, `_connected`, `makeWatchLink` and its screen pump (copy the blocks into the new file, do not import); `MockWorkoutRepository`; for screen tests `tester.view` sizes set the way that file does. A platform override in a widget test uses `debugDefaultTargetPlatformOverride` and resets it in the test body's `addTearDown` (Flutter's invariant check fails the test otherwise). State tests are plain `test()`.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-32401 | `WatchLinkState(platform: TargetPlatform.android)`, `iOS`, `macOS`, `fuchsia`; then no platform argument under `debugDefaultTargetPlatformOverride` set to android and to iOS (reset after) | android: `wristName` `Wear OS watch`, `sectionTitle` `WEAR OS WATCH`; iOS, macOS, fuchsia: `Apple Watch` / `APPLE WATCH`; with no argument the name follows the override | the getters do not exist |
| S-32402 | the Settings screen with a connected link state built with `platform: TargetPlatform.android`: then with `iOS`; for each, a source that says not paired | Android: `find.text('WEAR OS WATCH')` and `find.text('Wear OS watch')` one widget each, `find.text('APPLE WATCH')` and `find.text('Apple Watch')` none; `Connected` and `Last synced just now` still shown; the section sits after WORKOUT and before HEALTH (positions compared as S-6913 does; the Diagnostics row's place under the section is S-14315's, which does not depend on the title); no overflow at 360x800. iOS: the old words, none of the new. Not paired on Android reads `Not paired` under the new label | the row and the title are the literal strings `Apple Watch` / `APPLE WATCH` |

Readers of the changed code: `test/settings_watch_status_test.dart`, `test/settings_diagnostics_test.dart`, `test/settings_diagnostics_watch_log_test.dart` (builds a state; asserts no brand text, confirm by grep and leave it), `test/watch_link_state_test.dart`, `test/rest_ping_gate_wiring_test.dart`, `test/watch_sync_wiring_test.dart` or the nearest wiring test (grep `WatchLinkState(` and `watchLinkState:` in `test/` before the build), `test/docs_indexing_contract_test.dart`. Grep `S-3240` and `D-3240` in `test`, `docs`, `watch`, `lib` before numbering: empty on 2026-11-25.

Mutation pass by the lead: the Android branch inverted; the platform default replaced by a constant; `sectionTitle` not upper-cased; the row label back to the literal; the header back to the literal; iOS or another platform falling into the Android words; the platform read on every call instead of once is NOT a mutant (equivalent: the platform is constant).

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-app` (phone state, features and tests; `crew.md` line 34) | `lib/state/watch/watch_link_state.dart`, `lib/features/settings/settings_screen.dart`, `test/settings_watch_status_test.dart` and `test/settings_diagnostics_test.dart` (the helper constructions only), new `test/settings_watch_wrist_name_test.dart` (S-32401, S-32402); exact code in the brief; no full suite | serial, one run |
| P2 | `crew-docs-keeper` | `docs/theme_and_settings.md`, `docs/state_management/watch_surface_transport.md`, `docs/state_management/watch_diagnostics.md`, `docs/wear_os_app_phone_settings.md`, `docs/wear_os_app.md` (one pointer line), plan evidence | after the lead's mutation pass; the brief names the owner-check list (41) |

## Docs delta

Stale-term sweep (`grep -rIn "APPLE WATCH\|Apple Watch" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): the phone-Settings hits are `docs/theme_and_settings.md` 119-120 and `docs/state_management/watch_diagnostics.md` 116 (MODIFIED); `docs/theme_and_settings.md` 231 ("With an Apple Watch connected, the next launch after a restore sends...") is about iOS behaviour and stays; `docs/watch-app-setup-and-qa.md` and the Apple docs describe the iPhone and stay.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/theme_and_settings.md` | MODIFIED | The APPLE WATCH section is the watch's status readout | The APPLE WATCH section (WEAR OS WATCH on an Android phone) is the watch's status readout | S-32402 |
| `docs/theme_and_settings.md` | MODIFIED | one `Apple Watch` row, not tappable | one `Apple Watch` row (`Wear OS watch` on Android), not tappable | S-32402 |
| `docs/state_management/watch_diagnostics.md` | MODIFIED | Settings, in the APPLE WATCH section, has a `Diagnostics` row | Settings, in the watch section (APPLE WATCH on iOS, WEAR OS WATCH on Android), has a `Diagnostics` row | S-32402 |
| `docs/state_management/watch_surface_transport.md` | MODIFIED | frame, and which persists | which names the wrist by the phone's platform | S-32401 |
| `docs/wear_os_app_phone_settings.md` | ADDED | - | 41. (owner) on an Android phone with a paired Wear OS watch | S-32402 (owner check) |
| `docs/wear_os_app.md` | ADDED | - | 41. (owner) on an Android phone with a paired Wear OS watch: see | S-32402 (owner check) |

`docs/wear_os_app.md` is 51,987 bytes of its 52,428 byte band: it gets ONE pointer line under 150 bytes (the check text lives in the phone-settings page, 15,160 bytes). If the keeper reports it over the band, stop and split a whole section before committing.

## Progress

- [x] P1 state getters, Settings strings, tests; mutation pass 9 of 9 killed
- [x] P2 docs, review, full suite, commit
- [ ] Owner check 41 (an Android phone with a paired Wear OS watch)

## Assumption Log

- A-1 (lead, 2026-11-25): "Wear OS watch" is the plain Google name; the owner may prefer a neutral `Watch` (both platforms) instead: then D-32401 returns `Watch` for both and S-32401/S-32402 collapse into one case. Confirm at acceptance.
- A-2: the platform, not the connected device, decides: an iPhone can only pair an Apple Watch and an Android phone only a Wear OS watch.
- A-3: scope guard (`pr-scope-guard`): about 20 production lines in two files plus three test files; one unit, one builder run.
- A-4: D-32404's `Not paired` on Android when the Wear app is missing is a separate, user-visible finding (the status never says `Watch app not installed` on Android); not built here, offered to the owner as a follow-up.
- A-5: S-32401, S-32402 and D-32401..D-32404 are unused (`grep -rn "S-3240\|D-3240" test docs watch lib` empty, 2026-11-25).
