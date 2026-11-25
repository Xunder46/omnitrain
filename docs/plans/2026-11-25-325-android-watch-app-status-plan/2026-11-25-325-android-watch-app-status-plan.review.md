# Review: plan 325

Verdict: CHANGES REQUESTED

Counts: blocker 1 · major 0 · minor 1 · tests: not run here — the brief forbids it; brief-established: the five-file reader set passes (76 tests), the lead's mutation pass killed all 12 mutants, `flutter analyze` baseline 174 issues (not re-measured). No Android SDK on this machine: the Kotlin was read by eye, never compiled.

Diff vs Predicted Files: conforms — exactly the plan's six files (`OmniTrainWatchLinkPlugin.kt`, `test/android_link_status_source_test.dart`, `test/watch_link_state_test.dart`, `docs/wear_os_app.md`, `docs/wear_os_app_phone_settings.md`, `docs/wear_os_app_verification.md`); nothing outside.

## Findings

1. [Blocker] `test/android_link_status_source_test.dart:12` — the header says "the lead's APK builds prove it compiles", but the APK builds could not run (no Android SDK on this Mac; brief facts), and the diff's own docs state the opposite: `docs/wear_os_app_phone_settings.md` check 42 ("the Kotlin change was never compiled in the build environment") and `docs/wear_os_app_verification.md` ("the Kotlin itself is not compiled by any test"). A shipped file claiming verification evidence that does not exist. Fix: reword the last header line to the honest form, e.g. "What the change does on a device is owner check 42; nothing on this machine compiles the Kotlin (no Android SDK)." Guard: none needed beyond the wording; the docs already contradict it.
2. [Minor] plan file `2026-11-25-325-android-watch-app-status-plan.md`, `## Scenarios`, S-32502 row — the plan says the S-32502 guards "pass before and after, by design", but the first test's `RegExp('peerHasApp').allMatches(status), hasLength(1)` guard fails on the base (0 matches before the change, 1 after). The guard itself is sound — it kills the `peerHasApp`-into-`reachable` mutants and pins exactly one occurrence in `statusMap` — only the plan sentence overstates it. Fix: amend the row's "Fails without the change" cell to name that one guard as red on the base too.

## Question 1 — Kotlin read as a compiler would

No error found. `applyCapability(nodes: Set<Node>)` (plugin 289) receives `CapabilityInfo.getNodes()` (platform type, fine); `connectedPeers(appMissing: Boolean)` (297) has no default and every caller passes the flag — grep over `packages/omnitrain_watch_link` shows all callers are in this one file: 281 `connectedPeers(appMissing = false)`, 291 `connectedPeers(appMissing = true)`; `applyNodes` called at 293 (default `appMissing = false`, correct — the capability named them), 299 (flag passed), 300 (`emptySet()`, `peerNodeId` nulls out so `peerHasApp` false). The default argument on `applyNodes` (303) is legal Kotlin; the `main.post` lambda captures the `appMissing` val legally; `peerHasApp` is set after `peerNodeId`, before `emitState()` (D-32504 as written). `reachable` and the `sendMessage` gate are untouched.

## Question 2 — behaviour walk

All four situations and both edge flows produce the plan's status: near+app → `Connected`; away+app (FILTER_ALL still names it) → `Not reachable`; near+no app → capability empty → `connectedPeers(true)` → connected node → `appNotInstalled`; away/off+no app → empty everywhere → `Not paired` (platform limit); lookup failure → `connectedPeers(false)` → old assumption (D-32501); uninstall-while-connected → listener fires empty → `appNotInstalled`; reinstall-while-connected → listener fires with the node → `Connected`. No permanent `Watch app not installed` for a watch that has the app: the declaration lives in the watch APK's `wear.xml`, so an empty capability set with the app installed is only a transient sync artifact that the next capability event or engine re-attach corrects — the same self-correcting class D-32507 records and the doc's "then corrects itself" covers.

## Question 3 — the guards

No case that cannot fail. Every `_body`/`_parens` signature exists verbatim in the plugin (`statusMap`, `applyNodes(...appMissing: Boolean = false)`, `applyCapability`, `resolvePeer`, `connectedPeers(appMissing: Boolean)`, `sendMessage`), and a missing signature fails loudly via `_signatureIndex`'s `expect(index, isNot(-1))`. The `isNot(contains)` guards are all on text the old code really had (`"appInstalled" to (peerNodeId != null),`, `applyNodes(info.nodes)`) or are negative mutants guards (`peerHasApp` in `sendMessage`). The whole-statement rule (D-32506) is met: the `if` guard carries its brace (`if (nodeId == null || !peerNearby) {`), `applyCapability`'s if/else is asserted as a full multi-line block, and the field assertion includes its indentation. `test/watch_link_state_test.dart`: the diff only adds S-32503; no assertion loosened. S-32503's premise is real — `WatchLinkInfo` has that const constructor, and `watch_link_state.dart:50` ranks `appNotInstalled` above `reachable`, `:60` has the label.

## Question 4 — docs

Every sentence stays inside what the code and tests do. Test names all exist: `test/android_link_status_source_test.dart`, `test/watch_link_state_test.dart`, S-32501/S-32502/S-32503 all present. The compile honesty is stated three times (phone-settings paragraph, check 42, verification doc) — the only false claim is the test-header line in Blocker 1. The four-situation table and the platform-limit note the keeper owed are both present. Old-marker sweep: no live hit for "peer node with our capability" / "never `Watch app not installed`" outside `docs/plans/` history; the remaining `reads \`Not paired\`` at `docs/wear_os_app_phone_settings.md:309` is check 41's no-watch case, which is true as written.

## Docs delta

- `docs/wear_os_app_phone_settings.md` MODIFIED (appInstalled from the capability) -> applied
- `docs/wear_os_app_phone_settings.md` ADDED (owner check 42) -> applied
- `docs/wear_os_app.md` MODIFIED (41. and 42.) -> applied
- `docs/wear_os_app_verification.md` ADDED (the new source test, S-32503) -> applied
- Edit the table does not name: `docs/wear_os_app.md` freshness stamp 2026-11-23 → 2026-11-25 -> applied (harmless; keeps the freshness rule)

## Assumption Log rulings

- A-1 ratify — matches the code: the fallback picks the connected node and `isNearby` makes it reachable.
- A-2 ratify — the diff touches only the reported status; `reachable`, `peerNodeId`, `peerNearby`, the send gate and the events are unchanged, and S-32502 pins them.
- A-3 ratify — recorded platform semantics, unchanged by this diff.
- A-4 ratify — the diff is ~15 Kotlin lines, two test files, three docs.
- A-5 ratify — the IDs were unused at seed time; the diff now uses them.

## Scenario coverage

S-32501 -> `test/android_link_status_source_test.dart` · group `S-32501 appInstalled comes from the capability` (7 tests)
S-32502 -> `test/android_link_status_source_test.dart` · group `S-32502 reachable and sending are unchanged` (2 tests)
S-32503 -> `test/watch_link_state_test.dart` · `S-32503 a paired, reachable watch without the app reads appNotInstalled and says so`
