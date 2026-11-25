# Plan 325 — An Android phone says `Watch app not installed` when the Wear watch is there but has no OmniTrain app (audit item 9 follow-up, found by plan 324)

Status: built, reviewed (one Blocker, a false test-header claim, fixed) 2026-11-25; the Kotlin was NOT compiled here (no Android SDK on this Mac, the two APK builds exited 1 on `No Android SDK found`). Base commit: `059664b4`. Analyze baseline: 174 issues, 0 errors (re-measure before the build). Owner default taken 2026-11-25 ("Seed it"): fix the status the Android phone reports; sending behaviour is not touched.

## What the audit found

Plan 324 recorded that on Android a Wear watch without the OmniTrain app reads `Not paired`. Reading the plugin again for this plan shows the truth is wider and worse, so that sentence (in `docs/wear_os_app_phone_settings.md`, "Not built, recorded") is corrected here. The Android plugin (`packages/omnitrain_watch_link/android/src/main/kotlin/dev/sasha/omnitrain/watch_link/OmniTrainWatchLinkPlugin.kt`) finds the peer in two steps (`resolvePeer`, 267-283): first the nodes that declare the OmniTrain capability (`omnitrain_wear`, declared by the watch app's `wear.xml`), and when that list is empty, as a fallback for "an install that predates the capability", every connected node. Both paths end in `applyNodes` (286-293), which sets one field, `peerNodeId`, and `statusMap` (245-251) reports `paired` AND `appInstalled` from that single field. Four situations follow:

| Situation | What the phone's Settings shows today | What is true |
|---|---|---|
| watch near, OmniTrain app installed | `Connected` | right |
| watch out of range, app installed (the capability list still names it, FILTER_ALL) | `Not reachable` | right |
| watch near, paired to the phone, NO OmniTrain app | **`Connected`** (the fallback picks up the connected node, `isNearby` is true, so `reachable` is true) | wrong: the app is not there |
| watch out of range or off, no app | `Not paired` | a limit of the platform: with no capability and no connection the data layer cannot see the watch at all |

So an Android user who has not installed the watch app is told the watch is connected; the `Watch app not installed` row the phone already knows how to draw (`WatchLinkPhase.appNotInstalled`, S-6911) can never appear on Android. The Dart side is correct: `WatchLinkState.phase` returns `appNotInstalled` whenever `paired` is true and `appInstalled` is false, whatever `reachable` says (`watch_link_state.dart` 47-54). Only the plugin's mapping is wrong.

## Goal and acceptance

On an Android phone with a Wear watch connected and no OmniTrain app on it, Settings says `Watch app not installed`. With the app installed it still says `Connected` (near) or `Not reachable` (away); with no watch the platform can see it still says `Not paired`. Sending frames behaves exactly as before: `reachable`, `peerNodeId`, `peerNearby`, `sendMessage` and the reachability events are not changed.

Acceptance: S-32501 and S-32502 green and the guards red without the change; the mutation pass on the Kotlin text kills every mutant; `flutter build apk --debug --flavor phone` and `--flavor wear -t lib/watch/wear_main.dart` build (the lead runs them); `flutter analyze` at most 174 issues, 0 errors; Docs delta applied. Not provable here: owner check 42 (a real Android phone with a connected Wear watch that does not have the app).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-32501 | The plugin gains `private var peerHasApp = false` next to `peerNodeId` / `peerNearby` (line 145), with a short doc comment: true when the peer was found through the OmniTrain capability, or when the capability lookup could not be answered (nothing is known, so the old assumption stands); false only when the capability lookup SUCCEEDED and named nobody while a connected node exists. | `OmniTrainWatchLinkPlugin.kt` 145, 245-251, 267-293 |
| D-32502 | `statusMap` reports `"appInstalled" to peerHasApp`. `"paired"`, `"reachable"`, `"supported"`, `"activated"` are unchanged. | `OmniTrainWatchLinkPlugin.kt` 245-251 |
| D-32503 | New `private fun applyCapability(nodes: Set<Node>)`: when `nodes` is empty it calls `connectedPeers(appMissing = true)`, else `applyNodes(nodes)`. `resolvePeer`'s success branch and the capability listener (206-208) both call it, so a later uninstall of the watch app is seen the same way as a cold start. `resolvePeer`'s failure branch calls `connectedPeers(appMissing = false)`. | `OmniTrainWatchLinkPlugin.kt` 206-208, 267-283 |
| D-32504 | `connectedPeers(appMissing: Boolean)` passes the flag to `applyNodes(nodes, appMissing)`; its failure branch is `applyNodes(emptySet())`. `applyNodes(nodes: Set<Node>, appMissing: Boolean = false)` sets `peerHasApp = peerNodeId != null && !appMissing` after `peerNodeId`, before `emitState()`. Everything else in `applyNodes` is unchanged (the nearby choice, `peerNearby`, `reportReachability`). | `OmniTrainWatchLinkPlugin.kt` 280-293 |
| D-32505 | No Dart production change: `WatchLinkState.phase` already ranks `appNotInstalled` above `reachable`; no wire change; the iOS plugin is untouched (`WCSession.isWatchAppInstalled` is the real thing there). The watch side runs the same plugin; no Dart wrist code reads `appInstalled` (grep `appInstalled` in `lib/watch/`: empty), so the watch's own status is unaffected. | `watch_link_state.dart` 47-54; `watch_connectivity_channel.dart` 39 |
| D-32506 | Technical, stated not asked: the Kotlin is proved three ways, since no Flutter test runs it: Dart source guards on the exact statements (the repo's way, `test/wear_os_config_test.dart`), the lead's mutation pass on the Kotlin text, and the lead's two APK builds; behaviour on a device is owner check 42. The guards assert whole statements, never a substring (an `if` without its brace, a `peerHasApp` mentioned in a comment). | `test/wear_os_config_test.dart` 59-100 |
| D-32507 | Recorded, not changed: with no capability and no connection the data layer cannot tell "no watch" from "watch without the app", so a watch that is far away or switched off and has no app still reads `Not paired`; and a watch whose capability has not propagated yet (the first seconds after the watch app is installed) reads `Watch app not installed` until the capability listener fires. | `OmniTrainWatchLinkPlugin.kt` 206-210 |

## Input-reality checklist

- **Writers/units.** The plugin's own callbacks (the capability lookup, the capability listener, the connected-nodes lookup) all run through `applyNodes` on the main handler, one writer; no unit.
- **Lifecycle.** `resolvePeer` runs at attach (line 176) and the listener keeps the state current; the flag is reset on every `applyNodes`, so a new answer replaces the old one. The plugin detaching leaves the last answer, as `peerNodeId` does today.
- **Settings changing while open.** The user installing the watch app while Settings is open: the capability listener fires with the node, `peerHasApp` becomes true and `emitState()` sends the new status, which `WatchLinkState` already redraws (S-6914 pattern). Uninstalling: the listener fires empty, the fallback marks the app missing.
- **Time edges.** The capability can lag an install by a few seconds (D-32507): `Watch app not installed` may show briefly right after installing, then the row corrects itself.
- **Load cost.** One extra boolean; the empty-capability branch makes the same `connectedNodes` call as today's fallback.
- **Wording.** The phone's existing words only (`Watch app not installed`); no new string.
- **Slot competition.** The same row, the same trailing status text; the row's other lines are unchanged.

## Scenarios

Fixtures: the plugin source as text, read as `test/wear_os_config_test.dart` reads it (`_read(...)`, path `packages/omnitrain_watch_link/android/src/main/kotlin/dev/sasha/omnitrain/watch_link/OmniTrainWatchLinkPlugin.kt`); for the Dart premise case `test/watch_link_state_test.dart`'s own `build()` and source. All plain `test()`.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-32501 | the plugin source: the `statusMap` function body; the `applyNodes` function body; the `applyCapability` function; the `resolvePeer` function; the capability listener lambda; the `connectedPeers` function | `statusMap` contains the exact statements `"paired" to (peerNodeId != null),` and `"appInstalled" to peerHasApp,` and no longer `"appInstalled" to (peerNodeId != null),`; `applyNodes` contains `peerHasApp = peerNodeId != null && !appMissing`; `applyCapability` contains `connectedPeers(appMissing = true)` in its empty branch and `applyNodes(nodes)` in the other; `resolvePeer` calls `applyCapability(info.nodes)` on success and `connectedPeers(appMissing = false)` on failure; the capability listener calls `applyCapability(info.nodes)`; `connectedPeers` takes `appMissing: Boolean` and passes it on | `appInstalled` is the same expression as `paired` |
| S-32502 | the same text: the status `reachable` and the send gate | `"reachable" to (peerNodeId != null && peerNearby),` is unchanged and `sendMessage` still gates on `peerNearby` (the whole statement that begins `if (nodeId == null` and ends `!peerNearby) {`) (a guard against the fix being "fixed" into a send change) | it goes red only when the change is widened into a send change (the mutants that put `peerHasApp` into `reachable` or the send gate fail it, because nothing else pins those two statements); on the intended change most of its guards pass before and after, by design (D-32501); the one exception is the count of `peerHasApp` inside `statusMap`, which is 0 on the base and 1 after |
| S-32503 | `WatchLinkState` over a source that says `paired: true, appInstalled: false, reachable: true` (the exact shape the fixed plugin now sends for a connected watch without the app) | `phase == WatchLinkPhase.appNotInstalled` and `statusLabel == 'Watch app not installed'` | it goes red only if the Dart ranking regresses (a premise pin, because the Dart side already ranks `appNotInstalled` above `reachable`, so it passes before and after the plugin change and would hide the Android fix if it broke) |

Readers of the changed code: `test/wear_os_config_test.dart`, `test/watch_link_start_up_read_test.dart` and `test/wear_diagnostics_send_test.dart` (they read the plugin source: re-run all three), `test/wear_queue_newest_test.dart`, `test/watch_link_state_test.dart`, `test/settings_watch_status_test.dart`. Grep `S-3250` and `D-3250` in `test`, `docs`, `watch`, `lib`, `packages` before numbering: empty on 2026-11-25.

Mutation pass by the lead, on the Kotlin text (the guards must kill each): `appInstalled` back to `peerNodeId != null`; `peerHasApp` set from `peerNodeId != null` only; the empty branch of `applyCapability` calling `applyNodes(nodes)`; `connectedPeers(appMissing = true)` in the failure branch of `resolvePeer`; the listener calling `applyNodes(info.nodes)` directly; `appMissing` ignored in `applyNodes`; `reachable` changed to include `peerHasApp`; the send gate changed to `peerHasApp`.

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-watch` (write ceiling includes `packages/**`) | `packages/omnitrain_watch_link/android/src/main/kotlin/dev/sasha/omnitrain/watch_link/OmniTrainWatchLinkPlugin.kt` (D-32501..D-32504), new `test/android_link_status_source_test.dart` (S-32501, S-32502), `test/watch_link_state_test.dart` (one added case, S-32503); exact Kotlin in the brief; no full suite | serial, one run |
| P1b | lead | `flutter build apk --debug --flavor phone` and `flutter build apk --debug --flavor wear -t lib/watch/wear_main.dart`, then the mutation pass | after P1 |
| P2 | `crew-docs-keeper` | `docs/wear_os_app_phone_settings.md`, `docs/wear_os_app.md` (one tiny edit), plan evidence | after the lead's mutation pass; the brief names the owner-check list (42) |

## Docs delta

Stale-term sweep (`grep -rIn "peer node with our capability\|reads .Not paired.\|never .Watch app not installed" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): the one live hit is `docs/wear_os_app_phone_settings.md` 279-281, the plan 324 sentence this plan corrects (MODIFIED). The plan 324 plan file itself (D-32404, A-4) is history and keeps its words; this plan's "What the audit found" is the correction.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_phone_settings.md` | MODIFIED | Not built, recorded: on Android the plugin reports `paired` and `appInstalled` | On Android the plugin reports `appInstalled` from whether the OmniTrain capability named the peer | S-32501 |
| `docs/wear_os_app_phone_settings.md` | ADDED | - | 42. (owner) on an Android phone with a Wear watch connected | S-32501 (owner check) |
| `docs/wear_os_app.md` | MODIFIED | 41. (owner) on an Android phone with a paired Wear OS watch: see | 41. and 42. (owner) on an Android phone with a paired Wear OS watch: see | S-32501 (owner check) |
| `docs/wear_os_app_verification.md` | ADDED | - | `test/android_link_status_source_test.dart` | S-32501 |

`docs/wear_os_app.md` is 52,110 bytes of its 52,428 byte band: the edit adds about 10 bytes. The keeper must also say, in the phone-settings section, which of the four situations (the table above) each status covers, and that the last row (watch away, no app) is a platform limit.

## Progress

- [x] P1 Kotlin change, source guards, the Dart premise case (9 guard tests + S-32503; five-file reader set +76)
- [ ] P1b both APK builds: NOT RUN, no Android SDK (owner or a machine with the SDK runs `flutter build apk --debug --flavor phone`)
- [x] P1b mutation pass: 12 of 12 mutants killed
- [x] P2 docs, review
- [ ] full suite, commit
- [ ] Owner check 42 (a real Android phone, a Wear watch connected without the OmniTrain app, then with it)

## Assumption Log

- A-1 (lead, 2026-11-25): plan 324's note ("a Wear watch without the app reads `Not paired`") was half right: that holds when the watch is away or off; with the watch near it reads `Connected`. Read from the code, not yet seen on a device; owner check 42 confirms it before and after.
- A-2: only the reported status changes; sending is deliberately left alone (the connected-nodes fallback still lets frames go to a watch that has the app but predates the capability). If the owner would rather the phone stop sending to a watch with no app, that is a separate, observable change.
- A-3: `CapabilityClient.FILTER_ALL` names capable nodes whether or not they are near, which is why an away watch with the app still reads `Not reachable`; this is Google's documented meaning and the plugin's current behaviour, not something this plan changes.
- A-4: scope guard (`pr-scope-guard`): about 15 Kotlin lines in one file plus a new guard test and one test case; one unit, one builder run, the lead's two APK builds.
- A-5: S-32501..S-32503 and D-32501..D-32507 are unused (`grep -rn "S-3250\|D-3250" test docs watch lib packages` empty, 2026-11-25).
