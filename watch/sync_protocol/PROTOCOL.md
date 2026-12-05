# Watch ↔ Phone Sync Protocol — v1

Two watch clients on two stacks (native watchOS, Flutter Wear OS) speak to one
phone. This document is the language they share. It is platform-neutral,
transport-neutral, and enforced by fixtures rather than by convention: every
statement here that a client could get wrong has a machine-readable fixture
next to it, and the fixtures are the contract.

**Protocol version: 1.** Every message carries it. See
[Versioning policy](#versioning-policy-normative).

What this document is not: it defines no transport (WatchConnectivity, Wear OS
Data Layer, and anything that replaces them are out of scope), no UI, and no
cloud sync. It defines payloads, authority, and convergence.

## Layout

| Path | Contents |
|------|----------|
| `schemas/envelope.schema.json` | Envelope fields plus the payload fragments shared by more than one message type |
| `schemas/messages/` | One JSON Schema per message type |
| `fixtures/manifest.json` | Register of every fixture in this tree: valid, invalid, and scenario |
| `fixtures/valid/` | Conforming messages, at least one per type |
| `fixtures/invalid/` | One or more non-conforming messages per type, each with the reason it must be rejected |
| `fixtures/reconciliation/` | Scenario fixtures: replayable snapshots with event streams, covering reconciliation, duplicate delivery, structure-change application, snapshot merge, timer clearing, slot identity, lifecycle ordering, and version mismatch. `fixtures/manifest.json` is the complete register |

Schema dialect: the subset of JSON Schema 2020-12 the protocol actually uses —
`type`, `const`, `enum`, `required`, `properties`, `additionalProperties`,
`items`, `minItems`, `minLength`, `minimum`, `maximum`, `pattern`, `allOf`,
`oneOf`, and `$ref`. A `$ref` target is either `#/…` inside the current
document or `<document>.schema.json#/…` relative to `schemas/`.

`integer` means an integer on the wire, not a number without a fraction: a
whole-number double such as `3200.0` is refused wherever `integer` is declared,
because the two validators must agree on the bytes rather than on the value —
`fixtures/invalid/observations_up_steps_as_double.json` is the register's
witness, and its `expectedReasonContains` is the wording contract.

The Dart validator that consumes these files lives at
`lib/core/sync_protocol/message_validator.dart` and is pure Dart: the caller
supplies the decoded schema documents, which is what keeps file access out of
the app bundle. The reference implementation of the apply rules below lives at
`lib/core/sync_protocol/session_reconciler.dart`; `test/sync_protocol_fixtures_test.dart`
runs every fixture through both.

## Envelope

Every message is an object with these fields, and nothing else
(`additionalProperties: false` — see [Validation profiles](#validation-profiles)):

| Field | Type | Notes |
|-------|------|-------|
| `protocolVersion` | integer ≥ 1 | Required |
| `messageId` | non-empty string | Required. Identifies the message, not the data in it |
| `sessionId` | non-empty string | Required for every session-scoped message |
| `type` | one of the message types below | Required |
| `origin` | `"watch"` or `"phone"` | Required |
| `sentAt` | UTC timestamp | Required |
| `payload` | object | Required. Shape depends on `type` |

A timestamp is an ISO-8601 UTC instant, `YYYY-MM-DDTHH:MM:SS(.sss)Z`. Local
counters are never part of a message.

## Message families

| Type | Direction | Purpose | Schema | Fixture |
|------|-----------|---------|--------|---------|
| `routines_down` | phone → watch | The user's routines (routine → segments → efforts → per-metric targets) plus the exercises they use — the fallback exercise list covers every routine's own exercises, and the rest of the phone's catalog arrives as `exercises_down` batches | `schemas/messages/routines_down.schema.json` | `fixtures/valid/routines_down.json` |
| `exercises_down` | phone → watch | One batch of the user's exercise list — the catalog every routine draws from and the list the free-workout picker offers — carrying `catalogVersion`, `batchIndex`, `batchCount`, `totalCount` and 1..100 exercises of the whole list | `schemas/messages/exercises_down.schema.json` | `fixtures/valid/exercises_down.json` |
| `foods_down` | phone → watch | The user's Foods I Eat list — the foods the wrist may quick-log — plus the categories that order it | `schemas/messages/foods_down.schema.json` | `fixtures/valid/foods_down.json` |
| `bests_down` | phone → watch | Each exercise's standing best — the best estimated one-rep max in kilograms and the most reps at zero load — one entry per exercise the user has completed a set for, capped at 300, so the wrist can tell a record without holding any history | `schemas/messages/bests_down.schema.json` | `fixtures/valid/bests_down.json` |
| `water_down` | phone → watch | The day's water as the phone counts it — the phone's local calendar day, its whole-glass count, and the ids of the wrist's glass taps that count already includes — one frame, sent only to a wrist that asks | `schemas/messages/water_down.schema.json` | `fixtures/valid/water_down.json` |
| `planned_down` | phone → watch | The phone's planned sessions — not-started plans only, for its today − 1 to +13 days — each naming `plannedSessionId`, `name`, `scheduledDateMs` and the optional `routineTemplateId`/`modality` it starts from; one frame, sent on every routine request and again whenever its plans change, outside the `since` gate | `schemas/messages/planned_down.schema.json` | `fixtures/valid/planned_down.json` |
| `preferences_down` | phone → watch | The phone's settings the wrist honours: whether a session ended on the wrist asks for the session effort rating, and the wrist's rest-ping interval in seconds (`0` = Off) | `schemas/messages/preferences_down.schema.json` | `fixtures/valid/preferences_down.json` |
| `exercise_push` | phone → watch | A catalog exercise the user searched for on the phone, pushed into the live session | `schemas/messages/exercise_push.schema.json` | `fixtures/valid/exercise_push.json` |
| `structure_change` | phone → watch | Add, remove, reorder, swap, correct a logged entry, delete a logged entry | `schemas/messages/structure_change.schema.json` | `fixtures/valid/structure_change.json` |
| `observations_up` | watch → phone | Append-only observations: sets, timed entries, rounds, holds, rests, nutrition quick-logs, glasses of water, the session effort rating, and the session end | `schemas/messages/observations_up.schema.json` | `fixtures/valid/observations_up.json` |
| `receipt` | phone → watch | The observations the phone has taken responsibility for — what lets the watch drop an observation it sent | `schemas/messages/receipt.schema.json` | `fixtures/valid/receipt.json` |
| `session_started` | watch → phone | The wrist's report that a start just happened there, emitted by the planned and by the free start path — `sessionId` and `at`, with the optional `routineTemplateId`/`plannedSessionId` the phone links the plan by when the wrist finishes that session; durable, like a lifecycle | `schemas/messages/session_started.schema.json` | `fixtures/valid/session_started.json` |
| `session_lifecycle` | either | Session started, exercise advanced, completed, abandoned | `schemas/messages/session_lifecycle.schema.json` | `fixtures/valid/session_lifecycle.json` |
| `session_snapshot` | either | The full live-session state, exchanged on connect, on reconnect, and after a rejection | `schemas/messages/session_snapshot.schema.json` | `fixtures/valid/session_snapshot.json` |
| `timer_state` | either | Rest, round, hold, and elapsed timers as wall-clock timestamps plus pause bookkeeping | `schemas/messages/timer_state.schema.json` | `fixtures/valid/timer_state.json` |
| `energy_live` | watch → phone | The wrist's running active-energy total in kilocalories for the live session, live only (never durable): latest wins | `schemas/messages/energy_live.schema.json` | `fixtures/valid/energy_live.json` |

Notes that follow from the schemas:

- The fallback exercise list MUST cover every exercise any synced routine
  references — the watch must never hold a routine it cannot log. It carries the
  routines' own exercises only; the rest of the phone's catalog arrives as
  `exercises_down` batches. The validator reports a `semantic_violation` when
  coverage is missing.
- `fallbackExercises` is catalog reference data: it names exercises, not session
  slots, so its entries carry no `sessionExerciseId`.
- `foods_down` is reference data too, and the wrist owns none of it: a food the
  user creates, edits or deletes on the phone reaches the watch only in the next
  `foods_down`, and the watch that quick-logs a food never edits the catalog. A
  food's `categoryId` is the phone's own grouping, already resolved to the
  categories the message carries; a food with no `categoryId` is one the phone groups under
  Uncategorized. The phone omits the key rather than sending `null`: WatchConnectivity refuses a
  message holding a null, and one such food stopped the whole sync (plan 131, `S-13040`).
- `bests_down` is reference data about the user's history, and the wrist owns
  none of it: the numbers are the phone's own — the estimated one-rep max at the
  full precision the phone computes it, never rounded — and the wrist compares a
  set against them and never edits them. The frame is ONE message, never
  batched: the wrist keeps the newest — the copy with the latest `generatedAt`
  applies, a tie goes to the copy received later, and an older copy that arrives
  late MUST NOT replace a newer one — and absence from the newest frame means
  the exercise has no history, so a first-ever set is a record as it is on the
  phone. An exercise the user has completed no set for appears nowhere, an entry
  carries at least one of `e1rmKg` and `repsBest`, and a `bests: []` frame is a
  frame like any other: the phone knows of no history. The phone sends one with
  every routines request a wrist has not already been given one for — the
  `holdsBests` rule below — so a completed workout reaches the wrist at its next
  sync (`fixtures/valid/bests_down.json`, `fixtures/valid/bests_down_empty.json`,
  `fixtures/valid/bests_down_both_axes.json`).
- `preferences_down` carries the phone's settings the wrist honours. It is
  reference data about the user, not a session, so it names no session. The
  phone MUST send one with every `routines_down` bundle — even when it holds
  no routines, and before any `routines_down` — so a setting changed on the
  phone reaches the wrist at the wrist's next sync that finds the bundle
  changed (see the `since` rule below). The wrist keeps the newest: the
  copy with the latest `generatedAt` applies, a tie goes to the copy received
  later, and an older copy that arrives late MUST NOT replace a newer one. A
  wrist that has never received one does not ask for an effort rating
  (`watch/contract/watch_effort_rating_contract.json`). `restPingSeconds` is
  required — the wrist's rest-ping interval in seconds, `0` for Off — and the
  wrist pings only while its own rest is open, at the intervals the one contract
  table names (`watch/contract/watch_rest_ping_contract.json`; the phone's half
  of the rule is `test/rest_ping_contract_test.dart`, "S-241 one-second polls").
  A fractional value (`90.5`), or a JSON number written with a fraction (`90.0`),
  is refused on the wrist; the phone always sends an integer
  (`WatchRestPingTests.swift`, `testS247AMalformedIntervalIsRefusedAndNothingIsStored`).
  `weightUnit` (`kg` or `lbs`) and `distanceUnit` (`km` or `miles`) are optional —
  the units the phone reads weight and distance in, which the wrist's logging
  screens show and step in. A copy that omits one leaves the wrist reading
  kilograms or kilometres, so it does not keep the unit an earlier copy carried.
  The values are stored and logged in kilograms and metres whatever is shown
  (`watch/watchos/Tests/WatchSessionEngineTests/WatchUnitsTests.swift`).
- The wrist's sync request for routines MAY carry `exercisesVersion` — the
  version of the exercise list the wrist holds — so the phone can skip a list the
  wrist already has. It is omitted when the wrist holds no list, and a request
  carries no `type` key, because that key is what makes a frame a protocol
  message (`watch/contract/watch_start_paths_contract.json`). Pinned by
  `test/watch_transport_test.dart` (`S-3856`).
- The same request MAY carry `holdsBests: true` — the wrist holds a `bests_down`
  frame. It is omitted when the wrist holds none, never `false` and never null,
  and a request carries no `type` key. The phone MUST read it as held only when
  the value is the boolean `true`: a string, a number, `false`, null or an absent
  key all mean "not held", and that wrist is sent the frame. A wrist that says it
  holds one asks the phone to spare the frame: the phone MAY omit `bests_down`
  only while the key is the boolean `true`, the last `bests_down` it sent was
  delivered, and either no workout-history row has been written since or the
  bests it computes now are identical to that frame's. It MUST send
  the frame when the key is absent or anything but the boolean `true`, whenever
  its history changed, and after a frame the radio did not carry — a frame that
  was not delivered is not one the wrist holds. The wrist's copy is the truth
  about what it holds and the phone's memory only about what it last delivered.
  Pinned by the contract row `routinesBests`
  (`watch/contract/watch_start_paths_contract.json`, read by both stacks),
  `test/watch_transport_test.dart` (`S-87c-16`),
  `test/watch_sync_request_handler_test.dart` (`S-87c-1`..`S-87c-14`) and
  `watch/watchos/Tests/WatchSessionEngineTests/WatchConnectivityBridgeTests.swift`
  (`testS87c16TheRoutinesRequestCarriesHoldsBestsOnlyWhenTheWristHoldsOne`,
  `testS87c16TheSyncPassesWhetherTheWristHoldsABestsFrame`).
- The same request MAY carry `since` — the `generatedAt` of the `routines_down` the wrist holds (UTC, the wire shape of every instant). The phone keeps one bundle stamp for `preferences_down`, `foods_down` and `routines_down`: it changes only when the content of any of the three changes (or when the phone app restarts), and the three messages of a bundle carry it as their `generatedAt`. A request whose `since` is equal to or later than the current stamp is answered with none of the three; a request without `since`, with an older one, or with one the phone cannot read is answered with all three, in the order `preferences_down`, `foods_down` (an empty list is a frame like any other: the phone sends one when its read of the Foods I Eat list succeeded and the list is empty, and omits the message when it could not read the list), `routines_down`, and the phone MUST NOT send `routines_down` when it learned that either of the other two was not carried, because the wrist's `since` is the proof that it holds the whole bundle. The exercise list keeps its own `exercisesVersion` rule. The wrist's Sync button omits `since`. Pinned by `test/watch_sync_changed_only_test.dart` (`S-9201`..`S-9212`) and `test/watch_session_projection_test.dart` (`S-9213`).
- `planned_down` carries the phone's planned sessions for the wrist's start surface. The payload is closed and needs
  `generatedAt` and `plans`, and `plans` holds one entry per plan — `plannedSessionId`, `name` (never empty), `scheduledDateMs`
  (the phone's local start of day, in epoch milliseconds as stored), the optional `routineTemplateId`/`modality` the plan
  starts from, and `createdAtMs`/`updatedAtMs`. The phone sends only not-started plans — a plan that is completed, or
  already linked to a session, is not a startable entry and is not sent — scheduled from its today − 1 to +13 days
  inclusive, sorted by `scheduledDateMs` then id; the wrist keeps only the rows whose scheduled day equals its own local
  today. The frame is outside the `since` gate:
  the phone sends it on every routine request, after the bundle, and on its own whenever its plans change, because a
  plan a user taps today waits for no bundle stamp — the request it rides is the contract row `routinesPlans`
  (`watch/contract/watch_start_paths_contract.json`, read by both stacks). `fixtures/valid/planned_down.json`,
  `fixtures/valid/planned_down_empty.json` and `fixtures/invalid/planned_down_watch_origin.json` walk the shapes.
  The planned_down frame is durable: an unreachable wrist is handed it through the OS queue and only the newest copy waits,
  because a plan list is whole and the next one replaces it.
- `session_started` is the wrist's report that a start just happened there, emitted by the planned and by the free start
  path — a start from a routine button reports nothing new, because the phone's own snapshot plays that session. It
  carries `sessionId` (the wrist's own, until the phone adopts the session under its own id) and `at`, and the optional
  `routineTemplateId`/`plannedSessionId` name the tapped plan, which the phone links when the wrist finishes that session (a discarded session leaves the plan planned); the link is idempotent, so a
  repeated report, a plan already linked or an unknown `plannedSessionId` changes nothing and throws nothing. Its
  `messageId` is derived from the session row, `msg-session-started-<sessionId>`, and it is durable: a report the radio
  cannot carry is handed to the OS queue and delivered when the devices next meet, like a lifecycle.
  `fixtures/valid/session_started.json` is the shape and `fixtures/invalid/session_started_missing_session.json` the refusal.
- `energy_live` is the wrist's running active-energy total for its live session: one frame
  per instant, naming the wrist's own session id on the envelope (which is also the phone's id once
  adopted) and carrying `activeEnergyKcal` — a finite number of at least 0, cumulative since the
  wrist's workout began — and `at`, the instant the reading was taken. It travels by the reachable
  channel only and is never queued: durable delivery does not apply. The receiver keeps the newest
  frame by `at` per session and ignores any older one that arrives late; a counter restart on the
  wrist shows as a lower value, which is newer by `at` and so wins. The sender spaces its frames,
  but no receiver may rely on that spacing.
- `exercise_push` is itself the structural edit: it carries `insertAtIndex`
  and the slot it creates. The phone MUST NOT follow it with an `add_exercise`
  change for the same slot.
- Every observation event is self-contained. An effort event carries the slot
  it was logged in, the catalog exercise, the kind, the wall-clock timestamps,
  and the metrics the entry needs. A *session-scoped* event — `effort_rating` or
  `session_end` — describes the whole session, so it names no slot and no
  exercise (see [Session capture](#session-capture-normative)). The phone never
  has to ask the watch a follow-up question to materialise an entry.
- An observation event carries both `eventId` and `entryId`. `eventId` is the
  delivery key, `entryId` is the entry's identity; the two are equal in
  practice, and either one alone is enough to reject a duplicate.
- A `receipt` names the `entryId`s the phone holds. It is deliberately
  session-free: a nutrition quick-log taken with no workout running names a
  session the phone does not hold, so `session_snapshot` never carries it back,
  and without a receipt the watch would re-send it on every connect and could
  never prune the row. A receipt asserts that the phone has the observation, not
  that anything changed — a food the phone's library no longer carries is
  acknowledged too. A snapshot also confirms the `entryId`s it carries, so a
  receipt is what acknowledges an entry no snapshot carries, and the two are the
  whole of it: an entry neither message names stays owed.
  This was the first message type added after v1 was published, and it is
  additive in the sense that matters here: the two clients ship from this
  repository in one release, so a receiver that predates the type cannot be in
  the field. The session-capture amendment (see
  [Version history](#version-history)) is additive on the same grounds.
- A `session_snapshot` payload carries its own `sessionId`, which MUST match the
  envelope's.
- A `session_snapshot` MAY carry `modality` — the session's modality key as the
  sender holds it, from either side — omitted when the session has none, never
  null and never empty. The wrist applies the phone's only when it first hears
  of the session (the snapshot that creates its row) and never overrides or
  nulls a modality it already holds; the phone applies the wrist's only when it
  first adopts the session (a session it already holds is never rewritten) and
  ignores a key it does not know; converged-state frames never carry it.
- An observation event carries the metrics its entry needs: `reps` and `loadKg`
  for a set, `startedAt` and `endedAt` for timed work, rounds and holds,
  `distanceMeters` for distance-capable work, and `extraLoadKg` for a hold's
  added or assisting load. Distance is entered by hand whenever the watch has no
  fix: GPS is a separate concern and MUST NOT gate an entry. The watchOS wrist
  sends a distance only when GPS measured movement inside the effort's own
  window (`distanceSource` `gps`); it has no distance dial, so a distance GPS
  did not measure is entered afterwards on the phone's Session Summary.
  `entered` stays valid on the wire: a wrist build from before 2026-11-01 sends
  it for a dialled distance, and the phone stores it as sent.
  `fixtures/valid/observations_up_distance_and_load.json` is the shape in full.
- A set's `loadKg` MAY be negative down to -200 kg: a band or partner assists
  the lift, so the logged resistance is below bodyweight. The same floor applies
  to a routine target and to a correction, and a value below -200 kg MUST be
  rejected as invalid, never clamped into range. The floor is the bound the
  phone's set editor already enforces.
  `fixtures/valid/observations_up_band_assist.json` is that shape.

## Authority rules (normative)

1. The watch MUST NOT edit or delete existing records. It appends new
   observations and MAY reflect corrections the phone sends, but it never
   originates a mutation of anything already recorded. The phone holds the
   session's records too, and MAY add entries it logged, which arrive in its
   `session_snapshot`.
2. The phone MUST be authoritative for session structure: adding, removing,
   reordering, and swapping exercises. Only the phone sends `structure_change`.
3. When a structure change removes the exercise the watch is currently on, the
   watch MUST advance to the next valid exercise: the position stays at the
   same index, which now holds the exercise that followed, or moves to the last
   exercise when the removed one was last. `fixtures/reconciliation/remove_current_exercise.json`
   pins this.
4. The phone MUST accept watch-appended observations. There is no negotiation,
   no approval step, and no "watch data pending" state — an observation the
   watch sent is part of the session. An `effort_rating` is accepted the same
   way, with one limit: a rating the phone already holds for the session is the
   user's own answer on the phone, and a wrist rating MUST NOT replace it,
   however it arrives.
5. Removing an exercise MUST NOT remove the entries already logged against it,
   and swapping an exercise MUST NOT rewrite the exerciseId on existing
   entries. History records what happened.
6. A structure change is identified by `changeId`. A receiver MUST apply a given
   `changeId` at most once, so re-delivery cannot duplicate an edit.

## Exercise identity (normative)

A live session is an ordered list of exercise *slots*. A slot carries two
identifiers, and they answer different questions:

| Field | Identifies | Lifetime |
|-------|-----------|----------|
| `sessionExerciseId` | The slot — where in the session this exercise sits | The life of the session. Stable across reorder, preserved across swap |
| `exerciseId` | Which catalog exercise the slot holds | Changes when the slot is swapped |

- Every `sessionExerciseId` MUST be unique within a session. The same
  `exerciseId` MAY appear in more than one slot — a routine that benches in two
  segments produces exactly that — so `exerciseId` MUST NOT be used to address a
  slot. The validator reports a `semantic_violation` when slot ids repeat. A
  sender SHOULD NOT reuse a slot id across sessions: a receiver MAY key stored
  rows by it (the phone keys an adopted wrist session's effort rows by the slot
  id, so the wrist suffixes the slot ids it mints with a per-session token,
  `sx-<id>~<token>`).
- Structure operations (`remove_exercise`, `reorder_exercises`,
  `swap_exercise`) MUST address the session by `sessionExerciseId`. Only
  `add_exercise` and `exercise_push` introduce a slot, and the phone MUST choose
  its id.
- An operation that introduces a slot — `exercise_push` or `add_exercise` —
  whose `sessionExerciseId` is already present MUST be ignored. That is what
  makes a re-delivered push harmless; replacing what a slot holds is
  `swap_exercise`'s job, and MUST NOT be attempted by re-adding the slot.
- `swap_exercise` MUST preserve the slot's `sessionExerciseId`. It replaces what
  the slot holds and nothing else, so the watch's position does not move and an
  entry logged against the slot still points at it.
- A logged entry MUST record both the slot it was logged in
  (`sessionExerciseId`) and the catalog exercise it recorded (`exerciseId`).
  Neither is rewritten by a later structure change: history records what
  happened, not what the slot holds now.
- Removing a slot MUST NOT touch the entries logged against it.
- A slot MAY carry the `effortKind` its routine declared, and a slot that does
  MUST be rendered with it. This is the one field a receiver does not derive:
  the routine is the user's own plan, and re-deriving the kind from the
  exercise's capabilities would render the effort as something the plan never
  asked for (a Plank carries `time` and `hold`, which the capability rule reads
  as a hold, while the routine that declares it `timed` is what the user set
  up). A slot with no `effortKind` — a free workout, or an exercise pushed into
  a live session — is resolved from its capabilities, which is the rule
  `watch/contract/watch_start_paths_contract.json` (`effortKindParity`) pins for
  both clients.
- A slot or a catalog exercise MAY carry `roundDurationSecs` (integer, minimum
  1): the length of ONE round or period in seconds, as the phone knows it. It is
  omitted when the phone does not know one, and a receiver MUST ignore it for any
  effort that is not a round. The phone is the only source of the number — the
  wrist never offers a way to change it.
- A slot, a catalog exercise or a routine effort MAY carry `healthActivity` —
  one of the closed enum `running`, `cycling`, `swimming`, `rowing`, `walking`,
  `hiking`, `traditionalStrengthTraining`, `calisthenics`, `isometricHolds`,
  `conditioning`, `mixedCardio`, `preparationAndRecovery`, `flexibility`,
  `yoga`, `boxing`, `kickboxing`, `martialArts`, `tennis`, `badminton`,
  `tableTennis`, `cricket`, `hockey`, `baseball`, `americanFootball`, `rugby`,
  `lacrosse`, `soccer`, `basketball`, `volleyball`, `squash`, `golf` or
  `climbing` — the Health workout kind the exercise records as, named by the
  phone from the exercise's discipline. It is present whenever the phone can
  name the discipline's kind, regardless of the exercise's capabilities, and is
  omitted otherwise (a discipline with no honest kind, or none at all), in which
  case the wrist falls back to its capability and modality defaults. A receiver
  that does not know a name treats it as absent.
- A `set` slot MAY carry `plannedSets`: the phone's set rows for that slot, in
  set order, logged rows included, so the row at index `k` is set `k+1` — the
  numbering of `entry-<slot>-<k>`. Each row is `{reps?, loadKg?}`: `reps` is an
  integer of at least 1 and is omitted for a skipped row, and `loadKg` is in
  kilograms, omitted for a load of 0 exactly as an entry omits it and floored at
  -200 kg for a band or partner assist. The slot with no set rows, the non-`set`
  slot, and the phone that predates the field all omit it — in which case the
  wrist starts each set from its own defaults, as it does today.
- A non-`set` slot MAY carry `plannedEfforts`: the number of timed, drill
  (hold) or round efforts the phone plans for that slot, as an integer of at
  least 1 — the `timed` and `drill` count its timed records, the `round` count
  its round records. A `set` slot MUST NOT carry it (it carries `plannedSets`
  instead), no slot carries both keys, and a slot that plans no effort omits it
  rather than sending 0. A phone that predates the field omits it, and the wrist
  starts the slot from its own defaults, as it does today.

## Timer state (normative)

Timers MUST be exchanged as wall-clock timestamps plus pause accounting:
`startedAt`, optionally `pausedAt` and `stoppedAt`, `accumulatedPauseMs`, and
optionally the planned duration. A remaining-time field MUST NOT be sent, and
MUST NOT appear in any fixture that carries state: the receiver derives
remaining time from `startedAt`, `accumulatedPauseMs`, and its own clock, which
is what keeps a timer correct across backgrounding, reconnect, and clock drift
between devices.

A plan belongs to a countdown. A `rest` timer MUST NOT carry
`plannedDurationMs`: rest is a count-up, and how long a rest lasted is
something the wrist learns by resting, not something it was told in advance.
Every other kind keeps the length it was started with. The rule is stated in
the schema (`watch/sync_protocol/schemas/envelope.schema.json`, `$defs.timer`)
and enforced by both validators — `SyncProtocolValidator.swift` and
`lib/core/sync_protocol/message_validator.dart` — which answer
`semantic_violation` at `$.payload.timers.rest.plannedDurationMs`. A rest row
stored with a plan before this rule existed still round-trips locally, but its
wire form omits the plan. Verified by
`watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolValidatorTests.swift`
(`testS165ARestCarriesNoPlannedLengthAndStillConforms`,
`testS165EveryOtherTimerKindKeepsItsPlannedLength`,
`testS165ARestWithAPlannedLengthIsRefused`,
`testS165AStaleRestPlanNeverReachesTheWire`) and, for the Dart twin, by
`test/sync_protocol_fixtures_test.dart` (`S-165 the wire refuses a rest length`
→ `a rest carries no planned length, a round keeps one, and a rest with one is
refused`) and `test/watch_session_engine_test.dart` (`Timer derivation` → `a
stored rest row never carries its stale plan onto the wire`).

A `timer_state` message is authoritative for every timer kind it names. A kind
carrying `null` clears that timer. A `session_snapshot` is authoritative for
timer state as a whole; kinds it omits are cleared, except a kind whose newest
row the snapshot's sender did not write — a snapshot speaks for the countdowns
it started, and MUST NOT stop one the receiver started itself. A kind carrying
`null` in a snapshot is cleared even so. Verified by
`watch/watchos/Tests/WatchSessionEngineTests/WatchLoggingTimersTests.swift`
(`testS79ASnapshotLeavesTheWristsCountdownRunningAndStopsThePhones`,
`testS79AKindNamedNullIsStillCleared`) and, for the Dart twin, by
`test/watch_logging_timers_test.dart` (`S-79 a snapshot leaves the wrist's
countdown running and stops the phone's own`, `S-79 a kind named null is still
cleared`).

A timer MAY name the exercise slot it is for with `sessionExerciseId` — a
non-empty string, the slot's id — which is optional and changes no version. A
work timer (`round`, `hold`, `elapsed`) that a device starts names the slot it
was started on; a rest names none, and a rest never carries it. A receiver
keeps a timer for another slot and shows it only for that slot: the watch
hides a timer that came from a message for another slot, but a clock it
started itself keeps running across an exercise change. The hiding holds only
for a slot the session does not hold; for a held slot the wrist follows the
phone to that exercise (plan 54,
`docs/state_management/watch_surface_wrist.md`, S-8401). For the work kinds the
earlier start wins: a receiver that already holds a running or paused timer of
the same kind and the same slot with an EARLIER `startedAt` ignores an
incoming running or paused timer with a later one; an incoming stopped timer
always applies; and a rest keeps last-write behaviour, a newer rest
superseding the older one. The earlier-start rule applies to a snapshot's
`timers` too. The map holds one timer per kind, so a newer timer
of a kind for another slot supersedes the older one. Verified by
`watch/watchos/Tests/WatchSessionEngineTests/WatchLoggingTimersTests.swift`
(`testS6005AnEarlierPhoneStartReplacesTheWristsRunningTimer`,
`testS6005ALaterPhoneStartLeavesTheWristsTimerAlone`,
`testS6005AStoppedPhoneRowWithALaterStartStillStopsTheTimer`,
`testS6005AnEarlierPhoneStartForAnotherSlotIsStored`,
`testS6005ALaterTimerForAnotherSlotIsStoredNotIgnored`,
`testS6005AStartAfterThePreviousTimerStoppedIsStored`,
`testS6005RestIsNotAnEarlierStartWinsKind`), by
`watch/watchos/Tests/WatchSessionEngineTests/WatchTimedWorkTests.swift`
(`testS6002AStartOfATimedSlotNamesTheSlotOnTheWire`,
`testS6002AStartOfAHoldSlotNamesTheSlotOnTheWire`,
`testS6002AStartOfARoundsSlotNamesTheSlotAndKeepsItsLength`,
`testS6002TheRestTheFollowingLogStartsCarriesNoSlot`,
`testS6004APhoneTimerForASlotTheLadderDoesNotHoldIsNotTheWristsWorkClock`,
`testS6004APhoneTimerForAHeldSlotMovesTheWristToIt`,
`testS6004AClockTheWristStartedSurvivesTheJump`,
`testS6004APhoneTimerWithNoSlotIsShownForTheCurrentSlot`) and, for the Dart
twin, by `test/watch_logging_timers_test.dart` (`S-6006 the earlier start wins
at adoption` → `an earlier phone start replaces the wrist start`, `a later
phone start leaves the wrist start alone`, `a stopped phone row with a later
start still stops it`, `a timer for another slot is stored beside`, `a phone
rest with a later start still supersedes`) and
`test/watch_session_engine_test.dart` (`S-6006 a work timer says which
exercise it is for` → `a work timer started with a slot names it on its own
frame`, `a rest names none, whatever it was started with`, `a timer row keeps
its slot across the store`, `a row written without the slot restores with
none`, `a stopped row keeps the slot of the row it copies`).

## Session capture (normative)

A wrist that ends a session reports two session-scoped events and the
summaries it computed from its own sensor readings. Raw readings never travel:
the fields below are the only values derived from them that appear on the wire.

- **`effort_rating`** carries `rating`, an integer on the scale
  `watch/contract/watch_effort_rating_contract.json` defines. A wrist appends at
  most one per session, with `entryId` and `eventId` both `rating-<sessionId>`,
  and never edits one. The phone's own rating for the session is final
  (authority rule 4).

  The phone MAY answer first: its `session_snapshot` MAY carry the session's
  `effort_rating` entry, with `entryId` and `eventId` both `rating-<sessionId>`
  — the wrist's own id — a `rating` on the 1..5 scale and its `loggedAt`, when
  the phone answered the session's effort question first. The wrist stores a
  snapshot entry under its own `entryId`, so a wrist that owed the question for
  that session holds a rating for it and stops asking, while a wrist that
  already holds `rating-<sessionId>` keeps its own record — it never edits one.
  There is no schema, field or version change: both validators already accept
  `effort_rating` in a snapshot's `entries`. The phone sends it once per session
  (when the frame was delivered), and never when the converged session already
  holds an `effort_rating` entry — that is the wrist's own answer. Phone side:
  `lib/state/watch/live_session_mirror_state.dart` (`sendRatingFor`,
  `holdsEffortRating`) and `lib/state/watch/watch_session_auto_push.dart`
  (`_pushRating`); wrist side:
  `watch/watchos/Sources/WatchSessionEngine/WatchSessionEngine.swift`
  (`hasEffortRating`, `storeSnapshotEntry`). Pinned by
  `test/rating_first_answer_push_test.dart` (`S-4306`) and
  `watch/watchos/Tests/WatchSessionEngineTests/WatchEffortRatingTests.swift`
  (`testS4310ThePhonesRatingInASnapshotClosesTheOwedQuestion`).
- **`session_end`** carries the session's `startedAt` and `endedAt`, its
  `status` (`completed` or `abandoned`), its `modality` when it has one, the
  session's heart-rate summary, and the measured active energy
  (`activeEnergyKcal`) when there is one. A wrist appends exactly one for each
  session it
  created — `entryId` and `eventId` both `end-<sessionId>` — at the session's
  first transition to completed or abandoned, whichever device caused it. A
  session reopened and ended again gets no second one, and a session the wrist
  joined from the phone gets one too, marked `followed: true`, carrying only
  the heart-rate summary (the phone stores nothing else from it). `endedAt` is
  the wrist's clock when the wrist ended the session, the payload's `at` when a
  `session_lifecycle` from
  the phone did, and the envelope's `sentAt` when a `session_snapshot` from the
  phone did.
- **Phone-logged entries.** The phone logs sets too, and mints their ids itself:
  `entry-<sessionExerciseId>-<n>`, where `n` is the entry's ordinal among the
  sets logged in that slot, with `eventId` equal to `entryId` as it is on the
  wrist. A phone id names the same entry on every projection, and cannot collide
  with the UUIDs a wrist mints.
- **Summary fields.** Each travels only on the kinds in the table; anywhere
  else it is a `semantic_violation`, in an `observations_up` event and in a
  `session_snapshot` entry alike. A value is absent when nothing was measured,
  never zero: the heart-rate fields have a minimum of 1, so a zero-filled
  summary cannot be sent. An event is never re-sent with different values.

| Field | Carried by | Meaning |
|-------|-----------|---------|
| `avgHeartRateBpm`, `maxHeartRateBpm` | `timed`, `round`, `hold`, `session_end` | Mean and maximum heart rate over the entry's active window — pauses excluded — or, on `session_end`, over the whole session. The two travel together, and the average never exceeds the maximum |
| `activeEnergyKcal` | `session_end` | The active energy, in kilocalories, the wrist's workout measured over the whole session. Absent when nothing was measured; a zero total is never sent |
| `steps` | `timed` | Steps inside the window, from the wrist's step counter. A measured zero is sent |
| `distanceSource` | `timed`, with `distanceMeters` | Where the distance came from: `gps`, `entered` or `estimated` |
| `pausedMs` | `round` | The round's accumulated pause, which its active window excludes. Never longer than the window |
| `setBlockHeartRates` | `session_end` | One heart-rate pair per *set block* — the sets logged for one `sessionExerciseId` and `exerciseId` pair — with the span it covers. Each block appears once |
| `route` | `session_end` | The GPS route the wrist recorded for a completed session: 2 to 1000 points, oldest first, each `{tMs, lat, lon}` — `tMs` the whole milliseconds from the entry's `startedAt` (at least 0), `lat` and `lon` in degrees to 6 decimals. Absent when the session had no route worth keeping, was abandoned, or the wrist is an Apple Watch (it hands its route to Apple Health). The phone may ignore it. A receiver that does not know the field refuses the whole frame, so both ends ship together |
| `heartRate` | `session_end` | The heart-rate readings the wrist recorded for a completed session: 2 to 360 points, oldest first, each `{tMs, bpm}` — `tMs` the whole milliseconds from the entry's `startedAt` (at least 0), `bpm` a number from 1 to 300 to one decimal. A session with more than 360 readings is thinned into 360 equal time buckets, each point the bucket's mean time and mean rate. Absent when fewer than two readings qualified, the session was abandoned, or the wrist is an Apple Watch (it hands its readings to Apple Health). The phone may ignore it. A receiver that does not know the field refuses the whole frame, so both ends ship together |
| `rating` | `effort_rating` | The session effort rating |
| `status`, `modality` | `session_end` | How the session ended, and its modality |

`fixtures/valid/observations_up_session_capture.json` is the shape in full, and
`watch/contract/watch_capture_contract.json` is one session end to end: the
events a wrist emits and what the phone holds after importing them.

A phone-side change to a distance is never sent to the watch: a `correct_entry`
correction carries no distance
(`fixtures/invalid/structure_change_correction_distance.json`).

## Idempotency and reconciliation (normative)

- Every observation MUST be safe to deliver more than once. Re-applying an
  event whose `eventId` or `entryId` has already been seen MUST NOT create a
  second entry and MUST NOT raise an error.
- On connect and on reconnect, the devices exchange `session_snapshot`. A
  snapshot MUST replace structure, status, revision, and timer state, and its position unless the position echo rule below holds it back.
  When it names the session the receiver holds, its entries MUST be merged by
  `entryId` rather than replacing the local set, so observations the
  snapshot's sender has not seen are not lost; an `entryId` the receiver already
  holds MUST NOT be stored a second time.
- A `session_snapshot` whose envelope `sentAt` is earlier than the newest
  snapshot `sentAt` the receiver has applied MUST change nothing: the receiver
  applies no structure, status, position, revision, timers, entries or
  tombstone clearing from it, and answers nothing. An equal `sentAt` applies
  (as reference data does). The comparison is made against the receiver's
  single newest stamp across all workouts — an old workout's snapshot cannot
  revive it — and uses only the sender's own clock, so no clock agreement
  between the devices is needed. The watch keeps the stamp from its stored
  snapshot rows, so it survives a relaunch; the phone's mirror keeps it in
  memory. The phone still stages the entries a stale watch snapshot carries:
  they are real observations, and staging is idempotent. Known limit: a sender
  whose clock is set backwards by hand is ignored until its clock passes the
  old instant — the same limit reference data has.
- The position echo rule:
  A wrist that moves its own position (the pager, the menu, an advance, the
  rest screen's Next where the wrist has one) remembers, in memory only and for the session it holds, the
  last 8 slots it moved away from and the instant (its own clock) it left each.
  When it applies a `session_snapshot` for that session it keeps its own
  current slot as the position, and applies everything else the snapshot
  carries, when ALL of these hold: the snapshot's `currentExerciseIndex` names,
  in the snapshot's own `exercises`, a slot the wrist left; the snapshot's
  envelope `sentAt` is earlier than the most recent instant the wrist left
  that slot plus 10 000 ms; and the wrist's current slot is still in the
  snapshot's `exercises`. A snapshot that already names the wrist's current
  slot changes nothing. A snapshot naming a third slot, a snapshot sent
  10 000 ms or more after the wrist left the slot, a `session_lifecycle`, a
  `structure_change` and the phone's running-timer adoption are never held.
  A relaunch forgets the moves (a snapshot arriving after one applies its
  position as before).

  Why: a phone answers a request with a snapshot built before it has applied
  the wrist's `session_lifecycle` for a move made a moment earlier; without
  this rule the snapshot moves the wrist back to the slot it just left and the
  next work clock or logged effort is named after that slot (the 2026-11-23
  holds workout).

  It is the ONE rule in the snapshot protocol that compares the sender's
  `sentAt` with the receiver's own clock, which the stale-snapshot rule above
  deliberately avoids: the window (10 000 ms) is far above the drift between
  two paired devices, and the rule only ever decides whether an echo of a slot
  the wrist just left is held, so a skew can never block a real phone move.
  Pinned by `watch/contract/watch_position_echo_contract.json` (read by both
  wrists), `test/wear_position_echo_test.dart` and
  `watch/watchos/Tests/WatchSessionEngineTests/WatchPositionEchoTests.swift`.

  The wrist notes a held position in its diagnostics log as
  `position_kept kept=<slot> echo=<slot>` (opaque slot ids, never a name).
- Each device handles incoming messages one at a time, in the order its radio
  delivered them. The phone does it in `WatchConnectivityTransport._dispatch`
  (a handler that does not finish within 30 s is reported and given up on, so
  later messages are not stuck behind it); the watch does it in
  `WatchInboundLane`, fed by the radio's delegate callbacks in arrival order.
- A `session_snapshot`'s `entries` are the entries its sender logged: a receiver
  MUST NOT add them back under a second `entryId`, and MUST NOT read a snapshot
  as a claim about entries its sender did not log. Entries are ordered by
  `loggedAt`, then by `entryId` where two share an instant.
  `fixtures/valid/session_snapshot_with_entries.json` is the shape, and
  `fixtures/reconciliation/phone_entries_merge.json` pins the merge.
- A snapshot naming an `entryId` the receiver already holds MUST be read as its
  sender's current values for that entry: the receiver MUST re-state the entry
  from the snapshot's payload — the correction the sender made is what it shows
  — and MUST NOT store a second row or rewrite the record it already holds.
  Only the watch re-states: for an id it holds it takes the values the phone's
  snapshot carries for it. A phone that receives a watch snapshot keeps the
  values it already holds for an id — its model does not re-state, because the
  watch does not edit existing records (authority rule 1) — and the phone's
  answer carries the watch's own values for the watch's own entries, so a
  re-statement of one is a no-op. Verified by the wrist-side tests in
  `watch/watchos/Tests/WatchSessionEngineTests/WatchPhoneEntriesTests.swift`
  (`testS35AReStatementShowsThePhonesNewValueAndLeavesTheRow`,
  `testASecondEditWinsOverTheFirst`), by the phone-side half of the two stacks'
  agreement in `test/watch_reconciliation_cross_stack_test.dart` (`S-35 a held id
  the phone edited is re-stated on the wrist, not resaved`: the wrist shows the
  new value, the phone its own), and, for the Dart twin,
  `test/watch_session_projection_test.dart`
  (`S-35 a re-statement is append-only and doubles nothing`,
  `S-35 a second edit wins over the first`).
- A snapshot that names a session other than the one the receiver holds is not
  a merge. It MUST replace the held session wholesale — structure, status,
  position, revision, timers, and entries — so entries never merge across
  sessions. The receiver adopts it and MUST NOT answer it: re-assertion (below)
  is for a snapshot of the session the receiver holds.
  `fixtures/reconciliation/session_switch.json` pins it.
- The one exception to that replacement is the wrist mid-workout: a snapshot
  naming another session MUST be refused whole while the wrist holds an
  `active` session of its own with a non-empty ladder — nothing applied, no row
  written, nothing emitted, and no session end captured for the session the
  snapshot names. What the user is in the middle of is not interrupted by a
  frame that is not about it. A wrist holding nothing, holding a session that
  has already ended (`completed` or `abandoned`), or holding a session whose
  ladder is empty adopts the snapshot as above. Verified by
  `watch/watchos/Tests/WatchSessionEngineTests/WatchSessionEngineTests.swift`
  (`testS77AForeignSnapshotChangesNothingAndSaysNothing`,
  `testS77ARefusedSnapshotDoesNotEndASessionTheWristCreatedEarlier`), with the
  counter-cases `testS77TheSameSnapshotAppliesOnceTheWristHasFinished` and
  `testS77AWristWithAnEmptyLadderReservesNothing`, and, for the Dart twin, by
  `test/watch_session_engine_test.dart` (`S-77 a snapshot for another session
  changes nothing and says nothing`, `S-77 counter-case the same snapshot
  applies once the wrist has finished`, `S-77 counter-case a wrist with an
  empty ladder reserves nothing`).
- Session-scoped frames name the session they are about. A receiver MUST
  refuse a `session_lifecycle`, `timer_state`, `structure_change` or
  `exercise_push` whose `sessionId` is not the id of the session it holds —
  nothing applied, no row written, no answer sent — because a frame about
  another session is not news about this one. Verified by
  `watch/watchos/Tests/WatchSessionEngineTests/WatchSessionEngineTests.swift`
  (`testS78ALifecycleForAnotherSessionConcernsNobodyHere`,
  `testS78AnAdvancedPositionForAnotherSessionMovesNothing`,
  `testS78AStructureChangeForAnotherSessionWritesNoRow`,
  `testS78AnExercisePushForAnotherSessionLandsNowhere`,
  `testS78TimerStateForAnotherSessionAdoptsNoTimer`) and, for the Dart twin, by
  `test/watch_session_engine_test.dart` (`S-78 a lifecycle for another session
  concerns nobody here`, `S-78 an advanced position for another session moves
  nothing`, `S-78 timer state for another session adopts no timer`,
  `S-78 a structure change for another session writes no row`,
  `S-78 an exercise push for another session lands nowhere`).
- Between snapshots, incremental messages keep the two sides aligned. A device
  that reconnects MUST resume from the last snapshot it reconciled, then replay
  the observations it accumulated while apart.
- On sync, a wrist MUST re-send every observation the phone has not
  acknowledged, for every session it stores — not only the current one — in the
  order it stored them. A session that ended while the wrist was out of reach is
  still owed to the phone after the next one starts.
- A device MAY ask its peer for a snapshot at any time — joining a session that
  is already running, or resuming after a reconnect. The request is a transport
  concern and carries no message of its own; the answer MUST be a
  `session_snapshot`. A device with no session to report answers nothing: an
  empty session is not a state, and a device that has logged nothing is not
  the authority on anything.
  Verified by `test/live_mirroring_test.dart` (`S-006 joining an in-progress
  phone session from the watch`, `S-009 a sessionless watch answers a snapshot
  request with nothing`) and by watchOS
  `WatchLiveMirroringTests.testASnapshotRequestIsAnsweredOnce` and
  `WatchLiveMirroringTests.testASessionlessWatchAnswersNothing`.
- The phone MAY send a `session_snapshot` of the session it is in without being
  asked, so a change the user makes on the phone reaches the wrist on its own
  rather than at the wrist's next sync. Such a frame carries the position the
  receiver last reported, never the sender's own first slot, so a wrist on its
  third exercise is not moved back to its first. Verified by
  `test/watch_session_auto_push_test.dart` (`S-71 the push reports the wrist's
  position, not slot 0`) and by `test/watch_session_projection_test.dart`
  (`S-76 the answer carries the position the wrist is on`).
- The wrist MUST also send a `session_snapshot` of the session it is in without
  being asked, so a session the user starts on the wrist and an exercise they add
  to it reach the phone on their own rather than at the wrist's next sync: a
  wrist start announces its `session_lifecycle` and then one `session_snapshot`,
  and a wrist-originated structure change moves the snapshot's `revision`.
  Verified by watchOS
  `WatchSessionEngineTests.testS100AWristStartSendsItsLifecycleThenItsOwnSnapshot`,
  `WatchSessionEngineTests.testS101AWristAddedExerciseArrivesAsASecondSnapshotWithAMovedRevision`,
  and — for the three frames a change from the phone can arrive as —
  `WatchSessionEngineTests.testS104AnExercisePushFromThePhoneIsNeverAnnouncedBack`,
  `WatchSessionEngineTests.testS104AStructureChangeFromThePhoneIsNeverAnnouncedBack`
  and
  `WatchSessionEngineTests.testS104ASnapshotFromThePhoneIsNeverAnsweredWithTheWristsOwn`,
  and by the Dart twin's `test/watch_session_engine_test.dart` (`S-100 a wrist
  start sends its lifecycle, then its own snapshot`, `S-101 a wrist-added exercise
  arrives as a second snapshot with a moved revision`, `S-104 nothing from the
  phone is announced back`).
- A push MUST NOT re-send a payload equal to the one it last sent: a state that
  notifies without changing anything the peer can see MUST NOT produce a frame,
  and a burst of changes inside one window MUST be composed into one. The
  comparison is over the payload's encoding, so a `revision` that does not move
  is not a reason to speak and one that moves is not a reason to stay silent.
  Verified by `test/watch_session_auto_push_test.dart` (`S-74 five
  notifications without a change push nothing`, `S-75 three changes inside the
  window are one frame`, `S-75 the trailing window closes by itself`).
- A frame the phone applied from the wrist MUST NOT be pushed back: applying a
  peer's frame re-composes the payload and stores it as the last-sent one
  without sending, so a push is never a reply to the wrist's own news. Verified
  by `test/watch_session_auto_push_test.dart` (`S-80 the wrist's own set and
  its snapshot are not answered with a push`).
- A push the transport cannot carry is not marked as sent: the failure is
  reported and the push MUST NOT queue it, retry it, or hold any user-visible
  state for it — what is owed is composed afresh and offered again by the next
  trigger, never read from a queue. Catching up is the peers' own
  reconciliation, not a queue. Verified by `test/watch_session_auto_push_test.dart`
  (group `S-83 a push the radio cannot carry is owed`, `S-83 a failed send is
  reported per attempt, changes nothing, and the same state is offered again`).
- A push re-delivered MUST change nothing: it is an ordinary snapshot or
  lifecycle, so re-applying one MUST NOT write a second row, a second entry, or
  a second end. Verified by `test/watch_session_auto_push_test.dart` (`S-81 the
  same snapshot twice writes nothing new on the wrist`, `S-81 the same
  lifecycle twice ends the wrist's copy once`, `S-81 the same observation twice
  leaves the phone unchanged and pushes nothing`).
- A snapshot MUST NOT be answered with a snapshot that says the same thing:
  agreeing peers stay silent, or two connected devices would answer each other
  for ever. This is the phone's rule to apply, and it applies to the phone
  alone: structure is the phone's to own (authority rule 2), so when a watch
  snapshot of the session the phone holds reports a different shape, the phone
  answers with the shape it held, and a watch never answers a snapshot at all —
  its ladder is the phone's reflection, and a watch that re-asserted one would
  be originating structure.
  Entries are not part of this comparison: they merge by `entryId`, so an entry
  one side lacks is a convergence in progress rather than a disagreement.
  Verified by `test/live_mirroring_test.dart` (`S-008 a snapshot the phone
  disagrees with is answered with its own`) and by watchOS
  `WatchLiveMirroringTests.testPendingObservationsSurviveARelaunchAndClearOnTheSnapshotsReceipt`.
- Concurrent edits are resolved by authority, not by last-write-wins: structure
  comes from the phone, entries come from whoever logged them.
- The first ending of a session is final. `completed` and `abandoned` are
  terminal, and a session that has reached either MUST NOT return to `active`:
  a later `started`, the `active` status of a `session_snapshot`, and the
  receiver's own later finish or discard MUST change neither its status, nor
  its end instant, nor the entries it holds. Status decides before time — an
  `active` payload never displaces a terminal status, however recent its
  `sentAt`. Lifecycle messages are applied in the order received, and that
  order is authority for nothing: it decides no status, no end instant and no
  entry, so two devices that heard the same messages in different orders hold
  the same session.
  Terminal against terminal, the earlier end instant wins: an arriving terminal
  lifecycle (`payload.at`) or snapshot status (`sentAt`, the snapshot's own
  record of when its state was taken) replaces the held terminal row only when
  its instant is earlier by more than the skew tolerance below. Two terminal
  ends within that tolerance are the same instant and are settled by status —
  `completed` before `abandoned`, so a finish is never deleted over a stamp the
  two clocks could not have told apart — and, still level, by the
  lexicographically smaller `messageId`, so both devices settle on the same
  record. The instants compared are the two devices' wall clocks, so the
  tolerance is 2000 ms and inclusive of exactly two seconds: skew inside it
  never decides an ending on its own, and a discard must be stamped more than
  two seconds before the finish to delete it. The tolerance applies between
  ends of DIFFERENT status only: two ends of the SAME status compare exactly —
  the earlier wins, and only an exactly equal pair reaches the `messageId`
  tie-break — because nothing is at stake between them but the end time, and a
  skew of a fraction of a second must not make the outcome depend on which
  random id sorts first (`orderEnds`, S-15411). Both implementations carry the
  same number — `kEndSkewToleranceMs` (`lib/core/sync_protocol/end_skew.dart`)
  and `WatchSessionEngine.endSkewTolerance`.
  Independently of that comparison, the phone bounds an end it applies from a
  frame to its own clock plus five minutes at application time — an application
  policy of the receiving device, not a reconciliation rule, and a past end is
  never touched — so a wrist clock running ahead cannot stretch the phone's end
  into the future (S-16401 in `test/watch_session_adoption_bridge_test.dart`,
  S-16404 in `test/watch_session_import_end_clamp_test.dart`).
  A discard that wins this comparison deletes the workout: the phone removes
  the session row and the sets it logged from its history, Health included, and
  the wrist's copy of that session reads `abandoned` — a finish the user had
  already walked away from is never stored.
  A frame naming an ended session is not refused whole: its entries still
  merge by `entryId`, because a set the sender logged before it heard of the
  end is real training, and its `timers` MAY stop a timer of that session by
  naming the kind `null`, while a running or paused timer it carries MUST NOT
  be started. Pinned by `fixtures/reconciliation/ended_is_final.json`,
  `fixtures/reconciliation/discard_before_finish.json`,
  `fixtures/reconciliation/lifecycle_started.json`,
  `fixtures/reconciliation/lifecycle_completed.json` and
  `fixtures/reconciliation/lifecycle_transitions.json` (walked by
  `test/sync_protocol_fixtures_test.dart`, `S-004 every reconciliation fixture
  converges on its expected state`) and by the Dart twin's
  `test/watch_session_engine_test.dart` (`S-14601 the ending stands and the
  later start adds no row`, `S-14602 the wrist keeps its end, merges the late
  set, starts no timer`, `S-14603 the applied end stops every timer, once`,
  `S-14605 the wrist's own finish cannot upgrade a discard`, `S-14611 a start,
  an active snapshot, a discard and a later end all leave the first ending
  standing`).
- The phone MUST report its own finish. A session the phone has ended (its
  record carries an end) MUST be announced with `completed`, and one the phone
  discarded (its record is gone) with `abandoned`, once each — once per session,
  so a second session ended in the same run is announced for itself, and so an end
  that a frame from the watch lands on inside the phone's own debounce window is
  still announced. What is announced is a session the phone itself composed and
  told the watch about — announced by its own id, once, when its end is decided,
  and read from that session's own record, however many such sessions are still
  pending: a past session the user opens on the phone
  MUST NOT be read as the shared one ending,
  and MUST NOT be announced; a session the phone never held — one the wrist
  started on its own — MUST NOT be announced at all, whatever its record says;
  and an end the watch itself caused MUST NOT be announced back at it. Verified
  by `test/watch_session_auto_push_test.dart` (`S-72 finishing on the phone ends
  the wrist's copy, once`, `S-73 discarding on the phone abandons the wrist's
  copy, once`, `S-84 opening a past session pushes nothing for the live one`,
  `S-85 two finishes and a discard are announced once each, under each session's
  own id`, `S-85 the end the wrist itself caused is not announced back at it`,
  `S-86 the phone's own push does not end the wrist's live session`,
  `S-87 a frame the wrist sends inside the window does not lose the finish it
  landed in`, `S-87 a frame the wrist sends inside the window does not lose the
  discard it landed in`,
  `S-88 browsing a past session and then finishing the live one inside one
  window still announces the finish`) and by
  `test/watch_session_finish_test.dart` (`S-5 the phone's own finish is
  reported, and the wrist is answered at its next sync`).
- `revision` increases by one per applied structure change, so two clients can
  tell at a glance whether they are looking at the same session shape.
- Applying the same event stream twice MUST produce the same end state as
  applying it once. `fixtures/reconciliation/duplicate_delivery.json` and
  `fixtures/reconciliation/snapshot_then_events.json` pin both halves of this.
- A frame the sender handed to the platform queue while the peer was apart MAY
  arrive late and more than once; the rules above (replace by `entryId`,
  `changeId` no-op, stale `session_snapshot` ignored) make that harmless. The
  sender SHOULD withdraw a queued copy it supersedes, but a receiver MUST NOT
  rely on it. The wrist is such a sender too: a queued `session_snapshot` older
  than the newest the phone applied is ignored, and a repeated
  `session_lifecycle` is a no-op.
- A glass of water tapped on the wrist travels as an `observations_up` event of
  kind `water_glass` carrying exactly `entryId`, `eventId` (equal to it), `kind`,
  `loggedAt` (the instant of the tap) and `glassChange` — `add` or `remove`, one
  glass, never a total and never a signed number. The envelope's `sessionId` is
  always the day's nutrition id (`nutrition-YYYY-MM-DD`), even while a workout
  runs, so no session snapshot, inbox or mirror ever holds a tap. The phone owns
  the day's water and MUST change it at most once per `entryId`, across
  redelivery and its own relaunch: it applies a tap to the phone's local calendar
  day of `loggedAt` (a glass tapped before midnight counts for that day), adds or
  removes one glass by its own buttons' math (a remove never takes the day below
  0 ml, and a remove at 0 ml is still recorded as applied), and records the
  `entryId` in the same write; a day records at most 500 tap ids, and a tap
  beyond that changes nothing. Every `water_glass` `entryId` of a conformant
  message is named in a `receipt` — applied, already applied or over the cap
  alike — and a refused message applies and acknowledges nothing.
- `water_down` is the phone's answer: `day` is the phone's local calendar date
  when it built the frame (zero-padded `YYYY-MM-DD`), `glasses` the day's volume
  divided by one tap's step and rounded down (250 ml with kg, 237 ml with lbs:
  the phone's current per-tap step), and `appliedTapIds` the day's recorded tap ids in the order the
  phone applied them, each once. It is one frame, never batched, and the wrist
  keeps the newest by the `preferences_down` rule (latest `generatedAt` applies,
  a tie goes to the copy received later, an older copy that arrives late replaces
  nothing). The wrist counts from the held frame's `glasses` when its `day` is
  the wrist's own local date, and from 0 otherwise; then, in `loggedAt` order,
  it folds in each of its own taps made on its local today whose `entryId` the
  frame does not list — `add` adds one, `remove` takes one away but never below
  0. A `receipt` does not take a tap out of that count, only the frame's
  `appliedTapIds` does, and a wrist emits no tap once its own taps of its local
  day reach `appliedTapIds`' `maxItems`, so every tap it has had receipted is
  listed. The two devices are assumed to share one time zone. The wrist's routines
  request MAY carry `wantsWater: true` — omitted, never `false` and never null,
  otherwise — and the phone reads it as asked only when the value is the boolean
  `true` (the `holdsBests` rule). A phone asked so sends one `water_down` for its
  today on every such request, whatever `since`, the exercise-list version or
  `holdsBests` decide, after the last `exercises_down` and before `bests_down`;
  and after a message carrying at least one `water_glass` event, it sends one
  after the `receipt`. A phone tap is not pushed: the wrist learns it at its next
  sync. A frame the radio did not carry is not retried. Pinned by the contract
  row `routinesWater` (`watch/contract/watch_start_paths_contract.json`) and by
  `fixtures/valid/water_down.json`, `fixtures/valid/water_down_empty_day.json`
  and `fixtures/valid/observations_up_water.json`.

## Versioning policy (normative)

- Every message MUST carry the protocol version it was written against.
- A receiver MUST NOT interpret a message that advertises a different version —
  older or newer. It MUST reject the message, MUST NOT apply it, and MUST
  answer with a `session_snapshot` so the peer converges from authoritative
  state instead of from a stream it cannot read.
- After a version mismatch the pair stays in snapshot-only exchange until both
  devices advertise the same version. A device that cannot read the other's
  snapshot MUST suspend sync and surface an upgrade prompt; it MUST NOT resume
  incremental sync.
- Version 1 is the only version defined today. Adding a version means adding
  schemas, fixtures, and a `## Version history` entry here; it never means
  editing a fixture that v1 clients already ship.

`fixtures/reconciliation/version_mismatch.json` carries both directions of the
mismatch (watch older, watch newer) with the decision each must produce.

## Validation profiles

- **Conformance (this repository, both watch clients).** Strict: unknown fields
  are rejected, every required field must be present, and every valid fixture
  must parse. This is what `additionalProperties: false` is for — it turns a
  typo and a stray remaining-time field into a build failure.
- **Cross-version reading.** Lenient: ignore fields the reader does not know,
  require the fields it does, and never guess at a field it cannot interpret.
  This profile exists only so a peer one version away can still read a
  `session_snapshot`; it is not an invitation to skip the conformance profile.

## Rejection codes

A rejection carries a stable machine-readable `code`, the `path` inside the
message, and a human-readable reason. Clients MUST switch on the code, never on
the reason text.

| Code | Meaning |
|------|---------|
| `unsupported_protocol_version` | The message advertises a version this receiver does not speak. The payload was not read |
| `unknown_message_type` | `type` is missing, not a string, or not a defined message family |
| `missing_schema` | The receiver has no schema document for a known type |
| `unresolvable_reference` | A `$ref` in the schema could not be resolved — a defect in the schema set, not in the message |
| `missing_required_field` | A field the schema requires is absent |
| `unexpected_field` | A field the schema does not define is present (this is how a remaining-time field is caught) |
| `invalid_type` | The value is not the type the schema requires |
| `invalid_enum_value` | The value is not one of the allowed values |
| `invalid_const_value` | The value is not the single value a message type pins (e.g. `type`, `origin`) |
| `constraint_violation` | A bound was broken: `minItems`, `minLength`, `minimum`, `maximum`, or `pattern` |
| `no_matching_variant` | The value matches none (or more than one) of the allowed shapes in a `oneOf` |
| `semantic_violation` | The message is well-formed but violates a rule JSON Schema cannot express — fallback coverage, timer kind mismatch, position out of range, a workout entry without its exercise, a repeated `eventId`, a summary field on a kind that does not carry it |

## Consuming these fixtures

All three clients run the same files. Each MUST run every fixture in
`fixtures/manifest.json`: conforming fixtures MUST validate, non-conforming
fixtures MUST be rejected with the code and reason the manifest states, and
every reconciliation fixture MUST converge on its `expected` state.

- **Phone (Flutter).** `test/sync_protocol_fixtures_test.dart` walks the
  manifest and covers all three. `test/live_mirroring_test.dart` replays the
  same register through the phone's live mirror
  (`lib/state/watch/live_session_mirror_state.dart`) and through the Wear OS
  watch engine, which is what keeps "the phone's half" and "the watch's half"
  of the apply rules from drifting apart. The standing `flutter test` gate runs
  both, so they also run as part of the pre-release check.
- **watchOS.** The Swift package that owns the watch-side sync client MUST load
  the same JSON from this directory and re-run the conformance and
  reconciliation cases in XCTest: `SyncProtocolFixturesTests.swift` for
  conformance, `WatchLiveMirroringTests.swift` for the watch engine's half of
  the reconciliation.
- **Wear OS.** The Kotlin module MUST do the same in JUnit, using the repository
  copy of `fixtures/manifest.json`.

A client that disagrees with a fixture has found either a bug or a protocol
change. Fix the bug, or change the spec, the schema, and the fixture together in
one pull request — never edit a fixture to match an implementation.

## Version history

| Version | Date | Notes |
|---------|------|-------|
| 1 | 2026-07-13 | First published protocol: seven message families, the authority rules, wall-clock timer state, snapshot reconciliation |
| 1 (amended) | 2026-09-25 | Session capture: the `preferences_down` message; the `effort_rating` and `session_end` event kinds; the heart-rate, steps, pause and set-block summary fields; the session-switch rule; the resend rule. Additive, as the `receipt` addition was: both clients ship from this repository in one release, v1 is unreleased, and no receiver that predates the change exists. No existing fixture changed |
| 1 (amended) | 2026-09-27 | Session capture: the `distanceSource` summary field on a `timed` entry that also carries `distanceMeters`. Additive for the same reason as the 2026-09-25 amendment; optional in this release, PR 3c makes it required when the watch sends it. No existing fixture changed |
| 1 (amended) | 2026-10-05 | Phone-logged entries: authority rule 1 states that the phone MAY add entries it logged, which arrive in its `session_snapshot`; a snapshot's `entries` are the sender's own and are ordered by `loggedAt` then `entryId`; entries merge by `entryId`, and an `entryId` a receiver already holds is not stored a second time; the id a phone mints for a set it logged is `entry-<sessionExerciseId>-<n>` with `eventId` equal to it. The wire shape does not change — `session_snapshot` already requires `entries` and envelope already carries every metric a set needs — so no schema and no version change. Additive for the same reason as the 2026-09-25 amendment; no existing fixture changed. `fixtures/valid/session_snapshot_with_entries.json` is the shape and `fixtures/reconciliation/phone_entries_merge.json` pins the merge |
| 1 (amended) | 2026-10-06 | Entries a snapshot re-carries: an `entryId` the receiver already holds is re-stated from the snapshot's payload — the receiver shows the sender's current values, stores no second row, and leaves the record it holds unrewritten. Only the watch re-states, taking for an id it holds the values the snapshot carries; a phone keeps the values it already holds, and the answer carries the watch's own values for the watch's own entries, so a re-statement of one is a no-op. The wire shape does not change — no schema and no version change — and no existing fixture changed: the re-statement is pinned by the wrist-side tests `watch/watchos/Tests/WatchSessionEngineTests/WatchPhoneEntriesTests.swift` (`testS35AReStatementShowsThePhonesNewValueAndLeavesTheRow`, `testASecondEditWinsOverTheFirst`) and the Dart twin's `test/watch_session_projection_test.dart` (`S-35 a re-statement is append-only and doubles nothing`). Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-10-06 | A band-assisted set: a `loadKg` MAY be negative down to -200 kg — a band or partner assist, a load below bodyweight — on an entry, a routine target and a correction alike. A value below -200 kg MUST be rejected as invalid, not clamped into range. The floor is the bound the phone's set editor already enforces, so the wire refuses no set the phone can produce. No new field, no schema shape change beyond the widened minimum, and no version change: only what is accepted widens, so nothing a v1 client accepted becomes invalid. No existing fixture changed. `fixtures/valid/observations_up_band_assist.json`, `fixtures/valid/session_snapshot_band_assist.json`, `fixtures/valid/structure_change_band_assist.json` and `fixtures/valid/routines_down_band_assist.json` are the shapes and `fixtures/invalid/observations_up_load_below_floor.json` is the refusal, pinned by `test/sync_protocol_fixtures_test.dart` (`S-58 an assisted set on the observations wire`, `S-59 the band-assisted set travels with its sign`, `S-65/S-66 one floor for a correction and a target`) and by `test/watch_reconciliation_cross_stack_test.dart` (`S-67 a re-stated assist is neither duplicated nor zeroed`) |
| 1 (amended) | 2026-10-06 | The wrist's session-acceptance rules: a `session_snapshot` naming another session is refused whole while the wrist holds an `active` session of its own with a non-empty ladder — nothing applied, no row written, nothing emitted, and no session end captured for the session it names — while a wrist holding nothing, holding a session that has already ended, or holding one whose ladder is empty adopts it as before; `session_lifecycle`, `timer_state`, `structure_change` and `exercise_push` are refused when their `sessionId` is not the id of the session the receiver holds; and a snapshot stops only the timer kinds its own sender wrote, so a countdown the receiver started keeps running, while a kind the snapshot carries as `null` is still cleared and a kind it carries running is still adopted. No new field, no schema change, no version change — no existing fixture changed — and the rules are pinned by `watch/watchos/Tests/WatchSessionEngineTests/WatchSessionEngineTests.swift` (`testS77AForeignSnapshotChangesNothingAndSaysNothing`, `testS77ARefusedSnapshotDoesNotEndASessionTheWristCreatedEarlier`, `testS78ALifecycleForAnotherSessionConcernsNobodyHere`, `testS78AnAdvancedPositionForAnotherSessionMovesNothing`, `testS78AStructureChangeForAnotherSessionWritesNoRow`, `testS78AnExercisePushForAnotherSessionLandsNowhere`, `testS78TimerStateForAnotherSessionAdoptsNoTimer`), by `watch/watchos/Tests/WatchSessionEngineTests/WatchLoggingTimersTests.swift` (`testS79ASnapshotLeavesTheWristsCountdownRunningAndStopsThePhones`, `testS79AKindNamedNullIsStillCleared`), and by the Dart twin's `test/watch_session_engine_test.dart` (`S-77 a snapshot for another session changes nothing and says nothing`, `S-78 a lifecycle for another session concerns nobody here`) and `test/watch_logging_timers_test.dart` (`S-79 a snapshot leaves the wrist's countdown running and stops the phone's own`). Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-10-06 | The phone's own push: the phone MAY send a `session_snapshot` of the session it is in without being asked, carrying the position the receiver last reported rather than its own first slot; a payload equal to the one last sent is not re-sent, a burst of changes inside one window composes into one frame, a frame the phone applied from the wrist is re-baselined rather than answered, ~~a push the transport cannot carry is dropped rather than queued~~ (superseded 2026-10-08 — see "Honest delivery" in the next row: a frame the radio did not carry stays owed and is offered again at the next trigger), and a push re-delivered changes nothing. The phone also MUST report its own finish — `completed` for a session it ended, `abandoned` for one it discarded — read from that session's own record, so a past session the user opens is not the shared one ending. No new field, no schema change, no version change, and no existing fixture changed. Pinned by `test/watch_session_auto_push_test.dart` (`S-70 the phone's own set is pushed as one snapshot, and the wrist's own set is not sent back`, `S-71 the push reports the wrist's position, not slot 0`, `S-72 finishing on the phone ends the wrist's copy, once`, `S-73 discarding on the phone abandons the wrist's copy, once`, `S-74 five notifications without a change push nothing`, `S-75 three changes inside the window are one frame`, `S-75 the trailing window closes by itself`, `S-80 the wrist's own set and its snapshot are not answered with a push`, `S-81 the same snapshot twice writes nothing new on the wrist`, `S-81 the same lifecycle twice ends the wrist's copy once`, `S-81 the same observation twice leaves the phone unchanged and pushes nothing`, `S-83 a failed send is reported per attempt, changes nothing, and the same state is offered again`, `S-84 opening a past session pushes nothing for the live one`), by `test/watch_session_projection_test.dart` (`S-76 the answer carries the position the wrist is on`) and by `test/watch_session_finish_test.dart` (`S-5 the phone's own finish is reported, and the wrist is answered at its next sync`). Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-10-06 | The wrist's own announcement: the wrist MUST send a `session_snapshot` of the session it is in without being asked — a wrist start emits its `session_lifecycle` and then one `session_snapshot`, a wrist-originated exercise add emits a second `session_snapshot` and moves `revision`, and a frame the wrist applied from the phone emits nothing. No new field, no schema change, no version change — `session_snapshot` already carries the ladder and `revision` already exists — and no existing fixture changed. Pinned by `watch/watchos/Tests/WatchSessionEngineTests/WatchSessionEngineTests.swift` (`testS100AWristStartSendsItsLifecycleThenItsOwnSnapshot`, `testS101AWristAddedExerciseArrivesAsASecondSnapshotWithAMovedRevision`, `testS104AnExercisePushFromThePhoneIsNeverAnnouncedBack`, `testS104AStructureChangeFromThePhoneIsNeverAnnouncedBack`, `testS104ASnapshotFromThePhoneIsNeverAnsweredWithTheWristsOwn`) and by the Dart twin's `test/watch_session_engine_test.dart` (`S-100 a wrist start sends its lifecycle, then its own snapshot`, `S-101 a wrist-added exercise arrives as a second snapshot with a moved revision`, `S-104 nothing from the phone is announced back`). Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-10-07 | Deleting a logged entry: the phone MAY remove an entry on the receiver by sending `structure_change` with a `delete_entry` change naming the entry's own id. A deletion is a **lens over the projection, never a rewrite**: the receiver hides the id from the session it shows and keeps the record it holds, so authority rule 1 stands unchanged. A `session_snapshot` that carries an `entryId` clears any deletion the receiver holds for that id, because the sender is the structure authority and an entry its snapshot carries exists. A snapshot entry whose `loggedAt` differs from the held record's **replaces** it — that is the whole entry, not a field merge — while an equal `loggedAt` still merges field by field; the id a phone mints for a set is `entry-<sessionExerciseId>-<n>` with `n` highest existing + 1, so a slot whose newest set was deleted and logged again reuses that id for a different entry, and a merge would show the deleted set's load on the new one. A snapshot that only repeats the record the receiver already holds, stamp and all, leaves a deletion standing: a deletion is newer than a stale answer, and the phone stops sending the deleted id at all. A delete naming another session is refused whole, as authority rule 7 already refuses a frame naming another session, and a re-delivered delete is a no-op (`changeId` is the durable de-duplication key, authority rule 6). The receiver MUST rebuild the set of deleted ids from the rows it has stored, so a receiver restart does not bring a deleted entry back; the receiver's own corrections stay memory-only and are not persisted. The wire shape does not change — `structure_change` already carries `delete_entry` and a snapshot's `entries` already carry `loggedAt` — so no schema, no validator and no version change, and no existing fixture changed. Pinned by `watch/watchos/Tests/WatchSessionEngineTests/WatchSessionEngineTests.swift` (`testS124ADeletionSurvivesAWristRelaunch`, `testS124TheLensRidesOnTheRowsWrittenAfterIt`, `testS125AReUsedNumberShowsTheNewEntrysOwnFields`, `testS125AnIdTheWristNeverHeldIsShownByASnapshot`, `testS35AReStatementOfADeletedIdStaysDeleted`, `testS126AForeignDeleteIsRefusedAndARepeatIsANoOp`), by `watch/watchos/Tests/WatchSessionEngineTests/WatchFileStoreTests.swift` (`testS124ASessionRowWrittenBeforeTheLensReadsAsAnEmptyOne`, `testS124TheLensSurvivesAStoreReopen`), and by the Dart twin's `test/watch_session_engine_test.dart` (`S-124 the deleted set stays hidden across a restart`, `S-124 the lens rides on the rows written after it`, `S-125 the wrist shows the new set's own fields`, `S-125 an id the wrist never held is shown when a snapshot carries it`, `S-126 the foreign frame is refused and the repeat is a no-op`), `test/watch_session_projection_test.dart` (`S-35 a re-statement of a deleted id stays deleted`, `S-35 an edit reaches the wrist and a delete is announced`) and `test/watch_session_auto_push_test.dart` (`S-120 the push names the set the phone dropped, in a frame the wrist applies, before the snapshot that no longer carries it`). Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-10-07 | Every entry kind the phone logs: a `session_snapshot`'s `entries` — and the snapshot a push carries — are no longer `set` entries only. A slot's kind decides the record it projects: a `timed` slot sends its `TimedInstance` (the wall-clock window, plus the distance the effort carries) with `kind` `hold` and its `extraLoadKg` when the effort carries the hold capability, and a `round` slot its `RoundInstance` (`roundNumber` = `roundIndex + 1`, `pausedMs` when non-zero). Every such `entryId` equals its `eventId` and is `entry-<sessionExerciseId>-<n>` with `n` the record's own 0-based index (`TimedInstance.entryIndex`, `RoundInstance.roundIndex`) — the shape a set's id already has, but a set's number is its group number while these numbers are not a position: deleting one leaves the others untouched. An instance the wire cannot express is omitted rather than sent as a placeholder — one that never started, a window of no length, a distance of exactly 0, or a hold's added weight of exactly 0 — and the phone's rest timer and its own sensor values still do not travel (D-135/D-136 keep a skipped set and a set's added weight off the wire, as before; a set's added weight on an exercise without `load` is superseded by the 2026-10-21 row). A record is claimed by a wrist row of its own kind, so a `timed` row never claims a `round` record written in the same millisecond, an entry the receiver logged is never sent back at it, and a deletion names the wrist's own row under the id the row itself holds. The wire shape does not change — every kind already has its shape and both validators already accept it — so no schema, no validator and no version change, and no existing fixture changed. Pinned by `test/watch_session_projection_test.dart` (`S-140 a phone timed entry reaches the wrist`, `S-141 a round and a hold carry their own fields`, `S-142 a wrist-logged entry of any kind is not doubled`, `S-143 an unrepresentable instance is omitted, not faked`, `D-132 a hold held with nothing added is projected without the field`, `D-133 a timed row never claims a round record written at the same millisecond`), by `test/watch_session_engine_test.dart` (`S-145 the twin applies the phone's timed, hold and round entries once each, with the phone's fields, and a re-statement doubles nothing`), by `test/watch_session_auto_push_test.dart` (`S-144 a non-set entry the wrist logged leaves under the wrist's own id, and one the phone logged under the id the phone minted`, `S-144 a phone-logged record before the wrist's own does not hide the deletion of the wrist's row`) and by `test/watch_session_adoption_bridge_test.dart` (`S-144 the ledger holds the row whose stamp claimed a record, not the record's position in the phone's list`). Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-10-08 | The phone's reset of the wrist's own session: a phone that holds a session of its own while the wrist is in a different one MUST send, ahead of every frame that names its own session — on its pass and on its resume catch-up alike — a `session_lifecycle` naming the *wrist's* session `abandoned`, then its own `session_snapshot`, then one `snapshot` request. That is the frame the wrist's 2026-10-06 acceptance rule acts on: the lifecycle names the session the wrist holds, so it ends it, and the snapshot that follows is then adopted rather than refused, so a wrist that held a live session with a non-empty ladder ends in the phone's session exactly as one holding nothing does — except that a wrist holding nothing is sent no lifecycle at all, the id the phone would name being the placeholder that names no session. The end is `abandoned`, never `completed` — an end the phone never held is not the phone's to announce — and the phone's own debt is cleared by the wrist's answer, not by anything the phone writes. The same answer reaches the wrist without a push as well: at the wrist's next unlock or app focus it runs a catch-up of its own (D-183), which asks the phone for its workout when the wrist holds none and announces the session it holds when it has one, so a phone holding a session of its own answers with this row's `abandoned(W)`-then-own-state reset and the new trigger adds nothing to the wire. Pinned on both stacks by `test/live_mirroring_test.dart` (`S-186 a session-less wrist asks, and installs the phone's session`, `S-187 an unreachable activation is a no-op, and the reachability edge does the work`, `S-188 an activation burst is dropped, and the later trigger runs`) and by `watch/watchos/Tests/WatchSessionEngineTests/WatchConnectivityBridgeTests.swift` (`testS186AWristWithNoSessionAsksAtItsNextActivation`, `testS187AnUnreachableActivationIsANoOpAndTheEdgeDoesTheWork`, `testS188AnActivationBurstIsDroppedAndTheLaterTriggerRuns`). The wrist's acceptance rules and every frame shape are unchanged: no new field, no schema change, no validator change, no version change, and no existing fixture changed. Pinned on the phone's side by `test/watch_session_auto_push_test.dart` (`S-172 the pass sends abandoned(W) then P's own state, and the wrist's answer is what converges the pair`, `S-180 a reset the radio cannot carry is dropped, re-sent by the next pass, and owed by nobody once the pair agrees`, `S-181 case A a pair that already agrees sends exactly what it sent before`, `S-181 case B a phone holding its own session over a wrist that holds nothing sends no lifecycle and never names the placeholder`, `S-182 the resume sends the reset before its own state, and the answer clears the debt`), on the wrist's side by `test/watch_session_projection_test.dart` (`S-183 case A the abandoned frame the reset carries ends the wrist's session and takes nothing else`, `S-183 case B a lifecycle naming a session the wrist is not holding is a no-op`) and by `watch/watchos/Tests/WatchSessionEngineTests/WatchSessionEngineTests.swift` (`testS77AForeignSnapshotChangesNothingAndSaysNothing` is the refusal the reset stands in front of, and `testS77AWristWithAnEmptyLadderReservesNothing` is the wrist no lifecycle is needed for). Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-10-08 | Honest delivery: a send's result is the sender's own local answer and never travels the wire — `delivered` means the frame was handed to the platform radio while the counterpart was reachable, **never** that the counterpart applied it, and an unreachable counterpart is quiet (nothing reported) while a radio that refuses the frame is reported once per attempt. A frame that came back undelivered advances **no** bookkeeping on the sender: the push's baseline, a pending end, an owed deletion and the reset debt all move only on a delivered frame, and what is owed is composed afresh from state and offered again by the next trigger — a state pass, a resume, a frame the phone applied from the wrist, or the answer to a wrist announcement. Nothing is queued then or now; a frame the phone's own `completeSession()` could not deliver is the one exclusion, that call not being an owed site, so it is not re-offered. A `session_lifecycle` for a session that has already ended MAY be re-sent at a catch-up, carrying its original `messageId` and `at`, because identity — not arrival — is what makes a repeat harmless: an end the receiver already holds changes nothing, exactly as a re-delivered snapshot or lifecycle never has. The wrist's owed set is storage-backed rather than memory-only, so a relaunch still owes what the radio refused. No frame, field or validator changes: no new frame family, no schema, no validator and no version change, and no existing fixture changed. This supersedes the 2026-10-06 row's "a push the transport cannot carry is dropped" reading. Pinned on the phone's side by `test/watch_transport_test.dart` (`S-206 a reachable counterpart means delivered, and the radio carried the frame`, `S-206 an unreachable counterpart is undelivered, unsent and unreported`, `S-206 a send reads reachability again rather than trusting the last answer`, `S-206 a radio that refuses the frame is undelivered and reported once`, `S-218 a transport that cannot carry a frame is undelivered and quiet`), by `test/watch_session_auto_push_test.dart` (`S-200 the baseline does not advance on an undelivered send, so the same state is offered again when the radio comes back`, `S-200 a resume whose own snapshot the radio refused stays owed, and the push offers it again (D-191 site 4, D-198)`, `S-201 the phone's finish is offered once when the radio comes back, and the pending set empties only on the delivered frame`, `S-201 a discard the radio did not carry stays pending and is announced when the watch can be reached`, `S-203 a deletion frame the radio reports undelivered stays owed under the change id it was minted with`, `S-205 (S-209) the wrist's own set arrives while a deletion is owed: it is applied, never echoed, and the deletion leaves after it`, `S-81 the same lifecycle twice ends the wrist's copy once`, `S-217 a refused completeSession() frame is not re-offered: the exclusion the plan kept, pinned as the behaviour it is`), by `test/watch_session_engine_test.dart` (`S-212 the replay is the live end frame, not a new event`, `S-212 the replay repeats the live frame field for field`, `S-214 a session still running replays nothing`), by `test/live_mirroring_test.dart` (`S-215 every catch-up repeats the same frame, and the phone stays still`, `S-216 the replay is gated on reachability: an apart sync re-announces nothing, and the later one does`) and by `test/pr4_session_controls_test.dart` (`S-213 the end the wrist re-announces at its next catch-up leaves the screen for one summary carrying the wrist's rating`), and on the wrist's side by `watch/watchos/Tests/WatchSessionEngineTests/WatchSessionEngineTests.swift` (`testS212TheReplayRepeatsTheLiveFrameFieldForField`, `testS214ASessionStillRunningReplaysNothing`) and `watch/watchos/Tests/WatchSessionEngineTests/WatchConnectivityBridgeTests.swift` (`testS206ARefusedFrameIsReportedOnceAndTheRowStaysOwed`, `testS216TheEndIsReAnnouncedBehindTheWristsOwedObservations`). Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-10-08 | A rest is a count-up, so the wire refuses a rest that carries a plan: a `timer_state` payload whose `rest` timer names `plannedDurationMs` is refused as `semantic_violation` at `$.payload.timers.rest.plannedDurationMs` by both validators (`watch/watchos/Sources/WatchSessionEngine/SyncProtocolValidator.swift`, `lib/core/sync_protocol/message_validator.dart`). The rule is written into the schema as well — `envelope.schema.json`'s `$defs.timer` carries a `rest`-conditioned refinement — but neither hand-written engine implements conditionals, so the schema states the contract and the two clauses are what enforce it. Every other kind keeps the length it was started with and a kind carrying `null` is still a clearance; the only payload newly refused is a rest with a length, which is the defect itself, so nothing a v1 client sends correctly becomes invalid, there is no new field and no version change. `fixtures/valid/timer_state.json` now carries its rest without a plan and `fixtures/invalid/timer_state_rest_with_planned_duration.json` is the refusal; the five rest plans the reconciliation fixtures (`timer_cleared.json`, `lifecycle_completed.json`, `snapshot_then_events.json`) carried are gone with them. A rest row stored with a plan before the rule existed still round-trips locally — only its wire form omits the plan — so no migration is owed. Pinned by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolValidatorTests.swift` (`testS165ARestCarriesNoPlannedLengthAndStillConforms`, `testS165EveryOtherTimerKindKeepsItsPlannedLength`, `testS165ARestWithAPlannedLengthIsRefused`, `testS165AStaleRestPlanNeverReachesTheWire`), by `test/sync_protocol_fixtures_test.dart` (`S-165 the wire refuses a rest length` → `a rest carries no planned length, a round keeps one, and a rest with one is refused`) and by the Dart twin's `test/watch_session_engine_test.dart` (`Timer derivation` → `a stored rest row never carries its stale plan onto the wire`) |
| 1 (amended) | 2026-10-08 | A rest travels as an observation: `observations_up`'s `$defs.event` gains an eighth shape — `kind: "rest"`, requiring `kind, sessionExerciseId, exerciseId, startedAt, endedAt, afterEntryId`, the last naming the set the rest follows — and `envelope.schema.json`'s `$defs.entry` gains the `rest` kind and the `afterEntryId` property (`type: string`, `minLength: 1`). A rest is a count-up, so the shape carries no planned length and both validators refuse a rest whose `endedAt` is not after its `startedAt` as `semantic_violation` at `$.payload.events[i].endedAt`. No new message family, no new rejection code and no version change; only what is accepted widens. `fixtures/valid/observations_up_rest.json` is the shape, and `fixtures/invalid/observations_up_rest_missing_after_entry_id.json`, `fixtures/invalid/observations_up_rest_planned_duration.json` and `fixtures/invalid/observations_up_rest_not_after.json` are the refusals. Additive for the same reason as the 2026-09-25 amendment; pinned by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures` → `valid/observations_up_rest.json conforms to observations_up`, `invalid/observations_up_rest_not_after.json is rejected as semantic_violation`; S-330) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`), which walk the same register |
| 1 (amended) | 2026-10-09 | The length of a period: a `sessionExercise` or `catalogExercise` MAY carry `roundDurationSecs` (integer, minimum 1) — the length of ONE round or period in seconds as the phone knows it — omitted when the phone does not know one and ignored by a receiver for any effort that is not a round. Both objects are closed, so the field is refused until the schema declares it; no new message family, no new rejection code and no version change — only what is accepted widens, and nothing a v1 client sends correctly becomes invalid. Additive for the same reason as the 2026-09-25 amendment; no existing fixture changed. `fixtures/valid/session_snapshot_round_length.json` and `fixtures/valid/routines_down_round_length.json` are the shapes and `fixtures/invalid/session_snapshot_round_length_zero.json`, `…_negative.json`, `…_fractional.json` and `…_string.json` the refusals, walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures` → `valid/session_snapshot_round_length.json conforms to session_snapshot`, `invalid/session_snapshot_round_length_zero.json is rejected as constraint_violation`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`), which walk the same register |
| 1 (amended) | 2026-10-11 | A catalog with no routines: `routines_down.payload.routines` MAY be empty — the schema's `minItems` becomes 0 — and its `fallbackExercises` carries every exercise the phone offers the wrist, always including every exercise a routine references, so a phone that holds exercises and no routine still fills the wrist's offline list. The coverage rule is unchanged; ~~`fallbackExercises` keeps `minItems: 1`: a message that offers the wrist no exercise it can log is still refused~~ (superseded 2026-10-11 — the fallback list may be empty; see the `exercises_down` row below). No new field, no new rejection code and no version change — only what is accepted widens, and nothing a v1 client sends correctly becomes invalid. Additive for the same reason as the 2026-09-25 amendment; no existing fixture changed. `fixtures/valid/routines_down_catalog_only.json` and `fixtures/valid/routines_down_empty.json` are the shapes and ~~fixtures/invalid/routines_down_empty_fallback.json the refusal~~ (superseded 2026-10-11 — an empty fallback list is valid; see the `exercises_down` row below), walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures` → `valid/routines_down_catalog_only.json conforms to routines_down`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`), which walk the same register; the wrist's own read of it is pinned by `watch/watchos/Tests/WatchSessionEngineTests/WatchSessionStartPathsTests.swift` (`testS3610ACatalogWithNoRoutinesStoresAndRestoresItsExerciseList`) and by the Dart twin's `test/watch_session_start_test.dart` (`S-3610 a catalog with no routines`) |
| 1 (amended) | 2026-10-11 | The phone's theme accent: `preferences_down.payload` MAY carry `accentColorHex` — the phone's theme primary color as `#RRGGBB`, matching `^#[0-9A-Fa-f]{6}$` — and a receiver that renders it MUST take the label color the accent's own WCAG contrast picks out (dark labels when black reads better on the accent than white, which is every theme today) and MUST ignore an accent whose contrast against black is below 3.0, keeping its default look rather than wearing one nothing can be read on. The payload is closed, so the field is refused until the schema declares it, and `required` is unchanged: a phone with no accent to send omits it, and a wrist that receives no accent keeps its default look rather than the last accent it saw. No new message family, no new rejection code and no version change — only what is accepted widens, and nothing a v1 client sends correctly becomes invalid. Additive for the same reason as the 2026-09-25 amendment; no existing fixture changed. `fixtures/valid/preferences_down_accent.json` is the shape and `fixtures/invalid/preferences_down_accent_bad.json` (`"teal"`) the refusal, walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures` → `valid/preferences_down_accent.json conforms to preferences_down`, `invalid/preferences_down_accent_bad.json is rejected as constraint_violation`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`), which walk the same register. The six accents both clients agree on are `watch/contract/watch_accent_contract.json`; the wrist's own read of the field is pinned by `watch/watchos/Tests/WatchSessionEngineTests/WatchAccentTests.swift` (`testS3710EveryRowOfTheSharedTableParsesWithTheTablesLabel`, `testS3711AStringThatIsNotSixHexDigitsParsesToNothing`, `testS3712ANearBlackAccentIsRefusedRatherThanWorn`), by `watch/watchos/Tests/WatchSessionEngineTests/WatchRestPingTests.swift` (`testS3713TheWristStoresTheAccentAndReadsTheNewestCopyWithIt`, `testS3713TheRecordCarriesTheAccentThroughItsOwnJson`, `testS3714ABadAccentIsRefusedAndThePreviousOneStays`) and by the Dart twin's `test/watch_session_start_test.dart` (`S-3701 the accent travels in preferences_down`) |
| 1 (amended) | 2026-10-11 | The exercise list as batches: the new phone → watch message `exercises_down` carries ONE batch of the user's exercise list — a closed payload with `generatedAt`, `catalogVersion` (1..64 characters), `batchIndex` (≥ 0), `batchCount` (≥ 1), `totalCount` (≥ 1) and `exercises` (1..100 of the shared `catalogExercise`) — and the wrist stores each batch as it arrives and uses the list only when every batch of one version is present, until then keeping the list it had; the phone derives `catalogVersion` from the list's own content, so the wrist echoes an opaque string and never derives meaning from it. The payload is closed, so a field the schema does not declare is still `unexpected_field`, and both validators refuse a batch whose `batchIndex` is not below `batchCount`, whose `totalCount` is smaller than the exercises the batch carries or larger than `batchCount * 100`, or that lists the same `exerciseId` twice — `semantic_violation` at `$.payload.batchIndex` / `$.payload.totalCount` / `$.payload.exercises` in that order, with the same words on both stacks; and `routines_down.payload.fallbackExercises` may now be empty (`minItems: 0`), so a phone holding no routines and nothing extra sends an empty catalog and the whole list may arrive separately as `exercises_down`. The coverage rule is unchanged. No version change — a message family the schema now declares and a widened `minItems`, so nothing a v1 client sends correctly becomes invalid. `schemas/messages/exercises_down.schema.json` is the schema, `envelope.schema.json`'s `type` enum gains the value, and `fixtures/valid/exercises_down.json`, `fixtures/valid/exercises_down_single_batch.json` and `fixtures/valid/routines_down_empty.json` are the shapes while `fixtures/invalid/exercises_down_batch_index_out_of_range.json`, `…_total_below_batch.json`, `…_total_above_capacity.json`, `…_duplicate_exercise.json`, `…_empty_batch.json` and `…_missing_version.json` are the refusals, walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`), which walk the same register. The 101-exercise refusal is pinned by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolValidatorTests.swift` (`testS3808ABatchOverOneHundredExercisesIsRefused`) and the relaxed fallback leaves coverage intact, pinned by the same file's `testS3834ARoutinesDownWithAnEmptyFallbackIsStillRefused`. Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-10-11 | The exercise list leaves the routines message: after `routines_down` the phone MUST send the user's exercise list as `exercises_down` batches, and MUST stop sending them at the first batch the transport did not carry — a list the wrist only half received is not one it can use, so the wrist keeps the list it had and the next sync sends the whole list again. The phone MAY omit the batches when the wrist's request names an `exercisesVersion` equal to the version of the list it would send; that key is the version of the exercise list the wrist holds, and it is omitted rather than nulled when the wrist holds none — `watch/contract/watch_start_paths_contract.json`'s `routinesExercises` row pins the frame on both stacks. From here on `routines_down` carries the routines and the exercises they use — the routines' own exercises under the coverage rule above — and no longer the whole catalog. No new field, no schema change, no validator change and no version change: the key is one the request frame already omits rather than nulls, and the batches are the message family the row above declares. Additive for the same reason as the 2026-09-25 amendment; no existing fixture changed. Pinned by `test/watch_reference_sync_test.dart` (`S-3840`..`S-3845`), `test/watch_sync_request_handler_test.dart` (`S-3850`..`S-3854`) and `test/watch_transport_test.dart` (`S-3856`) |
| 1 (amended) | 2026-10-14 | The phone's units: `preferences_down.payload` MAY carry `weightUnit` (`"kg"` or `"lbs"`) and `distanceUnit` (`"km"` or `"miles"`), the units the phone's Settings hold. The payload is closed, so the fields are refused until the schema declares them; `required` is unchanged, a copy that omits a unit leaves the wrist on kilograms or kilometres, and the wrist stores the absence rather than the earlier copy's unit. Any other spelling is refused as `invalid_enum_value`. No new message family, no new rejection code and no version change; additive for the same reason as the 2026-10-11 accent amendment, and no existing fixture changed. `fixtures/valid/preferences_down_units.json` is the shape and `fixtures/invalid/preferences_down_units_bad.json` (`"stone"`) the refusal, walked by `test/sync_protocol_fixtures_test.dart` and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift`; the phone's half is `test/watch_sync_request_handler_test.dart` (`S-3903`) and the wrist's is `WatchUnitsTests.swift` (`testS3903…`, `testS3904…`, `testS3905…`) |
| 1 (amended) | 2026-10-15 | The phone's planned sets: a `sessionExercise` MAY carry `plannedSets` — an array of `{reps?, loadKg?}` rows, the phone's set rows for that slot in set order, logged rows included, the row at index `k` being set `k+1`, the numbering of `entry-<slot>-<k>`. `reps` is an integer of at least 1 and is omitted for a row with fewer than 1 rep (a skipped row the phone does not send); `loadKg` is in kilograms, omitted when the load is 0 as an entry omits it and negative for a band or partner assist down to the -200 kg floor an entry already carries. The key is sent only for a `set` effort, and a slot with no set rows, a non-`set` slot and a phone that predates the field all omit it, so the wrist starts each set from its own defaults exactly as before. The slot object stays closed (`$defs.sessionExercise` keeps `additionalProperties: false`), so the field is refused until the schema declares it: a wrist that does not know the field refuses the whole snapshot as it refuses anything it cannot read — an older wrist and a newer phone are not a supported pair, both clients shipping from this repository in one release. No new message family, no new rejection code and no version change; additive for the same reason as the 2026-10-11 accent amendment, and no existing fixture changed. `fixtures/valid/session_snapshot_planned_sets.json` is the shape and `fixtures/invalid/session_snapshot_planned_sets_bad.json` (a row of 0 reps) and `fixtures/invalid/session_snapshot_planned_sets_unknown_key.json` (a `setNumber` key on a row) are the refusals, walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`), which walk the same register. Its consumers are `WatchLoggingState` on the wrist and `WatchSessionAdoptionBridge.projectSession` on the phone, pinned by `test/watch_session_projection_test.dart` (`S-3621`) |
| 1 (amended) | 2026-10-19 | The phone answers first: the phone MAY carry a session's `effort_rating` in a `session_snapshot` — `entryId` and `eventId` both `rating-<sessionId>`, `rating` 1..5 and `loggedAt` — once per session and only when it answered the effort question first, never when the converged session already holds an `effort_rating` entry. The wrist stores a snapshot entry under its own `entryId`, so a wrist that owed the question holds a rating for that session and stops asking, while one that already holds `rating-<sessionId>` keeps its own record. No wire change; phone `effort_rating` in a snapshot closes the wrist's owed question. Both validators already accept `effort_rating` in a snapshot's `entries`, so no schema and no version change, and no existing fixture changed. Pinned by `test/rating_first_answer_push_test.dart` (`S-4306`) and by `watch/watchos/Tests/WatchSessionEngineTests/WatchEffortRatingTests.swift` (`testS4310ThePhonesRatingInASnapshotClosesTheOwedQuestion`); plan `docs/plans/2026-10-19-42b-rating-phone-answers-first-plan/`. Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-10-20 | A timer names the slot it is for: `$defs.timer` MAY carry `sessionExerciseId` — a non-empty string, the id of the exercise slot the timer belongs to — optional, so no version change. A work timer (`round`, `hold`, `elapsed`) a device starts names the slot it was started on; a rest names none and never carries it. A receiver keeps a timer for another slot and shows it only for that slot, so the watch hides a timer that came from a message for another slot while a clock it started itself keeps running across an exercise change — that hiding holds only for a slot the session does not hold, and for a held slot the wrist follows the phone to that exercise (plan 54, `docs/state_management/watch_surface_wrist.md`, S-8401). For the work kinds the earlier start wins: a receiver that already holds a running or paused timer of the same kind and the same slot with an earlier `startedAt` ignores an incoming running or paused timer with a later one, an incoming stopped timer always applies, and a rest keeps last-write behaviour, a newer rest superseding. The map holds one timer per kind, so a newer timer of a kind for another slot supersedes the older one. The timer object stays closed, so a key the schema does not declare is refused (`unexpected_field`), an empty slot is a `constraint_violation`, and a non-string slot an `invalid_type`. Additive: no new message family, no new rejection code and no version change, and no existing fixture changed. `watch/sync_protocol/schemas/envelope.schema.json` (`$defs.timer`) is the shape, `fixtures/valid/timer_state_with_slot.json` the carrying timer and `fixtures/invalid/timer_state_slot_empty.json`, `fixtures/invalid/timer_state_slot_number.json`, `fixtures/invalid/timer_state_slot_unknown_field.json` the refusals, walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`), which walk the same register. The wrist's engines are `watch/watchos/Sources/WatchSessionEngine/WatchSessionEngine.swift` (`adoptTimer`, `isTimerFromMessage`) and `WatchLoggingState.swift` (`workTimer`), with the Dart twin `lib/watch/session/watch_session_engine.dart` (`_adoptTimer`); pinned by `watch/watchos/Tests/WatchSessionEngineTests/WatchLoggingTimersTests.swift` (`testS6005…`), `WatchTimedWorkTests.swift` (`testS6002…`, `testS6004…`), `test/watch_logging_timers_test.dart` (`S-6006`) and `test/watch_session_engine_test.dart` (`S-6006`); plan `docs/plans/2026-10-20-43b1-shared-timer-wire-and-wrist-plan/`. Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-10-21 | A set's `loadKg` on a slot whose exercise carries no `load` capability (a push-up, an ab wheel) is its added weight, or, negative, its assist: the phone keeps it in the set's extra-weight row, never in the weight row, and projects that row as `loadKg` on its entries and on `plannedSets`, so a phone-logged added weight reaches the wrist and a wrist-logged one lands where the phone's own logging puts it. The wire shape does not change — `loadKg` is still the set's load in kilograms, negative for an assist, floored at -200 kg, and `extraLoadKg` stays a hold's — so no schema, validator, fixture or version change; the 2026-10-07 statement that a set's added weight stays off the wire (D-135/D-136) is superseded for sets of exercises without `load`. Pinned by `test/watch_bodyweight_load_test.dart` (S-8001..S-8011). Plan `docs/plans/2026-10-21-52c-phone-bodyweight-load-plan/`. Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-10-23 | A request that names what the wrist holds: the wrist's routines request MAY carry `since`; the phone answers a request whose `since` is not older than its current bundle stamp with none of `preferences_down`, `foods_down`, `routines_down`, and sends the three of a bundle with one shared `generatedAt` in the order preferences, foods, routines. The phone no longer answers every request with `preferences_down`. No message shape changes. |
| 1 (amended) | 2026-10-23 | The phone's workout messages can wait for the watch: when the watch cannot be reached or the radio refuses the frame, the phone MAY hand a `session_snapshot`, a `session_lifecycle`, a `structure_change` or an `exercise_push` to the platform's queue (iOS `transferUserInfo`), which delivers it when the devices next meet. It MAY withdraw a queued copy it has superseded: for a `session_snapshot` or `session_lifecycle`, a queued copy of the same type for the same `sessionId`; for a `structure_change`, a queued copy with the same `sessionId` and payload `changeId`. A `receipt`, an `exercise_push` and a frame still owed under another `messageId` are never withdrawn. `timer_state`, a request (a frame without `type`) and the static frames `preferences_down`, `foods_down`, `routines_down` and `exercises_down` are never queued by the phone: a timer would be wrong on arrival, and static data travels only as the answer to the watch's pull. A queued copy is a carrier, not a delivery: the sender's bookkeeping (push baseline, pending end, owed deletion, reset debt) still moves only on a `delivered` result, so a frame still owed is offered again at its next trigger and replaces its older queued copy. Order and safety on the receiver: queued frames arrive in queue order, a `session_snapshot` older than the newest the receiver applied is ignored, and a repeated `session_lifecycle` or `structure_change` (same `changeId`) is a no-op, so a late or repeated queued copy is harmless. This supersedes the 2026-10-08 'Honest delivery' row's 'Nothing is queued then or now' for these four phone-sent types only; its other rules stand. No frame, field, schema, validator, fixture or version change. Pinned by `test/watch_transport_test.dart` and `test/watch_session_queue_test.dart` (scenarios S-9710..S-9724) |
| 1 (amended) | 2026-10-24 | The watch's workout state can wait for the phone: when the phone cannot be reached or the radio refuses the frame, the watch MAY hand the OS queue (`transferUserInfo`) an `observations_up`, a `session_lifecycle` of any state, and a `session_snapshot` whose `payload.status` is `active`; the OS delivers it when the devices next meet. A `timer_state`, a request (a frame without `type`) and the snapshot of a workout that has ended (`completed`, `abandoned` or no status) are never queued by the watch. Only the newest copy of a workout's live state waits: the watch MAY withdraw a queued `session_snapshot` of the same `sessionId` when it queues or sends a newer snapshot; a queued non-terminal `session_lifecycle` (`started`, `exercise_advanced`) of the same `sessionId` when it queues or sends a newer one; and, when it queues or sends a terminal lifecycle (`completed`, `abandoned`), both of those for that session. It never withdraws an `observations_up`, a terminal lifecycle or another session's frame. Of two competing copies the one with the later `sentAt` wins: a copy older than one already waiting is not queued (a terminal lifecycle is never stale). A queued copy is a carrier, not a delivery: the wrist's bookkeeping moves only on the phone's `receipt`, so what is owed is offered again at the next trigger. A snapshot's `messageId` is derived from its session row and does not change when entries are logged, so identity for a snapshot is its `sentAt`, not its `messageId`. This supersedes the 2026-10-08 'Honest delivery' row's 'Nothing is queued then or now' for these wrist-sent types, as the 2026-10-23 row did for the phone's. No frame, field, schema, validator, fixture or version change. Pinned by `watch/watchos/Tests/WatchSessionEngineTests/WatchBridgeReplacementTests.swift` and `WatchBridgeQueueTests.swift` (scenarios S-9901..S-9916). |
| 1 (amended) | 2026-10-24 | A followed session's end: the optional boolean `followed` (enum `[true]`) MAY travel on a `session_end` entry only — present exactly when the wrist followed a session the phone started, so the entry carries the wrist's heart rate and nothing the phone lacks; a wrist-created end omits it, byte for byte as before. The wrist now appends a `session_end` for a session it followed from the phone as well (plan 71 D-1), so the phone's importer can store that heart rate, and the end is an ordinary unconfirmed observation, so the prune gate is unchanged (plan 71 D-3). A `followed` on any other kind is refused as `semantic_violation`, the same way `status` is. No version change — only what is accepted widens, and nothing a v1 client sends correctly becomes invalid. `fixtures/valid/observations_up_session_end_followed.json` is the shape and `fixtures/invalid/observations_up_followed_on_set.json` the refusal, walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`), which walk the same register; the emission is pinned by `watch/watchos/Tests/WatchSessionEngineTests/WatchFollowedSessionEndTests.swift` (S-10111..S-10116). Plan `docs/plans/2026-10-24-71-followed-session-heart-rate-plan/`. Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-10-24 | The Health kind of a distance exercise: a `sessionExercise` or `catalogExercise` MAY carry `healthActivity` — one of the enum `["running", "cycling", "rowing", "walking", "hiking"]`, the Health workout kind the exercise records as, named by the phone from the exercise's discipline — and the `routines_down` routine `effort` MAY carry it too. Present only on an exercise whose `capabilities` include `distance` and whose kind the phone can name; omitted when the phone cannot name it, and the wrist then records Running, as it does today. All three objects are closed, so the field is refused until the schema declares it; no new message family, no new rejection code and no version change — only what is accepted widens, and nothing a v1 client sends correctly becomes invalid. Additive for the same reason as the 2026-09-25 amendment; no existing fixture changed. `fixtures/valid/exercises_down_health_activity.json`, `fixtures/valid/routines_down_health_activity.json` and `fixtures/valid/session_snapshot_health_activity.json` are the shapes and `fixtures/invalid/exercises_down_unknown_health_activity.json` (`"swimming"`) the refusal, walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`), which walk the same register. Plan `docs/plans/2026-10-24-75-health-type-per-exercise-plan/` |
| 1 (amended) | 2026-10-26 | A Foods I Eat list with nothing on it: `foods_down.payload.foods` MAY be empty — the schema's `minItems` becomes 0 — so a phone whose read of the list succeeded and found it empty sends an empty `foods_down` (its `categories` may be empty too) rather than nothing, and the wrist applies it, emptying the list it holds; the phone sends no `foods_down` at all only when it could not read the list. No new field, no new rejection code and no version change — only what is accepted widens, and nothing a v1 client sends correctly becomes invalid. Additive for the same reason as the 2026-09-25 amendment; no existing fixture changed. `fixtures/valid/foods_down_empty.json` is the shape, walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures` → `valid/foods_down_empty.json conforms to foods_down`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`), which walk the same register; the wrist's own read of it is pinned by `watch/watchos/Tests/WatchSessionEngineTests/WatchNutritionFreshnessTests.swift` (S-15208) and by the Dart twin's `test/watch_nutrition_quick_log_test.dart` (S-15209). Plan `docs/plans/2026-10-26-83-empty-foods-list-reaches-wrist-plan/` |
| 1 (amended) | 2026-10-26 | A frame of standing bests: `bests_down` is a new phone → watch message family carrying, for every exercise the user has completed a set for, the best estimated one-rep max in kilograms at full precision and/or the most reps at zero load — the numbers the phone's own record announcement holds a set against, so the wrist can tell a record without holding history. The payload is closed and needs `generatedAt` and `bests`, and `bests` holds one entry per exercise, capped at 300 (a single frame, never batched: absence from the newest frame means no history, so a batch's arrival must not drop the others). An entry is closed and needs `exerciseId`; `e1rmKg` is a number ≥ 0 and `repsBest` an integer ≥ 1. The wrist keeps the newest frame by the `preferences_down` rule (latest `generatedAt` applies, a tie goes to the copy received later, an older copy that arrives late replaces nothing), and an empty array is a frame stating that the phone knows of no history. The dialect cannot express "at least one axis" (no `anyOf`, and `oneOf` is exactly-one, so such a constraint would refuse an entry carrying both), so both validators raise a `semantic_violation` at the entry's path for an entry carrying neither number, for a duplicate `exerciseId`, for `e1rmKg` of 0 and for `repsBest` of 0. No new rejection code and no version change — only what a receiver accepts grows, and a v1 wrist that does not know the type ignores it. `schemas/messages/bests_down.schema.json` is the shape and `fixtures/valid/bests_down.json`, `fixtures/valid/bests_down_empty.json` and `fixtures/valid/bests_down_both_axes.json` the carriers, with `fixtures/invalid/bests_down_entry_without_axis.json`, `fixtures/invalid/bests_down_zero_e1rm.json`, `fixtures/invalid/bests_down_duplicate_exercise.json`, `fixtures/invalid/bests_down_fractional_reps.json`, `fixtures/invalid/bests_down_unknown_field.json`, `fixtures/invalid/bests_down_watch_origin.json` and `fixtures/invalid/bests_down_over_300.json` the refusals, walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`), which walk the same register. Additive for the same reason as the 2026-09-25 amendment; no existing fixture changed. Plan `docs/plans/2026-10-26-87a-wrist-bests-contract-and-phone-sender-plan/` |
| 1 (amended) | 2026-10-28 | A wrist that already holds the bests says so: the wrist's routines request MAY carry `holdsBests: true` — omitted, never `false` and never null, when the wrist holds no `bests_down` frame, and a request still carries no `type` key. The phone reads it as held only when the value is the boolean `true`; a string, a number, `false`, null or an absent key all mean "not held". With it the phone MAY leave out `bests_down`: it omits the frame only while the request says the wrist holds one, the last `bests_down` it sent was delivered and either no workout-history row was written since or the bests it computes now are identical to that frame's, and it sends whenever the key is absent or not the boolean `true`, whenever that history changed, and after a frame the radio did not carry. No frame, field, schema, validator, fixture or version change — only when the phone sends an existing frame changes, and a v1 phone behaves exactly as before. Pinned by the contract row `routinesBests` (`watch/contract/watch_start_paths_contract.json`, read by both stacks) and by `test/watch_transport_test.dart` (`S-87c-16`), `test/watch_sync_request_handler_test.dart` (`S-87c-1`..`S-87c-14`, `S-87c-3` a write that leaves the bests identical costs one walk and no frame) and `watch/watchos/Tests/WatchSessionEngineTests/WatchConnectivityBridgeTests.swift` (`testS87c16TheRoutinesRequestCarriesHoldsBestsOnlyWhenTheWristHoldsOne`, `testS87c16TheSyncPassesWhetherTheWristHoldsABestsFrame`). Plan `docs/plans/2026-10-27-87c-bests-only-when-changed-plan/` |
| 1 (amended) | 2026-11-01 | Water from the wrist: `water_glass` is a new `observations_up` event kind — one glass added or removed, carried as the new entry field `glassChange` (`add` or `remove`), slotless, sent under the day's nutrition id — and `water_down` is a new phone → watch message family carrying the phone's local `day`, its whole-glass count `glasses` (an integer ≥ 0) and `appliedTapIds` (the wrist taps that count includes, at most 500). Both payloads are closed. `glassChange` travels only on a `water_glass` entry, and a repeated id in `appliedTapIds` is refused, each as a `semantic_violation` (the dialect has no `uniqueItems`). The wrist's routines request MAY carry `wantsWater: true`, read by the `holdsBests` rule, pinned by the contract row `routinesWater`. No new rejection code and no version change — only what a receiver accepts grows, and a v1 wrist that does not know the type ignores it. `schemas/messages/water_down.schema.json` is the shape and `fixtures/valid/water_down.json`, `fixtures/valid/water_down_empty_day.json` and `fixtures/valid/observations_up_water.json` the carriers, with `fixtures/invalid/water_down_unknown_field.json`, `fixtures/invalid/water_down_negative_glasses.json`, `fixtures/invalid/water_down_fractional_glasses.json`, `fixtures/invalid/water_down_bad_day.json`, `fixtures/invalid/water_down_duplicate_tap.json`, `fixtures/invalid/water_down_watch_origin.json`, `fixtures/invalid/water_down_over_500.json`, `fixtures/invalid/observations_up_water_missing_change.json`, `fixtures/invalid/observations_up_water_unknown_change.json`, `fixtures/invalid/observations_up_water_extra_field.json` and `fixtures/invalid/observations_up_glass_change_on_set.json` the refusals, walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift`, which walk the same register. Additive for the same reason as the 2026-09-25 amendment; no existing fixture changed. Plan `docs/plans/2026-11-01-94-watch-water-logging-plan/` |
| 1 (amended) | 2026-11-06 | The phone's plans reach the wrist, and the wrist reports its starts back: `planned_down` is a new phone → watch message family carrying the phone's not-started planned sessions — a closed payload of `generatedAt` and `plans`, one entry per plan with `plannedSessionId`, `name` (never empty), `scheduledDateMs` (the phone's local start of day), the optional `routineTemplateId`/`modality` the plan starts from and `createdAtMs`/`updatedAtMs` — for the phone's today − 1 to +13 days inclusive, sorted by `scheduledDateMs` then id; the wrist keeps only the rows whose scheduled day equals its own local today. It is exempt from the `since` gate: the phone sends it on every routine request, after the bundle, because a plan a user taps today waits for no bundle stamp — the contract row `routinesPlans` (`watch/contract/watch_start_paths_contract.json`) pins the request it rides. `session_started` is a new watch → phone message family — the wrist's report that a start just happened, emitted by the planned and by the free start path, so a start from a routine button sends nothing new — carrying `sessionId`, `at` and the optional `routineTemplateId`/`plannedSessionId` the phone links the plan by; the link is idempotent, `msg-session-started-<sessionId>` is the report's derived `messageId`, and it is durable, like a lifecycle. Both payloads are closed. No new rejection code and no version change — only what a receiver accepts grows, and a v1 receiver that does not know the type ignores it. `schemas/messages/planned_down.schema.json` and `schemas/messages/session_started.schema.json` are the shapes and `fixtures/valid/planned_down.json`, `fixtures/valid/planned_down_empty.json` and `fixtures/valid/session_started.json` the carriers, with `fixtures/invalid/planned_down_watch_origin.json` and `fixtures/invalid/session_started_missing_session.json` the refusals. Additive for the same reason as the 2026-09-25 amendment; no existing fixture changed. Plan `docs/plans/2026-11-05-129-wrist-planned-button-plan/` |
| 1 (amended) | 2026-11-06 | A routine's Focus travels to the wrist: a `routines_down` routine MAY carry `focusModality` — a non-empty string, the routine's Focus Modality key as the phone stores it — omitted when the routine has none, never null and never empty. `required` is unchanged and the routine object stays closed, so the field is refused until the schema declares it: an older watch's strict profile refuses unknown fields (`unexpected_field`), so the phone emits the field from the release that teaches the watch to read it (plan 125b: the phone sends it whenever the routine has one, the wrist reads it and starts the routine's workout with that modality). No version change — only what is accepted widens, and nothing a v1 client sends correctly becomes invalid. Additive for the same reason as the 2026-09-25 amendment; no existing fixture changed. `fixtures/valid/routines_down_focus_modality.json` is the shape and `fixtures/invalid/routines_down_empty_focus_modality.json` (an empty string) and `fixtures/invalid/routines_down_numeric_focus_modality.json` (a number) the refusals, walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures` → `valid/routines_down_focus_modality.json conforms to routines_down`, `invalid/routines_down_empty_focus_modality.json is rejected as constraint_violation`, `invalid/routines_down_numeric_focus_modality.json is rejected as invalid_type`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`), which walk the same register. Plan `docs/plans/2026-11-05-125-wrist-routine-focus-modality-plan/` |
| 1 (amended) | 2026-11-07 | A session started on the phone carries its Focus to the wrist: `session_snapshot.payload` MAY carry `modality` — a non-empty string, the session's modality key as the phone stores it, phone to watch only — omitted when the session has none, never null and never empty; no enum, so a new modality needs no schema change. `required` is unchanged and the payload stays closed, so the field is refused until the schema declares it. The wrist stamps it only when the snapshot CREATES the wrist row for the session (first hearing) and never overrides or nulls a modality it already holds, so a mid-session snapshot, a keyless converged-state frame, an unknown key, a null, an empty string or a bad value changes nothing the wrist holds (a well-typed unknown key applies as a snapshot and stamps nothing). No version change — only what is accepted widens, and nothing a v1 client sends correctly becomes invalid; an older shipped watch builds its engine with no validator and ignores the key, and a validating receiver refuses a snapshot whose `modality` is not a non-empty string (`invalid_type`/`constraint_violation` at `$.payload.modality`) and any other new key as `unexpected_field`. Additive for the same reason as the 2026-09-25 amendment; no existing fixture changed. `fixtures/valid/session_snapshot_modality.json`, `fixtures/valid/session_snapshot_modality_cardio.json` and `fixtures/invalid/session_snapshot_modality_empty.json`, `fixtures/invalid/session_snapshot_modality_numeric.json`, `fixtures/invalid/session_snapshot_modality_null.json`, `fixtures/invalid/session_snapshot_modality_array.json`, `fixtures/invalid/session_snapshot_focus_modality_key.json`, `fixtures/invalid/session_snapshot_entry_modality_on_set.json` the refusals, walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`), which walk the same register; the stamping is pinned by `watch/watchos/Tests/WatchSessionEngineTests/WatchSnapshotFocusTests.swift` (S-12592..S-12598). Plan `docs/plans/2026-11-05-125-wrist-routine-focus-modality-plan/` |
| 1 (amended) | 2026-11-09 | The wrist names what a session cost in energy: the optional number `activeEnergyKcal` (`minimum` 0) MAY travel on a `session_end` entry only — the active energy, in kilocalories, the wrist's workout measured over the whole session, above resting and without pauses, as the platform counts it; absent when nothing was measured, and a zero total is never sent. An `activeEnergyKcal` on any other kind is refused as `semantic_violation` ("activeEnergyKcal is carried only by session_end entries"), the same way `followed` is, in an `observations_up` event and in a `session_snapshot` entry alike. No version change — only what is accepted widens, and nothing a v1 client sends correctly becomes invalid. `fixtures/valid/observations_up_session_end_energy.json` is the shape and `fixtures/invalid/observations_up_energy_on_set.json` (a `set` carrying 100) and `fixtures/invalid/observations_up_energy_negative.json` (-1: the schema's `minimum` refuses it as `constraint_violation`) the refusals, walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`), which walk the same register. Plan `docs/plans/2026-11-09-134c1-measured-energy-wire-and-phone-plan/`. Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-11-09 | The wrist's live energy while the session runs: `energy_live` is a new watch → phone message family — the wrist's running active-energy total in kilocalories, cumulative since its workout began, at the instant `at`, naming the wrist's session id on the envelope, the payload closed to `activeEnergyKcal` (a finite number of at least 0) and `at`. It is live only: never durable and never queued, a frame the radio cannot carry is dropped and the next reading replaces it, and the receiver keeps the newest frame by `at` per session. No version change — only what a receiver accepts grows, and a receiver that predates the type cannot be in the field (the two clients ship from this repository in one release). `schemas/messages/energy_live.schema.json` is the shape, `envelope.schema.json`'s `type` enum gains the value, and `fixtures/valid/energy_live.json` is the carrier, with `fixtures/invalid/energy_live_negative.json` and `fixtures/invalid/energy_live_phone_origin.json` the refusals, walked by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`); the Dart fixtures test turns green when the phone's validator learns the type (plan 135 P2). Plan `docs/plans/2026-11-09-135-watch-calories-on-phone-plan/`. Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-11-11 | Ended is final: the lifecycle rule above supersedes the `started`-revives sentence first published on 2026-07-13, and supersedes "the most recent status wins" with it. A session that has reached `completed` or `abandoned` MUST NOT return to `active` — a later `started`, an `active` snapshot status, and the receiver's own later finish or discard change nothing — and terminal against terminal goes to the earlier end instant, an exact tie to `completed` before `abandoned`, and a remaining tie to the lexicographically smaller `messageId`. A frame naming an ended session still merges its entries by `entryId` and may carry named-null timer stops, and a running or paused timer it carries is never started. The fixtures state the rule: `fixtures/reconciliation/ended_is_final.json` is new — a session live with a rest running, then `abandoned`, then a stale `started`, then an `active` snapshot carrying a second entry — and expects the `abandoned` end with the rest stopped and both entries merged; `fixtures/reconciliation/lifecycle_started.json` is amended in place, its expected status flipping to `abandoned` (a `started` after an end changes nothing); `fixtures/reconciliation/lifecycle_completed.json` (expected `timers` now `{}`) and `fixtures/reconciliation/lifecycle_transitions.json` (expected status `completed`) state the same rule on the paths they walk. No frame shape, schema, validator, rejection code or version change — only what a receiver does with an already-ended session. Walked by `test/sync_protocol_fixtures_test.dart` (`S-004 every reconciliation fixture converges on its expected state`) and by the Dart twin's `test/watch_session_engine_test.dart` (S-14601, S-14602, S-14603, S-14605, S-14611); the Swift suites `SyncProtocolFixturesTests.swift` and `WatchLiveMirroringTests.swift` walk the same register, and the watch engine's parity with it is PR 2 of plan 146. Plan `docs/plans/2026-11-11-146-ended-is-final-plan/`. Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-11-13 | End skew: the earlier-end comparison gains a tolerance of 2000 ms, inclusive of exactly two seconds. Two end instants within it are the same instant, so the tie-break above decides them and a discard must be stamped more than two seconds before the finish to delete it; an end stamped exactly two seconds earlier is still the same instant. The two devices stamp the end of one workout from their own wall clocks, which is why an exact comparison let clock skew decide a deletion. The same number lives in `lib/core/sync_protocol/end_skew.dart` (`kEndSkewToleranceMs`), `lib/core/sync_protocol/session_reconciler.dart`, the phone bridge's `_routeLifecycleToHeld`, the Dart twin's snapshot and lifecycle paths, and `WatchSessionEngine.endSkewTolerance`. The fixtures state it: `fixtures/reconciliation/end_within_one_second.json` and `end_exactly_at_the_tolerance.json` expect `completed`, and `end_beyond_the_tolerance.json` expects `abandoned` as before. The tolerance is between a finish and a discard only; two ends of the same status compare exactly (`orderEnds`, `test/watch_session_engine_test.dart` S-15411, Swift `testS15411`). Walked by `test/sync_protocol_fixtures_test.dart` (`S-004 every reconciliation fixture converges on its expected state`), `test/watch_session_adoption_bridge_test.dart` (S-15405..S-15407), `test/watch_session_engine_test.dart` (S-15408) and the Swift `WatchEndedIsFinalTests` (S-15408). No frame shape, schema, validator, rejection code or version change — only where the earlier-end comparison draws its line. Plan `docs/plans/2026-11-13-154-series-review-fixes-plan/`. Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-11-13 | Ended is final whatever the receiver currently holds: a `session_snapshot` naming a session the receiver has already ended MUST NOT return that session to `active` — not while it holds another live workout, not while it holds another ended one, and not with nothing current at all — so such a snapshot merges its `entryId`s and changes no row, status, structure, revision or timer (`fixtures/reconciliation/ended_is_final.json` walks the same rule on the current session). No frame, field, schema, validator, fixture or version change — only what a receiver does with an already-ended session it is no longer on. Pinned by the Dart twin's `test/watch_ended_session_not_current_test.dart` (`S-15101 a snapshot for an ended, non-current session keeps the end` and `S-15101 the Phase 4 four-action trace`) and by `watch/watchos/Tests/WatchSessionEngineTests/WatchEndedSessionNotCurrentTests.swift` (`testS15101ALateSnapshotCannotReviveAnEndedSession`, `testS15101ALateSnapshotForAnEndedSessionStillMergesItsEntries`, `testS15101TheA1ShapeKeepsTheLiveWorkoutCurrent`, `testS15101ALiveWristWorkoutStillRefusesAForeignSnapshot`), with the same cases in `test/watch_session_engine_test.dart`. Plan `docs/plans/2026-11-13-151-ended-session-not-current-fix-plan/`. Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-11-12 | Every effort kind carries its plan: a non-`set` `sessionExercise` MAY carry `plannedEfforts` — an integer of at least 1, the number of timed, drill (hold) or round efforts the phone plans for that slot, the `timed` and `drill` counting the phone's timed records for the effort and the `round` its round records. It is sent only for a non-`set` slot, never together with `plannedSets` (a `set` slot carries that key and not this one), and a slot that plans nothing omits it rather than sending 0, so the wrist starts such a slot from its own defaults exactly as before. The slot object stays closed (`$defs.sessionExercise` keeps `additionalProperties: false`), so the field is refused until the schema declares it — an older wrist and a newer phone are not a supported pair, both clients shipping from this repository in one release. No new message family, no new rejection code and no version change; additive for the same reason as the 2026-10-11 amendment, and no existing fixture changed. `fixtures/valid/session_snapshot_planned_efforts.json` is the shape and `fixtures/invalid/session_snapshot_planned_efforts_zero.json` (a count of 0), `fixtures/invalid/session_snapshot_planned_efforts_fractional.json` (2.5) and `fixtures/invalid/session_snapshot_planned_efforts_string.json` (`"3"`) are the refusals, walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`), which walk the same register. Its consumer is `WatchSessionAdoptionBridge.projectSession` on the phone, pinned by `test/watch_session_projection_test.dart` (`S-14901 the phone sends the planned efforts`), and the plan it states is what a wrist-started routine's adoption seeds, pinned by `test/watch_session_adoption_bridge_test.dart` (`S-14908 a wrist-started routine adopts its whole plan`). Plan `docs/plans/2026-11-12-149-planned-amount-every-effort-plan/` |
| 1 (amended) | 2026-11-12 | An earlier discard wins over a later finish: the lifecycle rule above applies the earlier-instant comparison to a discard and a finish, so a wrist that discarded a session at 20:00:30 and a phone that finished it at 20:01 agree on `abandoned`, whatever the order the two frames arrive in, and the phone deletes the finished workout and its sets on hearing the discard. No frame shape, schema, validator, rejection code or version change — only what a receiver does with two endings it holds, and no existing fixture changed. `fixtures/reconciliation/discard_before_finish.json` is the case: a session live with one set, the phone's `completed` at 20:01, the wrist's `abandoned` at 20:00:30, expecting status `abandoned` at revision 3 with the set kept. Walked by `test/sync_protocol_fixtures_test.dart` (`S-004 every reconciliation fixture converges on its expected state`), by `test/watch_reconciliation_cross_stack_test.dart` (S-14643) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift`; the phone's history delete is pinned by `test/watch_session_adoption_bridge_test.dart` (S-14630, S-14632, S-14633) and the twin's rule by `test/watch_session_engine_test.dart` (S-14640, S-14641). Plan `docs/plans/2026-11-12-146c-earlier-discard-wins-plan/`. Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-11-14 | A future end is bounded by the receiver's clock: the phone additionally bounds an end instant it applies from a frame — a lifecycle `at`, a `session_end`'s `endedAt`, and any set stamp its import catch-up would move the end out to — to its own clock plus five minutes, and never stores an end before that row's own start, so a wrist clock running ahead cannot stretch a phone session into the future. A past end is never touched (no lower bound), and an end already stored beyond the bound stands, because a clamp only ever lowers a future claim. It is application policy of the receiving device, not a reconciliation rule: the earlier-end comparison and its 2000 ms tolerance are unchanged, and the wrist's own engine is untouched. No frame shape, schema, validator, rejection code, fixture or version change — only where the phone's own end may land. The bound is `kFutureEndClampMs` in `lib/core/sync_protocol/end_skew.dart`, applied at the adoption bridge (`test/watch_session_adoption_bridge_test.dart`, S-16401..S-16403, S-16409) and at the importer's parse and catch-up (`test/watch_session_import_end_clamp_test.dart`, S-16404..S-16409). Plan `docs/plans/2026-11-14-164-end-time-upper-bound-plan/`. Additive for the same reason as the 2026-09-25 amendment |
| 1 (amended) | 2026-11-14 | The Health kind follows the exercise's discipline: `healthActivity` widens from the five distance kinds to the closed enum of 32 kinds the phone derives from the exercise's discipline (`swimming`, `yoga`, `soccer`, `traditionalStrengthTraining`, `boxing`, `climbing` and the rest), and it is present whenever the phone can name the discipline's kind — the `distance` capability gate is gone, so a yoga hold or a conditioning round may name one. A discipline with no honest kind (`discipline-padel`) and an exercise with no discipline send none, and a receiver that does not know a name treats it as absent, falling through to its capability and modality defaults; a non-distance exercise never falls through to Running. All three objects stay closed and the enum stays closed. Supersedes the 2026-10-24 row. No version change — only what is accepted widens, and nothing a v1 client sends correctly becomes invalid. `fixtures/valid/exercises_down_health_activity_kinds.json` is the added shape; `fixtures/invalid/exercises_down_unknown_health_activity.json` is edited in place (`"swimming"` → `"unreal-kind"`, now that the former is valid) and its manifest row follows. Walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`), which walk the same register. Plan `docs/plans/2026-11-14-170-health-type-from-discipline-plan/` |
| 1 (amended) | 2026-11-15 | The exercise list names the modalities an exercise suits: a `catalogExercise` MAY carry `recommendedFor` — an array of 1 to 4 of `cardio_endurance`, `resistance_lifting`, `isometric_stretching`, `sports`, the primary modalities for which the phone's own exercise picker lists the exercise as Recommended (`ModalityConfig.isRecommended`) — omitted when there are none. It rides `exercises_down` batches, `routines_down.fallbackExercises` and any other `catalogExercise`; the routine `effort` and the `sessionExercise` slot do not carry it. The object is closed, so the field is refused until the schema declares it; a value outside the enum is `invalid_enum_value` and an empty array is `constraint_violation` (`minItems`). The phone sends each key once; a receiver treats a key it does not know as matching nothing. Additive: no new message family, no version change — only what is accepted widens, and nothing a v1 client sends correctly becomes invalid. The phone's exercise-list version (`catalogVersion`) now also covers `healthActivity` and `recommendedFor`, so a wrist that synced before this change receives the list once more. `fixtures/valid/exercises_down_recommended_for.json` is the shape and `fixtures/invalid/exercises_down_unknown_recommended_for.json` (`"curling"`) and `fixtures/invalid/exercises_down_recommended_for_empty.json` (`[]`) the refusals, walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`, `testEveryInvalidFixtureIsRejectedAsStated`), which walk the same register. Plan `docs/plans/2026-11-15-199-watch-exercise-list-modality-first-plan/` |
| 1 (amended) | 2026-11-15 | The watch names its session's modality: a `session_snapshot` the wrist sends MAY carry `modality`, the key its own session row holds (a modality button's, a routine's Focus, or the one the phone told it), under the rules the phone's own snapshot already follows (omitted when none, never null, never empty). The phone applies it only when it first adopts the wrist's session, a routine's own Focus does not override it, and a key the phone does not know is ignored. No shape change: the key was already declared on `session_snapshot`; only its documented direction widens, and nothing a v1 client sends correctly becomes invalid. `fixtures/valid/session_snapshot_modality_from_wrist.json` is the shape, walked by `test/sync_protocol_fixtures_test.dart` (`S-001 fixtures`) and by `watch/watchos/Tests/WatchSessionEngineTests/SyncProtocolFixturesTests.swift` (`testEveryValidFixtureConforms`). Plans `docs/plans/2026-11-15-203-wrist-modality-reaches-phone-plan/` and `docs/plans/2026-11-15-204-wrist-names-its-modality-plan/` |
| 1 (amended) | 2026-11-23 | The position echo rule: a receiver-side rule with no schema or version change. A wrist keeps its own current slot against a `session_snapshot` whose position names a slot the wrist itself left within the last 10 000 ms of that snapshot's `sentAt` (see the rule in "Idempotency and reconciliation (normative)"); a phone MAY keep sending snapshots as before. Pinned by `watch/contract/watch_position_echo_contract.json`, `test/wear_position_echo_test.dart` and `WatchPositionEchoTests.swift` (`S-31701`..`S-31719`) |
| 1 (amended) | 2026-11-26 | The Wear wrist names the route a completed session ran: the optional `route` array on a `session_end` entry (2 to 1000 points of `{tMs, lat, lon}`, schema `$defs/routePoint`), carried only by `session_end` like `activeEnergyKcal`. Optional and additive, so the protocol version stays 1; a receiver that does not know the field refuses the frame (`unexpected_field`). Fixtures `valid/observations_up_session_end_route.json` and the six `invalid/observations_up_route_*.json` (plan 327). |
| 1 (amended) | 2026-11-29 | The Wear wrist names the heart rate a completed session ran at: the optional `heartRate` array on a `session_end` entry (2 to 360 points of `{tMs, bpm}`, schema `$defs/heartRatePoint`), carried only by `session_end` like `route`. Optional and additive, so the protocol version stays 1; a receiver that does not know the field refuses the frame (`unexpected_field`). Fixtures `valid/observations_up_session_end_heart_rate.json` and the seven `invalid/observations_up_heart_rate_*.json`, walked by `test/sync_protocol_fixtures_test.dart` and `SyncProtocolFixturesTests.swift`; the 360-point bound is built in code in `test/sync_protocol_heart_rate_test.dart` and `SyncProtocolValidatorTests.swift`; the emission is pinned by `test/wear_heart_rate_series_test.dart` (plan 348). |
