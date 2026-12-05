# Plan 335 — The Wear wrist stays connected like the Apple wrist: it catches up when the phone comes back, Sync asks for everything, and a dead radio says so (parity sweep 2, gap E)

Status: built, reviewed and committed 2026-11-28; owner checks 51 and 52 on a real watch are open. Seeded 2026-11-27. Base commit: `5152cd7f`. Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Parity sweep 2 (`.work/2026-11-27-parity-sweep/findings.md`); owner direction 2026-11-27: everything except the calorie difference should match the Apple Watch. Dart on the wrist; the Wear data layer plugin already reports reachability. No wire change.

## What the sweep found

Four differences, each cited in scout sheets 1 and 5. (1) With the app open, the phone coming back in range catches the Apple wrist up by itself (`ContentView.swift` 283-293, plan 96); the Wear callback only redraws (`wear_app.dart` 397-402 `_reachabilityChanged`) and a catch-up happens only on resume or a tap. (2) The Apple Sync button asks for everything (`sync(reconnect: false)`, `ContentView.swift` 417, plan 62: the way out when the phone's 'nothing changed' answer is wrong); Wear's asks only for what changed (`sync(reconnect: true)`, `wear_app.dart` 487). (3) A radio that cannot come up shows 'Phone link unavailable. Restart the watch app.' on Apple (`ContentView.swift` 291-295 `onLinkProblem`); a Wear radio that cannot come up is silent. (4) The Syncing row shows only before the first-ever sync on Apple (plan 55 A-4) but on every launch and resume catch-up on Wear.

## What the user will see

With the app open and the phone returning to range, the watch refreshes by itself. The Sync button always does a full refresh. When Google Play services or the radio are unavailable the Start screen says so in Apple's words. The Syncing row appears only while the first sync is pending.

## Goal and acceptance

The four behaviours match Apple's. Acceptance: S-33501..S-33506 green and each guard red without its change; `flutter analyze` at most 174 issues, 0 errors; Docs delta applied. Not provable here: the radio's real behaviour (owner checks 51 and 52).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-33501 | `_reachabilityChanged` also, when the phone became reachable, opens the first-sync spinner only if no catalog was ever synced and starts the same gated catch-up the resume path runs (`_catchUp`); not awaited; the gate and the in-flight guard stay in the orchestrator. | `wear_app.dart` 397-402, 290-296; `ContentView.swift` 283-293 |
| D-33502 | The Sync button calls `sync(reconnect: false)`: it asks for everything, with no `since`; automatic catch-ups keep asking for what changed. | `wear_app.dart` 487; `ContentView.swift` 417 |
| D-33503 | The data-layer plugin status already carries `supported` (false without Google Play services, `OmniTrainWatchLinkPlugin.kt` 245-251); the wrist maps `supported == false` to a link-problem flag and the Start screen shows 'Phone link unavailable. Restart the watch app.' under the same conditions Apple shows it (it blocks starting from the phone's routine, `WatchStartView` link-problem line). | `ContentView.swift` 291-295; `watch_link_state.dart`; `wear_watch_transport.dart` |
| D-33504 | The Syncing row shows while a sync is pending and no catalog has ever been synced (`paths.syncedAt == null`); a later catch-up shows nothing, as on Apple. | `WatchSyncProgress.swift`; `watch_sync_progress.dart` |

## Input-reality checklist

- **Writers/units.** as the decisions say; no new unit on the wire.
- **Lifecycle.** the behaviour must hold across an app kill and relaunch and a session ended on the phone.
- **Settings changing while open.** the phone toggles (units, rest ping, accent) do not change this behaviour.
- **Time edges.** instants are UTC arithmetic; a clock jump or DST change moves nothing.
- **Load cost.** no new work per tick beyond what the decisions name.
- **Wording.** only the words Apple uses; none invented.
- **Slot competition.** no screen gains or loses a control other than the ones named.

## Scenarios

Fixtures: `test/wear_start_connection_test.dart` and `test/wear_app_test.dart` rigs (copy the transport fake and the shell pump); plain `test()` or `testWidgets` with explicit pumps.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-33501 | the transport flips from unreachable to reachable while the shell is open, with no catalog synced and then with one | a catch-up runs once (a second flip while in flight does nothing); the spinner shows only for the no-catalog case | the callback only redraws |
| S-33502 | the Sync button tapped with a catalog already held | the request carries no `since` | it sends the delta |
| S-33503 | the automatic resume catch-up with a catalog held | still carries `since` (what changed) | it guards the unchanged half: passes before and after by design |
| S-33504 | a status with `supported: false` | the Start screen shows 'Phone link unavailable. Restart the watch app.' and the phone-routine start is blocked as on Apple; with `supported: true` nothing shows | the sentence is not built |
| S-33505 | a launch catch-up with a catalog held | no Syncing row; a first launch with none shows it | it shows on every catch-up |
| S-33506 | a source guard on `wear_app.dart` | contains the whole statements for the reachable branch and `reconnect: false` in the button path | neither exists |

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-watch` | `lib/watch/app/wear_app.dart`, `lib/watch/start/watch_start_screen.dart`, `lib/watch/start/watch_sync_progress.dart` and the link-state plumbing the grep names; new `test/wear_connection_parity_test.dart`; exact code in the brief | serial |
| P2 | `crew-docs-keeper` | docs, plan evidence | after the lead's mutation pass |

## Docs delta

Stale-term sweep (`grep -rIn "reconnect: true\|asks only for what changed" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): the keeper checks `docs/wear_os_app_start.md` and adds MODIFIED rows with exact Old markers before the build. Owner checks 51 (out of range and back with the app open) and 52 (Sync after the phone's catalog changed) are written together.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_parity_checks.md` | ADDED | - | 51. (owner) on a real Wear watch and phone: walk away from the phone | S-33501 (owner check) |
| `docs/wear_os_app_start.md` | MODIFIED | catch-up opens the same window, so the row shows for it too | catch-up of a wrist with no catalog yet opens the same window | S-33505 |
| `docs/wear_os_app_start.md` | MODIFIED | What is NOT built here: the same notice on the exercise menu, the | Staying connected like the Apple wrist (plan 335) | S-33501 |
| `docs/wear_os_app_verification.md` | ADDED | - | test/wear_connection_parity_test.dart | S-33501 |

## Progress

- [x] P1 shell, Start screen, tests
- [x] P2 docs, review, full suite, commits
- [ ] Owner checks 51 and 52

## Assumption Log

- A-1: The 'Health access is off' line of the same Start screen belongs to the permissions plan (339), not here.
- A-2: A Wear data-layer status has no separate 'link problem' signal; `supported == false` is the nearest honest equivalent and is Android-specific (Wear OS with Google Play services is the only supported target).
- A-3: S-33501..S-33506 and D-33501..D-33504 are unused (grep 2026-11-27).
