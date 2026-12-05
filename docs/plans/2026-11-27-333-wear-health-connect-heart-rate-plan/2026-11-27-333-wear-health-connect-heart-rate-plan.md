# Plan 333 — A Wear run's heart-rate readings reach the Health Connect workout, as an Apple run's reach Fitness (parity sweep 2, gap C part 2; index plan, split into three PRs)

Status: built and committed 2026-11-29 as plans 348 (333a, the wire and the wrist sending), 349 (333b, the phone storing) and 350 (333c, the Health Connect write); owner check 49 on a real watch and an Android phone is open. Base commit: `5152cd7f`. Analyze baseline: 174 issues, 0 errors (re-measure before each phase). Parity sweep 2 (`.work/2026-11-27-parity-sweep/findings.md`); owner direction 2026-11-27: everything except the calorie difference should match the Apple Watch. A series like plan 326: 333a the wire and the wrist sending, 333b the phone storing, 333c the Health Connect write. Only this index and the decisions are seeded now; 333a, 333b and 333c get their own seeds when the previous one has landed (the PR scope budget: never grow a plan).

## What the sweep found

Apple saves the heart-rate samples with the workout (`HealthKitWorkoutStore.swift` 194: the builder collects `heartRate`), so Fitness draws the heart-rate chart. The Wear wrist keeps its raw readings on the wrist and sends only summaries (session average and maximum, per-set-block pairs, per-effort pairs: plans 310 and 311); the phone therefore has no series to write, and the Health Connect workout from a Wear run shows no heart-rate chart. Health Connect takes a `HeartRateRecord` with a list of samples; the `health` plugin writes one sample per call.

## What the user will see

After the series lands, a run on the Wear watch shows its heart-rate line in Health Connect and in apps that read it. Nothing changes on the watch or in OmniTrain's own screens. A watch and phone must be updated together (a new field on the wire).

## Goal and acceptance

Series acceptance: the wrist sends a bounded heart-rate series on the session end (333a), the phone keeps it with its session (333b) and writes it into the Health Connect workout at completion and after rewrites (333c); each part has its own acceptance when seeded. This index is accepted when the decisions below are confirmed.

## Decision Ledger

| ID | Decision | Backing |
|---|---|---|
| D-33301 | The series: an optional `heartRate` array on a completed `session_end` (like plan 327's `route`): points `{tMs, bpm}` oldest first, `tMs` the offset in ms from the entry's `startedAt`, `bpm` a number from 1 to 300; at most 360 points, thinned by averaging into equal time buckets so a three-hour session keeps a line; both validators, the schema, fixtures and `PROTOCOL.md` change together (333a). | plan 327 D-32701; `watch_sensor_summaries.dart` 73 |
| D-33302 | Storage (333b): a `SessionHeartRate` record per session in its own Hive box, Mock parity, SQL contract, backup, deleted with its session, the `SessionRoute` template of plan 328; reported on its own importer flag. | plan 328 D-32801..D-32806 |
| D-33303 | Write (333c): the gateway writes the samples as Health Connect heart-rate records after the workout, from `HealthSyncService` at completion and after every rewrite (the plan 329 `attachRoute` pattern: a sink interface so no fake changes); the plugin takes one sample per call, so the write is sequential and best-effort and stops on the first failure; the permission request adds `HEART_RATE` write and the manifest `WRITE_HEART_RATE`. | plan 329 D-32901..D-32905; `health_platform_gateway_io.dart` |
| D-33304 | Size: 360 points of `{"tMs":1234567,"bpm":142}` is about 10 KB on the wire; one frame, no splitting. | `OmniTrainWatchLinkPlugin.kt` 104 |
| D-33305 | Order of the series: 333a is independent of Health Connect and can ship alone (the phone accepts and ignores, as plan 327 did). |  |

## Input-reality checklist

- **Writers/units.** as the decisions say; no new unit on the wire.
- **Lifecycle.** the behaviour must hold across an app kill and relaunch and a session ended on the phone.
- **Settings changing while open.** the phone toggles (units, rest ping, accent) do not change this behaviour.
- **Time edges.** instants are UTC arithmetic; a clock jump or DST change moves nothing.
- **Load cost.** no new work per tick beyond what the decisions name.
- **Wording.** only the words Apple uses; none invented.
- **Slot competition.** no screen gains or loses a control other than the ones named.

## Scenarios

Scenarios are seeded per part. The series-level checks the parts must keep true: a heart-rate series is never sent for an abandoned session; fewer than 2 readings send none; a reading outside 1 to 300 never leaves the wrist; the thinning keeps the first and last bucket; the phone ignores a series it cannot validate and still imports the end; a refused Health write leaves the workout without a line and everything else unchanged.

| ID | Fixture | Expect | Fails without the change because |
|---|---|---|---|
| S-33301 | the index itself | this plan lints clean and names the three parts and their order | there is no plan for the heart-rate gap |

## Phases

| Phase | Agent | Scope | Marks |
|---|---|---|---|
| 333a | `crew-builder-watch`, `crew-builder-app` | wire field, validators (Dart and Swift), wrist sender; its own seed | next |
| 333b | `crew-builder-data`, `crew-builder-app` | the stored series and importer; its own seed | after 333a |
| 333c | `crew-builder-app` | the Health Connect write, permission and manifest; its own seed | after 333b |

## Docs delta

The docs deltas of 333a, 333b and 333c are written in their own seeds; this row reserves owner check 49.

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `docs/wear_os_app_parity_checks.md` | ADDED | - | 49. (owner) on a real Wear watch and an Android phone: heart rate | S-33301 (owner check) |

## Progress

- [x] 333a seeded and built (plan 348)
- [x] 333b seeded and built (plan 349)
- [x] 333c seeded and built (plan 350)
- [ ] Owner check 49

## Assumption Log

- A-1: Sample density (one per bucket, at most 360) is a default; Apple's builder stores every sample the sensor yields (about one a few seconds). The owner may ask for denser lines; the cap then moves with the frame budget.
- A-2: Whether the plugin's one-sample-per-call write is fast enough for 360 calls is unmeasured; the series may need a small Kotlin writer, a separate plan.
- A-3: S-33301 and D-33301..D-33305 are unused (grep 2026-11-27).
