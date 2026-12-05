/// Adopts the session the wrist is running into the phone's own session state.
///
/// The mirror (`live_session_mirror_state.dart`) reconciles what the wrist sends
/// into the phone's protocol projection; this bridge is the layer above it, and
/// turns that projection into rows and into `WorkoutState` (D-2). What the phone
/// ends up with is a real in-progress session: the regular session screen logs
/// into it, and its rows are the ones an imported session has. The ids, though,
/// are the protocol's (D-3) — the session is `sessionId`, an effort is its slot
/// — so the ladder the wrist is looking at and the ladder the phone is looking
/// at are one session by identity, and a second snapshot updates the same one.
///
/// One rule lives here rather than in the reconciler (D-10): the phone keeps the
/// session it is already running. The wrist's session is not adopted, and the
/// skip is reported through `onSkipped` — once per (held, offered) pair, as one
/// line in a debug log. Refusing is the rule working, so it is not a failure and
/// carries no stack.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/constants/block_types.dart';
import '../../core/constants/capability.dart';
import '../../core/constants/metric_ids.dart';
import '../../core/constants/modality_config.dart';
import '../../core/constants/workout_constants.dart';
import '../../core/services/diagnostics_log.dart';
import '../../core/services/watch_routine_blocks.dart';
import '../../core/services/watch_routine_matcher.dart';
import '../../core/services/watch_session_importer.dart';
import '../../core/sync_protocol/end_skew.dart';
import '../../core/sync_protocol/message_validator.dart';
import '../../core/sync_protocol/phone_entries.dart';
import '../../core/sync_protocol/wire_limits.dart';
import '../../core/sync_protocol/wire_timestamps.dart';
import '../../core/utils/entry_rows.dart';
import '../../core/utils/logged_entry_rows.dart';
import '../../core/utils/watch_reference_sync.dart';
import '../../data/models/models.dart';
import '../../data/repositories/workout_repository.dart';
import '../../watch/session/watch_records.dart'
    show WatchLifecycleState, WatchSessionStatus;
import '../workout/workout_state.dart';

/// What one converged snapshot did to the phone's session state.
enum WatchSessionAdoption {
  /// The phone now holds the wrist's session (D-2).
  adopted,

  /// The phone already held this session; nothing was written.
  alreadyHeld,

  /// The phone is running a different session and kept it (D-10).
  refusedConflict,

  /// The named session's row is already history — ended. Nothing was written
  /// and nothing was loaded back (G1): a session the phone has finished does
  /// not become live again because the wrist is still looking at it. The phone
  /// answers the snapshot with the session's end instead.
  alreadyEnded,

  /// There was no `WorkoutState` bound to adopt into.
  unbound,

  /// The snapshot is not of a session the wrist is running.
  notRunning,
}

/// Every kind a slot may declare — the protocol's `effortKind` values, which a
/// wrist record spells exactly as the data layer does.
const List<String> _declaredKinds = [
  BlockTypes.set,
  BlockTypes.timed,
  BlockTypes.round,
  BlockTypes.drill,
];

/// The kinds a wrist inbox row can claim a phone record for (D-133): every kind
/// the protocol carries an entry for. A row of any other kind — an
/// `effort_rating`, a `session_end` — is not an entry and claims nothing.
const List<String> _claimKinds = [
  WatchInboxEntry.kindSet,
  WatchInboxEntry.kindTimed,
  WatchInboxEntry.kindHold,
  WatchInboxEntry.kindRound,
];

/// The capabilities that decide a kind, most decisive first: the order the wrist
/// resolves a slot's kind by.
const List<String> _kindPrecedence = [
  ExerciseCapability.hold,
  ExerciseCapability.rounds,
  ExerciseCapability.reps,
  ExerciseCapability.sets,
  ExerciseCapability.load,
  ExerciseCapability.time,
  ExerciseCapability.distance,
];

/// The reps a planned row carries when the routine's template has no target for
/// that set — the phone's own add's default (`session_core_entry`).
const int _defaultPlannedReps = 10;

/// And the load, for the same row.
const double _defaultPlannedWeightKg = 0.0;

/// The routine a wrist ladder turned out to be (D-1/D-2): the phone's own
/// template, and the plan per slot id the ladder matched it through.
typedef _AdoptedRoutine = ({
  WorkoutTemplate template,
  Map<String, List<TemplateTarget>> targetsBySlot,
});

void _report(Object error, StackTrace stack) {
  debugPrint('Watch session adoption: $error');
  debugPrintStack(stackTrace: stack);
}

/// The default D-10 report: one line in the debug log. A skip is the rule
/// working — the phone kept the session it was already running — so it is not
/// an error and there is no stack to print.
void _reportSkipped(String heldSessionId, String offeredSessionId) {
  debugPrint(
    'Watch session sync: kept $heldSessionId, did not adopt '
    '$offeredSessionId (this phone already has a session in progress)',
  );
}

/// Turns the session a wrist is running into the phone's own session.
class WatchSessionAdoptionBridge {
  WatchSessionAdoptionBridge({
    required WorkoutRepository repository,
    DateTime Function()? clock,
    void Function(Object error, StackTrace stack)? onFailure,
    void Function(String heldSessionId, String offeredSessionId)? onSkipped,
    Future<void> Function(String plannedSessionId, String sessionId)?
        onPlanStarted,
    SyncProtocolValidator? validator,

    /// The phone's diagnostics log (plan 174, D-17401); null records nothing
    /// and changes no decision (D-17405).
    this.diagnostics,
  }) : _repository = repository,
       _clock = clock ?? DateTime.now,
       _onFailure = onFailure ?? _report,
       _onSkipped = onSkipped ?? _reportSkipped,
       _onPlanStarted = onPlanStarted,
       _validator = validator;

  final WorkoutRepository _repository;
  final DateTime Function() _clock;
  final void Function(Object error, StackTrace stack) _onFailure;

  /// The phone's diagnostics log; null records nothing (plan 174).
  final DiagnosticsLog? diagnostics;

  /// Where a refused adoption (D-10) is reported — the one observation of a
  /// skip the app has, so tests can see it without reading the debug log.
  final void Function(String heldSessionId, String offeredSessionId) _onSkipped;

  /// Where a plan the wrist just started is marked started, if the graph has
  /// one to mark it with (plan 129, D-8973). A phone built without one links
  /// nothing — the report still opens the session row — and the app's own
  /// `CalendarState.completePlannedSession` is what gets wired here. Defaulted
  /// to null alongside [WatchSessionAdoptionBridge]'s other hooks so a test
  /// graph never links by accident (D-8967).
  final Future<void> Function(
    String plannedSessionId,
    String sessionId,
  )? _onPlanStarted;

  /// The protocol's gate for an arriving frame, or null when this build carries
  /// no schemas — the same nullable the inbox, the mirror and the nutrition and
  /// water bridges hold (plan 129, D-8972).
  final SyncProtocolValidator? _validator;

  WorkoutState? _workoutState;

  /// Plans the wrist reported it started, by the session that started them
  /// (plan 130, D-13030). A plan is marked done when the wrist finishes that
  /// session, never at the start: a discarded workout leaves the plan planned,
  /// as on the phone. Memory only (D-13034): a restart forgets it and the plan
  /// stays planned.
  final Map<String, String> _plansAwaitingEnd = <String, String>{};

  /// The (held, offered) pair the last skip was reported for, or null while
  /// none has been. A wrist that has not converged repeats the snapshot it
  /// holds, so the same pair arrives frame after frame; the log says it once.
  String? _skippedHeldSessionId;
  String? _skippedOfferedSessionId;

  /// The revision this bridge last stated for the phone's ladder (D-11). The
  /// protocol's revision belongs to the session, and the phone's own versions
  /// are not persisted: they exist to be higher than what the wrist holds, and
  /// the wrist's own count arrives on every frame it sends.
  int _projectedRevision = 0;

  /// The ladder [_projectedRevision] was counted for. A projection of the same
  /// ladder states the same revision, so a peer that has converged stays quiet.
  String? _projectedLadder;

  /// Every slot id each held session has ever carried, by session (D-93): the
  /// union of the ladders of the snapshots the phone has applied for it and of
  /// the phone's own ladder at each [consider].
  ///
  /// A slot that leaves the phone's ladder stays in the set, so a stale wrist
  /// snapshot carrying it appends nothing back. An entry lives only while the
  /// phone holds the session; a session it has moved on from keeps none.
  final Map<String, Set<String>> _everSeen = {};

  /// The adoption decisions already noted, keyed `session detail`, so the
  /// notes carry a decision once and not once per snapshot (D-17404).
  final Set<String> _notedAdoptions = <String>{};

  /// Notes a kind from the plan's fixed vocabulary (D-17402); a null log, and
  /// a log that refuses the write, change no decision (D-17405).
  void _note(String kind, {String? session, String? detail}) {
    diagnostics?.note(kind, session: session, detail: detail);
  }

  /// Notes an adoption decision once per session and outcome: a wrist
  /// re-sending a snapshot it has not converged makes the same decision again,
  /// and the log holds the first one.
  void _noteAdoption(String sessionId, String detail) {
    if (!_notedAdoptions.add('$sessionId $detail')) return;
    _note('adoption_decision', session: sessionId, detail: detail);
  }

  /// Binds the state an adopted session is published into. Until this is called
  /// [consider] adopts nothing: a build with no session state has nowhere to put
  /// one.
  void bindWorkoutState(WorkoutState workoutState) {
    _workoutState = workoutState;
  }

  /// Whether [sessionId] is the session this phone is holding as its own —
  /// adopted off the wrist, still running or already finished.
  ///
  /// The same question the D-10 conflict guard asks, and the one the watch
  /// session inbox asks before importing anything for that session (G3).
  bool holdsSession(String sessionId) {
    final target = _workoutState;
    return target != null && target.currentSession?.id == sessionId;
  }

  /// Re-reads the efforts a merge wrote into the session this phone holds, so
  /// the regular session screen shows the merged rows at once (D-17).
  ///
  /// A session the phone does not hold is not refreshed: those efforts belong
  /// to a session that is not the phone's live one, or to none. Writes nothing
  /// and notifies nothing for such a session, and for a phone with no session
  /// state bound.
  Future<void> refreshHeldEfforts(
    String sessionId,
    Iterable<String> effortIds,
  ) async {
    final target = _workoutState;
    if (target == null || !holdsSession(sessionId)) return;
    await target.refreshEfforts(effortIds);
  }

  /// The phone's own session as a protocol state — the answer to a wrist
  /// snapshot (D-11). Composed from `WorkoutState` at the moment it is asked
  /// for, never cached: the answer is the ladder the regular session screen
  /// holds now, not a copy of what the mirror last reconciled.
  ///
  /// [incoming] is the wrist's frame when this answers a re-assertion, and null
  /// when the wrist asked with a `snapshot` request. It carries the two facts
  /// the phone's own state does not: where in the ladder the wrist now is, and
  /// the revision it holds.
  ///
  /// Null when this phone has no session of its own to speak from. That
  /// includes the wrist naming a session this phone is not in (D-10): the phone
  /// does not answer another session's snapshot with its own ladder, and the
  /// mirror's copy of that session is what answers instead.
  ///
  /// The answer carries the entries this phone logged **itself** (`entries`,
  /// D-31/D-33/D-34): the sets the regular session screen wrote into the slots
  /// of this session, so the wrist's logging screen shows them like its own.
  /// That is a repository read, so this composes asynchronously — and it is
  /// still composed per call, never cached (D-11).
  Future<Map<String, Object?>?> projectSession(
    Map<String, Object?>? incoming,
  ) async {
    final target = _workoutState;
    if (target == null) return null;

    final session = target.currentSession;
    if (session == null || !target.hasActiveSession) return null;
    if (incoming != null) {
      final named = _namedSession(incoming);
      if (named != null && named != session.id) return null;
    }

    final wristRows = await _wristRowsBySlot(session.id);

    final slots = <Map<String, Object?>>[];
    final entries = <Map<String, Object?>>[];
    for (final segment in target.segments) {
      for (final effort in target.getEffortsForSegment(segment.id)) {
        final slot = _slotFor(effort, target);
        if (slot == null) continue;
        slots.add(slot);
        // D-2: the plan the wrist dials each set in from is every set row the
        // exercise holds — the index is the set number, logged rows included —
        // and it is a read-only projection of the phone's own rows (I-1), so a
        // slot with none, or a non-`set` slot, carries the key not at all.
        // D-14901/D-14902: every other kind carries how many efforts the phone
        // plans — its own record count, read live at each answer — and only
        // when there is at least one, because the wire's minimum is 1 and a
        // slot with no plan carries the key not at all (D-14904).
        final wireKind = _wireKind(slot);
        if (wireKind == PhoneEntries.setKind) {
          final groups = EntryRows.setGroups(
            await _repository.getEffortObservations(effort.id),
          );
          if (groups.isNotEmpty) {
            final hasLoad = ((slot['capabilities'] as List?) ?? const [])
                .contains(ExerciseCapability.load);
            slot['plannedSets'] = [
              for (final group in groups)
                _plannedSetOf(group, exerciseHasLoad: hasLoad),
            ];
          }
        } else {
          final planned = switch (wireKind) {
            PhoneEntries.roundKind =>
              target.getRoundsForEffort(effort.id).length,
            PhoneEntries.timedKind ||
            PhoneEntries.holdKind =>
              target.getTimedInstancesForEffort(effort.id).length,
            _ => 0,
          };
          if (planned >= 1) slot['plannedEfforts'] = planned;
        }
        entries.addAll(await _entriesFor(effort, slot, wristRows));
      }
    }
    // A ladder with nothing the wrist can render is not a state to send: an
    // empty one would replace the ladder the wrist is working through. The
    // phone's session may still be running — a session that is only invalid
    // exercises is one this projection cannot speak for.
    if (slots.isEmpty) return null;

    _countRevision(incoming, session.id, slots);

    // The session's modality key, verbatim, only when it has one (plan 125d):
    // the wrist stamps it on the snapshot that first creates its row. Omitted —
    // never null, never empty — otherwise.
    final focus = session.modality;
    return <String, Object?>{
      'sessionId': session.id,
      'status': WatchSessionStatus.active,
      if (focus != null && focus.isNotEmpty) 'modality': focus,
      'revision': _projectedRevision,
      'currentExerciseIndex': _indexFor(incoming, slots.length),
      'exercises': slots,
      'entries': PhoneEntries.ordered(entries),
      'timers': const <String, Object?>{},
    };
  }

  /// One slot's own entries, in the protocol's order.
  ///
  /// The slot's kind decides which record it is read from (D-130): a `set` slot
  /// contributes its groups, a `timed`, `hold` or `round` slot the instances the
  /// regular session screen wrote for it. A kind the wire has no entry for
  /// contributes none, as it always has.
  ///
  /// [wristRows] is the session's live watch-inbox read (`_wristRowsBySlot`).
  /// A slot's rows claim the entries the wrist itself logged, matched per kind
  /// (D-133), so a wrist-logged `timed` entry claims the phone record the
  /// importer wrote for it and neither rides back (S-142).
  Future<List<Map<String, Object?>>> _entriesFor(
    SegmentEffort effort,
    Map<String, Object?> slot,
    Map<String, List<({int loggedAtMs, String entryId, String kind})>>
    wristRows,
  ) async {
    final exerciseId = slot['exerciseId']! as String;
    final rows = wristRows[effort.id] ?? const [];

    switch (_wireKind(slot)) {
      case PhoneEntries.setKind:
        final groups = EntryRows.setGroups(
          await _repository.getEffortObservations(effort.id),
        );
        return PhoneEntries.project(
          sessionExerciseId: effort.id,
          exerciseId: exerciseId,
          groups: groups,
          exerciseHasLoad: ((slot['capabilities'] as List?) ?? const [])
              .contains(ExerciseCapability.load),
          wristLoggedAtMs: _stampsOf(rows, PhoneEntries.setKind),
          loggedNumbers: EntryRows.loggedSetNumbersOf(
            groups,
            await _repository.getEntryRests(effort.id),
          ),
        );
      case PhoneEntries.timedKind:
        return PhoneEntries.projectTimed(
          sessionExerciseId: effort.id,
          exerciseId: exerciseId,
          instances: await _repository.getTimedInstances(effort.id),
          rows: await _repository.getEffortObservations(effort.id),
          wristLoggedAtMs: _stampsOf(rows, PhoneEntries.timedKind),
        );
      case PhoneEntries.holdKind:
        return PhoneEntries.projectHold(
          sessionExerciseId: effort.id,
          exerciseId: exerciseId,
          instances: await _repository.getTimedInstances(effort.id),
          rows: await _repository.getEffortObservations(effort.id),
          wristLoggedAtMs: _stampsOf(rows, PhoneEntries.holdKind),
        );
      case PhoneEntries.roundKind:
        return PhoneEntries.projectRound(
          sessionExerciseId: effort.id,
          exerciseId: exerciseId,
          instances: await _repository.getRoundInstances(effort.id),
          rows: await _repository.getEffortObservations(effort.id),
          wristLoggedAtMs: _stampsOf(rows, PhoneEntries.roundKind),
        );
      default:
        return const [];
    }
  }

  /// [rows] of [kind] alone (D-133): a wrist-logged entry claims the records of
  /// its own kind, so a `timed` row never claims a `round` record written in the
  /// same millisecond.
  ///
  /// One narrowing for the stamps the projection is handed and the rows
  /// [heldWristEntryIds] maps its claims back to, so the two cannot read
  /// different rows (F4).
  static List<({int loggedAtMs, String entryId, String kind})> _rowsOfKind(
    List<({int loggedAtMs, String entryId, String kind})> rows,
    String kind,
  ) => [
    for (final row in rows)
      if (row.kind == kind) row,
  ];

  /// [rows]' stamps for the entries of [kind] (D-133) — what `PhoneEntries`'s
  /// projections take as `wristLoggedAtMs`.
  static List<int> _stampsOf(
    List<({int loggedAtMs, String entryId, String kind})> rows,
    String kind,
  ) => [for (final row in _rowsOfKind(rows, kind)) row.loggedAtMs];

  /// The wire kind a slot's own entries carry (D-130) — the name the wrist's own
  /// logger gives the slot.
  ///
  /// A slot whose effort stores one of the wire's kinds keeps it, and a `drill`
  /// is a `hold` on the wire — the kind the wrist's own logger writes for it
  /// (`WatchLoggingState.metricPayload`). A slot storing a kind the wire has no
  /// entry for (`amrap`, `interval`, `note`) resolves by capability through
  /// `_effortKind`'s precedence, the order the wrist reads a slot that declares
  /// none; a kind with no projection contributes no entries.
  String _wireKind(Map<String, Object?> slot) {
    final kind = _effortKind(slot);
    return kind == BlockTypes.drill ? PhoneEntries.holdKind : kind;
  }

  /// The entry ids the wrist is expected to hold for [sessionId]: the ones its
  /// own inbox rows carry while their stamp still claims a phone record of their
  /// own kind (D-112, D-133).
  ///
  /// The ids the wrist logged and the phone still holds. A row whose record the
  /// user deleted on the phone claims nothing and stops being held, which is the
  /// deletion the phone has to announce (S-122, S-144): a `set` row claims its
  /// slot's set groups (`PhoneEntries.resolveClaims`), and a `timed`, `hold` or
  /// `round` row the instance the importer wrote for it
  /// (`PhoneEntries.resolveRecordClaims` over `getTimedInstances` /
  /// `getRoundInstances`' `createdAtMs`, the record lists the projection reads
  /// for the same kind). Both claims come back as the position of the **row**
  /// that did the claiming — `resolveClaims`/`resolveRecordClaims`' `stamps` —
  /// because the ledger names rows: a record's position in the phone's list is
  /// not a row's, and a phone-logged record can stand before the imported one
  /// (S-144).
  ///
  /// The rows are the ones the projection narrows to ([_rowsOfKind]) and the
  /// claim rule is the one `PhoneEntries`' projections apply, over the same
  /// stamps in the same order — so the ids the wrist holds and the entries the
  /// projection leaves out cannot disagree (F4).
  Future<Set<String>> heldWristEntryIds(String sessionId) async {
    final bySlot = await _wristRowsBySlot(sessionId);
    final held = <String>{};
    for (final slot in bySlot.keys) {
      for (final kind in _claimKinds) {
        final listed = _rowsOfKind(bySlot[slot]!, kind);
        if (listed.isEmpty) continue;

        final stamps = [for (final row in listed) row.loggedAtMs];
        final claimed = switch (kind) {
          PhoneEntries.setKind => PhoneEntries.resolveClaims(
            groups: EntryRows.setGroups(
              await _repository.getEffortObservations(slot),
            ),
            wristLoggedAtMs: stamps,
          ).stamps,
          PhoneEntries.roundKind => PhoneEntries.resolveRecordClaims(
            createdAtMs: [
              for (final instance in await _repository.getRoundInstances(slot))
                instance.createdAtMs,
            ],
            wristLoggedAtMs: stamps,
          ).stamps,
          // A `timed` and a `hold` row claim records of the same list: a hold is
          // the instance the wrist logged on an effort carrying the hold
          // capability, which the store keeps beside the timed ones (D-130).
          _ => PhoneEntries.resolveRecordClaims(
            createdAtMs: [
              for (final instance in await _repository.getTimedInstances(slot))
                instance.createdAtMs,
            ],
            wristLoggedAtMs: stamps,
          ).stamps,
        };
        for (final index in claimed) {
          held.add(listed[index].entryId);
        }
      }
    }
    return held;
  }

  /// The wrist's own inbox rows for [sessionId], by slot: each row's stamp,
  /// entry id and the wire kind it logged, ascending by stamp then entry id —
  /// the order `PhoneEntries` reads a slot's stamps in.
  ///
  /// A row claims its record whether or not the phone has marked it applied:
  /// the importer writes an entry's rows *before* it marks the inbox row
  /// applied, so an interrupted import leaves the session's rows on a staged
  /// row. Reading only applied rows would leave those entries unclaimed and send
  /// the wrist its own entry back under a phone id — a duplicate that never goes
  /// away, since staged rows are never deleted (the repository's contract).
  /// `originWatch` means the wrist wrote the row rather than this phone
  /// annotating one, so a phone-annotated row never claims its own entry.
  ///
  /// Every kind is listed, not only sets (D-133): a `timed`, `hold` or `round`
  /// row is what claims the record the importer wrote for it, and each reader
  /// narrows to the kinds it speaks for.
  ///
  /// One reader for both the projection's stamps and the ids the wrist holds, so
  /// the two cannot list different rows (F4).
  Future<Map<String, List<({int loggedAtMs, String entryId, String kind})>>>
  _wristRowsBySlot(String sessionId) async {
    final bySlot =
        <String, List<({int loggedAtMs, String entryId, String kind})>>{};
    final rows = await _repository.getWatchInboxEntriesForSession(sessionId);
    for (final row in rows) {
      if (row.origin != WatchInboxEntry.originWatch) continue;

      final payload = row.payload;
      final slot = payload['sessionExerciseId'];
      final loggedAtMs = _loggedAtMs(payload['loggedAt']);
      if (slot is! String || slot.isEmpty || loggedAtMs == null) continue;
      (bySlot[slot] ??= []).add((
        loggedAtMs: loggedAtMs,
        entryId: row.entryId,
        kind: row.kind,
      ));
    }
    for (final listed in bySlot.values) {
      listed.sort((a, b) {
        final byStamp = a.loggedAtMs.compareTo(b.loggedAtMs);
        if (byStamp != 0) return byStamp;
        return a.entryId.compareTo(b.entryId);
      });
    }
    return bySlot;
  }

  /// A wire instant in epoch ms, or null when the payload carries none.
  ///
  /// The importer reads `loggedAt` the same way, which is why the value is the
  /// shared identity of an imported entry: it is the `createdAtMs` the importer
  /// stamps on every row it writes for that entry.
  static int? _loggedAtMs(Object? value) => value is String
      ? DateTime.tryParse(value)?.toUtc().millisecondsSinceEpoch
      : null;

  /// One slot, as the protocol's `sessionExercise`.
  ///
  /// Null when the effort's exercise is not known here, or carries no
  /// capability: the schema refuses a slot with an empty capability list, and a
  /// wrist could not render one. The effort's row id IS the slot id (D-3), which
  /// is what lets a projection and the wrist's own ladder be the same session.
  Map<String, Object?>? _slotFor(SegmentEffort effort, WorkoutState target) {
    final exerciseId = effort.exerciseId;
    final exercise = target.getExercise(exerciseId);
    final capabilities = exercise?.capabilities ?? const <String>[];
    if (exerciseId == null || capabilities.isEmpty) return null;

    // D-1409: the length of the period the wrist counts down is the one the
    // phone's own round control counts from — the effort's last round, or the
    // exercise's own default when it holds no round yet. The app-wide 180 s
    // fallback is deliberately not sent: a number the user never chose is not
    // one the wrist may show as theirs.
    final rounds = effort.effortKind == BlockTypes.round
        ? target.getRoundsForEffort(effort.id)
        : const <RoundInstance>[];
    final secs = rounds.isNotEmpty
        ? rounds.last.plannedDurationSecs
        : exercise?.defaultRoundDurationSecs;

    return <String, Object?>{
      'sessionExerciseId': effort.id,
      'exerciseId': exerciseId,
      'name': exercise?.name ?? exerciseId,
      if (_declaredKinds.contains(effort.effortKind))
        'effortKind': effort.effortKind,
      'capabilities': [...capabilities],
      'healthActivity': ?WatchReferenceSync.healthActivityOf(
        disciplineId: exercise?.disciplineId,
        exerciseId: exerciseId,
      ),
      if (effort.effortKind == BlockTypes.round && secs != null && secs >= 1)
        'roundDurationSecs': secs,
    };
  }

  /// Where the wrist is in the phone's ladder. A request reports no position, so
  /// it is the ladder's opening slot; a position the phone's shorter ladder no
  /// longer reaches is the last one it has.
  int _indexFor(Map<String, Object?>? incoming, int length) {
    final reported = incoming == null
        ? null
        : _asObject(incoming['payload'])['currentExerciseIndex'];
    if (reported is! int || reported < 0) return 0;
    return reported.clamp(0, length - 1);
  }

  /// States a revision for the ladder [slots] describe, so a ladder that has not
  /// changed keeps the revision already stated and a changed one is newer than
  /// anything the wrist holds.
  void _countRevision(
    Map<String, Object?>? incoming,
    String sessionId,
    List<Map<String, Object?>> slots,
  ) {
    final reported = incoming == null
        ? null
        : _asObject(incoming['payload'])['revision'];
    if (reported is int && reported > _projectedRevision) {
      _projectedRevision = reported;
    }

    final ladder = _ladderOf(sessionId, slots);
    if (ladder == _projectedLadder) return;
    _projectedLadder = ladder;
    _projectedRevision += 1;
  }

  /// One set row as the wire's planned set (D-2, I-1).
  ///
  /// The set's number is the item's position in `plannedSets`, so the map holds
  /// only the values the wrist dials in, read exactly as `PhoneEntries._entry`
  /// reads them: a set the phone has not dialled yet (reps 0) carries no `reps`
  /// (the wire's minimum is 1), and a load of 0 — an exercise with no load —
  /// carries no `loadKg`, as an entry's does (D-60). A load below the wire's
  /// floor is omitted for the same reason an entry omits it: a value the wire
  /// cannot carry is left out rather than clamped, and a rejected planned set
  /// would reject the whole snapshot (D-58).
  static Map<String, Object?> _plannedSetOf(
    SetRows group, {
    required bool exerciseHasLoad,
  }) {
    final set = group.entry;
    final reps = (set['reps'] as int?) ?? 0;
    // Without `load` the planned load is the extra-weight row (52c D-4).
    final weightKg =
        ((exerciseHasLoad ? set['weight'] : set['extra-weight']) as double?) ??
        0.0;
    return <String, Object?>{
      if (reps >= 1) 'reps': reps,
      if (weightKg != 0 && weightKg >= WireLimits.minLoadKg)
        'loadKg': weightKg,
    };
  }

  /// The identity of a ladder as the wrist can see it: the facts a change to
  /// would make the wrist's copy stale.
  ///
  /// The length of a period is one of them (D-1410): the wrist renders it, so a
  /// length-only edit is a changed ladder and must state a newer revision. The
  /// planned values are another (D-3): the wrist starts each set from them, so an
  /// edit to one is a changed ladder too (A5).
  static String _ladderOf(
    String sessionId,
    List<Map<String, Object?>> slots,
  ) => [
    sessionId,
    for (final slot in slots)
      '${slot['sessionExerciseId']}:${slot['exerciseId']}:${slot['name']}:'
          '${(slot['capabilities']! as List).join(',')}:'
          '${slot['effortKind'] ?? ''}:'
          '${slot['roundDurationSecs'] ?? ''}'
          ':${jsonEncode(slot['plannedSets'] ?? const <Object?>[])}'
          ':${slot['plannedEfforts'] ?? ''}',
  ].join('|');

  /// The session a wrist frame names, or null when it names none.
  static String? _namedSession(Map<String, Object?> envelope) {
    final topLevel = envelope['sessionId'];
    if (topLevel is String) return topLevel;
    return envelope['payload'] is Map
        ? (envelope['payload']! as Map)['sessionId'] as String?
        : null;
  }

  /// A frame's payload, or an empty map when it carries none — a request frame
  /// has no payload at all, and a projection is composed for both kinds.
  static Map<String, Object?> _asObject(Object? value) =>
      value is Map ? value.cast<String, Object?>() : const <String, Object?>{};

  /// The instant [value] names on the wire, in milliseconds, or null when it
  /// names none a phone can read.
  static int? _instantMs(Object? value) {
    if (value is! String) return null;
    try {
      return parseUtcIso(value).millisecondsSinceEpoch;
    } on FormatException {
      return null;
    }
  }

  /// Reports a refused adoption (D-10) once per (held, offered) pair.
  ///
  /// The pair is what the rule acted on, so a repeat of the same pair — the
  /// wrist re-sending a snapshot it has not converged — is the same decision
  /// again and says nothing new.
  void _reportSkipOnce(String heldSessionId, String offeredSessionId) {
    if (heldSessionId == _skippedHeldSessionId &&
        offeredSessionId == _skippedOfferedSessionId) {
      return;
    }
    _skippedHeldSessionId = heldSessionId;
    _skippedOfferedSessionId = offeredSessionId;
    _onSkipped(heldSessionId, offeredSessionId);
  }

  /// Adopts the converged snapshot the mirror holds, if it should be adopted.
  ///
  /// [converged] is `LiveSessionMirrorState.state` — the reconciler's own output
  /// for the session the wrist is running.
  ///
  /// The wrist's own modality, when it names a known one, wins over the
  /// routine's Focus (plan 203).
  Future<WatchSessionAdoption> consider(
    Map<String, Object?> converged, {
    String? wristModality,
  }) async {
    final target = _workoutState;
    if (target == null) return WatchSessionAdoption.unbound;

    final sessionId = converged['sessionId'];
    if (sessionId is! String || sessionId.isEmpty) {
      return WatchSessionAdoption.notRunning;
    }

    // D-2 adopts the session the wrist is *running*. A snapshot of one it has
    // ended is history, and history is the importer's business (`session_end`).
    if (converged['status'] != WatchSessionStatus.active) {
      return WatchSessionAdoption.notRunning;
    }

    // G1: a row that is already history is not adopted back into the phone's
    // live state. The phone ended this session — its own finish, or an earlier
    // import — and the wrist has not heard yet; loading it again would put a
    // finished session on the phone, and a second finish on it would land
    // nowhere. Nothing is written, nothing is loaded, and the router answers
    // the snapshot with the session's end so the wrist catches up.
    final existing = await _repository.getSession(sessionId);
    if (existing != null && existing.endedAtMs != null) {
      _noteAdoption(sessionId, 'skipped reason=already_history');
      return WatchSessionAdoption.alreadyEnded;
    }

    final held = target.currentSession;
    if (held != null && held.id == sessionId) {
      // D-92: this phone holds the session, so the snapshot is not a fresh
      // adoption — but a slot the wrist added since the adoption is one the
      // phone's ladder grows by, add-only (D-92/D-93). Nothing else about the
      // snapshot is acted on: no deletion, no reorder, no rename, and no move
      // of the position or the status.
      final additions = _reconcile(sessionId, converged);
      if (additions.isNotEmpty) {
        await target.appendSessionSlots(additions, sessionId: sessionId);
      }
      return WatchSessionAdoption.alreadyHeld;
    }

    // D-93: the ever-seen set belongs to a session the phone holds. Once it
    // holds another one, nothing of the old session's set is worth keeping —
    // the phone is not reconciling snapshots for it any more.
    _everSeen.removeWhere((seenSessionId, _) => seenSessionId != held?.id);

    // D-10: only work logged in the session the phone holds makes the wrist's
    // one a conflict. An empty session is nothing to protect — the same way the
    // phone's own "not yet active" session (`hasActiveSession`) is nothing to
    // protect.
    if (held != null && target.hasActiveSession) {
      _reportSkipOnce(held.id, sessionId);
      _noteAdoption(sessionId, 'skipped reason=held_session held=${held.id}');
      return WatchSessionAdoption.refusedConflict;
    }

    // A row that is already there is an earlier adoption of this same session:
    // adopt it again by loading it. Once the phone holds the session it is the
    // structure authority for it (D-2), so a snapshot never rewrites its rows.
    // One exception (D-8978): a row a `session_started` report opened holds
    // its segment and no effort — it is a *placeholder*, opened to receive the
    // wrist's first snapshot. The radio can land that snapshot behind the
    // durable report, so the first snapshot, not a second one, must write the
    // ladder into it exactly as a fresh adoption writes one. A row that holds
    // any effort (a row an adoption wrote, or one trained on the phone) is not
    // a placeholder and is untouched.
    final placeholder = existing != null &&
        _slots(converged).isNotEmpty &&
        await _isEffortless(sessionId);
    try {
      if (existing == null) {
        await _adopt(sessionId, converged, wristModality: wristModality);
      } else if (placeholder) {
        // Read before anything is written, the way `_adopt` does (D-1, I-2).
        final routine = await _routineFor(_slots(converged));
        final atMs = _clock().millisecondsSinceEpoch;
        final segments = await _repository.getSessionSegments(sessionId);
        final segmentId = segments.isNotEmpty
            ? segments.first.id
            : WatchSessionImporter.segmentIdFor(sessionId);
        if (segments.isEmpty) {
          // A report whose row opened without its segment gets one now, the
          // way `_adopt` opens its row's segment.
          await _repository.createSegment(
            LoggedEntryRows.defaultSegment(
              id: segmentId,
              sessionId: sessionId,
              atMs: atMs,
            ),
          );
        }
        await _writeLadder(sessionId, converged, atMs, routine,
            segmentId: segmentId);
      }
      await target.loadHistoricalSession(sessionId);
      if (existing == null || placeholder) {
        // A fresh adoption — or a placeholder the first snapshot just filled
        // (D-8978): a slot starts with its first entry, as an exercise the
        // phone adds itself does. A reload of a session the phone already
        // wrote is left as the user last had it.
        final atMs = _clock().millisecondsSinceEpoch;
        for (final segment in target.segments) {
          for (final effort in target.getEffortsForSegment(segment.id)) {
            await target.seedFirstEntry(effort.id, atMs: atMs);
          }
        }
      }
    } catch (error, stack) {
      // Adoption is the one thing here that can fail for a reason that is not
      // the rule working — a row that cannot be written. That is a failure, and
      // it goes to the graph's hook; a refused adoption (D-10) is not, and goes
      // to `onSkipped`. The error still reaches whoever asked for the adoption.
      _onFailure(error, stack);
      rethrow;
    }
    // S-17401: the decision names the start the session row itself holds, so
    // the log and the row agree without a second clock read.
    final startMs =
        target.currentSession?.startedAtMs ?? _clock().millisecondsSinceEpoch;
    _noteAdoption(
      sessionId,
      'adopted status=active start=${_isoUtc(startMs)}',
    );
    return WatchSessionAdoption.adopted;
  }

  /// Whether [sessionId]'s row holds no effort in any segment — the shape of
  /// the row a `session_started` report opens before its first snapshot
  /// brings the ladder (D-8977, D-8978). A row with no segment at all counts:
  /// nothing of it is written yet.
  Future<bool> _isEffortless(String sessionId) async {
    for (final segment in await _repository.getSessionSegments(sessionId)) {
      if ((await _repository.getSegmentEfforts(segment.id)).isNotEmpty) {
        return false;
      }
    }
    return true;
  }

  /// Routes a wrist `session_lifecycle` to the phone's own session (D-5).
  ///
  /// The wrist is the authority on when *its* session is over, so its end
  /// reaches the phone's copy through the ordinary finish: `completed` ends the
  /// session, `abandoned` discards it. Only the session the phone is holding is
  /// the wrist's to end — a lifecycle naming any other session, or none,
  /// changes nothing here, which is what keeps a stale or crossed message from
  /// closing a session the wrist never ran.
  ///
  /// A session this phone already finished is left alone: its end is the phone's
  /// own, and finishing it twice is not a second end (G1).
  ///
  /// Independently of the routing, a wrist-origin `completed` also marks the
  /// plan the session was reported for (plan 130, D-13031).
  Future<void> onLifecycle(Map<String, Object?> envelope) async {
    await _routeLifecycleToHeld(envelope);
    await _linkPlanAtEnd(envelope);
  }

  Future<void> _routeLifecycleToHeld(Map<String, Object?> envelope) async {
    final target = _workoutState;
    if (target == null) return;

    final sessionId = _namedSession(envelope);
    if (sessionId == null || sessionId.isEmpty) return;

    final held = target.currentSession;
    if (held == null || held.id != sessionId) return;
    final state = _asObject(envelope['payload'])['state'];
    if (held.endedAtMs != null) {
      // D-14604 (O-5): a finished workout is not ended twice — the first
      // ending keeps its status — but its end time is the latest instant either
      // side has, so a later `completed` moves the end (and re-settles the
      // estimate). A discard adds no training time, so `abandoned` moves
      // nothing, and a session this phone ended itself keeps its own end (G1).
      //
      // D-14630: the earlier end instant decides between a discard and a
      // finish, so a wrist discard stamped before the end the phone holds is
      // not a second end at all — it is the ending that was always the truth,
      // and the finished row goes. An equal instant is D-14601's tie-break,
      // which `completed` wins. D-15403: two clocks stamping one workout's end
      // land a second or two apart, so only an end earlier by MORE than
      // `kEndSkewToleranceMs` is that earlier ending — within it the discard is
      // the same instant as the finish, and the tie-break keeps the finish.
      if (state == WatchLifecycleState.completed) {
        final atMs = _instantMs(_asObject(envelope['payload'])['at']);
        if (atMs != null) {
          final boundedMs = _boundedEnd(atMs, session: sessionId);
          await target.catchUpEndedSession(boundedMs);
          // A catch-up only moves an end that is later than the one the phone
          // holds; when it does not, no end was applied and nothing is noted.
          if (boundedMs > held.endedAtMs!) {
            _note(
              'end_applied',
              session: sessionId,
              detail: 'who=catchup instant=${_isoUtc(boundedMs)} status=completed',
            );
          }
        }
      } else if (state == WatchLifecycleState.abandoned) {
        final atMs = _instantMs(_asObject(envelope['payload'])['at']);
        // Plan 164 (D-16403): the bound is not applied here. This branch writes
        // no end — it only compares a discard instant with the one the phone
        // holds, and D-14630's earlier-end rule must read both stamps as the
        // wrist sent them.
        if (atMs != null &&
            endsBeforeHeldMsByMoreThanSkew(atMs, held.endedAtMs!)) {
          await target.discardCurrentSession();
          _note(
            'discard_applied',
            session: sessionId,
            detail: 'who=finished',
          );
        }
      }
      return;
    }

    switch (state) {
      case WatchLifecycleState.completed:
        await _catchUpSessionRow(sessionId);
        // D-15402: the wrist's own end instant, not the arrival one. A workout
        // finished on the wrist while the phone was away would otherwise be
        // stored ending when it synced, inflating its duration and its Health
        // span. No `at` in the frame keeps the phone's clock, as before.
        final atMs = _instantMs(_asObject(envelope['payload'])['at']);
        // The watch saved its own workout for this session: the phone's end
        // must not write a second one (plan 89c1 D-1).
        final boundedMs = atMs == null
            ? null
            : _boundedEnd(atMs, session: sessionId);
        await target.endSession(
          writeToHealth: false,
          atMs: boundedMs,
        );
        _note(
          'end_applied',
          session: sessionId,
          detail: 'who=end_session '
              'instant=${boundedMs == null ? 'none' : _isoUtc(boundedMs)} '
              'status=completed',
        );
      case WatchLifecycleState.abandoned:
        await target.discardCurrentSession();
        _note(
          'discard_applied',
          session: sessionId,
          detail: 'who=held',
        );
    }
  }

  /// Marks the plan a wrist session was reported for, when that session ends
  /// (plan 130, D-13031..D-13033). Independent of whether the phone holds the
  /// session: the phone may have ended it first, or never held it. `completed`
  /// links the remembered plan if it still exists and is unstarted and the
  /// session row still exists; `abandoned` only forgets it.
  Future<void> _linkPlanAtEnd(Map<String, Object?> envelope) async {
    try {
      if (envelope['origin'] != 'watch') return;
      final sessionId = _namedSession(envelope);
      if (sessionId == null || sessionId.isEmpty) return;
      final state = _asObject(envelope['payload'])['state'];
      if (state == WatchLifecycleState.abandoned) {
        _plansAwaitingEnd.remove(sessionId);
        return;
      }
      if (state != WatchLifecycleState.completed) return;
      final plannedSessionId = _plansAwaitingEnd.remove(sessionId);
      if (plannedSessionId == null) return;
      if (await _repository.getSession(sessionId) == null) return;
      final plan = await _plannedSession(plannedSessionId);
      if (plan == null || plan.isCompleted || plan.linkedSessionId != null) {
        return;
      }
      await _onPlanStarted?.call(plannedSessionId, sessionId);
    } catch (error, stack) {
      _onFailure(error, stack);
    }
  }

  /// Routes a wrist `session_started` report to the phone's own storage
  /// (plan 129, D-8966/D-8972/D-8977).
  ///
  /// The wrist reports a start the moment it happens — long before its first
  /// snapshot can carry the ladder — so what the phone does here is opens the
  /// session row (when it is not held yet) the way the snapshot path writes
  /// it, and remembers the plan the wrist started for that session. The plan
  /// is linked at the wrist's `completed` lifecycle, never at the start:
  /// a discarded workout leaves the plan planned (plan 130, D-13030).
  ///
  /// Nothing structural is written with the row: no effort of the routine's,
  /// no planned row under the `set` efforts. The wrist is already running the
  /// ladder, and its first snapshot brings it — a structure the phone wrote
  /// here too would reach the session twice (D-8977).
  ///
  /// Idempotent by gate (D-8972): a report whose plan is unknown, completed or
  /// already linked writes nothing at all, so a redelivered report answers
  /// itself and the remembered plan is unchanged. A session the phone
  /// already holds (an adoption got there first) is written nothing either:
  /// only the remembering of a report with a startable plan still goes through.
  ///
  /// A report that starts no plan is still a report: the free session it names
  /// opens its row and links nothing.
  ///
  /// Nothing here throws to the caller: the report is one frame among many,
  /// and a row it cannot write goes to the graph's failure hook like any
  /// adoption's.
  Future<void> onSessionStarted(Map<String, Object?> envelope) async {
    try {
      if (envelope['type'] != 'session_started') return;
      // Judged before anything is written (D-8972), the way the inbox, the
      // mirror and the water bridge judge theirs: a report this build cannot
      // read opens no row and links no plan.
      final decision = SyncProtocolValidator.evaluateOrAccept(
        _validator,
        envelope,
      );
      if (!decision.accepted) return;
      // A start the wrist may report back about itself, and only itself: the
      // origin is what keeps this phone's own frames (or a build's test
      // doubles) from linking a plan of their own.
      if (envelope['origin'] != 'watch') return;
      final sessionId = _namedSession(envelope);
      if (sessionId == null || sessionId.isEmpty) return;

      final payload = _asObject(envelope['payload']);
      final routineTemplateId =
          payload['routineTemplateId'] is String ? payload['routineTemplateId'] as String : null;
      final plannedSessionId =
          payload['plannedSessionId'] is String ? payload['plannedSessionId'] as String : null;

      if (plannedSessionId != null) {
        final plan = await _plannedSession(plannedSessionId);
        if (plan == null || plan.isCompleted || plan.linkedSessionId != null) {
          return;
        }
      }

      // The snapshot path owns adoption, so the row is written only when there
      // is none to point the plan at: a row already there is the same session
      // the phone adopted, and a second one would be two rows for one run.
      if (await _repository.getSession(sessionId) == null) {
        await _startSessionRow(
          sessionId: sessionId,
          routineTemplateId: routineTemplateId,
          // D-16703: the report's own instant is the wrist's start; it is the
          // truth the row is born with, whatever the phone's clock reads.
          startedAtMs: _instantMs(payload['at']),
        );
      }

      if (plannedSessionId == null) return;
      _plansAwaitingEnd[sessionId] = plannedSessionId;
    } catch (error, stack) {
      _onFailure(error, stack);
    }
  }

  /// The planned session of [id], or null when the store holds none.
  Future<PlannedSession?> _plannedSession(String id) async {
    for (final plan in await _repository.getPlannedSessions()) {
      if (plan.id == id) return plan;
    }
    return null;
  }

  /// Writes the session row a wrist report opens: the session and its one
  /// segment, under the protocol's ids (D-3), with no effort and no planned
  /// row — the wrist's ladder arrives with the first snapshot (D-8977).
  ///
  /// [startedAtMs] is the report's own `at` when it reads (D-16703); the row
  /// and its segment are otherwise stamped with the phone's clock, which stays
  /// the arrival stamp for `createdAtMs`/`updatedAtMs`.
  Future<void> _startSessionRow({
    required String sessionId,
    required String? routineTemplateId,
    required int? startedAtMs,
  }) async {
    final atMs = _clock().millisecondsSinceEpoch;
    final startMs = startedAtMs ?? atMs;
    final template = await _templateOf(routineTemplateId);
    await _repository.createSession(
      TrainingSession(
        id: sessionId,
        ownerUserId: LoggedEntryRows.ownerUserId,
        // The report's own instant is the workout's start (D-16703): the zip
        // began when the wrist started it, not when the phone heard of it. A
        // report whose `at` cannot be read falls back to the arrival instant.
        startedAtMs: startMs,
        createdAtMs: atMs,
        updatedAtMs: atMs,
        // A routine run opens as the routine it is, exactly as the snapshot
        // path opens one: the Routines tile reads it, and a free start stays
        // free.
        title: template?.name,
        intent: template == null ? null : 'routine',
        routineTemplateId: routineTemplateId,
        // Plan 122 D-12201(c): the routine's Focus opens as a snapshot here
        // exactly as the snapshot path stamps it on its own row.
        modality: template?.focusModality,
      ),
    );

    await _repository.createSegment(
      LoggedEntryRows.defaultSegment(
        id: WatchSessionImporter.segmentIdFor(sessionId),
        sessionId: sessionId,
        atMs: atMs,
      ),
    );
    _note(
      'session_row_created',
      session: sessionId,
      detail: 'path=started start=${_isoUtc(startMs)} end=none',
    );
  }

  /// The phone's template [routineTemplateId] names, or null — read from the
  /// current templates, never cached, so a routine edited while the wrist was
  /// starting opens with what it says now (I-2).
  Future<WorkoutTemplate?> _templateOf(String? routineTemplateId) async {
    if (routineTemplateId == null) return null;
    for (final template in await _repository.getTemplates()) {
      if (template.id == routineTemplateId) return template;
    }
    return null;
  }

  /// Brings the phone's own copy of [sessionId] up to the row before its finish
  /// writes that copy back (D-8).
  ///
  /// A wrist rating is applied to the session's row by the inbox, and the row
  /// is where a rating lands first; the phone's copy of the session is what the
  /// ordinary finish writes back, so a copy read before the rating arrived would
  /// take its end over it and drop the rating. Only the rating is carried over:
  /// it is the one field the wrist alone knows about a session this phone owns.
  Future<void> _catchUpSessionRow(String sessionId) async {
    final rating = (await _repository.getSession(sessionId))?.sessionFeeling;
    if (rating == null ||
        rating == _workoutState?.currentSession?.sessionFeeling) {
      return;
    }
    await _workoutState!.updateSessionFeeling(sessionId, rating);
  }

  /// The key itself when the phone can render it (a [ModalityConfig] exists for
  /// it), else null: a newer wrist cannot plant a modality this app does not know.
  static String? _knownModality(String? key) {
    if (key == null || key.isEmpty) return null;
    return ModalityConfig.forModality(key) == null ? null : key;
  }

  /// Writes the adopted session: its row and its one segment, under the
  /// protocol's ids (D-3); the ladder itself goes through [_writeLadder].
  Future<void> _adopt(
    String sessionId,
    Map<String, Object?> converged, {
    String? wristModality,
  }) async {
    final atMs = _clock().millisecondsSinceEpoch;
    final slots = _slots(converged);
    // D-1: the wrist's slot ids are the phone's own template effort ids, so the
    // ladder itself says which routine it is a run of — read before anything is
    // written, and read from the phone's current templates (I-2).
    final routine = await _routineFor(slots);
    await _repository.createSession(
      TrainingSession(
        id: sessionId,
        ownerUserId: LoggedEntryRows.ownerUserId,
        // A snapshot carries no start time, so the session starts when the phone
        // adopts it. That is also the stamp its rows carry, which keeps the
        // session's timeline readable without inventing a wrist timestamp.
        startedAtMs: atMs,
        createdAtMs: atMs,
        updatedAtMs: atMs,
        // D-2: a routine run opens as the routine it is, exactly as the phone's
        // own routine start opens one — so the Routines tile and the routine's
        // history read it, and a free session stays free.
        title: routine?.template.name,
        intent: routine == null ? null : 'routine',
        routineTemplateId: routine?.template.id,
        // Plan 122 D-12201(c): like a phone-started routine, the adopted
        // session carries the routine's Focus as a snapshot (null when no
        // routine matched or the routine has no Focus).
        // Plan 203 D-20302: the wrist's own key wins, as the importer's
        // end.modality does (S-12516).
        modality:
            _knownModality(wristModality) ?? routine?.template.focusModality,
      ),
    );

    final segment = LoggedEntryRows.defaultSegment(
      id: WatchSessionImporter.segmentIdFor(sessionId),
      sessionId: sessionId,
      atMs: atMs,
    );
    await _repository.createSegment(segment);

    await _writeLadder(sessionId, converged, atMs, routine,
        segmentId: segment.id);
    _note(
      'session_row_created',
      session: sessionId,
      detail: 'path=snapshot start=${_isoUtc(atMs)} end=none',
    );
  }

  /// Writes the ladder [converged] carries into [sessionId]'s row under
  /// [segmentId]: one effort per slot, the routine's planned rows beneath a
  /// `set` effort (D-3, D-6), and the slot ids into the ever-seen set (D-93).
  ///
  /// The part of an adoption a placeholder row needs too: a fresh adoption
  /// writes it after its own row and segment, and `consider` writes it into a
  /// report-opened row that its first snapshot reaches before the adoption
  /// path did (D-8978).
  Future<void> _writeLadder(
    String sessionId,
    Map<String, Object?> converged,
    int atMs,
    _AdoptedRoutine? routine, {
    required String segmentId,
  }) async {
    var orderIndex = 0;
    for (final slot in _slots(converged)) {
      await _repository.createEffort(
        _effort(slot, segmentId: segmentId, orderIndex: orderIndex, atMs: atMs),
      );
      // D-3: the routine's planned efforts start with its own plan, so the
      // wrist's first set fills a planned row instead of joining the exercise
      // (D-6). The gate is the same kind the effort itself logs as (I-5), and
      // D-14906 widens it from sets to every kind the slot declares: a hold,
      // a timed effort and a round hold their plan as their own records.
      final slotId = slot['sessionExerciseId'] as String;
      final kind = _effortKind(slot);
      if (routine != null && _declaredKinds.contains(kind)) {
        final exerciseId = slot['exerciseId'];
        await _createPlannedRows(
          slotId: slotId,
          exerciseId: exerciseId is String ? exerciseId : null,
          kind: kind,
          targets: routine.targetsBySlot[slotId] ?? const [],
          atMs: atMs,
        );
      }
      orderIndex += 1;
    }

    // Plan 346: a routine run opens with the routine's blocks, as the phone's
    // own routine start does. The slot id is the effort id here.
    if (routine != null) {
      await WatchRoutineBlocks(_repository).apply(
        sessionId: sessionId,
        templateId: routine.template.id,
        atMs: atMs,
        efforts: [
          for (final slot in _slots(converged))
            WatchSlotEffort(
              effortId: slot['sessionExerciseId'] as String,
              slotId: slot['sessionExerciseId'] as String,
            ),
        ],
      );
    }

    // The ladder the snapshot carries is one the phone now takes as its own, so
    // every slot in it counts as seen (D-93).
    _everSeen[sessionId] = _slotIds(converged);
  }

  /// The phone's own routine a wrist ladder is a run of, or null (D-1).
  ///
  /// A slot id is `sx-` and a template effort id, so a ladder whose every slot
  /// names an effort of one template is that template's run — the link the
  /// protocol never carries, read off the ladder itself. The first template
  /// `getTemplates` lists that covers every slot wins.
  ///
  /// Null for a ladder that is not a run of any routine: an empty one, a slot
  /// id without the prefix or without an effort id after it, an effort id no
  /// template holds, or a template that holds some but not all of them. Those
  /// adopt exactly as they always have (A5, I-3).
  ///
  /// The plan comes from the phone's CURRENT templates, read here and never
  /// cached, so a routine edited while the wrist was running adopts with what
  /// it says now (I-2). Targets are keyed by the ladder's own slot id, which is
  /// what the planned rows are written against.
  Future<_AdoptedRoutine?> _routineFor(
    List<Map<String, Object?>> slots,
  ) async {
    final slotIds = <String>[];
    for (final slot in slots) {
      final slotId = slot['sessionExerciseId'];
      if (slotId is! String) return null;
      slotIds.add(slotId);
    }
    final template = await WatchRoutineMatcher(_repository)
        .templateFor(slotIds);
    if (template == null) return null;

    final targetsBySlot = <String, List<TemplateTarget>>{};
    for (final slot in slots) {
      final slotId = slot['sessionExerciseId'] as String;
      targetsBySlot[slotId] = await _repository.getTemplateTargets(
        WatchRoutineMatcher.effortIdOf(slotId)!,
      );
    }
    return (template: template, targetsBySlot: targetsBySlot);
  }

  /// Writes the routine's planned rows into the effort just created (D-3).
  ///
  /// The rows are the ones the phone's own routine start writes, from the same
  /// builder and with the same defaults (I-6): one per planned set, the
  /// template's reps and load, the phone's own defaults for a set the template
  /// has no target for, and the extra-weight row an exercise without `load` —
  /// or one the library no longer holds — carries. [atMs] is the adoption's own
  /// stamp, so a planned row reads as one the phone wrote just now.
  ///
  /// D-14906: a non-`set` effort holds its plan as one record per planned index
  /// — a [TimedInstance] for a hold or a timed effort, a [RoundInstance] for a
  /// round — carrying the template's per-index `duration` (or `round-duration`)
  /// where it has one and the phone's own default where it does not.
  Future<void> _createPlannedRows({
    required String slotId,
    required String? exerciseId,
    required String kind,
    required List<TemplateTarget> targets,
    required int atMs,
  }) async {
    final exercise = exerciseId == null
        ? null
        : await _repository.getExerciseById(exerciseId);
    final plansCount = _plannedSetCount(targets);

    if (kind != BlockTypes.set) {
      for (var index = 0; index < plansCount; index++) {
        if (kind == BlockTypes.round) {
          final plannedSecs =
              _plannedValue(targets, MetricIds.roundDuration, index)?.toInt() ??
              exercise?.defaultRoundDurationSecs ??
              WorkoutConstants.defaultRoundDurationSecs;
          await _repository.createRoundInstance(
            RoundInstance(
              id: 'round-$slotId-$index-$atMs',
              effortId: slotId,
              roundIndex: index,
              plannedDurationSecs: plannedSecs,
              actualDurationSecs: 0,
              startedAtMs: 0,
              finishedAtMs: null,
              completed: false,
              state: RoundState.notStarted,
              pausedAtMs: null,
              totalPausedDurationMs: 0,
              createdAtMs: atMs,
              updatedAtMs: atMs,
            ),
          );
          continue;
        }
        await _repository.createTimedInstance(
          TimedInstance(
            id: 'timed-$slotId-$index-$atMs',
            effortId: slotId,
            entryIndex: index,
            targetDurationSecs:
                _plannedValue(targets, MetricIds.duration, index)?.toInt() ?? 0,
            actualDurationSecs: 0,
            startedAtMs: 0,
            finishedAtMs: null,
            state: TimedState.notStarted,
            pausedAtMs: null,
            totalPausedDurationMs: 0,
            createdAtMs: atMs,
            updatedAtMs: atMs,
          ),
        );
      }
      return;
    }

    final exerciseHasLoad =
        exercise?.capabilities.contains(ExerciseCapability.load) ?? false;

    for (var entryIndex = 0; entryIndex < plansCount; entryIndex++) {
      final reps = _plannedValue(targets, MetricIds.reps, entryIndex);
      final weightKg = _plannedValue(targets, MetricIds.weight, entryIndex);
      for (final row in LoggedEntryRows.setObservations(
        effortId: slotId,
        entryIndex: entryIndex,
        reps: reps?.toInt() ?? _defaultPlannedReps,
        weightKg: weightKg?.toDouble() ?? _defaultPlannedWeightKg,
        exerciseHasLoad: exerciseHasLoad,
        atMs: atMs,
      )) {
        await _repository.createObservation(row);
      }
    }
  }

  /// The value one planned set carries for [metricId], or null when the
  /// template has no target for it there.
  ///
  /// The value itself is the phone's own (`populateSessionFromManifest`): the
  /// integer target first, then the minimum, then the maximum. Which target
  /// that value comes from is picked store-independently, so a row never
  /// depends on the order `getTemplateTargets` lists the targets in: a target
  /// whose `setIndex` is null means the first set, the same null-as-0 the set
  /// count uses, so among the targets that match the row an explicit
  /// `setIndex == entryIndex` is the more specific and beats a null-index one,
  /// and between two targets of equal specificity the lowest `id` wins. Only
  /// the winner's own value is read: a winner carrying no integer, minimum or
  /// maximum means null, and never falls through to another target.
  static num? _plannedValue(
    List<TemplateTarget> targets,
    String metricId,
    int entryIndex,
  ) {
    TemplateTarget? winner;
    for (final target in targets) {
      if (target.metricId != metricId) continue;
      if ((target.setIndex ?? 0) != entryIndex) continue;

      final current = winner;
      if (current == null) {
        winner = target;
        continue;
      }

      final moreSpecific = target.setIndex != null && current.setIndex == null;
      final lessSpecific = target.setIndex == null && current.setIndex != null;
      if (moreSpecific ||
          (!lessSpecific && target.id.compareTo(current.id) < 0)) {
        winner = target;
      }
    }

    final value = winner;
    if (value == null) return null;
    return value.targetInt ?? value.targetMin ?? value.targetMax;
  }

  /// How many sets the template plans: the highest set index it holds a target
  /// for, plus one — and one set when it holds no targets at all.
  static int _plannedSetCount(List<TemplateTarget> targets) {
    if (targets.isEmpty) return 1;

    var highestSetIndex = 0;
    for (final target in targets) {
      final index = target.setIndex ?? 0;
      if (index > highestSetIndex) highestSetIndex = index;
    }
    return highestSetIndex + 1;
  }

  /// The efforts [converged] adds to the session [sessionId] the phone holds,
  /// in the snapshot's order — the append D-92 asks for, and nothing else.
  ///
  /// Add-only: nothing is removed, reordered or renamed, the position and the
  /// status are not moved, and no timer is cleared — the phone's own rest and
  /// timed timers keep running while its ladder grows. An empty result means
  /// nothing is written and nothing is notified, which is what makes a
  /// redelivery, a converged projection and a stale ladder reintroducing a slot
  /// the phone already saw all silent.
  ///
  /// A slot is new when its id is not in the phone's ladder and no ladder the
  /// phone has taken for this session carried it (D-93): the ladder of every
  /// snapshot it has already applied, plus its own at each of these checks. That
  /// second half is what keeps the phone's own additions from reading as the
  /// wrist's, and what keeps a slot the phone added and then removed from being
  /// appended back by a snapshot older than the removal.
  ///
  /// Each addition takes the next index after the phone's own last one, so the
  /// snapshot's positions are not the phone's: an added slot the wrist placed
  /// mid-ladder is still appended last, and every existing order stays where it
  /// is. Among themselves the additions keep the snapshot's order.
  List<SegmentEffort> _reconcile(
    String sessionId,
    Map<String, Object?> converged,
  ) {
    final target = _workoutState;
    if (target == null) return const [];

    final seen = _everSeen.putIfAbsent(sessionId, () => <String>{});
    final held = <String>{};
    var nextOrderIndex = 0;
    for (final segment in target.segments) {
      for (final effort in target.getEffortsForSegment(segment.id)) {
        held.add(effort.id);
        if (effort.orderIndex >= nextOrderIndex) {
          nextOrderIndex = effort.orderIndex + 1;
        }
      }
    }
    seen.addAll(held);

    final atMs = _clock().millisecondsSinceEpoch;
    final segmentId = WatchSessionImporter.segmentIdFor(sessionId);
    final additions = <SegmentEffort>[];
    final slots = _slots(converged);
    for (final slot in slots) {
      final slotId = slot['sessionExerciseId'];
      if (slotId is! String || slotId.isEmpty) continue;
      if (held.contains(slotId) || !seen.add(slotId)) continue;
      additions.add(
        _effort(
          slot,
          segmentId: segmentId,
          orderIndex: nextOrderIndex,
          atMs: atMs,
        ),
      );
      nextOrderIndex += 1;
    }

    return additions;
  }

  /// The non-empty slot ids of [converged].
  Set<String> _slotIds(Map<String, Object?> converged) {
    final ids = <String>{};
    for (final slot in _slots(converged)) {
      final slotId = slot['sessionExerciseId'];
      if (slotId is String && slotId.isNotEmpty) ids.add(slotId);
    }
    return ids;
  }

  /// The converged ladder's slots, in order. The reconciler copies each slot
  /// verbatim, so `sessionExerciseId` and `capabilities` arrive intact.
  List<Map<String, Object?>> _slots(Map<String, Object?> converged) => [
    for (final slot in converged['exercises'] as List? ?? const [])
      if (slot is Map) slot.cast<String, Object?>(),
  ];

  /// One slot's effort. Its id is the slot's (D-3); the slot is the only thing
  /// that knows which exercise and which kind it carries.
  SegmentEffort _effort(
    Map<String, Object?> slot, {
    required String segmentId,
    required int orderIndex,
    required int atMs,
  }) {
    final exerciseId = slot['exerciseId'];
    return SegmentEffort(
      id: slot['sessionExerciseId'] as String,
      segmentId: segmentId,
      orderIndex: orderIndex,
      topLevelOrderIndex: orderIndex,
      effortKind: _effortKind(slot),
      exerciseId: exerciseId is String ? exerciseId : null,
      createdAtMs: atMs,
      updatedAtMs: atMs,
    );
  }

  /// The kind a slot's effort logs as (D-7).
  ///
  /// A slot declares one when the routine that produced it did; otherwise it is
  /// the first capability it carries that decides. That order is the wrist's
  /// (`watch_logging_state.dart`), repeated here rather than imported: this is
  /// the phone reading a wire slot, and that file is the wrist surface's own
  /// state. A wrist snapshot carries no modality, so a slot nothing decides logs sets
  /// — the same default a hand-made free session gets.
  String _effortKind(Map<String, Object?> slot) {
    final declared = slot['effortKind'];
    if (declared is String && _declaredKinds.contains(declared)) {
      return declared;
    }

    final capabilities = <String>{
      for (final capability in slot['capabilities'] as List? ?? const [])
        if (capability is String) capability,
    };
    for (final capability in _kindPrecedence) {
      if (capabilities.contains(capability)) {
        return ModalityConfig.effortKindFromMetric(capability);
      }
    }
    return ModalityConfig.forModality(null)?.effortKind ?? BlockTypes.set;
  }

  /// D-16401: an end the wrist claims, bounded by this phone's clock at
  /// decision time plus [kFutureEndClampMs] — the latest instant a frame may
  /// end the phone's workout at.
  ///
  /// Clamp-and-keep: the frame is applied in full either way, and only the end
  /// instant moves, so a wrong watch clock or a corrupt frame can no longer
  /// stretch the phone's workout, its duration and its Health span into the
  /// future. No lower bound: a past end is a late sync, and the earliest end
  /// rule (D-14630, D-15403) keeps deciding between two ends.
  int _boundedEnd(int atMs, {String? session}) {
    final boundedMs = clampFutureEndMs(
      atMs,
      _clock().millisecondsSinceEpoch,
    );
    if (boundedMs != atMs) {
      _reportClampedEnd(atMs, boundedMs);
      _note(
        'end_clamped',
        session: session,
        detail:
            'from=${_isoUtc(atMs)} to=${_isoUtc(boundedMs)} who=lifecycle',
      );
    }
    return boundedMs;
  }

  /// D-16407: the clamp's one debug line, naming what the frame claimed, what
  /// the phone applied instead, and the bound it applied.
  static void _reportClampedEnd(int claimedMs, int boundedMs) {
    debugPrint(
      'Watch session sync: bounded an end claimed at '
      '${_isoUtc(claimedMs)} to ${_isoUtc(boundedMs)} (no later than this '
      'phone\'s clock plus ${kFutureEndClamp.inMinutes} minutes)',
    );
  }

  static String _isoUtc(int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();
}
