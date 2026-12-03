# Plan 357: the phone pushes the planned sessions to the watch when they change

Status: seeded 2026-12-02 by the lead. Base commit `a951f940` (branch `claude_develop`).
Owner decision (2026-12-02, option 1 of three): the phone pushes the list whenever a plan changes, delivered in the
background. Options 2 (show the list's age) and 3 (hide an old list) are not built.

## Goal and acceptance

The owner finished a planned session on the phone, the calendar showed it finished, and 5 hours later the Apple Watch
still offered it. The phone was right: `WatchReferenceSync.buildPlannedDown` leaves out a plan that is completed or linked.
The wrist never heard, because the plans only travel as the answer to a routines request, and the wrist only asks when
the phone is reachable at that moment (`WatchSyncOrchestrator.catchUp`, `ContentView.catchUpOnActivation`). A phone in a
pocket is not reachable. Pressing Sync fixed it (owner, 2026-12-02), which proves the cause.

After this plan, whenever the plans the wrist would see change on the phone (a plan is created, edited, moved, deleted,
started, finished or removed with its routine), the phone sends the new `planned_down` list to the wrist on its own. If the
wrist is out of reach the OS carries it (`transferUserInfo` on Apple, the data layer on Wear OS) and only the newest list
waits. Both watches already apply an unsolicited `planned_down`; no watch code changes.

Acceptance:
1. Dart: S-35701..S-35710 pass under `flutter test` (new files `test/watch_planned_push_test.dart` and additions to
   `test/watch_transport_test.dart`).
2. The existing planned-list tests stay green: `test/watch_sync_request_handler_test.dart`, `test/wear_planned_down_test.dart`,
   the Swift `WatchPlannedRecordsTests`.
3. `flutter analyze` issue count not above the baseline; the invariant grep (no concrete repository import in
   `lib/state`, `lib/features`, `lib/widgets`, `lib/core`) is empty.
4. Owner checks (device): see Owner checks.

## Decision Ledger

| ID | Decision | Why / code |
|---|---|---|
| D-35701 | `planned_down` joins the durable frames: `WatchConnectivityTransport._queueable` and `_replaceable` gain `'planned_down'`, so an unreachable wrist is handed the frame through the OS queue and `send` answers `WatchDelivery.queued`. | `lib/core/platform/watch_transport.dart` `_queueable`, `isDurable`, `send`. The earlier rule "a static frame is never queued: it would be wrong on arrival" is kept by D-35702 and by the wrist's own rule that a list older than the held one is dropped (`WatchSessionStartPaths.applyPlannedDown`). |
| D-35702 | Only the newest `planned_down` waits in the OS queue. `_withdrawSuperseded` today returns when the frame has no `sessionId`; a `planned_down` has none (`phoneEnvelope` omits it), so for this type it matches on type alone and cancels every other outstanding `planned_down` transfer. | `lib/core/platform/watch_transport.dart` `_withdrawSuperseded`. Without it a week of changes would pile up in the queue. |
| D-35703 | A new `WatchPlannedPush` (`lib/state/watch/watch_planned_push.dart`) listens to the states that change plans, rebuilds the frame with the existing `WatchReferenceSync.buildPlannedDown`, and sends it only when the `plans` list differs from the one last handed to the radio. | The builder is reused so the filter (not completed, not linked, today − 1 to +13 days) stays in one place. |
| D-35704 | The sources are `CalendarState` (create, update, delete, complete, repeat, move: every plan write ends in `_loadMonth`, which notifies) and `RoutineState` (`deleteRoutine` removes the template's plans). Both are `ChangeNotifier`s; the push passes a `Listenable` and does not import them. | `lib/state/calendar/calendar_state.dart` lines 255-460; `lib/state/routine/routine_state.dart` `deleteRoutine`. The wrist-started plan arrives through `onPlanStarted: calendarState.completePlannedSession` (`lib/main.dart`), so it is covered. |
| D-35705 | Changes are coalesced: one pass runs 400 ms after the last notification; a notification during a pass schedules exactly one more pass. A month navigation or any other notification that leaves the list unchanged sends nothing. | `WatchTimerPush` uses the same debounce pattern (250 ms). The compare is on the JSON of `payload.plans`, not on the frame (the frame carries `generatedAt` and `messageId`). |
| D-35706 | The first pass after launch always sends (the remembered list starts empty). It costs at most one frame per launch and heals a wrist that holds an old list; a wrist that already holds the same list appends nothing (`applyPlannedDown`'s equal-list rule). | `lib/watch/start/watch_session_start_paths.dart` `applyPlannedDown`. |
| D-35707 | A `WatchDelivery.undelivered` answer leaves the remembered list unchanged, so the next notification (or the next launch) sends again. `queued` and `delivered` both count as handed over. A read or send that throws is reported through `onFailure` and the diagnostics log, never thrown, and never delays the calendar write that caused it. | Same contract as `WatchTimerPush`. |
| D-35708 | No wire change: same `planned_down` message and schema, same two validators, no new field, no version change. The protocol text that said "sent on every routine request" gains the second trigger. Watch code (Swift and Dart) is not edited; a test names the existing proof that each wrist applies an unsolicited `planned_down`. | `watch/sync_protocol/PROTOCOL.md` rows 73 and 166-175; `WatchSyncOrchestrator.swift` line 197 and `watch_sync_orchestrator.dart` line 197. |
| D-35709 | Not covered, stated plainly: a plan leaves or enters the phone's window (today − 1 to +13) as days pass with no write, so no push happens; the wrist already filters to its own today, so the wrist is right on its own. A phone that is off or has no watch transport (`NoWatchTransport`) sends nothing. | The wrist's own-today filter: `WatchSessionStartPaths` plans of today. |

## Scenarios

Each one fails today for the reason given.

| ID | Scenario (fixture) | Expected result | Fails without the change because |
|---|---|---|---|
| S-35701 | A plan scheduled today exists and was pushed. `CalendarState.completePlannedSession(planId, sessionId)` runs (the repository stores it completed and linked). | After the debounce one `planned_down` goes out whose `plans` no longer holds the plan. | It fails without the change because nothing sends on a plan change today. |
| S-35702 | One test each: `createPlannedSession`, `updatePlannedSession` (title and date), `deletePlannedSession`, and `RoutineState.deleteRoutine` (removes the plans of a template) each cause one frame with the new list. | As the scenario states. | It fails without the change because nothing pushes any of these changes today, so no frame goes out. |
| S-35703 | A notification that leaves the list unchanged (the calendar loads another month) sends no frame. | As the scenario states. | It fails without the change because a push that sends on every notification would spam; the list compare is what this guards (mutant: drop the compare). |
| S-35704 | Three plan changes 100 ms apart produce exactly one frame, carrying the final list. | A change that notifies while a pass is awaiting the radio produces exactly one more frame. | It fails without the change because no debounce today, no push at all. |
| S-35705 | Transport: with the phone side unreachable, a `planned_down` is handed to the OS queue (`WatchDelivery.queued`); an unreachable `session_snapshot` still queues; a `timer_state` or `routines_down` still answers `undelivered`. | As the scenario states. | It fails without the change because `isDurable` lists five types and not this one. |
| S-35706 | Transport: two `planned_down` frames queued in a row leave one outstanding transfer: the first one's `messageId` is cancelled, a `session_snapshot` transfer is not touched, and a frame without `sessionId` no longer returns early. | As the scenario states. | It fails without the change because `_withdrawSuperseded` returns when `sessionId` is not a string. |
| S-35707 | A pass answered `undelivered` leaves the remembered list empty; the next notification sends the same list again. | A pass answered `queued` or `delivered` remembers it, and the next identical list sends nothing. | It fails without the change because without the rule the list is either lost or repeated. |
| S-35708 | The first notification after construction sends even when the list equals what the wrist was last sent in a previous process (the remembered list starts empty). | As the scenario states. | It fails without the change because a "seed the baseline from storage" shortcut would skip it (mutant). |
| S-35709 | A repository whose read throws, and a transport whose send throws, each end in one `onFailure` report; `bind`'s caller sees nothing thrown and the next change still sends. | As the scenario states. | It fails without the change because an unguarded await in a listener would crash the calendar write. |
| S-35710 | Reachable wrist: the frame goes out live (`delivered`) and no queue call is made. | After a live send the transport still withdraws an older queued `planned_down`. | It fails without the change because guards the common path against the durable path swallowing it. |
| S-35711 | The app's startup binds the push: `lib/main.dart` holds the exact statement `watchSync?.plannedPush.bind(Listenable.merge([calendarState, routineState]));` and `lib/state/watch/watch_sync_wiring.dart` holds `plannedPush: plannedPush,` (a source-text guard on the statement, the argument and the constructor call). | Both statements are found. | It fails without the change because nothing in the app builds or binds a push, and no behavioural test can see a missing bind (mutant: delete the bind line). |

Proof for the wrists (no new test; the existing ones are named in the docs): Swift `WatchPlannedRecordsTests`
(applyPlannedDown, an older list dropped, an equal list appends nothing) and Dart `test/wear_planned_down_test.dart`.

## Input-reality checklist (crew-rules)

1. Writers: the plans are written by the calendar screens (`day_session_list_screen.dart` through `CalendarState`), by the
   phone's session end (`CalendarState.completePlanFor`, plan 251), by a wrist start (`onPlanStarted` ->
   `completePlannedSession`), by repeat series (plan 277) and by a routine's deletion (`RoutineState.deleteRoutine`). Units:
   `scheduledDateMs` is the phone's local start of day. The push reads storage through `WorkoutRepository` only.
2. Lifecycle: completed and linked plans are excluded by `buildPlannedDown`; a deleted plan is gone; a discarded session
   leaves its plan planned (unchanged rule, so no push).
3. Settings: none change the list. The wrist's own-today filter decides what it shows.
4. Time: the window is today − 1 to +13 on the phone's local calendar; a day change with no write sends nothing (D-35709). A
   plan dated in the past stays out of the list. The frame's `generatedAt` is the phone's clock, so a wrist ignores an older
   frame that arrives after a newer one.
5. Cost: one list read (plans and templates) per pass; passes are debounced and deduplicated.
6. Words: PROTOCOL.md rows 73 and 166-175, `docs/state_management/watch_surface.md` line 463, `docs/wear_os_app_start.md`
   line 28 describe "on every routines answer". They gain the second trigger (Docs delta).
7. Competition: none.

## Phases

All phases are serial (they share `lib/core/platform/watch_transport.dart` and the graph wiring).

**P1 (crew-builder-app): transport carries and replaces `planned_down`.**
- `lib/core/platform/watch_transport.dart`: `_queueable` and `_replaceable` gain `'planned_down'`; `_withdrawSuperseded` matches
  `planned_down` on type alone (D-35702); the `_queueable` doc comment names `planned_down` as the one non-session frame.
- `test/watch_transport_test.dart`: S-35705, S-35706, S-35710 (a new group, copying the file's own fake channel).

**P2 (crew-builder-app): the push class, with its tests.**
- `lib/state/watch/watch_planned_push.dart` (new): exact code below.
- `test/watch_planned_push_test.dart` (new, a separate run after the class exists): S-35701, S-35702 (the calendar and routine
  cases use the real `CalendarState` and `RoutineState` over `MockWorkoutRepository`), S-35703, S-35704, S-35707, S-35708, S-35709.

**P3 (crew-builder-app): wiring.**
- `lib/state/watch/watch_sync_wiring.dart`: `WatchSyncGraph` gains `plannedPush`; `createWatchSync` builds it with the repository,
  the resolved transport, `clock`, `onFailure` and `diagnostics`.
- `lib/main.dart` (after the graph and `routineState` exist): `watchSync?.plannedPush.bind(Listenable.merge([calendarState,
  routineState]))`.
- Existing graph tests that construct `WatchSyncGraph` directly are listed and fixed by the builder (search `WatchSyncGraph(`
  in `test/`).

**P4 (crew-docs-keeper, then crew-builder-watch for the one contract file): docs.**
- The Docs delta rows below. `watch/sync_protocol/PROTOCOL.md` is outside the keeper's ceiling: a one-file docs-only run for
  `crew-builder-watch`.

## Exact code

`lib/state/watch/watch_planned_push.dart`:

```dart
/// Pushes the phone's startable plans to the wrist whenever they change
/// (plan 357, D-35703..D-35707).
///
/// The plans only reached the wrist as the answer to a routines request, and a
/// wrist asks only while the phone is reachable, so a plan finished on the
/// phone kept showing on the wrist for hours. This listens to the states that
/// change plans, rebuilds the same `planned_down` frame the request handler
/// builds, and sends it when the list differs from the one last handed to the
/// radio. The frame is durable (see `WatchConnectivityTransport.isDurable`), so
/// a wrist that is out of reach gets the newest list when the OS meets it.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show Listenable;

import '../../core/platform/watch_delivery.dart';
import '../../core/platform/watch_transport.dart';
import '../../core/services/diagnostics_log.dart';
import '../../core/utils/watch_reference_sync.dart';
import '../../data/repositories/workout_repository.dart';

class WatchPlannedPush {
  WatchPlannedPush({
    required WorkoutRepository repository,
    required WatchTransport transport,
    DateTime Function()? clock,
    Duration debounce = const Duration(milliseconds: 400),
    void Function(Object error, StackTrace stack)? onFailure,
    DiagnosticsLog? diagnostics,
  }) : _repository = repository,
       _transport = transport,
       _clock = clock ?? DateTime.now,
       _debounce = debounce,
       _onFailure = onFailure,
       _diagnostics = diagnostics;

  final WorkoutRepository _repository;
  final WatchTransport _transport;
  final DateTime Function() _clock;
  final Duration _debounce;
  final void Function(Object error, StackTrace stack)? _onFailure;
  final DiagnosticsLog? _diagnostics;

  Listenable? _source;
  Timer? _window;
  bool _running = false;
  bool _again = false;

  /// The `plans` list, as JSON, the radio last took. Null until one was.
  String? _handedOver;

  /// Starts listening: every notification of [source] opens (or restarts) the
  /// debounce window.
  void bind(Listenable source) {
    _source?.removeListener(_changed);
    _source = source..addListener(_changed);
  }

  void dispose() {
    _source?.removeListener(_changed);
    _source = null;
    _window?.cancel();
    _window = null;
  }

  void _changed() {
    _window?.cancel();
    _window = Timer(_debounce, () => unawaited(flush()));
  }

  /// Runs one pass now. A pass that is already running asks for one more when
  /// it ends, so a change made while the radio is busy is never lost.
  Future<void> flush() async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      do {
        _again = false;
        await _pass();
      } while (_again);
    } finally {
      _running = false;
    }
  }

  Future<void> _pass() async {
    try {
      final frame = await WatchReferenceSync.buildPlannedDown(
        repository: _repository,
        generatedAt: _clock(),
      );
      final plans = jsonEncode((frame['payload']! as Map)['plans']);
      if (plans == _handedOver) return;
      final delivery = await _transport.send(frame);
      _diagnostics?.note('planned_push', detail: delivery.name);
      if (delivery != WatchDelivery.undelivered) _handedOver = plans;
    } catch (error, stack) {
      _onFailure?.call(error, stack);
    }
  }
}
```

The builder checks every name above against the file on disk (`DiagnosticsLog.note` signature, `WatchTransport.send`, the
`Listenable` import) and keeps the shape; a different signature is fixed to match the real one and reported.

## Docs delta

| Doc | Change | Old marker | New marker | Backed by |
|---|---|---|---|---|
| `watch/sync_protocol/PROTOCOL.md` | MODIFIED | `today. The frame is outside the `since` gate: the phone sends it on every routine request, after the bundle, because a` | `sends it on every routine request, after the bundle, and on its own whenever its plans change` | D-35703, S-35701 |
| `watch/sync_protocol/PROTOCOL.md` | ADDED | - | `planned_down frame is durable: an unreachable wrist is handed it through the OS queue and only the newest copy waits` | D-35701, S-35705, S-35706 |
| `docs/state_management/watch_surface.md` | MODIFIED | `whether or not the bundle moved, and built` | `whatever the `since` says and whether or not the bundle moved, and pushed again on its own whenever a plan changes (plan 357, `WatchPlannedPush`)` | D-35703, S-35701 |
| `docs/wear_os_app_start.md` | MODIFIED | `on every routines answer and already reads` | `on every routines answer and whenever a plan changes, and already reads` | D-35703 |

## Owner checks

1. (owner) Finish a planned session on the phone while the Apple Watch app is closed and the iPhone locked; open the watch app
   later without pressing Sync: the finished plan is not offered. Expect a few seconds to a minute for the OS to carry it.
2. (owner) Delete or move a plan in the calendar; the watch's list follows without Sync.
3. (owner, Wear OS) Same as 1 on a Wear OS watch; not testable by the lead (no Wear OS watch).

## Progress

- 2026-12-02 seeded by the lead.
- 2026-12-02 P1 transport, P2 class and tests, P3 wiring, P4 docs built by the crew; lead verified (full suite green, mutation pass 12/12 killed). Uncommitted. See the evidence file.

## Assumption Log

- A-1: `CalendarState` and `RoutineState` notify their listeners after every plan write (checked: `_loadMonth` ends each
  `CalendarState` plan method; `RoutineState.deleteRoutine` notifies after the cascade). Phase P2's tests would fail if not;
  a missing notification is added at that call site and reported.
- A-2: the Android data layer carries a queued `planned_down` as it does the existing durable frames (plan 280); not testable
  here (no Wear OS watch), covered by owner check 3.
- A-3: a queued frame that reaches the Apple Watch while its app is not running is handled like the existing durable
  snapshots (the bridge's background `didReceiveUserInfo`). Owner check 1 proves it.
