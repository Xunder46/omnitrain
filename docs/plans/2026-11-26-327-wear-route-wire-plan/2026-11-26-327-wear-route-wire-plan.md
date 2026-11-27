# Plan 327 — The Wear wrist sends a run's route on its session end, and the wire accepts it (series 326, PR 326b part 1 of 2)

Status: built, reviewed (APPROVE, one Minor fixed) and committed 2026-11-26; seeded 2026-11-26. Base commit: `a8e0d3bb`. Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Index plan: `docs/plans/2026-11-25-326-wear-route-to-health-connect-plan/` (decisions D-32601..D-32608 stand; D-32608's "326b" is split here into plan 327, this one, and plan 328, the phone storing the route). Owner defaults carried from plan 326: route only in Health Connect, nothing drawn in OmniTrain (D-32601, owner to confirm).

## What the audit found

Plan 326a left the route in memory on the wrist, handed over once by `takeRoute()`. Nothing carries it to the phone, and the phone is the only writer to Health Connect (plan 307). Three facts shape how:

1. **The wrist's `session_end` entry is the carrier.** It already carries the wrist's facts about a finished session (`activeEnergyKcal`, the heart-rate summary), idempotent on `end-<sessionId>`, and the phone's importer already reads it. A new entry kind would touch both validators, the importer's dispatch and the snapshot rules for no gain.
2. **The timing works without waiting.** The wrist captures the end inside the status write (`_captureSessionEnd`, `watch_session_engine.dart` 904-918) BEFORE the shell stops the sensors (`_syncSensors` reacts to the notification after it, `wear_app.dart` 356-382), so the keeper is still open at that instant; and the row is held once written (`if (_heldRecord(...) != null) return`, 913), so the route has to be in the first capture. When a path stops the sensors first, the recorder still holds the route it saved. Both orders are tested.
3. **Both validators must learn the field together.** The phone's validator (`lib/core/sync_protocol/message_validator.dart` `_captureFieldKinds` 138-150) and the Apple package's (`SyncProtocolValidator.swift` 86-97) share one schema and one fixture set and "must agree on the bytes" (`PROTOCOL.md` 35). An unknown field makes the whole `observations_up` frame a rejection, so a wrist that sends `route` to a phone that does not know it loses the entire batch (including the end and its calories). The wire change and the sender ship in one PR, and owner check 43 says to install the phone and watch builds together.

## What the user will see

Nothing yet. The watch app and the phone look exactly as before. After this PR a finished run on a Wear watch sends its route to the phone, which accepts the frame and ignores the route until plan 328.

## Goal and acceptance

A completed Wear session whose recorder holds a qualifying route sends it on the `session_end` entry; both validators accept it and reject malformed ones; the phone's importer still imports the end and its energy exactly as before. Acceptance: S-32701..S-32706 green and each guard red without its change; the shared fixtures pass in Dart (`flutter test`) AND Swift (`swift test` in `watch/watchos`, which the governor runs); `flutter analyze` at most 174 issues, 0 errors; Docs delta applied. Not provable here: a real run on a watch (owner check 43, with plan 328 and 329).

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-32701 | The field: optional `route` on a `session_end` entry only. An array of 2 to 1,000 point objects `{tMs, lat, lon}`: `tMs` an integer of at least 0, the milliseconds from the entry's `startedAt`; `lat` a number from -90 to 90; `lon` a number from -180 to 180; no other property on a point. Coordinates are rounded to 6 decimals (11 cm) before sending. The schema adds `route` and a `routePoint` definition beside `setBlockHeartRates`; both validators add `("route", ["session_end"])` to their capture-field tables, so the field anywhere else is the existing `semantic_violation`. | `envelope.schema.json` 364-368, 379-384; `message_validator.dart` 138-150; `SyncProtocolValidator.swift` 86-97 |
| D-32702 | Protocol version stays 1; the history gets one `1 (amended)` row dated 2026-11-26 and the field table one row. The Apple wrist never sends the field; its validator learns it so the shared fixtures agree. | `PROTOCOL.md` 935-977 |
| D-32703 | The wrist engine gains a settable `List<WatchRoutePoint>? Function(String sessionId)? routeSource`. `_sessionEndEvent` calls it only when the status is `completed` (an abandoned or discarded session never sends a route) and adds `'route'` when it returns a non-null list: points as `{tMs: milliseconds from creation.startedAt, lat, lon}`, lat and lon through `double.parse(x.toStringAsFixed(6))`, in order. A followed session (the phone started it) carries its route too, like its energy (D-30505); the importer decides what to keep. | `watch_session_engine.dart` 832-897 |
| D-32704 | `WatchSensorRecorder.routeFor(String sessionId)`: remembers the session id when it opens the keeper; while measuring it answers the keeper's `peek()` points when the verdict is `save` (nothing is closed or cleared, a later fix is still accepted); after `stop()` it answers the route `stop()` saved; for any other session id, or when nothing qualifies, null. `takeRoute()` from 326a stays and behaves as before. | `watch_sensor_recording.dart` (326a) |
| D-32705 | `WatchRouteKeeper.peek()` returns the verdict and thinned points exactly as `close()` would, without closing (a second `peek` after more fixes sees them). The thinning cap `maxPoints` drops from 1,500 to 1,000, so the worst-case route is about 53 KB of JSON (1,000 points of `{"tMs":1234567,"lat":51.500123,"lon":-0.100456}` measured at 53,396 bytes) against the data layer's 100 KB a frame. The 326a thinning tests change their numbers. | `watch_route_keeper.dart` 100-170; `OmniTrainWatchLinkPlugin.kt` 104 |
| D-32706 | Wiring: `wear_main.dart` builds the recorder as a variable, passes it to `WatchSessionSensors` and sets `engine.routeSource = recorder.routeFor;`. Technical, stated not asked. | `wear_main.dart` 55-75 |
| D-32707 | Phone side in this PR: the validator accepts the field and the importer ignores it. `_End.parse` reads named fields only, so no importer change is needed; one test pins that an end carrying a route still imports its energy and its finish (S-32706). Storing it is plan 328. | `watch_session_importer.dart` 2455-2540 |
| D-32708 | Technical, stated not asked: the Swift validator gets the table line and one Swift test for the 1,001-point bound; the Dart validator gets the table line and a Dart test for the same bound built in code (a 1,001-point fixture file would be 54 KB of noise). The shared fixtures are small (3 points). | `SyncProtocolFixturesTests.swift`; manifest format |

## Input-reality checklist

- **Writers/units.** One writer per side. Milliseconds from the session start, degrees to 6 decimals. The phone's `startedAt` for the session may differ from the wrist's by clock skew; plan 328 clamps against the phone's own session bounds (Health Connect refuses route times outside the session), not this plan.
- **Lifecycle.** The route is read when the end is captured; a session the wrist ends while the recorder holds another session's keeper gets no route (the id check). A recovery that re-captures an owed end after a process kill has no route (in memory only, D-32606 of plan 326).
- **Settings changing while open.** Location refused: no keeper, no route, no field. The user turning "Write workouts to Health" off changes nothing on the wrist.
- **Time edges.** `tMs` is never negative (the keeper refuses fixes before the start). A route longer than the session would only come from clock skew; the wire carries what the wrist saw.
- **Load cost.** At most about 53 KB added to one entry once per session; one more field check per entry in each validator.
- **Wording.** None; no user-visible string.
- **Slot competition.** None. The `observations_up` splitting already keeps a 53 KB event inside a frame (`MAX_FRAME_BYTES` 100 KB).
- **Mixed versions.** A wrist with this change against an older phone is rejected whole (above); install both together. The older wrist against a newer phone is fine (the field is optional).

## Scenarios

Fixtures: a session created at `DateTime.utc(2026, 11, 25, 10)` on the wrist engine's injected clock; route points at +5 s `(51.5, -0.1)`, +15 s `(51.50018, -0.1)`, +25 s `(51.500360123456, -0.099649876)`; expected wire points `{tMs:5000, lat:51.5, lon:-0.1}`, `{tMs:15000, lat:51.50018, lon:-0.1}`, `{tMs:25000, lat:51.50036, lon:-0.09965}` (rounding derived with a throwaway script, 2026-11-26). Dart tests are plain `test()`; recorder tests copy the fake-source harness from `test/wear_route_recording_test.dart`.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-32701 | the engine with a `routeSource` returning those points: a completed own session; an abandoned session; `routeSource` unset; `routeSource` returning null; a followed completed session | the completed end's stored payload has `route` exactly the three wire points in order; abandoned: no `route` key; unset and null: no `route` key; followed: `route` present and `followed: true` | the engine never reads a route source |
| S-32702 | the recorder with the fake source: three qualifying fixes while measuring, then `routeFor(id)`, then one more fix and `routeFor(id)` again; `stop()` then `routeFor(id)`; the wrong id; a standing run (fixes within 10 m); a never-measuring session | the first answer holds 3 points, the second 4 (peek did not close); after `stop` the saved route; wrong id, standing run, never measuring: null | the method does not exist |
| S-32703 | the keeper: `peek` after 0, 1, 2 qualifying and 2 standing fixes; then another fix then `close`; thinning of 4,000, 1,001, 1,000 and 999 points | `peek` is `none`/`discard`/`save`/`discard` for 0 fixes, 1 fix, 2 qualifying, 2 standing, with points only for `save`; the later fix is accepted and appears in `close`; thinned to at most 1,000 (4,000 and 1,001), unchanged at 1,000 and 999, first and last kept | `peek` does not exist and the cap is 1,500 |
| S-32704 | the shared fixtures: valid `observations_up_session_end_route.json` (the three points on a completed end); invalid: `route` on a `timed` entry, `lat` 91, `tMs` -1, `route` with one point, a point with an extra key, a point with no `lon`; and a code-built 1,001-point route | the valid one passes in Dart and Swift; each invalid one is rejected with the reason the manifest names (the kind rule reads `route is carried only by session_end entries`; the others are constraint violations); 1,001 points is a constraint violation | the schema and both tables do not know the field |
| S-32705 | the real engine and a real recorder wired the way `wear_main.dart` wires them, fake source, store in memory: a distance exercise, qualifying fixes, `finishSession`; and the order where the sensors are stopped first; and a source guard on `wear_main.dart` | the stored `session_end` payload carries the route in both orders; `wear_main.dart` contains the whole statement `engine.routeSource = recorder.routeFor;` and builds the recorder as a variable passed to `WatchSessionSensors(` | nothing connects the recorder to the engine |
| S-32706 | the phone importer (Mock AND Hive harness as the energy import test does) given a `completed` `session_end` payload that also carries `route` (3 points) and `activeEnergyKcal` 412.6 | the session finishes as before and the measured energy row stores 412.6; nothing else changes | it guards the receiver: it fails only if the importer starts choking on the field |

Readers of the changed code (grep before the build, list every file): `test/wear_route_keeper_test.dart` (S-32603's 1,500 numbers become 1,000), `test/wear_route_recording_test.dart`, every test that builds `WatchSessionEngine(` (grep; the new field is optional and settable, so none should need an edit), `test/watch_capture_contract_conformance_test.dart`, the sync-protocol fixture tests in Dart and `SyncProtocolFixturesTests.swift`, `test/watch_energy_import_test.dart`, `test/watch_session_import_test.dart`, `test/wear_heart_rate_session_end_test.dart` (asserts the exact `session_end` payload: a route must not appear when none is set). Grep `S-3270`, `D-3270`, `S-3280`, `D-3280` in `test`, `docs`, `watch`, `lib`, `packages`, `android`: empty on 2026-11-26.

Mutation pass by the lead: the engine adding `route` for an abandoned end; the engine dropping the lat rounding; `tMs` measured from the wrong instant; the recorder answering for any session id; `peek` closing the keeper; the cap back at 1,500; the Dart table without `route`; the Swift table without `route`; the schema's `maxItems` raised; `minItems` dropped to 1; the wiring statement removed; the importer given a route that makes it throw is NOT a mutant (S-32706 is a receiver guard, listed as passes-before-and-after by design).

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| P1 | `crew-builder-watch` | `watch/sync_protocol/schemas/envelope.schema.json`, new valid and invalid fixtures and `manifest.json`, `watch/watchos/Sources/WatchSessionEngine/SyncProtocolValidator.swift` (one table line), the Swift test for the 1,001 bound | serial; exact JSON and Swift in the brief; the governor runs `swift test` |
| P2 | `crew-builder-app` | `lib/core/sync_protocol/message_validator.dart` (one table line), new `test/sync_protocol_route_test.dart` (the 1,001 bound, the kind rule), one case in `test/watch_session_import_test.dart` or the energy import test (S-32706) | after P1 |
| P3 | `crew-builder-watch` | `lib/watch/sensors/watch_route_keeper.dart` (`peek`, cap 1,000), `lib/watch/sensors/watch_sensor_recording.dart` (`routeFor`, remembered id), `test/wear_route_keeper_test.dart` and `test/wear_route_recording_test.dart` (S-32702, S-32703) | serial after P2 |
| P4 | `crew-builder-watch` | `lib/watch/session/watch_session_engine.dart` (`routeSource`, the event), `lib/watch/wear_main.dart`, new `test/wear_route_wire_test.dart` (S-32701, S-32705) | after P3 |
| P5 | `crew-builder-watch` (docs-only run, `PROTOCOL.md` is outside the docs keeper's ceiling) | `watch/sync_protocol/PROTOCOL.md` | after the lead's mutation pass |
| P6 | `crew-docs-keeper` | `docs/watch_session_capture.md`, `docs/wear_os_app_sensors.md`, plan evidence | after P5 |

## Docs delta

Stale-term sweep (`grep -rIn "nothing sends, stores or shows the route\|route.*session_end" docs | grep -v "docs/plans\|docs/history\|docs/releases"`): one live hit, `docs/wear_os_app_sensors.md` 212 (MODIFIED).

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_sensors.md` | MODIFIED | What this does not do yet: nothing sends, stores or shows the route. | What this does not do yet: nothing stores or shows the route. | S-32701 |
| `docs/watch_session_capture.md` | ADDED | - | **The route.** A `completed` Wear `session_end` may carry `route` | S-32704 |
| `watch/sync_protocol/PROTOCOL.md` | ADDED | - | `route` | S-32704 |

`docs/wear_os_app.md` (52,118 bytes of its 52,428 band) is not edited. The `PROTOCOL.md` run adds a field-table row and one history row; it does not rewrite the `session_end` paragraph.

## Progress

- [x] P1 schema, fixtures, Swift validator and test
- [x] P2 Dart validator, tests, importer-ignores case
- [x] P3 keeper `peek` and cap, recorder `routeFor`
- [x] P4 engine emission, wiring, wire tests
- [x] P5 PROTOCOL.md, P6 docs, review, full suite, `swift test`, commits
- [ ] Owner check 43 (with plan 328/329; install the phone and watch builds together)

## Assumption Log

- A-1 (lead, 2026-11-26): a wrist newer than its phone loses the whole frame; accepted because the owner installs both from one build, and written into owner check 43.
- A-2: the route stays 6 decimals and millisecond offsets; a thinned 1,000-point route is a smooth line at 11 s spacing for a three-hour ride, which is what a health app draws.
- A-3: scope guard (`pr-scope-guard`): about 120 changed production lines across 6 files, 9 fixtures and tests, 4 builder runs plus a docs-only run. Over a few hundred lines in total, so it stays split (327 here, 328 the phone's storing).
- A-4: S-32701..S-32706 and D-32701..D-32708 are unused (grep above, 2026-11-26).
- A-5: this is the shared wire: a Swift change means the governor's `swift test` and, per the crew rules, no `xcodebuild` is needed (no app-target file changes).
