# Watch Session Sync — one session on two devices

**Scope.** One session at a time, shared between the phone and the wrist: which
device's session becomes the phone's own, what each direction of *ending* does,
what a conflict resolves to, and what does not sync. The phone half lives in
`lib/state/watch/` (`watch_session_adoption_bridge.dart`,
`watch_incoming_router.dart`, `watch_sync_wiring.dart`,
`watch_session_inbox.dart`) with the answer a wrist snapshot gets from
`lib/state/watch/live_session_mirror_state.dart`; the wire contract is
`watch/sync_protocol/PROTOCOL.md`. Turning a finished wrist session into history
is [Watch Session Capture](watch_session_capture.md)'s; the mirror, the
transport and the sensors are in
[The Watch Surface](state_management/watch_surface.md).

---

## Structure

| Concern | Owner |
|---|---|
| The session the wrist is running becoming the phone's own in-progress session | `WatchSessionAdoptionBridge.consider`, called by `WatchIncomingRouter` after the mirror has applied a snapshot — and now its owner names `WatchSessionAdoptionBridge.onSessionStarted` beside it: a wrist `session_started` report opens the session row at the report's own `at` (D-16703 — `S-16706 the report-opened row is born with the report's at`, and a report whose `at` cannot be parsed opens it at the phone clock), and no efforts of its own (D-8977; the first snapshot that reaches that effort-less row writes the wrist's ladder into it and seeds the first entries exactly as a fresh adoption does, so a report that beats its snapshot never leaves the phone showing an empty session, D-8978 — `test/watch_session_adoption_bridge_test.dart`: `S-8980 the first snapshot fills a report-opened row with the ladder`, `S-8980 a row that already holds an effort is loaded as it is, never filled from the snapshot`; the row also carries the routine's Focus as an adopted run does, S-8981) and remembers the plan it names, linking it only when the wrist finishes that session (`test/watch_session_import_test.dart`, group `S-8963…S-8964b a wrist report that starts a plan`: `S-8963 a startable plan opens the row and reports the link, Mock and Hive`, `S-8971 last write wins, and the store reads the link back after a restart, Mock and Hive`, `S-8964 a free start is adopted with nothing linked`, `S-8964 a missing plan, an empty id and a held session behave (Mock and Hive)`, plus `S-13031 the wrist completed lifecycle links the plan`) |
| Telling the wrist when its session is already history | `WatchIncomingRouter`'s answer to that snapshot: the mirror's `reportLifecycle` |
| Ending the phone's copy when the wrist ends its own | `WatchSessionAdoptionBridge.onLifecycle` → the ordinary finish or the ordinary discard |
| The ladder the phone asserts, and the entries it logged | `WatchSessionAdoptionBridge.projectSession`, composed on demand from the bound session — the ladder, plus the phone's own logged sets (a set is logged exactly when a rest sits at its index + 1), timed, hold and round entries in the answer's `entries` (D-31, D-33, D-130); a `set` slot's planned rows ride the slot itself as `plannedSets`, not as entries (D-2, `S-3621 a set slot carries every planned row, in set order`), and every other kind's plan rides it as `plannedEfforts` (D-14901, `S-14901 a drill slot carries how many holds it plans`) |
| Turning the phone's logged rows into wire entries | `PhoneEntries.project` / `PhoneEntries.ordered` in `lib/core/sync_protocol/phone_entries.dart` — pure, no repository and no clock |
| Which phone record a wrist row already claimed | `WatchSessionAdoptionBridge`'s per-kind claim read over the session's live inbox rows (D-34) — `S-142 a wrist-logged entry of any kind is not doubled` |
| Handing the rating the wrist recorded to the finish that writes the row | `WatchSessionAdoptionBridge.onLifecycle`'s read of the session row before it ends the session |
| Merging a wrist's set into the session the phone holds | `WatchSessionImporter.apply`'s `phoneOwnsSession` branch — the held merge — told by `WatchSessionInbox`; an entry under an id the phone minted itself is dropped on both branches (`PhoneEntries.isPhoneEntryId`), never merged |
| Which session the phone holds | `WatchSessionAdoptionBridge.holdsSession`, read by the inbox |

## Decisions this model rests on

**D-2 — the wrist's session is where a wrist session belongs.** A snapshot the
mirror applied is projected into `WorkoutState`, so a session started on the
wrist is the session the phone logs into: one ladder, one set of efforts, and
the ordinary session screen. Protocol ids are reused as row ids (D-3), so a slot
id *is* its effort's row id and a restart resolves the same ids. Verified by
`test/watch_session_adoption_bridge_test.dart`
(`S-1 a wrist snapshot becomes the phone's in-progress session`,
`S-1 a restart resolves the same session and slot ids`, and `S-1 Mock and Hive
adopt the same rows`). An empty wrist session is adopted but reads as not yet
active (D-6), verified by that file's
`S-3 an empty wrist session is adopted but reads "not yet active"`. A wrist
free session stays free — no routine title, intent or link — while an adopted
ladder that is a run of one of the phone's own routines links to it and every
effort the slot declares starts with the routine's planned rows — the set rows
a `set` effort holds, and one timed instance or round per planned index for a
hold, a timed effort or a round (D-14906)
(`test/watch_session_adoption_bridge_test.dart`,
`S-14908 an adopted routine session seeds its planned holds and periods`,
`S-14909 a template with no per-index targets still seeds the count`;
`S-1 a wrist snapshot becomes the phone's in-progress session` — its slots
carry no `sx-` prefix, so it stays the free-session guard;
`test/watch_routine_adoption_test.dart`,
`S-3640 the snapshot adopts as the routine the wrist started`,
`S-3641 the adopted effort holds the template's planned sets`,
`S-3644a no template covers the ladder: a free session as today`). When the
wrist's snapshot names a modality (plans 203/204),
an adopted wrist workout takes the wrist's own modality first, then the routine's Focus;
a snapshot with no `modality` key adopts as today
(`test/watch_session_wrist_modality_test.dart`,
`S-20301 a wrist snapshot naming cardio_endurance adopts as Cardio`,
`S-20304 the wrist's own modality wins over the routine's Focus and the routine
still links`, `S-20302 a snapshot with no modality adopts as Free Training
(today's behaviour)`).

A wrist run the phone never adopted (phone away) is linked the same way when
it is imported: `WatchSessionImporter` creates the session as the routine its
slot ids spell (`WatchRoutineMatcher`) — the routine's name as title, intent
`routine`, `routineTemplateId`, and the routine's Focus as `modality` when the
wrist's `session_end` carried none (the wrist's own value wins) — and never
rewrites a session that already exists
(`test/watch_routine_link_import_test.dart`,
`S-12515 a provider-only run imports as the routine, Focus won`,
`S-12516 the wrist's end.modality wins and the routine still links`,
`S-12521 an adopted session is never rewritten by the importer (create-only)`,
`S-12519 a free workout slot ids never link`). The session, on either path (an import, or the adoption of a live snapshot), is then given the routine's blocks by `WatchRoutineBlocks`, one block per routine block that has an exercise in the run, named as the routine names it (`Block n` when it has no name), so it opens in the edit-session screen as the phone's own routine start would; an exercise the routine does not list stays loose after the blocks, and a later top-up pass never rebuilds them. Both watches name a routine's slots `sx-<routine effort id>~<token>`, so the Apple Watch and the Wear OS app share this (`test/watch_routine_blocks_test.dart`, `test/watch_routine_blocks_import_test.dart`, `S-34601`, `S-34606`, `S-34609`). A `routines_down` routine
carries `focusModality`: the phone sends it whenever the routine has one and
omits it for a routine with none or an empty Focus, unknown keys verbatim
(`test/watch_routine_focus_send_test.dart`, group `125b D-12564 the phone
emits the routine Focus`, tests `S-12573 buildRoutinesDown carries
focusModality for a routine that has one (125b D-12564)` and `S-12575 one
build: sports emitted, empty string omitted, null omitted, legacy_unknown
verbatim`; the flipped `S-12573` of the same name sits in
`test/watch_routine_link_import_test.dart`). The switch-on shipped together
with the watch that reads it, in one commit, because an older watch build
could refuse the unknown field.

**D-11 — the answer is composed on demand, and a change to the phone's own
session is pushed (D-75).** The phone asserts its ladder inside the answer to a
snapshot request, built at that moment from the session it holds, and a change to
that session is also sent unasked: `WatchSessionAutoPush` binds the same
`WorkoutState`, coalesces a burst of notifications into one frame, and sends a
frame only when its composed payload differs from the last one it sent; the snapshot also carries the session's modality when it has one, and the watch reads it only the first time it hears of the session (a session the watch already holds keeps its own; `test/watch_snapshot_focus_send_test.dart` S-12599, `test/watch_snapshot_focus_wrist_test.dart` S-12595). A phone
with no session of its own has nothing to assert and sends nothing. The revision
in the answer rises with the ladder and with nothing else, which is what lets the
wrist's replace-structure rule accept a real edit and stay silent on a replay.
Verified by `test/watch_session_projection_test.dart`
(`D-11 the revision rises with the ladder, and only with it`,
`S-2 a running phone session is answered with its own ladder`, and — an idle
phone sends nothing at all — `S-2 an idle phone still answers with silence`) and
by `test/watch_session_auto_push_test.dart`
(`S-70 the phone's own set is pushed as one snapshot, and the wrist's own set is
not sent back`, `S-74 five notifications without a change push nothing`,
`S-75 three changes inside the window are one frame`).

**D-31/D-33/D-34 — the answer carries the entries the phone logged, as its
own.** `projectSession` reads each slot's own records through the repository —
a `set` slot's row groups, and a `timed`, `hold` or `round` slot's instances
(D-130) — and emits one entry per record the phone logged, named
`entry-<slotId>-<n>` with `eventId` equal to `entryId` (D-33). A `set` record
counts as logged exactly when a rest sits at its index + 1
(`EntryRows.loggedSetNumbersOf(groups, rests)`, which maps each rest's
position to the set number the wire uses — the rule the session screen reads),
so a
routine's planned rows, and the default row a new exercise gets, are planned
values and are sent as nothing in `entries` — the wrist's menu shows no
"N logged" for them (`test/watch_session_projection_test.dart`,
`S-3601 a session of planned rows sends no entry`,
`S-3602 only the set a rest follows is sent`,
`S-3603 a logged set with no reps is still no entry`). The planned rows are
not dropped with the entries: they ride the slot itself as `plannedSets`
(below). A record a live wrist
row already produced is *claimed* by that row, per kind, and not sent back
(D-34), so the wrist never re-receives its own work. Nothing is written while
composing, and no value comes from a clock or a counter. Verified by
`test/watch_session_projection_test.dart`
(`S-31 the phone's own sets arrive as entries`,
`S-33 the wrist's own set is not sent back to it`,
`S-34 one live row claims one ladder group`,
`S-39 the projection is deterministic, and an echo is not sent`,
`S-40 two sessions do not share entries`,
`S-140 a phone timed entry reaches the wrist`,
`S-141 a round and a hold carry their own fields`,
`S-142 a wrist-logged entry of any kind is not doubled`) and, at the mirror
level,
`test/live_mirroring_test.dart`
(`S-31 a ladder the phone disagrees with is answered with its sets`).

**The planned rows travel on the slot as `plannedSets`, and the wrist dials
each set from them (plan 36b, D-2).** A `set` slot of the answer carries
`plannedSets`: one item per set row the exercise holds, in set order (the row
at index k is set k+1, the numbering of `entry-<slot>-<k>`), logged rows
included, with `reps` omitted for a row with fewer than 1 rep and `loadKg`
omitted at 0 or below the wire's floor — a value the wire cannot carry is left
out, never clamped, exactly as an entry's is. A slot with no rows and a
non-`set` slot carry no key, and a change to a planned value is a changed
ladder that raises the projected revision. Verified by
`test/watch_session_projection_test.dart` (group
`S-3621 the phone sends the planned sets`:
`S-3621 a set slot carries every planned row, in set order`,
`S-3621 a logged set is a planned set too`,
`S-3621 a row with no reps carries only its load`,
`S-3621 a bodyweight row carries only its reps`,
`S-3621 a load below the wire's floor is omitted, never clamped`,
`S-3621 a timed slot carries no key, whatever rows it holds`,
`S-3621 an effort with no rows carries no key`) and by
`test/watch_session_adoption_bridge_test.dart`
(`S-3622 a planned-value edit moves the revision`). **Every other kind's plan
travels on the slot as `plannedEfforts` (plan 149, D-14901).** A non-`set` slot
with at least one planned record carries its count — a `hold`/`timed` slot's
timed instances, a `round` slot's rounds, read live at each answer, so a
logged effort past the plan grows it by one — and a slot with no plan, or a
`set` slot, carries no key at all: the two keys are never on the same slot.
Verified by `test/watch_session_projection_test.dart` (group
`S-14901 the phone sends the planned efforts`:
`S-14901 a drill slot carries how many holds it plans`,
`S-14902 a round and a timed slot carry their own counts`,
`S-14903 a set slot never carries a count`,
`S-14904 a slot with no planned effort carries no count`,
`S-14906/S-14907 a fourth effort moves the count and the revision`). The
wrist reads `plannedSets` for a `set` effort only: its next set starts from `plannedSets[setsHeld]` —
reps and load — while fewer sets are held than planned, `setsHeld` counting
the slot's `set` entries the wrist holds, its own unconfirmed ones included;
past the planned rows, or for a row that carries no `reps`, the old chain
(last logged, else the kind default) stands, while a row that carries no
`loadKg` is a planned load of 0 — never the last logged load — and the logging
header reads
"Set k of N", N the larger of the planned count and k. The planned load rides
in kilograms and is shown through the wrist's saved unit. Verified by
`watch/watchos/Tests/WatchSessionEngineTests/WatchPlannedSetsTests.swift`
(`testS3623TheWristStartsEachSetFromItsPlannedValues`,
`testS3624APhoneLoggedSetCountsTowardsK`,
`testS3625ASlotWithNoPlannedSetsHasNoCaption`,
`testS3625ATimedSlotCarryingTheKeyIgnoresIt`,
`testS3625APlannedRowWithoutALoadShowsZero`,
`testS3625APlannedRowWithoutRepsFallsBackToTheOldChain`,
`testS3626APlannedLoadShowsThroughTheSavedUnit`,
`testS3627AFullyLoggedSlotReadsSetFourOfFour`,
`testS3628AWristLoggedSetCountsBeforeThePhoneConfirms`,
`testS3631ASlotThatDeclaresAnotherKindIgnoresTheKey`,
`testS3632AHoldSlotIgnoresTheKey`).

The wrist reads `plannedEfforts` for a non-`set` effort only. An exercise is done
once the efforts of its OWN kind reach that count, so a planned hold, interval or
round keeps the rest line on itself with its count ("Hold 2 of 3", "Interval 2 of
3", "Period 2 of 3") until the plan is met, and only then does the line name the
next exercise in list order with its own count (`Wall Sit · Hold 1 of 2`); a `round`
with no plan keeps the unbounded period line, and a slot with no plan keeps the
one-effort rule. A count past the plan is accepted and never printed past its
plan. Entries are counted per slot id and per wire kind, so out-of-order logging
never completes another exercise's plan. Verified by
`watch/watchos/Tests/WatchSessionEngineTests/WatchRestLabelsTests.swift` (group
`S-14920 the wrist counts each kind against its own plan`:
`testS14920APlannedHoldStaysUntilItsPlanThenNamesTheNext`,
`testS14921APlannedRoundStaysWithItsCountAndMovesWhenMet`,
`testS14922APlannedTimedEffortStaysWithItsIntervalCount`,
`testS14923ASetSlotIgnoresPlannedEfforts`,
`testS14923ADrillSlotIgnoresPlannedSets`,
`testS14924AFourthHoldIsAcceptedAndNeverReadsPastItsPlan`,
`testS14925OutOfOrderCountingKeysOnTheSlotId`,
`testS14926NoPlannedAmountKeepsTodaysRule`,
`testS14928APlanOfOneBehavesAsTheOneEffortRule`), by
`watch/watchos/Tests/WatchSessionEngineTests/WatchRestNextHoldTests.swift`
(`testS14921APlannedRoundMovesOnWhenItsPlanIsMet`,
`testS14924AFourthPlannedHoldIsAccepted`,
`testS14925APlannedLadderCountsOutOfOrderPerSlot`,
`testS14926NoPlanKeepsTodaysRule`,
`testS14927TheSameFrameAppliedTwiceChangesNothing`) and by
`watch/watchos/Tests/WatchSessionEngineTests/WatchPlannedSetsTests.swift`
(`testS14923ASetSlotIgnoresPlannedEfforts`,
`testS14923ADrillSlotIgnoresPlannedSets`).

**D-35 — a set edited on the phone is re-stated on the wrist at the next push or
Sync.** A set edited on the phone shows its new value on the watch at the next
push or Sync, still
as one set: an `entryId` the wrist already holds is *re-stated* from the answer —
the wrist shows the phone's corrected values, stores no second row, and leaves the
row it already holds unrewritten. Only the watch re-states: for an id it already
holds it takes the values the answer carries. A phone that receives a watch
snapshot keeps the values it already holds for an id — the watch does not edit
existing records (authority rule 1), so the phone's model does not re-state — and
the answer carries the watch's own values for the watch's own entries, so a
re-statement of one is a no-op. The wrist takes its frames one at a time in
arrival order and refuses a snapshot older than the newest it has applied; see
[The Watch Surface — the Wrist's Half](state_management/watch_surface_wrist.md).
Verified by `test/watch_session_projection_test.dart`
(`S-35 an edit reaches the wrist and a delete is announced`,
`S-35 a re-statement is append-only and doubles nothing`,
`S-35 a second edit wins over the first`), by the two stacks' agreement in
`test/watch_reconciliation_cross_stack_test.dart`
(`S-35 a held id the phone edited is re-stated on the wrist, not resaved`), and on
the native watchOS client by `WatchPhoneEntriesTests`
(`testS35AReStatementShowsThePhonesNewValueAndLeavesTheRow`,
`testASecondEditWinsOverTheFirst`) in
`watch/watchos/Tests/WatchSessionEngineTests/WatchPhoneEntriesTests.swift`.

**D-10 — a conflict resolves to the phone's session (D-170).** A phone already
running a session refuses to adopt another, and a wrist session the phone is not
in is left where it is — but the pair does not stay split: a phone that still
knows the wrist's session sends its own state preceded by a `session_lifecycle`
naming that session `abandoned`, so the wrist ends it and then holds the phone's.
A phone that has not sent the reset — one whose mirror holds the placeholder
rather than a session (D-173) — sends no lifecycle at all: there is nothing on
the wrist to abandon, and no frame anywhere may name the placeholder
(`test/watch_session_auto_push_test.dart`, group `S-172 the phone resets the
wrist's live session, then asserts its own`, test `S-181 case B a phone holding
its own session over a wrist that holds nothing sends no lifecycle and never
names the placeholder`). A refusal is the rule
working, not an error: it is reported once per
(held, offered) pair through the bridge's own `onSkipped` callback — one plain
`debugPrint` line by default, carrying no stack — and never through the failure
hook, which stays for a snapshot that cannot be written at all. The phone's half
of the reset is verified by `test/watch_session_auto_push_test.dart`
(`S-172 the pass sends abandoned(W) then P's own state, and the wrist's answer
is what converges the pair`, and the retry
`S-180 a reset the radio cannot carry is dropped, re-sent by the next pass, and
owed by nobody once the pair agrees`), the wrist's half by
`test/watch_session_projection_test.dart`
(`S-183 case A the abandoned frame the reset carries ends the wrist's session
and takes nothing else`), and the adoption half the reset leaves standing by
`test/watch_session_adoption_bridge_test.dart`
(`S-6 the phone keeps the session it is already running`, which asserts the skip
arrives once and the failure list stays empty, `S-6 counter-case an empty phone
session does not block adoption`, and `an adoption that cannot be written is
reported as a failure` for the hook itself), by `test/watch_session_finish_test.dart`
(`G1 counter-case a running session is not answered with an end`) and by
`test/watch_session_projection_test.dart`
(`S-6 a wrist session this phone is not in is left alone`).

**A snapshot of the session the phone holds grows that session, add-only
(D-92/D-93).** Whenever a wrist snapshot for the session the phone has already
adopted arrives, the phone appends the slots it has not already taken, in the
snapshot's order, after the slots it holds, and changes nothing else: no
deletion, no reorder, no rename, no move of the position or the status, and no
rest or timed timer cleared. The append is one notification, and a ladder that
adds nothing writes nothing and notifies nothing. (Known limit, and no test
claims it: the slot ids this rule remembers live in memory only and are forgotten
as soon as the phone holds another session, so leaving the session and coming
back — or relaunching the app — re-opens the window in which a stale wrist
snapshot can bring back a slot the phone removed.) Verified by
`test/watch_session_adoption_bridge_test.dart`
(`S-102 a slot the wrist added to the held session is appended`,
`S-104 a snapshot with no new slot changes nothing`,
`S-105 a phone-side rename is not undone by a wrist snapshot`,
`S-106 the phone's own session is not taken away`), by
`test/watch_session_adoption_build_notify_test.dart`
(`S-103 the same snapshot twice, and a stale copy after a removal` and
`S-111 an append while the phone is on another screen`) and by
`test/watch_session_rest_timer_append_test.dart`
(`S-110 a running rest survives the append`).

## The two directions of ending

**The wrist ends the session: the phone's copy ends too (D-5).** A wrist
`session_lifecycle` says `completed` or `abandoned` about the session it names.
When it names the session the phone holds, `completed` runs the ordinary finish —
one history entry, and the rating the wrist recorded is read from the session row
first so the finish cannot write a stale copy over it (D-8); `abandoned` runs the
ordinary discard, which clears the phone's copy and deletes the row. A lifecycle
naming any other session changes nothing. An end pressed while the phone is
apart is not lost: the wrist re-announces it at its next catch-up, from its own
stored end row and in the live frame's own identity, and the phone's copy ends
then, its session screen leaving for one summary carrying the wrist's rating.
While the wrist still holds a finished session, every catch-up re-announces that
end, and the phone reads the repeat as the end it already holds. Verified by
`test/watch_session_finish_test.dart` (`S-4 the wrist ends its session, roster of
logged sets first`, the same scenario with `S-4 the wrist ends its session, end
before the logged sets`, `a wrist abandoned lifecycle discards the phone's copy`,
and `a lifecycle naming another session changes nothing`), by
`test/watch_session_engine_test.dart` (group `S-212 the replay is the live end
frame, not a new event`, `S-212 the replay repeats the live frame field for
field`, `S-214 a session still running replays nothing`), by
`test/live_mirroring_test.dart` (group `S-216 the catch-up re-announces the
wrist's end behind what it owes`, `S-216 the replay is gated on reachability: an
apart sync re-announces nothing, and the later one does`,
`S-215 every catch-up repeats the same frame, and the phone stays still`) and by
`test/pr4_session_controls_test.dart` (`S-213 the end the wrist re-announces at
its next catch-up leaves the screen for one summary carrying the wrist's
rating`).

**A session the phone heard of late keeps the wrist's own start (D-16701/D-16702).** The row a
report or an adoption opens carries the arrival as its start: for a wrist-only workout that span is
zero, and its end is the arrival too once the lifecycle floor has run. The wrist's `session_end` then
corrects the row in the merge — the start moves down to the wrist's start, never later, and an end
that still equals the arrival start drops to the wrist's end; the same correction runs on the history
import path for a row the phone no longer holds (D-16705). A `followed` end, which describes a
session the phone started, moves nothing, and rows already stored are left as they are (D-16706).
Verified by `test/watch_convergence_harness_test.dart`
(`S-16701 the device's order: the drained end corrects the adopted start`,
`S-16702 the reversed order: the terminal lifecycle first, then the end's merge repairs the row`),
by `test/watch_session_import_test.dart`
(`S-16703 a followed end never moves the phone's start`,
`S-16704 A a wrist start later than the row's moves nothing`,
`S-16704 B the floored end drops to the wrist's end`,
`S-16704 C a real phone end survives the correction`,
`S-16705 the import path corrects an existing row too`) and by
`test/watch_session_finish_test.dart`
(`S-16707 an old wrist whose end never arrived never writes an inverted row`, the accepted
zero-span picture of a row no end ever repaired).

**The wrist's rating reaches the open Summary (D-1).** Written only if the
row has none (D-138), it closes the open prompt: first answer wins
(`S-4301`, `S-4303`: `test/rating_first_answer_*_test.dart`).

**The phone ends the session: the wrist is told (D-81).** The regular finish on
the phone is `WorkoutState.endSession`; it writes history, and the push that
follows reports the session's own `completed` lifecycle, read from the session's
stored row, so the wrist ends its copy rather than holding a session the phone has
closed — and a session whose row already has an end is never adopted back. What
is announced is the session the phone itself composed, never
whichever session the mirror happens to be showing: a second session ended in the
same run is announced for itself, a session the phone never held is not
announced at all (S-85, S-86), and an end still pending when a frame from the
wrist re-baselines the push onto a newer session is not lost to that frame
(S-87), nor is a pending end lost when the user browses a past session and
finishes the live one afterwards (S-88). Verified by `test/watch_session_auto_push_test.dart`
(`S-72 finishing on the phone ends the wrist's copy, once`,
`S-85 two finishes and a discard are announced once each, under each session's
own id`, `S-85 the end the wrist itself caused is not announced back at it`,
`S-86 the push ends the wrist's session as a deliberate reset and never as an
end the phone was told about`,
`S-87 a frame the wrist sends inside the window does not lose the finish it
landed in`, `S-87 a frame the wrist sends inside the window does not lose the
discard it landed in`,
`S-88 browsing a past session and then finishing the live one inside one window
still announces the finish`) and
`test/watch_session_finish_test.dart`
(`S-5 the phone's own finish is reported, and the wrist is answered at its next
sync`, `G1 a finished session is not adopted back after a restart`,
`G1 counter-case a running session is not answered with an end`). The wrist's own
half — it ends its session on receiving that lifecycle — is
`WatchSessionEngineTests.testThePhonesLifecycleEndsAWristSessionAtTheMomentItNames`
in `watch/watchos/Tests/WatchSessionEngineTests/WatchSessionEngineTests.swift`.

**An end the wrist missed is owed until it confirms it (plan 128).** The phone
remembers, in memory only, each end (finished or discarded) it announced to the
wrist until the wrist confirms it. The wrist confirms by sending its own ended
`session_lifecycle` or an ended `session_snapshot` for that session (confirmed),
by sending an ended state for another session (it has moved on), when 24 h
pass, or when the end has been re-offered 3 times (an offer whose send threw does
not count, `S-12890`). A wrist frame of any kind
except `session_lifecycle`, `session_snapshot` and `receipt` that names the
session is answered with that session's end, at most once per 30 s per session;
when the wrist comes back into reach every unconfirmed end is sent again (no
30 s limit, and that counts toward the 3). After a phone restart the ledger is
empty, so a wrist frame naming a session whose stored row is ended is answered
`completed` from the row; a discarded session has no row, so after a restart
its end cannot be re-told. The answer to a snapshot request never carries an
ended session, so a reinstalled wrist shows Start, not an old finished session.
A phone-made end on the wrist (the lifecycle row) shows no workout summary and
no effort question; only the wrist's own End shows its summary. Verified by
`test/watch_session_end_owed_test.dart`
(`S-12801 the wrist sends timer_state after the phone ended: answered
completed (D-2a)`,
`S-12802 the wrist sends a logged-set observation frame: answered completed
(D-2a)`,
`S-12803 five frames inside 30 s answer once; past 30 s the next frame answers
again (D-1 iv, D-2a)`,
`S-12804 the watch comes back into reach: the unconfirmed end is sent (D-2b)`,
`S-12810 a wrist lifecycle completed confirms the end: afterwards a frame
sends nothing (D-1 i)`,
`S-12810 b an ended wrist snapshot confirms the end: afterwards a frame sends
nothing (D-1 i)`,
`S-12811 the wrist names a different session: entry removed, nothing sent for
A or B (D-1 ii)`,
`S-12812 a frames 31 s apart, four times: exactly three re-offers, the fourth
sends none (D-1 iv)`,
`S-12812 b clock advanced 25 h, then a frame: none (D-1 iv)`,
`S-12805 phone restart, empty ledger, wrist frame: answered from the stored
row (D-3)`,
`S-12813 b after a phone restart a discarded end is not answered (D-3)`,
`S-12814 a reinstalled wrist asks for a snapshot, gets no ended session (D-5)`)
and watchOS `WatchWorkoutSummaryTests` (S-12815 a, S-12815 b, S-12815 c).

**The wrist's Apple Fitness workout follows the end (plan 89).** Whichever device
ends the session, the workout the wrist opened is saved to Health only when the
session ends `completed`. An `abandoned` session (the wrist's Cancel, or a discard
on the phone, which abandons the wrist's copy), one that is gone, or one replaced
by the phone's reset discards the workout, so it never appears in Fitness.
Verified by watchOS `WatchFitnessFollowsSessionTests` (S-89-1).

## Catching up by itself

**The wrist catches up when the phone comes back in reach and whenever its app
wakes (D-96, D-183).** A reachability edge or the wrist's own activation runs the
same catch-up the Sync button runs, once and without the user pressing anything:
the routines, the messages the wrist owes, and then the session state — a wrist
holding a session hands that session over, and a wrist holding none asks the
phone for its workout instead of doing nothing, so the session the wrist should
be in appears after its own was discarded, at the price of re-asking for the
routines on every wake. A trigger that arrives while one is already running is
dropped: never queued, never cancelling the running one. Verified by
`test/live_mirroring_test.dart` (`the wrist catches up at its next activation`:
`S-186 a session-less wrist asks, and installs the phone's session`,
`S-187 an unreachable activation is a no-op, and the reachability edge does the
work`, `S-188 an activation burst is dropped, and the later trigger runs`) and by
`WatchConnectivityBridgeTests.testS186AWristWithNoSessionAsksAtItsNextActivation`,
`testS187AnUnreachableActivationIsANoOpAndTheEdgeDoesTheWork` and
`testS188AnActivationBurstIsDroppedAndTheLaterTriggerRuns`, with
`WatchConnectivityBridgeTests.testS107TheWristCatchesUpOnAReachabilityEdgeOnce`
still covering the edge and the drop of a trigger that arrives in flight, in
`watch/watchos/Tests/WatchSessionEngineTests/WatchConnectivityBridgeTests.swift`.

**The phone catches up when the app resumes, once (D-96).** Resuming the app asks
for one sync: the phone asserts its own session and then asks the wrist for its
own, so a change the wrist made while the app was backgrounded lands without the
user pressing Sync. The trigger is the app lifecycle alone — no timer, no polling —
and a phone with no watch mounts no observer at all. Verified by
`test/watch_resume_sync_test.dart`
(`S-109 a resume asks for one sync, no other lifecycle state asks for any, and an
unmounted observer asks for none`, `S-109 every reported resume asks
for exactly one sync, and no other lifecycle state asks for any`) and by
`test/watch_session_projection_test.dart`
(`S-109 case A one resume is one catch-up: the phone's OWN session and then the
request for the wrist's, once per resume`,
`S-109 case B a phone holding no session sends no snapshot at all`,
`S-109 case C the phone asserts its own session, never the wrist's copy`).

**A wedged send cannot silence either device (D-98).** Each frame a device chains
is bounded: a send that does not complete within its bound is reported through the
device's failure hook and the chain moves on to the next frame — nothing is
retried and nothing is queued, because the row the frame came from is still owed
and the next sync re-sends it from storage. A frame the radio could not carry is
not marked sent either: the push's baseline, a pending end and an owed deletion
advance only on a delivered one, so what is owed is offered again at the next
trigger — a WorkoutState pass, a resume, a frame applied from the wrist, or the
answer to a wrist announcement. Delivery means the frame was handed to the radio
while the counterpart was reachable, never that it was applied. A wrist whose app
is not in the foreground is out of the phone's reach, so it hears from the phone
at its next wake, when it asks. Verified on the phone by
`test/watch_session_auto_push_test.dart`
(`S-112 a send that never completes is abandoned and reported, and the change made
while it hung still leaves the phone`, group `S-200 a frame the radio did not
carry stays owed`, `S-200 the baseline does not advance on an undelivered send,
so the same state is offered again when the radio comes back`, `S-200 a resume
whose own snapshot the radio refused stays owed, and the push offers it again
(D-191 site 4, D-198)`, group `S-205 a frame from the wrist re-offers what is
owed, never itself`, `S-205 (S-209) the wrist's own set arrives while a deletion
is owed: it is applied, never echoed, and the deletion leaves after it`) and on
the wrist by
`WatchEmitForwarderTests.testS112AHungSendCannotWedgeTheQueue` in
`watch/watchos/Tests/WatchSessionEngineTests/WatchEmitForwarderTests.swift`.

**What the Sync button is still for.** Sync is what is not automatic: the first
fetch on a fresh watch (routines, preferences and the food catalog) and a manual
retry. A session's own changes travel by themselves in both directions (D-90,
D-91, D-96).

**A phone session now takes over the wrist's running one (D-102, D-170).** A
snapshot the phone sends for a different session is still refused whole and
silently while the wrist holds an active session **with a non-empty ladder**, but
it no longer arrives alone: the reset in front of it is an `abandoned` lifecycle
naming that very session, so the wrist ends it and the snapshot that follows is
the phone's session taking its place. The alternative — leaving the wrist's work
standing and the two devices on two sessions — is the defect D-170 fixes.
Pinned, for the phone's half, by
`test/watch_session_auto_push_test.dart`
(`S-172 the pass sends abandoned(W) then P's own state, and the wrist's answer
is what converges the pair`) and, for the wrist's half, by
`test/watch_session_projection_test.dart`
(`S-183 case A the abandoned frame the reset carries ends the wrist's session
and takes nothing else`, `S-183 case B a lifecycle naming a session the wrist is
not holding is a no-op`); the refusal the reset works around stays pinned by
`WatchSessionEngineTests.testS77AForeignSnapshotChangesNothingAndSaysNothing`,
with the empty-ladder counter-case
`WatchSessionEngineTests.testS77AWristWithAnEmptyLadderReservesNothing`, in
`watch/watchos/Tests/WatchSessionEngineTests/WatchSessionEngineTests.swift`.

**A start on the wrist never opens a second session there (D-171, D-177).** A
free start while the wrist holds a session hands that session back and emits
nothing; a routine start over a session that has exercises is refused the same
way, with the ladder untouched; a routine over an active *empty* session fills it
in place, resending the structure as a snapshot and no new started lifecycle
(`test/watch_session_start_test.dart`,
`S-177 startFreeWorkout on a live session returns it and emits nothing`,
`S-170 startFromRoutine on a session with exercises is refused too`,
`S-178 a routine fills an active empty session in place`; on the watch target by
`WatchSessionStartPathsTests.testS177StartFreeWorkoutOnALiveSessionReturnsItAndEmitsNothing`,
`…testS170StartFromRoutineOnASessionWithExercisesIsRefusedToo` and
`…testS178ARoutineFillsAnActiveEmptySessionInPlace`, in
`watch/watchos/Tests/WatchSessionEngineTests/WatchSessionStartPathsTests.swift`).

Plan 317 adds one more limit to the answer:
**a late phone snapshot cannot pull the watch back to the exercise it just left.**
When the watch has moved itself — a pager jump, the menu or the rest Next — a
snapshot that names the slot it left and was sent less than 10 seconds after
the move keeps the watch where it is; the rest of the snapshot (structure,
timers, entries) still applies. A snapshot naming a third slot, one sent 10 s
or more later, and a phone lifecycle or structure change still move the watch;
the move memory is the last 8 moves, in memory only. Pinned by
`WatchPositionEchoTests.swift` and by `WatchHoldSlotAfterJumpTests.swift`
`testV3bStalePhoneSnapshotAfterTheJumpThenStart` in
`watch/watchos/Tests/WatchSessionEngineTests/`; the wire wording is
`The position echo rule:` in `watch/sync_protocol/PROTOCOL.md`.

## Invariants

- **A snapshot names a phone timer only with its current state, and an older
  snapshot never wins.** A timer rides `session_snapshot.timers` only while the
  phone still runs it, with the state the phone has now (a pause or a start the
  radio refused still rides; plan 127 D-1, D-2), and the Dart wrist engine
  refuses a snapshot stamped earlier than one it has applied, like the watch
  (D-8; an equal stamp applies). Verified by
  `test/watch_snapshot_timer_accuracy_test.dart` and
  `test/watch_engine_stale_snapshot_test.dart`.
- **One session id, one row.** A wrist pass over a session the phone owns writes
  no second `TrainingSession` for that id and does not materialise the wrist's
  entries under derived ids: each staged wrist effort row becomes a row of the
  effort the session already has, under the row id the phone gave that slot
  (D-14), and is receipted. Verified by `test/watch_session_finish_test.dart`
  (`a set logged on the watch lands in the session the phone holds`) and
  `test/watch_session_merge_test.dart` (`S-9 a wrist set reaches the live phone
  session`, `S-12 a slot the session does not have`).
- **A later wrist end moves the phone's end forward (D-14604).** When the row is
  already ended and an imported end is later, the importer moves `ended_at_ms`
  and `updated_at_ms` to the latest instant it knows — the arriving end and every
  logged set in the same pass included — so a session finished on the wrist
  longer than the phone knew keeps the wrist's end; an end that is not later
  writes nothing. Verified by `test/watch_session_import_test.dart`, group
  `S-14610 the imported end catches up`. Both catch-up points — this pass and
  the adoption bridge's lifecycle path — bound that latest instant to the
  phone's clock plus 5 minutes (`kFutureEndClampMs`, plan 164
  D-16401/D-16402), and neither ever pulls an end backward: an end already
  stored beyond the bound stands (`S-16407 a clamp never drags an end backward`
  in `test/watch_session_import_end_clamp_test.dart`).
- **Finish on a workout with nothing logged discards it, the watch's workout
  too.** The phone first lets the import passes already queued land, then
  counts only wrist set, timed, round and hold rows as work; a wrist set that
  arrives after the discard is consumed, never re-created (plan 228,
  `test/finish_wrist_nothing_logged_discards_test.dart`).
- **A wrist set fills the phone's next unlogged planned row, in the held merge
  only.** While the phone holds the session, a wrist `set` fills the first row
  the phone reads as unlogged — no rest at its position + 1, which differs from
  the row's number once the phone has deleted a middle set — replacing that
  row's values and stamping them with the wrist's `loggedAt`, so the row count
  does not change; when every row is logged it appends after the last row,
  a held session that has already ENDED appends too (its end dropped the
  planned sets, and a row with no rest there is one the user typed; plan 218,
  `S-14 the phone finished first` in `test/watch_session_merge_test.dart`,
  `S-21806` in `test/wrist_linked_end_late_sets_test.dart`), and a history
  import always appends after the last row
  (`test/watch_session_import_test.dart`,
  `A-51 a late wrist set is placed after the user’s own set`; and, for the live
  merge, `test/watch_session_merge_test.dart`,
  `S-3604 a wrist set fills the planned row and opens its rest`,
  `S-3605 a second wrist set fills the next planned row`,
  `S-3606 a fourth set appends once the planned rows are filled`,
  `S-3607 the phone's own logged set is never filled`,
  `S-3616 a skipped planned row is not logged, so the wrist fills it`,
  `S-11 the phone's own rows are the user's`). The fill opens the rest at that
  set's position + 1, run from the wrist's `loggedAt`, and ends the phone's
  older open
  rest — one rest runs at a time; the wrist's own `rest` report later closes
  that same rest in place with the wrist's window, and a rest the phone already
  finished stands
  (`S-3608 the wrist's rest closes the rest the fill opened`,
  `S-3618 the wrist's set ends the phone's older open rest`).
  Every rest the importer writes is keyed on that position + 1, and a mirror
  delete of a watch-logged set re-keys the effort's rests by the same rule
  (`EntryRows.restsAfterDelete`, shared with
  `TimerManager.rekeyEntryRestsAfterDelete`;
  `test/watch_session_merge_test.dart`, group
  `S-4501..S-4507 a rest is keyed on the POSITION`, under Mock and Hive;
  `test/entry_rows_test.dart`, group `S-4508 restsAfterDelete`).
  On the screen the
  filled row reads LOGGED at once and is offered no second log
  (`test/watch_live_refresh_screen_test.dart`,
  `S-3514 a wrist merge fills the planned row in place`,
  `S-3515 the set the wrist logged is offered no second log`,
  `S-3610 a wrist set fills the row the screen is on`), and the filled row is
  not echoed back to the wrist — its stamp claims it
  (`test/watch_routine_round_trip_test.dart`,
  `S-3609 the set the wrist logged is never echoed back to it`).
- **The phone's finish and discard are announced (D-81).** The session announced
  is one the phone itself composed; that session's own stored row decides: an
  ended row reports its `completed` lifecycle and a row that is gone reports
  `abandoned` — never the phone's current-session pointer, which browsing a past
  session repoints, and never a session the mirror shows but the phone refused.
  The id is forgotten once announced, so a second session ended in the same run is
  announced for itself, and a session whose end is still pending when a frame from
  the wrist re-baselines the push is announced for itself too (S-87), and one that
  is still running when the user browses a past session keeps its pending end until
  it is finished (S-88). Verified by
  `test/watch_session_auto_push_test.dart`
  (`S-72 finishing on the phone ends the wrist's copy, once`,
  `S-73 discarding on the phone abandons the wrist's copy, once`,
  `S-84 opening a past session pushes nothing for the live one`,
  `S-85 two finishes and a discard are announced once each, under each session's
  own id`, `S-85 the end the wrist itself caused is not announced back at it`,
  `S-86 the push ends the wrist's session as a deliberate reset and never as an
  end the phone was told about`,
  `S-87 a frame the wrist sends inside the window does not lose the finish it
  landed in`, `S-87 a frame the wrist sends inside the window does not lose the
  discard it landed in`,
  `S-88 browsing a past session and then finishing the live one inside one window
  still announces the finish`) and by
  `test/watch_session_finish_test.dart`
  (`S-5 the phone's own finish is reported, and the wrist is answered at its next
  sync`).
- **A flush that cannot read the session leaves nothing behind.** A `getSession`
  that throws an `Exception` is swallowed: no frame is sent, no async error
  escapes, and the session's end is announced by the next flush. Two flushes that
  overlap run one after the other, so the end is announced once. An `Error` is not
  swallowed — it is a programming fault, and it reaches the caller. Verified by
  `test/watch_session_auto_push_test.dart`
  (`F4 a throwing getSession leaks no async error and the next flush announces the
  end`, `F4 two overlapping flushes announce the end once`,
  `G2 an Error from the session read is not swallowed`).
- **A finished session is never resurrected.** Verified by
  `test/watch_session_finish_test.dart`
  (`G1 a finished session is not adopted back after a restart`: the next sync
  leaves one history entry and sends exactly one lifecycle).
- **No state reader knows the storage engine.** Everything here talks to
  `WorkoutRepository` through `WorkoutState`; nothing under `lib/state`,
  `lib/features`, `lib/widgets` or `lib/core` imports a concrete repository.
- **A phone snapshot never names a timer the phone no longer runs.** The
  `timers` a snapshot carries come from `WatchTimerPush.snapshotTimers()`,
  which reads the phone's state when the snapshot is composed, so an interval
  the phone has logged cannot come back on the wrist through the durable path
  while the wrist is out of reach or after a watch app reinstall. A wrist clock
  the phone has already logged is cleared by a live `timer_state` clear.
  Verified by `test/watch_logged_hold_stays_stopped_test.dart`
  (`S-12101`, `S-12103`, `S-12107`).
- **A timer the phone clears reaches the wrist as a stopped timer, never as a
  null.** iOS WatchConnectivity refuses a message dictionary holding a null, so
  every `{rest: null}` / `{hold: null}` the phone sent failed at the radio (the
  2026-11-19 diagnostics log: 451 failed `timer_state` sends against 3
  delivered, a wrist rest left running while the phone started a hold). At the
  one place frames leave for the radio (`WatchConnectivityChannel`, through
  `wireSafeFrame` in `lib/core/platform/watch_frame_wire.dart`) each null in
  `payload.timers` becomes `{kind, state: stopped, startedAt, stoppedAt}`, both
  stamps the frame's own `sentAt`; the wrist stores a timer carrying `stoppedAt`
  as a stopped row and the newest row of a kind decides what runs, so the clear
  takes effect with no change to the watch app. A refused send now logs the
  radio's code (`send_failed`, `not_reachable`) instead of the plugin's type.
  Verified by `test/watch_timer_clear_wire_test.dart` (`S-27601`…`S-27605`) and,
  on the watch, `testS27606…` in `WatchTimerReadoptionTests.swift`.
- **The diagnostics log shows what the phone did, not only what it sent.** Three
  additions to the phone's log, all observation only, kinds and ids and never
  text (D-14307): a `timer_state` line names what it carries per timer
  (`rest:clear hold:run`, `clear` meaning a null or a stopped timer, which is how
  a clear travels; a running or paused timer also names the opaque slot id it is
  for, `hold:run@effort-1-2`, on a sent and on a received frame alike, so a timer
  adopted on the wrong exercise can be seen: `S-27615`, `S-27616`), so a start and a clear are no longer the same line; a
  `phone_timer` line is written when the phone's own timer starts, pauses,
  resumes, stops or restarts, with the exercise id (written by `WatchTimerPush`);
  and a `phone_state` line when the exercise the phone is on or its count of
  logged efforts changes (written by `WatchSessionAutoPush`). Failed sends stay
  one line each (D-14303). Verified by `test/diagnostics_watch_transport_test.dart`
  (`S-27615`) and `test/watch_timer_push_test.dart` (`S-27611`…`S-27614`).
- **The wrist's running energy is a live frame, never durable.** While a session
  runs, the wrist announces its cumulative active energy as an `energy_live`
  message (plan 135): never durable (a refused send is dropped), the newest
  frame by `at` per session wins, an invalid frame is ignored without a sound,
  and the phone answers nothing to it. Verified by
  `test/watch_live_energy_test.dart` (group
  `S-13506/S-13507 the graph routes energy_live in the wiring` ·
  `S-13507 an energy frame on the transport reaches the holder and gets no
  answer`; the older-frame rule, `S-13505 an older frame for the same session
  is ignored, another session replaces`) and watchOS
  `WatchEnergyLiveTests.swift` (`testS13516EnergyLiveIsNeverDurable`).
- **An end the phone made is owed to the wrist until it confirms it or the
  bounds pass.** The end is re-offered at most once per 30 s per session, at
  most three times (an offer counts once its send returned: a send that threw
  spends none, and one throwing end never stops the others being offered), and
  dropped after 24 h — never for a session the phone is
  still running, and a snapshot request is never answered with an ended
  session. Verified by `test/watch_session_end_owed_test.dart`
  (`S-12809 a running session, frames and link flaps, sends no lifecycle ever
  (D-1)`, `S-12814 a reinstalled wrist asks for a snapshot, gets no ended
  session (D-5)`).

## What does not sync

The list of what stays on one device, and why, is its own page: [What does not sync](watch_session_sync/what_does_not_sync.md).

## Related

- [Watch Session Capture](watch_session_capture.md) — the import, receipts and
  tombstones.
- [The Watch Surface](state_management/watch_surface.md) — the mirror, the
  transport, the sensors.
- [Navigation & Screens](navigation_and_screens.md) — the session screen this
  session opens in.
