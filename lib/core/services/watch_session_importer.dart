/// Turns a wrist session the phone has staged into ordinary phone history.
///
/// Plan: `docs/plans/2026-09-25-02-stats-pr2-watch-capture-plan.md`
/// (Stats PR 2), D-110, D-132 – D-138, D-140.
///
/// Everything the phone learns about a wrist session is staged first, in the
/// watch session inbox (`WatchInboxEntry`, put-if-absent by `entryId`). This
/// service reads only those staged rows and the repository — never a message —
/// so what history holds is a function of what was staged, not of the order it
/// arrived in or of how often it was delivered.
///
/// One pass over a session consumes every row staged for it and not yet
/// applied: each is materialised, used (a rating, a correction, a deletion),
/// or deliberately discarded, and then stamped applied. An applied row is a
/// tombstone: it is never materialised again, which is what keeps history the
/// user deleted deleted (D-136).
///
/// Values the importer writes come from the wrist's own data (its timestamps,
/// its summaries) or from the staging stamps of the phone's own annotations —
/// never from the phone's clock at import time — so the same staged rows
/// reach the same rows in any arrival order (S-262).
library;

import 'dart:math' as math;

import 'diagnostics_log.dart';
import 'watch_routine_blocks.dart';
import 'watch_routine_matcher.dart';
import '../constants/block_types.dart';
import '../constants/metric_ids.dart';
import '../sync_protocol/end_skew.dart';
import '../sync_protocol/phone_entries.dart';
import '../sync_protocol/wire_limits.dart';
import '../utils/entry_rows.dart';
import '../utils/logged_entry_rows.dart';
import '../../data/models/models.dart';
import '../../data/repositories/workout_repository.dart';

/// What one pass over a session did.
class WatchSessionImport {
  const WatchSessionImport({
    this.appliedEntryIds = const [],
    this.changedEffortIds = const [],
    this.historyChanged = false,
    this.appliedRating,
    this.sensorSummaryAttached = false,
    this.routeAttached = false,
    this.heartRateAttached = false,
    this.endMovedFromMs,
  });

  /// The wrist entries this pass applied — materialised or discarded. What the
  /// phone's receipt names.
  final List<String> appliedEntryIds;

  /// The efforts a merge wrote rows into, so the phone's live session state can
  /// refresh exactly those and leave the rest of the session — its running
  /// timers included — alone (D-17). Empty for an import, which writes history
  /// rather than the session the phone is running.
  final List<String> changedEffortIds;

  /// Whether any history row was created, changed or removed.
  final bool historyChanged;

  /// The rating this pass wrote, when it wrote one (D-1, D-138).
  final int? appliedRating;

  /// Whether this pass stored the wrist's session-scope heart-rate summary
  /// (plan 71, D-5), or the end's measured active energy (plan 134c,
  /// D-13463): a screen showing the session can re-read it.
  final bool sensorSummaryAttached;

  /// Whether this pass stored the route the wrist's end carried (plan 328,
  /// D-32806). Deliberately not part of [sensorSummaryAttached]: a route alone
  /// must not trigger the energy hook. Plan 326c hangs the Health rewrite on it.
  final bool routeAttached;

  /// Whether this pass stored the heart-rate series the wrist's end carried
  /// (plan 349, D-34906). Deliberately not part of [sensorSummaryAttached]: a
  /// series alone must not trigger the energy hook. Plan 333c hangs the Health
  /// write on it.
  final bool heartRateAttached;

  /// The end this pass moved out to a later instant (D-14604), or null when
  /// the end stayed where it was. The caller rewrites whatever hangs on the
  /// window — the Health workout (plan 146c D-14634) — from it.
  final int? endMovedFromMs;
}

/// A wrist session's rows, applied to history.
class WatchSessionImporter {
  WatchSessionImporter({
    required WorkoutRepository repository,
    DateTime Function()? clock,
    this.diagnostics,
  }) : _repository = repository,
       _clock = clock ?? _utcNow;

  static DateTime _utcNow() => DateTime.now().toUtc();

  final WorkoutRepository _repository;
  final DateTime Function() _clock;

  /// The phone's diagnostics log (plan 174, D-17401); null records nothing and
  /// changes no decision (D-17405).
  final DiagnosticsLog? diagnostics;

  /// The receiver's clock at decision time, as the plan-164 bound reads it.
  int _nowMs() => _clock().toUtc().millisecondsSinceEpoch;

  static const String _completed = 'completed';

  // ---------------------------------------------------------------------------
  // Deterministic ids: every row an import creates derives from wrist ids, so a
  // second pass finds the row the first one made.
  // ---------------------------------------------------------------------------

  /// The imported session's one segment.
  static String segmentIdFor(String sessionId) => 'segment-$sessionId';

  /// The effort for one slot, exercise and (phone) effort kind — the key
  /// D-134 gives an effort. It ends with the kind, so the entry index the
  /// phone parses out of an observation id is never taken from it.
  static String effortIdFor(
    String sessionId,
    String sessionExerciseId,
    String exerciseId,
    String effortKind,
  ) => 'effort-$sessionId-$sessionExerciseId-$exerciseId-$effortKind';

  /// The `TimedInstance` of a timed or hold entry.
  static String timedInstanceIdFor(String sessionId, String entryId) =>
      'timed-$sessionId-$entryId';

  /// The `RoundInstance` of a round entry.
  static String roundInstanceIdFor(String sessionId, String entryId) =>
      'round-$sessionId-$entryId';

  /// The phone's effort kind for a wire kind: a hold is the phone's `drill`.
  static String effortKindFor(String wireKind) => switch (wireKind) {
    WatchInboxEntry.kindTimed => BlockTypes.timed,
    WatchInboxEntry.kindRound => BlockTypes.round,
    WatchInboxEntry.kindHold => BlockTypes.drill,
    _ => BlockTypes.set,
  };

  static const Set<String> _effortKinds = {
    WatchInboxEntry.kindSet,
    WatchInboxEntry.kindTimed,
    WatchInboxEntry.kindRound,
    WatchInboxEntry.kindHold,
  };

  // ---------------------------------------------------------------------------
  // The pass
  // ---------------------------------------------------------------------------

  /// Applies every staged, unapplied row of [watchSessionId].
  ///
  /// Nothing happens before the session's `session_end` is staged: until then
  /// the rows wait. After it, the session is imported (completed, with at
  /// least one effort entry the phone did not delete), or its rows are
  /// consumed without history (abandoned, empty, or deleted by the user), or
  /// an imported session is topped up with what arrived since.
  ///
  /// [phoneOwnsSession] merges into a session the phone already holds as its
  /// own — one the mirror adopted off the wrist (D-2), whether that session is
  /// running or already ended (D-13). [_mergeHeld] turns the wrist's effort
  /// rows into rows of the efforts that session already has, and needs no end
  /// to do it: a wrist set arrives before its end, and must not wait for one.
  Future<WatchSessionImport> apply(
    String watchSessionId, {
    bool phoneOwnsSession = false,
  }) async {
    final rows = await _repository.getWatchInboxEntriesForSession(
      watchSessionId,
    );
    if (phoneOwnsSession) return _mergeHeld(watchSessionId, rows);

    final endRow = _first(
      rows,
      (row) =>
          row.origin == WatchInboxEntry.originWatch &&
          row.kind == WatchInboxEntry.kindSessionEnd,
    );
    if (endRow == null) return const WatchSessionImport();

    final unapplied = [
      for (final row in rows)
        if (row.appliedAtMs == null) row,
    ];
    if (unapplied.isEmpty) return const WatchSessionImport();

    final end = _End.parse(endRow, nowMs: _nowMs());
    if (end != null && end.followed) {
      return _applyFollowedEnd(watchSessionId, endRow, end);
    }
    if (end == null || end.status != _completed) {
      // An abandoned session is consumed and acknowledged without history
      // (D-133). An end the phone cannot read can never import, and a row
      // nothing can use is not one the wrist should re-send for ever.
      return _consume(unapplied);
    }

    final corrections = [
      for (final row in rows)
        if (row.kind == WatchInboxEntry.kindPhoneCorrection) row,
    ];
    final deletions = [
      for (final row in rows)
        if (row.kind == WatchInboxEntry.kindPhoneDeletion) row,
    ];
    final deleted = {for (final row in deletions) ?_entryIdOf(row)};
    final deletedEarlier = {
      for (final row in deletions)
        if (row.appliedAtMs != null) ?_entryIdOf(row),
    };

    final entries = [
      for (final row in rows)
        if (row.origin == WatchInboxEntry.originWatch &&
            _effortKinds.contains(row.kind) &&
            !PhoneEntries.isPhoneEntryId(row.entryId))
          ?_Entry.parse(row, corrections),
    ];
    // What earlier passes turned into rows, and what history should hold now.
    final materialised = [
      for (final entry in entries)
        if (entry.row.appliedAtMs != null &&
            !deletedEarlier.contains(entry.entryId))
          entry,
    ];
    final live = [
      for (final entry in entries)
        if (!deleted.contains(entry.entryId)) entry,
    ];

    final existing = await _repository.getSession(watchSessionId);
    if (existing == null) {
      // An applied end with rows behind it means history held this session
      // and the user deleted it: it stays deleted (D-136). With nothing the
      // phone did not delete, the session is empty (D-133) — until a late
      // entry arrives, which imports it then (the same history as if that
      // entry had arrived first).
      final deletedByUser =
          endRow.appliedAtMs != null && materialised.isNotEmpty;
      if (deletedByUser || live.isEmpty) return _consume(unapplied);
    }

    final pass = _Pass(
      repository: _repository,
      sessionId: watchSessionId,
      end: end,
      nowMs: _nowMs(),
      diagnostics: diagnostics,
    );
    await pass.run(
      existing: existing,
      rows: rows,
      unapplied: unapplied,
      corrections: corrections,
      materialised: materialised,
      live: live,
    );
    await _markApplied(unapplied);
    return WatchSessionImport(
      appliedEntryIds: _wristIds(unapplied),
      historyChanged: pass.changed,
      appliedRating: pass.ratingWritten,
      sensorSummaryAttached: pass.summaryWritten,
      routeAttached: pass.routeWritten,
      heartRateAttached: pass.heartRateWritten,
      endMovedFromMs: pass.endMovedFromMs,
    );
  }

  /// The end of a session the phone started and the wrist only followed (plan
  /// 71, D-4): it carries the wrist's heart rate and nothing the phone lacks,
  /// so it is never turned into history. A completed end for a session still
  /// in history stores the summary; an abandoned end, an end for a session the
  /// user deleted, and an end already applied store nothing. Only the end row
  /// is marked applied: the wrist's effort rows are not this method's to merge.
  Future<WatchSessionImport> _applyFollowedEnd(
    String watchSessionId,
    WatchInboxEntry endRow,
    _End end,
  ) async {
    if (endRow.appliedAtMs != null) return const WatchSessionImport();
    final pass = _Pass(
      repository: _repository,
      sessionId: watchSessionId,
      end: end,
      nowMs: _nowMs(),
      diagnostics: diagnostics,
    );
    if (end.status == _completed &&
        await _repository.getSession(watchSessionId) != null) {
      await pass._attachSessionSummary();
    }
    await _markApplied([endRow]);
    return WatchSessionImport(
      appliedEntryIds: _wristIds([endRow]),
      historyChanged: pass.changed,
      sensorSummaryAttached: pass.summaryWritten,
      routeAttached: pass.routeWritten,
      heartRateAttached: pass.heartRateWritten,
    );
  }

  /// One pass over a session the phone already holds as its own (D-13).
  ///
  /// The wrist's effort rows are not news: the session's efforts already exist,
  /// under the protocol's ids (D-3), so each row becomes a row of the effort
  /// whose own id is the row's slot (D-14) — placed after what that effort
  /// already holds, in logged order, once (D-15), through the primitives an
  /// import places with. A merge never invents structure: a row for a slot the
  /// session does not have, and a row the phone deleted, are dropped and
  /// acknowledged (D-14, D-136); no session, segment or effort is created, and
  /// the phone's own rows are the user's — nothing already in an effort moves
  /// (D-15). Every row the pass looks at is marked applied and named in the
  /// receipt, so the wrist may forget it (D-18).
  Future<WatchSessionImport> _mergeHeld(
    String sessionId,
    List<WatchInboxEntry> rows,
  ) async {
    final unapplied = [
      for (final row in rows)
        if (row.appliedAtMs == null) row,
    ];
    if (unapplied.isEmpty) return const WatchSessionImport();

    final existing = await _repository.getSession(sessionId);
    // A session whose row is gone was deleted by the user: it stays deleted
    // (D-136), and the rows that name it are consumed, not re-created (D-14).
    if (existing == null) return _consume(unapplied);

    final corrections = [
      for (final row in rows)
        if (row.kind == WatchInboxEntry.kindPhoneCorrection) row,
    ];
    final deletions = [
      for (final row in rows)
        if (row.kind == WatchInboxEntry.kindPhoneDeletion) row,
    ];
    final deleted = {for (final row in deletions) ?_entryIdOf(row)};
    final deletedEarlier = {
      for (final row in deletions)
        if (row.appliedAtMs != null) ?_entryIdOf(row),
    };

    final endRow = _first(
      rows,
      (row) =>
          row.origin == WatchInboxEntry.originWatch &&
          row.kind == WatchInboxEntry.kindSessionEnd,
    );
    final end = endRow == null
        ? null
        : _End.parse(endRow, nowMs: _nowMs());

    final pass = _Pass(
      repository: _repository,
      sessionId: sessionId,
      end: end,
      nowMs: _nowMs(),
      diagnostics: diagnostics,
    );
    // What only the wrist knows about this session is applied exactly as an
    // import applies it (D-19): the phone's own rating wins and the wrist's
    // applies only while the session has none (D-138), and the wrist's summary
    // attaches when its end is news — whichever way that end reads, an
    // abandoned one included. An end the phone cannot read names no window and
    // no average, so it attaches nothing. The session's own end is never
    // touched (G2/D-5): the phone's end stands, the wrist's is the wrist's own
    // truth.
    // D-16701/D-16702: a row the phone opened when it first heard of the
    // workout carries the arrival as its start — the wrist's own start is the
    // truth, and the floor the lifecycle left behind drops.
    final corrected = end == null
        ? null
        : await _carryWristStart(_repository, existing, end);
    if (corrected != null) {
      _noteStartCorrected(
        diagnostics,
        sessionId,
        from: existing.startedAtMs,
        to: corrected.startedAtMs,
        path: 'merge',
      );
    }
    final held = corrected ?? existing;
    await pass._topUpRating(held, unapplied);
    if (end != null && end.row.appliedAtMs == null) {
      await pass._attachSessionSummary();
    }

    // The efforts the session already has, by their own ids (D-14).
    final efforts = <String, SegmentEffort>{};
    for (final segment in await _repository.getSessionSegments(sessionId)) {
      for (final effort in await _repository.getSegmentEfforts(segment.id)) {
        efforts[effort.id] = effort;
      }
    }

    final entries = [
      for (final row in rows)
        if (row.origin == WatchInboxEntry.originWatch &&
            _effortKinds.contains(row.kind) &&
            !PhoneEntries.isPhoneEntryId(row.entryId))
          ?_Entry.parse(row, corrections),
    ];
    // What earlier passes merged, and what the effort should hold now.
    final before = [
      for (final entry in entries)
        if (entry.row.appliedAtMs != null &&
            !deletedEarlier.contains(entry.entryId))
          entry,
    ];
    final live = [
      for (final entry in entries)
        if (!deleted.contains(entry.entryId)) entry,
    ];

    final freshCorrections = <String, Set<String>>{};
    for (final row in unapplied) {
      if (row.kind != WatchInboxEntry.kindPhoneCorrection) continue;
      final entryId = _entryIdOf(row);
      final values = row.payload['correction'];
      if (entryId == null || values is! Map) continue;
      (freshCorrections[entryId] ??= {}).addAll(values.keys.cast<String>());
    }

    List<_Entry> ofSlot(List<_Entry> list, String slot) => [
      for (final entry in list)
        if (entry.key.sessionExerciseId == slot) entry,
    ]..sort(_Entry.compare);

    final changedEffortIds = <String>[];
    final slots = {
      for (final entry in before) entry.key.sessionExerciseId,
      for (final entry in live) entry.key.sessionExerciseId,
    };
    for (final slot in slots) {
      final effort = efforts[slot];
      // The session does not have this effort: the rows are acknowledged and
      // dropped — a merge never creates an effort (D-14).
      if (effort == null) continue;
      final key = _Key(slot, effort.exerciseId ?? '', effort.effortKind);
      final rows = ofSlot(live, slot);
      final effortRows = await _EffortRows.read(
        _repository,
        sessionId: sessionId,
        effortId: slot,
        before: ofSlot(before, slot),
        now: rows,
      );
      final wasChanged = pass.writes;
      await pass._placeAroundUserRows(
        key,
        slot,
        ofSlot(before, slot),
        rows,
        freshCorrections,
        effortRows,
        fillPlanned: true,
        fillPlannedSets: existing.endedAtMs == null,
      );
      if (pass.writes != wasChanged) changedEffortIds.add(slot);
    }

    // A rest for a slot the session holds is written beside the entry it
    // follows; the phone's own rest at that spot wins (D-216).
    for (final effortId in await pass._applyRests(unapplied, efforts)) {
      if (!changedEffortIds.contains(effortId)) changedEffortIds.add(effortId);
    }

    await _markApplied(unapplied);
    return WatchSessionImport(
      appliedEntryIds: _wristIds(unapplied),
      changedEffortIds: changedEffortIds,
      historyChanged: pass.changed,
      appliedRating: pass.ratingWritten,
      sensorSummaryAttached: pass.summaryWritten,
      routeAttached: pass.routeWritten,
      heartRateAttached: pass.heartRateWritten,
    );
  }

  /// D-16701/D-16702: a row the phone opened when it first heard of the
  /// workout carries the arrival as its start; the wrist's own start is the
  /// truth. A `!followed` end whose start is EARLIER than the row's moves the
  /// row's start down to it — never later — and a row whose end equals the
  /// start it had before the correction is the D-153 floor of a wrist `at`, so
  /// its end drops to the wrist's end. The corrected row is written and
  /// returned; null means nothing moved.
  static Future<TrainingSession?> _carryWristStart(
    WorkoutRepository repository,
    TrainingSession existing,
    _End end,
  ) async {
    final startMs = end.startedAtMs;
    if (end.followed || startMs >= existing.startedAtMs) {
      return null;
    }
    final floored =
        existing.endedAtMs != null &&
        existing.endedAtMs == existing.startedAtMs;
    final corrected = TrainingSession.fromMap({
      ...existing.toMap(),
      'started_at_ms': startMs,
      if (floored) 'ended_at_ms': end.endedAtMs,
    });
    await repository.updateSession(corrected);
    return corrected;
  }

  Future<WatchSessionImport> _consume(List<WatchInboxEntry> unapplied) async {
    await _markApplied(unapplied);
    return WatchSessionImport(appliedEntryIds: _wristIds(unapplied));
  }

  Future<void> _markApplied(List<WatchInboxEntry> rows) =>
      _repository.markWatchInboxEntriesApplied([
        for (final row in rows) row.entryId,
      ], _clock().toUtc().millisecondsSinceEpoch);

  static List<String> _wristIds(List<WatchInboxEntry> rows) => [
    for (final row in rows)
      if (row.origin == WatchInboxEntry.originWatch) row.entryId,
  ];

  static String? _entryIdOf(WatchInboxEntry annotation) {
    final entryId = annotation.payload['entryId'];
    return entryId is String && entryId.isNotEmpty ? entryId : null;
  }

  static WatchInboxEntry? _first(
    Iterable<WatchInboxEntry> rows,
    bool Function(WatchInboxEntry) test,
  ) {
    for (final row in rows) {
      if (test(row)) return row;
    }
    return null;
  }
}

// -----------------------------------------------------------------------------
// One pass: what it writes
// -----------------------------------------------------------------------------

class _Pass {
  _Pass({
    required WorkoutRepository repository,
    required this.sessionId,
    required this.nowMs,
    this.end,
    this.diagnostics,
  }) : _repository = repository;

  final WorkoutRepository _repository;
  final String sessionId;

  /// The receiver's clock when this pass was prepared — the bound every end it
  /// applies reads (plan 164, D-16401).
  final int nowMs;

  /// The wrist's end, when the pass has one. A merge runs without it (D-13)
  /// and never reaches the code that reads it.
  final _End? end;

  /// The phone's diagnostics log (plan 174, D-17402); null records nothing.
  final DiagnosticsLog? diagnostics;

  /// The rows this pass has written, changed or removed — counted rather than
  /// flagged, because a merge has to name the efforts it wrote into (D-17) and
  /// the flag alone cannot say whether *this* effort was one of them.
  int writes = 0;

  /// The rating this pass wrote, when it wrote one (D-1).
  int? ratingWritten;

  /// Whether this pass stored a session-scope summary (plan 71, D-5).
  bool summaryWritten = false;

  /// Whether this pass stored the end's route (plan 328, D-32806).
  bool routeWritten = false;

  /// Whether this pass stored the end's heart-rate series (plan 349, D-34906).
  bool heartRateWritten = false;

  /// The end this pass moved out to a later instant, when it moved one
  /// (D-14604); the caller reads it to rewrite the window's other reader.
  int? endMovedFromMs;

  /// Whether the pass created, changed or removed any history row.
  bool get changed => writes > 0;

  /// Records a write; `changed = true` is the pass's only way to say it wrote.
  set changed(bool wrote) {
    if (wrote) writes++;
  }

  /// Where this pass placed each entry, by the entry's wire id: the effort it
  /// went into, the index its rows carry, and its POSITION in that effort — a
  /// set row's number is never renumbered, so a hole the phone's own delete left
  /// in them makes the two differ. A rest is written beside the entry it
  /// follows, keyed on that position + 1 (D-1, D-2), so the placement has to
  /// stay readable after the entry loops have run.
  final Map<String, ({String effortId, int index, int position})> _placed = {};

  Future<void> run({
    required TrainingSession? existing,
    required List<WatchInboxEntry> rows,
    required List<WatchInboxEntry> unapplied,
    required List<WatchInboxEntry> corrections,
    required List<_Entry> materialised,
    required List<_Entry> live,
  }) async {
    WorkoutTemplate? createdFrom;
    if (existing == null) {
      createdFrom = await _createSession(
        rows,
        slotIds: {
          for (final entry in materialised) entry.key.sessionExerciseId,
          for (final entry in live) entry.key.sessionExerciseId,
        },
      );
    } else {
      // D-16705: the same correction on the import path, for a row the phone
      // no longer holds.
      final corrected = await WatchSessionImporter._carryWristStart(
        _repository,
        existing,
        end!,
      );
      if (corrected != null) {
        _noteStartCorrected(
          diagnostics,
          sessionId,
          from: existing.startedAtMs,
          to: corrected.startedAtMs,
          path: 'import',
        );
      }
      final held = corrected ?? existing;
      await _topUpRating(held, unapplied);
      await _catchUpEnd(held, live);
      if (end!.row.appliedAtMs == null) await _attachSessionSummary();
    }

    final segmentId = await _segmentId();
    final efforts = {
      for (final effort in await _repository.getSegmentEfforts(segmentId))
        effort.id: effort,
    };
    final before = _byKey(materialised);
    final now = _byKey(live);

    // Efforts rank by their first entry, then its entryId (D-134).
    final ranked = now.keys.toList()
      ..sort((a, b) => _Entry.compare(now[a]!.first, now[b]!.first));
    // The fields each entry's corrections staged since the last pass name:
    // only those are applied to rows already in history, so an edit the user
    // made to another field on the phone stays (D-137).
    final freshCorrections = <String, Set<String>>{};
    for (final row in unapplied) {
      if (row.kind != WatchInboxEntry.kindPhoneCorrection) continue;
      final entryId = WatchSessionImporter._entryIdOf(row);
      final values = row.payload['correction'];
      if (entryId == null || values is! Map) continue;
      (freshCorrections[entryId] ??= {}).addAll(values.keys.cast<String>());
    }

    for (var rank = 0; rank < ranked.length; rank++) {
      final key = ranked[rank];
      final effortId = key.effortId(sessionId);
      final prior = efforts[effortId];
      final earlier = before[key] ?? const <_Entry>[];
      // The user removed this effort from history: it is never re-created.
      if (prior == null && earlier.isNotEmpty) continue;
      await _placeEffort(key, effortId, segmentId, prior, rank, now[key]!);
      await _placeEntries(key, effortId, earlier, now[key]!, freshCorrections);
    }

    // D-34604: the pass that created the session gives it the routine's blocks.
    // A later top-up pass never builds them.
    if (createdFrom != null) {
      await WatchRoutineBlocks(_repository).apply(
        sessionId: sessionId,
        templateId: createdFrom.id,
        atMs: end!.startedAtMs,
        efforts: [
          for (final key in ranked)
            WatchSlotEffort(
              effortId: key.effortId(sessionId),
              slotId: key.sessionExerciseId,
            ),
        ],
      );
    }

    // Every entry of an effort was deleted after it was imported.
    for (final key in before.keys) {
      if (now.containsKey(key)) continue;
      final effortId = key.effortId(sessionId);
      if (!efforts.containsKey(effortId)) continue;
      final rows = await _EffortRows.read(
        _repository,
        sessionId: sessionId,
        effortId: effortId,
        before: before[key]!,
        now: const [],
      );
      if (rows.holdsUserRows) {
        // Rows the user added keep the effort: only the wrist's go (A-51).
        await _placeAroundUserRows(
          key,
          effortId,
          before[key]!,
          const [],
          const {},
          rows,
        );
        continue;
      }
      await _repository.deleteEffort(effortId);
      changed = true;
    }

    // Rests come last: every entry has its final index now (D-215). A pass
    // that created no session never reaches this (D-214, S-326).
    await _applyRests(unapplied, efforts);
  }

  // --- The session ------------------------------------------------------------

  /// D-125-4: the session's identity comes from the routine its slot ids
  /// spell (create-only — an existing session is never rewritten here).
  Future<WorkoutTemplate?> _createSession(
    List<WatchInboxEntry> rows, {
    required Set<String> slotIds,
  }) async {
    final end = this.end!;
    // A session created with its rating applied that rating too (plan 90 D-4).
    final rating = _ratingAtImport(rows);
    final template = await WatchRoutineMatcher(
      _repository,
    ).templateFor(slotIds);
    await _repository.createSession(
      TrainingSession(
        id: sessionId,
        ownerUserId: LoggedEntryRows.ownerUserId,
        startedAtMs: end.startedAtMs,
        endedAtMs: end.endedAtMs,
        modality: template == null
            ? end.modality
            : (end.modality ?? template.focusModality),
        title: template?.name,
        intent: template == null ? null : 'routine',
        routineTemplateId: template?.id,
        sessionFeeling: rating,
        createdAtMs: end.startedAtMs,
        updatedAtMs: end.endedAtMs,
      ),
    );
    ratingWritten = rating;
    changed = true;
    // Plan 174 (D-17402): the row an import wrote, the end it carries, and the
    // clamp that shortened it when the wrist's end was beyond this phone's
    // bound.
    final clampedFrom = end.clampedFromMs;
    if (clampedFrom != null) {
      diagnostics?.note(
        'end_clamped',
        session: sessionId,
        detail:
            'from=${_noteIso(clampedFrom)} to=${_noteIso(end.endedAtMs)} '
            'who=import',
      );
    }
    diagnostics?.note(
      'session_row_created',
      session: sessionId,
      detail:
          'path=import start=${_noteIso(end.startedAtMs)} '
          'end=${_noteIso(end.endedAtMs)}',
    );
    diagnostics?.note(
      'end_applied',
      session: sessionId,
      detail: 'who=import instant=${_noteIso(end.endedAtMs)} status=${end.status}',
    );
    await _attachSessionSummary();
    return template;
  }

  /// D-138: the phone's own staged rating, else the wrist's, else none.
  int? _ratingAtImport(List<WatchInboxEntry> rows) =>
      _ratingOf(rows, WatchInboxEntry.kindPhoneRating) ??
      _ratingOf(rows, WatchInboxEntry.kindEffortRating);

  /// After import, the phone's own rating always wins, and the wrist's
  /// applies only while the session has none (D-138).
  Future<void> _topUpRating(
    TrainingSession session,
    List<WatchInboxEntry> unapplied,
  ) async {
    final phone = _ratingOf(unapplied, WatchInboxEntry.kindPhoneRating);
    final wrist = _ratingOf(unapplied, WatchInboxEntry.kindEffortRating);
    final rating = phone ?? (session.sessionFeeling == null ? wrist : null);
    if (rating == null || rating == session.sessionFeeling) return;

    // Through the row's own map, so no field of the session is dropped; the
    // stamps stay the wrist's (see the library comment).
    await _repository.updateSession(
      TrainingSession.fromMap({...session.toMap(), 'session_feeling': rating}),
    );
    ratingWritten = rating;
    changed = true;
  }

  static int? _ratingOf(List<WatchInboxEntry> rows, String kind) {
    for (final row in rows) {
      if (row.kind != kind) continue;
      final rating = row.payload['rating'];
      if (rating is int && rating >= 1 && rating <= 5) return rating;
    }
    return null;
  }

  /// D-14604: an ended session's end is the latest instant anyone knows — the
  /// row's own, the wrist's end, and each set the wrist logged. A set the wrist
  /// recorded after the end it sent is training time, so the end moves out to
  /// it rather than the set being dropped, and the row's status is untouched.
  Future<void> _catchUpEnd(TrainingSession session, List<_Entry> live) async {
    final row = session.endedAtMs;
    if (row == null) return;
    var latest = row;
    final sent = end?.endedAtMs;
    if (sent != null && sent > latest) latest = sent;
    for (final entry in live) {
      if (entry.loggedAtMs > latest) latest = entry.loggedAtMs;
    }
    if (latest == row) return;

    // Plan 164 (D-16402): the receiver's clock bounds where an end may land —
    // a set or an end the wrist stamped in the future cannot push the stored
    // end past this phone's clock plus five minutes.
    final bounded = clampFutureEndMs(latest, nowMs);
    if (bounded <= row) return;

    // Through the row's own map, so no field of the session is dropped.
    await _repository.updateSession(
      TrainingSession.fromMap({
        ...session.toMap(),
        'ended_at_ms': bounded,
        'updated_at_ms': bounded,
      }),
    );
    endMovedFromMs = row;
    changed = true;
    // Plan 174 (D-17402): the bound shortened where the end could land, and
    // the row now carries the instant the log names.
    if (bounded != latest) {
      diagnostics?.note(
        'end_clamped',
        session: session.id,
        detail: 'from=${_noteIso(latest)} to=${_noteIso(bounded)} who=import',
      );
    }
    diagnostics?.note(
      'end_applied',
      session: session.id,
      detail:
          'who=import instant=${_noteIso(bounded)} '
          'status=${end?.status ?? 'none'}',
    );
  }

  Future<String> _segmentId() async {
    final segments = await _repository.getSessionSegments(sessionId);
    if (segments.isNotEmpty) {
      final first = [...segments]
        ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
      return first.first.id;
    }
    final segment = LoggedEntryRows.defaultSegment(
      id: WatchSessionImporter.segmentIdFor(sessionId),
      sessionId: sessionId,
      atMs: end!.startedAtMs,
    );
    await _repository.createSegment(segment);
    changed = true;
    return segment.id;
  }

  // --- Efforts ----------------------------------------------------------------

  Future<void> _placeEffort(
    _Key key,
    String effortId,
    String segmentId,
    SegmentEffort? prior,
    int rank,
    List<_Entry> entries,
  ) async {
    final firstAt = entries.first.loggedAtMs;
    if (prior == null) {
      await _repository.createEffort(
        SegmentEffort(
          id: effortId,
          segmentId: segmentId,
          orderIndex: rank,
          topLevelOrderIndex: rank,
          effortKind: key.effortKind,
          exerciseId: key.exerciseId,
          createdAtMs: firstAt,
          updatedAtMs: firstAt,
        ),
      );
      changed = true;
      if (key.effortKind == BlockTypes.set) {
        await _attachSetBlockSummary(key, effortId);
      }
      return;
    }

    final priorRank = prior.topLevelOrderIndex ?? prior.orderIndex;
    if (prior.blockId != null) {
      // A blocked effort's two order numbers are its block's, not its rank's.
      if (prior.createdAtMs == firstAt) return;
      await _repository.updateEffort(
        SegmentEffort.fromMap({
          ...prior.toMap(),
          'created_at_ms': firstAt,
          'updated_at_ms': firstAt,
        }),
      );
      changed = true;
      return;
    }
    if (prior.orderIndex == rank &&
        priorRank == rank &&
        prior.createdAtMs == firstAt) {
      return;
    }
    await _repository.updateEffort(
      SegmentEffort.fromMap({
        ...prior.toMap(),
        'order_index': rank,
        'top_level_order_index': rank,
        'created_at_ms': firstAt,
        'updated_at_ms': firstAt,
      }),
    );
    changed = true;
  }

  // --- Entries ----------------------------------------------------------------

  /// Brings one effort's entry rows to [now]: entries deleted since they were
  /// imported are removed, entries whose position moved (an earlier entry
  /// arrived late) are moved, new entries are created, and corrections staged
  /// since the import are applied. Positions are the entries' order by
  /// `loggedAt`, then `entryId` (D-134) — unless the user has added rows of
  /// their own to the effort, which [_placeAroundUserRows] then keeps.
  Future<void> _placeEntries(
    _Key key,
    String effortId,
    List<_Entry> before,
    List<_Entry> now,
    Map<String, Set<String>> freshCorrections,
  ) async {
    final rows = await _EffortRows.read(
      _repository,
      sessionId: sessionId,
      effortId: effortId,
      before: before,
      now: now,
    );
    if (rows.holdsUserRows) {
      await _placeAroundUserRows(
        key,
        effortId,
        before,
        now,
        freshCorrections,
        rows,
      );
      return;
    }

    final oldIndex = {
      for (var i = 0; i < before.length; i++) before[i].entryId: i,
    };
    final newIndex = {for (var i = 0; i < now.length; i++) now[i].entryId: i};
    for (var i = 0; i < now.length; i++) {
      _placed[now[i].entryId] = (effortId: effortId, index: i, position: i);
    }
    final removed = [
      for (final entry in before)
        if (!newIndex.containsKey(entry.entryId)) entry,
    ];
    final moved = [
      for (final entry in before)
        if (newIndex.containsKey(entry.entryId) &&
            newIndex[entry.entryId] != oldIndex[entry.entryId])
          entry,
    ];
    final added = [
      for (final entry in now)
        if (!oldIndex.containsKey(entry.entryId)) entry,
    ];

    // Observation ids carry the entry index, so a moved entry's rows are
    // re-keyed: every affected row is read and deleted first, then written at
    // its new index, so no move can land on a row another has yet to leave.
    if (removed.isNotEmpty || moved.isNotEmpty) {
      final byIndex = _observationsByIndex(
        effortId,
        await _repository.getEffortObservations(effortId),
      );
      for (final entry in [...removed, ...moved]) {
        for (final row in byIndex[oldIndex[entry.entryId]!] ?? const []) {
          await _repository.deleteObservation(row.observation.id);
          changed = true;
        }
      }
      for (final entry in moved) {
        for (final row in byIndex[oldIndex[entry.entryId]!] ?? const []) {
          await _repository.createObservation(
            EffortObservation.fromMap({
              ...row.observation.toMap(),
              'id': LoggedEntryRows.observationId(
                effortId,
                newIndex[entry.entryId]!,
                row.metricKey,
              ),
            }),
          );
        }
      }
    }

    for (final entry in removed) {
      await _deleteInstance(entry, effortId);
    }
    for (final entry in moved) {
      await _reindexInstance(entry, effortId, newIndex[entry.entryId]!);
    }
    for (final entry in added) {
      await _createEntry(key, entry, effortId, newIndex[entry.entryId]!);
    }
    for (final entry in now) {
      if (!oldIndex.containsKey(entry.entryId)) continue;
      final fields = freshCorrections[entry.entryId];
      if (fields == null) continue;
      await _applyCorrections(
        entry,
        effortId,
        newIndex[entry.entryId]!,
        fields,
      );
    }
  }

  /// An imported effort the user has added rows of their own to in history
  /// (A-51). It is the user's to arrange: nothing already in it moves, a wrist
  /// entry that arrives now is placed after its last row, and a change the
  /// phone makes to a wrist entry reaches only that entry's own rows, found by
  /// the stamp every imported row carries ([_EffortRows]). No wrist entry ever
  /// lands on, moves, edits or deletes a row the user made.
  ///
  /// [fillPlanned] is the live merge's rule (D-4): the phone's session still
  /// holds the routine's planned sets, so a set the wrist logged FILLS the
  /// first planned set the phone reads as unlogged — no rest follows it (I-1) —
  /// instead of appending after the last row, and its arrival opens the rest at
  /// that spot + 1 (D-6). A history import passes nothing: it places after the
  /// last row exactly as it always did.
  ///
  /// [fillPlannedSets] false (an ended workout, plan 218): a set the wrist
  /// logged appends instead of filling a set the phone reads as unlogged,
  /// because nothing in an ended workout is a planned set (the end dropped
  /// them) and a rest-less row is one the user typed.
  Future<void> _placeAroundUserRows(
    _Key key,
    String effortId,
    List<_Entry> before,
    List<_Entry> now,
    Map<String, Set<String>> freshCorrections,
    _EffortRows rows, {
    bool fillPlanned = false,
    bool fillPlannedSets = true,
  }) async {
    final placed = {for (final entry in before) entry.entryId};
    final live = {for (final entry in now) entry.entryId};

    // Deleted since they were imported: their own rows go, and the rest that
    // marked the set goes with them — every rest above it moving one POSITION
    // down, exactly as the phone's own `deleteEntry` does (D-3). A rest is not
    // a row, so nothing else would move it.
    for (final entry in before) {
      if (live.contains(entry.entryId)) continue;
      final index = rows.indexOf(entry);
      final own = rows.ownRowsOf(entry);
      final position =
          entry.wireKind == WatchInboxEntry.kindSet && index != null
          ? await _positionOf(entry, effortId, index)
          : null;
      for (final row in own) {
        await _repository.deleteObservation(row.id);
        changed = true;
      }
      await _deleteInstance(entry, effortId);
      if (position == null) continue;
      final kept = EntryRows.restsAfterDelete(
        await _repository.getEntryRests(effortId),
        effortId,
        position,
      );
      if (kept == null) continue;
      await _repository.deleteEntryRestsForEffort(effortId);
      for (final rest in kept) {
        await _repository.createEntryRest(rest);
      }
    }

    // The spots the effort's rests mark logged: a set is logged exactly when a
    // rest sits at its index + 1 (D-1), so those sets are never filled and
    // their spot already has the rest the wrist's later report closes.
    final rested = fillPlanned
        ? {
            for (final rest in await _repository.getEntryRests(effortId))
              rest.entryIndex,
          }
        : <int>{};

    // New to history: the phone's next planned set when the merge may fill one
    // (D-4), the interval the wrist logged a timed, hold or round entry for
    // (D-1): the in-progress one that started with the entry, else the first
    // in-progress one, else the first not-finished one, else after the
    // effort's last row, in logged order — or where a pass that did not finish
    // already put it.
    var next = rows.lastIndex + 1;
    for (final entry in now) {
      if (placed.contains(entry.entryId)) continue;
      final unfinished = rows.unfinishedPlaceOf(entry);
      // A set whose fill the ended workout forbids still opens its own rest
      // (S-21804): only the fill TARGET selection is gated on
      // [fillPlannedSets], never the rest the arrival starts (D-6).
      final opensRest =
          fillPlanned && entry.wireKind == WatchInboxEntry.kindSet;
      final fills = fillPlannedSets && opensRest;
      final isInterval =
          entry.wireKind == WatchInboxEntry.kindTimed ||
          entry.wireKind == WatchInboxEntry.kindHold ||
          entry.wireKind == WatchInboxEntry.kindRound;
      if (unfinished == null && fillPlanned && isInterval) {
        // A second report of an interval the phone already logged (plan 43c
        // D-2): nothing is written and the phone's numbers stand, but a rest
        // that follows the entry still finds the phone's interval.
        final logged = await _loggedIntervalIndex(effortId, entry);
        if (logged != null) {
          _placed[entry.entryId] = (
            effortId: effortId,
            index: logged,
            position: logged,
          );
          _noteIntervalPlaced(entry, effortId, logged, 'already_logged');
          continue;
        }
      }
      final fill = unfinished == null && fills
          ? await _plannedSetToFill(effortId, rested)
          : null;
      final interval = unfinished == null && fillPlanned && isInterval
          ? await _unfinishedInstanceToFill(effortId, entry)
          : null;
      final index = unfinished ?? fill?.number ?? interval?.index ?? next++;
      if (isInterval) {
        _noteIntervalPlaced(
          entry,
          effortId,
          index,
          unfinished != null
              ? 'retry'
              : interval != null
              ? 'filled'
              : 'appended',
        );
      }
      if (fill != null) {
        // The planned row's own rows go: what the wrist logged fills the spot
        // they held, and nothing the routine preset survives beside it.
        for (final row in fill.rows) {
          await _repository.deleteObservation(row.id);
        }
        changed = true;
      }
      if (interval != null) {
        // The unfinished interval and its rows go the same way: the wrist's
        // record takes the spot they held (D-2).
        if (entry.wireKind == WatchInboxEntry.kindRound) {
          await _repository.deleteRoundInstance(interval.instanceId);
        } else {
          await _repository.deleteTimedInstance(interval.instanceId);
        }
        for (final row in interval.rows) {
          await _repository.deleteObservation(row.id);
        }
        changed = true;
      }
      await _createEntry(
        key,
        entry,
        effortId,
        index,
        rowNumber: interval?.rowNumber,
      );
      // The entry's rows are in, so its POSITION is readable — the rest that
      // follows it is keyed on that, not on the number its rows carry (D-2).
      final position = await _positionOf(entry, effortId, index);
      _placed[entry.entryId] = (
        effortId: effortId,
        index: index,
        position: position,
      );
      // The set's arrival starts a rest after it (D-6), where no rest sits
      // already — the phone's own, or one an earlier pass opened.
      if (opensRest && !rested.contains(position + 1)) {
        // One rest runs at a time (A4): a rest the phone left open at an
        // earlier spot ends where this set landed, exactly as its own
        // `recordRestStart` closes the open rest it finds. Without this the
        // wrist's set would leave two timers running at once.
        for (final rest in await _repository.getEntryRests(effortId)) {
          if (rest.restEndMs != null || rest.entryIndex > position) continue;
          await _repository.updateEntryRest(
            rest.copyWith(
              restEndMs: entry.loggedAtMs > rest.restStartMs
                  ? entry.loggedAtMs
                  : rest.restStartMs,
              restIsPaused: false,
              restPausedAtMs: null,
              updatedAtMs: entry.loggedAtMs,
            ),
          );
          changed = true;
        }
        await _repository.createEntryRest(
          EntryRest(
            id: 'rest-$effortId-${position + 1}',
            effortId: effortId,
            entryIndex: position + 1,
            restStartMs: entry.loggedAtMs,
            restEndMs: null,
            createdAtMs: entry.loggedAtMs,
            updatedAtMs: entry.loggedAtMs,
          ),
        );
        rested.add(position + 1);
        changed = true;
      }
      // An instance a pass that did not finish left elsewhere follows its rows.
      await _reindexInstance(entry, effortId, index);
    }

    // The entries the effort already holds, where their rows sit: a rest
    // following one of them is keyed on its POSITION + 1, which only the groups
    // can say when the row numbers are holed.
    for (final entry in before) {
      if (!live.contains(entry.entryId)) continue;
      final index = rows.indexOf(entry);
      if (index == null) continue;
      _placed[entry.entryId] = (
        effortId: effortId,
        index: index,
        position: await _positionOf(entry, effortId, index),
      );
    }

    for (final entry in now) {
      if (!placed.contains(entry.entryId)) continue;
      final fields = freshCorrections[entry.entryId];
      if (fields == null) continue;
      await _applyCorrections(
        entry,
        effortId,
        rows.indexOf(entry),
        fields,
        ownRowsOnly: true,
      );
    }
  }

  // --- Rests ------------------------------------------------------------------

  /// The POSITION in [effortId] of the entry whose rows carry [index]: the
  /// group the set row numbers put it at. A set row's number is never
  /// renumbered (D-1), so a hole the phone's own delete left in them — a set
  /// gone, its rest and every rest above it moved one down (D-11) — makes the
  /// number and the position differ, and a rest is keyed on the position. Any
  /// other kind keeps its index: only sets are grouped in row-number order.
  ///
  /// Falls back to [index] when no group carries it, which cannot happen to a
  /// set whose rows this pass just wrote.
  Future<int> _positionOf(_Entry entry, String effortId, int index) async {
    if (entry.wireKind != WatchInboxEntry.kindSet) return index;
    final groups = EntryRows.setGroups(
      await _repository.getEffortObservations(effortId),
    );
    for (var i = 0; i < groups.length; i++) {
      if (groups[i].number == index) return i;
    }
    return index;
  }

  /// The planned set a live merge fills (D-4): the first of [effortId]'s sets,
  /// in POSITION order, that [rested] — the entry indexes the effort's rests
  /// sit at, which are POSITIONS and not the row numbers the ids carry — does
  /// not mark logged, which is the set the phone reads as still unlogged (I-1).
  /// Null when every set is logged, and then the wrist's set appends after the
  /// effort's last row instead.
  Future<SetRows?> _plannedSetToFill(String effortId, Set<int> rested) async {
    final groups = EntryRows.setGroups(
      await _repository.getEffortObservations(effortId),
    );
    // A rest at `i + 1` marks the group at `i` (D-11): a middle delete leaves
    // the row numbers holed and the positions not, so the number is never what
    // the rest is compared against.
    for (var i = 0; i < groups.length; i++) {
      if (!rested.contains(i + 1)) return groups[i];
    }
    return null;
  }

  /// The interval a live merge fills (D-1, D-2): among [effortId]'s intervals
  /// whose state is not finished — its `TimedInstance`s for a `timed` or
  /// `hold` entry, its `RoundInstance`s for a `round` entry — the in-progress
  /// one whose start equals the entry's start (the shared start, within
  /// [_sameStartToleranceMs]), else the first in-progress one, else the first
  /// not-finished one. Null when every interval is finished, and then the
  /// wrist's entry appends after the effort's last one instead.
  ///
  /// The rows the target is paired with are the ones the phone pairs to it by
  /// position (`EntryRows.companions`): its distance and extra-weight rows.
  /// [rowNumber] is the number the doomed distance row's id carries — the
  /// extra-weight row's when there is no distance row — so the rows written in
  /// its place keep the pairing order (D-2).
  Future<
    ({
      String instanceId,
      int index,
      int? rowNumber,
      List<EffortObservation> rows,
    })?
  >
  _unfinishedInstanceToFill(String effortId, _Entry entry) async {
    if (entry.wireKind == WatchInboxEntry.kindRound) {
      final round = _intervalToFill<RoundInstance>(
        [
          for (final round in await _repository.getRoundInstances(effortId))
            if (round.state != RoundState.finished) round,
        ],
        entry.startedAtMs,
        inProgress: (round) =>
            round.state == RoundState.active ||
            round.state == RoundState.paused,
        startOf: (round) => round.startedAtMs,
      );
      if (round == null) return null;
      return (
        instanceId: round.id,
        index: round.roundIndex,
        rowNumber: null,
        rows: const <EffortObservation>[],
      );
    }

    final instances = await _repository.getTimedInstances(effortId);
    final rows = await _repository.getEffortObservations(effortId);
    final distances = EntryRows.companions(
      rows: rows,
      metricId: MetricIds.distance,
      entryCount: instances.length,
    );
    final extraWeights = EntryRows.companions(
      rows: rows,
      metricId: MetricIds.extraWeight,
      entryCount: instances.length,
    );
    final position = _intervalToFill<int>(
      [
        for (var at = 0; at < instances.length; at++)
          if (instances[at].state != TimedState.finished) at,
      ],
      entry.startedAtMs,
      inProgress: (at) =>
          instances[at].state == TimedState.active ||
          instances[at].state == TimedState.paused,
      startOf: (at) => instances[at].startedAtMs,
    );
    if (position == null) return null;
    final instance = instances[position];
    final distance = distances[position];
    final extraWeight = extraWeights[position];
    return (
      instanceId: instance.id,
      index: instance.entryIndex,
      rowNumber: distance != null
          ? EntryRows.numberInId(distance.id)
          : extraWeight == null
          ? null
          : EntryRows.numberInId(extraWeight.id),
      rows: [?distance, ?extraWeight],
    );
  }

  /// How far apart two starts may be and still be one start (plan 43c D-1): the
  /// start crosses the wire as an ISO string, and a Swift Date round trip can
  /// move the last millisecond.
  static const int _sameStartToleranceMs = 1000;

  static bool _sameStart(int phoneStartMs, int? entryStartMs) =>
      entryStartMs != null &&
      phoneStartMs > 0 &&
      entryStartMs > 0 &&
      (phoneStartMs - entryStartMs).abs() <= _sameStartToleranceMs;

  /// The interval a wrist entry fills among [unfinished] (plan 43c D-1): the
  /// in-progress one that started with the entry, else the first in-progress
  /// one, else the first of them. Null when there is none.
  static T? _intervalToFill<T>(
    List<T> unfinished,
    int? entryStartMs, {
    required bool Function(T) inProgress,
    required int Function(T) startOf,
  }) {
    for (final candidate in unfinished) {
      if (inProgress(candidate) && _sameStart(startOf(candidate), entryStartMs)) {
        return candidate;
      }
    }
    for (final candidate in unfinished) {
      if (inProgress(candidate)) return candidate;
    }
    return unfinished.isEmpty ? null : unfinished.first;
  }

  /// Notes where a wrist interval entry landed (plan 244 D-24403): `filled`
  /// took the phone's unfinished interval, `appended` added a new one,
  /// `already_logged` matched a finished interval of the same start, `retry` is
  /// a pass that finds its own earlier placement. Observation only.
  void _noteIntervalPlaced(
    _Entry entry,
    String effortId,
    int index,
    String how,
  ) {
    final startMs = entry.startedAtMs;
    diagnostics?.note(
      'entry_placed',
      session: sessionId,
      detail:
          'kind=${entry.wireKind} effort=$effortId index=$index how=$how'
          '${startMs == null ? '' : ' start=${_noteIso(startMs)}'}',
    );
  }

  /// The index of the FINISHED interval of [effortId] that started with
  /// [entry] and is not the entry's own instance (plan 43c D-2): the phone
  /// already logged what the wrist reports. Null when there is none, and
  /// always for an entry with no start.
  Future<int?> _loggedIntervalIndex(String effortId, _Entry entry) async {
    final startMs = entry.startedAtMs;
    if (startMs == null || startMs <= 0) return null;
    if (entry.wireKind == WatchInboxEntry.kindRound) {
      final ownId = WatchSessionImporter.roundInstanceIdFor(
        sessionId,
        entry.entryId,
      );
      for (final round in await _repository.getRoundInstances(effortId)) {
        if (round.state == RoundState.finished &&
            round.id != ownId &&
            _sameStart(round.startedAtMs, startMs)) {
          return round.roundIndex;
        }
      }
      return null;
    }
    final ownId = WatchSessionImporter.timedInstanceIdFor(
      sessionId,
      entry.entryId,
    );
    final instances = await _repository.getTimedInstances(effortId);
    // An earlier pass left THIS entry's own instance unfinished: the entry is
    // not a second report of anything, it finishes what it began.
    if (instances.any(
      (instance) =>
          instance.id == ownId && instance.state != TimedState.finished,
    )) {
      return null;
    }
    for (final instance in instances) {
      if (instance.state == TimedState.finished &&
          instance.id != ownId &&
          _sameStart(instance.startedAtMs, startMs)) {
        return instance.entryIndex;
      }
    }
    return null;
  }

  /// The phone entry a rest's `afterEntryId` names, when it named no placed
  /// wrist entry (plan 50b D-1): `PhoneEntries` mints the phone's own entry
  /// ids as `entry-<effortId>-<n>`, so the id resolves when `<effortId>` is
  /// one of the session's efforts and an entry numbered `n` exists on it — a
  /// set group whose rows carry that number, a timed or hold instance at that
  /// `entryIndex`, a round instance at that `roundIndex`. The position the
  /// rest follows is `n` itself. Null when the id names no such entry.
  Future<({String effortId, int position})?> _phoneEntry(
    String afterEntryId,
    Map<String, SegmentEffort> efforts,
  ) async {
    if (!afterEntryId.startsWith('entry-')) return null;
    final body = afterEntryId.substring('entry-'.length);
    final cut = body.lastIndexOf('-');
    if (cut < 1) return null;
    final effortId = body.substring(0, cut);
    final number = int.tryParse(body.substring(cut + 1));
    if (number == null || number < 0) return null;
    final effort = efforts[effortId];
    if (effort == null) return null;
    final exists = switch (effort.effortKind) {
      BlockTypes.set => EntryRows.setGroups(
        await _repository.getEffortObservations(effortId),
      ).any((group) => group.number == number),
      BlockTypes.round => (await _repository.getRoundInstances(effortId)).any(
        (round) => round.roundIndex == number,
      ),
      // A timed, drill or other instance effort keeps its entries beside the
      // timed ones (D-130).
      _ => (await _repository.getTimedInstances(effortId)).any(
        (instance) => instance.entryIndex == number,
      ),
    };
    return exists ? (effortId: effortId, position: number) : null;
  }

  /// Writes the session's staged rests beside the entries they follow (D-215).
  ///
  /// A rest is not an entry (D-214): it is written through the repository's own
  /// rest method, keyed on the entry its `afterEntryId` names — the effort that
  /// entry went into, at its index + 1 (D-167). In arrival order, a spot whose
  /// rest the phone has finished keeps the one it has, so the phone's own rest
  /// wins and a redelivery writes nothing (D-216, S-324, S-325); a spot whose
  /// rest is still running holds the rest the set's own arrival opened (D-6),
  /// and the wrist's report closes that same row in place rather than writing a
  /// second one (D-7, S-3608). An `afterEntryId` that names no placed wrist
  /// entry may still name one of the phone's own — the id
  /// `entry-<effortId>-<n>` `PhoneEntries` mints — and the rest then follows
  /// that entry (plan 50b D-1, S-7401). A row whose `afterEntryId` names
  /// neither, or whose window is not a window (`endedAt <= startedAt`), is
  /// dropped (S-323, S-328, S-337). A written rest counts as a write, so the
  /// summary recomputes and a merge can name the effort (D-17); a dropped row
  /// does not. Either way the caller marks the row applied, so it is never
  /// retried (D-215).
  ///
  /// Returns the efforts a rest was written into — the written side of the
  /// split, which is what a merge has to name.
  Future<Set<String>> _applyRests(
    List<WatchInboxEntry> rows,
    Map<String, SegmentEffort> efforts,
  ) async {
    final written = <String>{};
    for (final row in rows) {
      if (row.kind != WatchInboxEntry.kindRest) continue;
      final payload = row.payload;
      final afterEntryId = payload['afterEntryId'];
      final placed = afterEntryId is String ? _placed[afterEntryId] : null;
      final phone = placed == null && afterEntryId is String
          ? await _phoneEntry(afterEntryId, efforts)
          : null;
      final ({String effortId, int position})? target = placed != null
          ? (effortId: placed.effortId, position: placed.position)
          : phone;
      final startedAtMs = _ms(payload['startedAt']);
      final endedAtMs = _ms(payload['endedAt']);
      if (target == null ||
          startedAtMs == null ||
          endedAtMs == null ||
          endedAtMs <= startedAtMs) {
        continue;
      }
      final entryIndex = target.position + 1;
      final rests = await _repository.getEntryRests(target.effortId);
      final existing = _restAt(rests, entryIndex);
      final loggedAtMs = _ms(payload['loggedAt']) ?? startedAtMs;
      if (existing != null) {
        // The phone's own finished rest stands (D-216). A rest that is still
        // running is the one the set's own arrival opened (D-6): the wrist is
        // reporting that same rest, so it takes the wrist's window and keeps
        // its row — one rest per spot, never two (D-7).
        if (existing.restEndMs != null) continue;
        await _repository.updateEntryRest(
          existing.copyWith(
            restStartMs: startedAtMs,
            restEndMs: endedAtMs,
            createdAtMs: loggedAtMs,
            updatedAtMs: loggedAtMs,
          ),
        );
        changed = true;
        written.add(target.effortId);
        continue;
      }
      await _repository.createEntryRest(
        EntryRest(
          id: 'rest-${target.effortId}-$entryIndex',
          effortId: target.effortId,
          entryIndex: entryIndex,
          restStartMs: startedAtMs,
          restEndMs: endedAtMs,
          createdAtMs: loggedAtMs,
          updatedAtMs: loggedAtMs,
        ),
      );
      changed = true;
      written.add(target.effortId);
    }
    return written;
  }

  static EntryRest? _restAt(List<EntryRest> rests, int entryIndex) {
    for (final rest in rests) {
      if (rest.entryIndex == entryIndex) return rest;
    }
    return null;
  }

  static Map<int, List<({EffortObservation observation, String metricKey})>>
  _observationsByIndex(String effortId, List<EffortObservation> rows) {
    final prefix = 'obs-$effortId-';
    final grouped =
        <int, List<({EffortObservation observation, String metricKey})>>{};
    for (final row in rows) {
      if (!row.id.startsWith(prefix)) continue;
      final parsed = EntryRows.parseId(row.id);
      if (parsed == null) continue;
      (grouped[parsed.number] ??= []).add((
        observation: row,
        metricKey: parsed.metricKey,
      ));
    }
    return grouped;
  }

  Future<void> _deleteInstance(_Entry entry, String effortId) async {
    switch (entry.wireKind) {
      case WatchInboxEntry.kindTimed:
      case WatchInboxEntry.kindHold:
        final id = WatchSessionImporter.timedInstanceIdFor(
          sessionId,
          entry.entryId,
        );
        if (await _timedInstance(effortId, id) == null) return;
        await _repository.deleteTimedInstance(id);
        changed = true;
      case WatchInboxEntry.kindRound:
        final id = WatchSessionImporter.roundInstanceIdFor(
          sessionId,
          entry.entryId,
        );
        if (await _roundInstance(effortId, id) == null) return;
        await _repository.deleteRoundInstance(id);
        changed = true;
    }
  }

  Future<void> _reindexInstance(
    _Entry entry,
    String effortId,
    int index,
  ) async {
    switch (entry.wireKind) {
      case WatchInboxEntry.kindTimed:
      case WatchInboxEntry.kindHold:
        final instance = await _timedInstance(
          effortId,
          WatchSessionImporter.timedInstanceIdFor(sessionId, entry.entryId),
        );
        if (instance == null || instance.entryIndex == index) return;
        await _repository.updateTimedInstance(
          instance.copyWith(entryIndex: index),
        );
        changed = true;
      case WatchInboxEntry.kindRound:
        final instance = await _roundInstance(
          effortId,
          WatchSessionImporter.roundInstanceIdFor(sessionId, entry.entryId),
        );
        if (instance == null || instance.roundIndex == index) return;
        await _repository.updateRoundInstance(
          instance.copyWith(roundIndex: index),
        );
        changed = true;
    }
  }

  /// One entry's rows, exactly as the phone's own logging builds them
  /// (`LoggedEntryRows`), with the wrist's values in them.
  ///
  /// [rowNumber] is the number the row ids carry when it differs from [index]:
  /// a fill of an unfinished interval keeps the doomed rows' number so the
  /// pairing order the phone projects by stays right (D-2). The instance keeps
  /// [index] either way — it is the interval's own position.
  Future<void> _createEntry(
    _Key key,
    _Entry entry,
    String effortId,
    int index, {
    int? rowNumber,
  }) async {
    final at = entry.loggedAtMs;
    final entryIndex = rowNumber ?? index;
    final List<EffortObservation> observations;
    // Plan 52c D-1: on an exercise without `load` the wire's `loadKg` is the
    // set's added (or, negative, assisting) weight, which the phone keeps in the
    // extra-weight row, never in the weight row.
    var exerciseHasLoad = true;
    switch (entry.wireKind) {
      case WatchInboxEntry.kindSet:
        final exercise = await _repository.getExerciseById(key.exerciseId);
        exerciseHasLoad = exercise?.capabilities.contains('load') ?? false;
        observations = LoggedEntryRows.setObservations(
          effortId: effortId,
          entryIndex: index,
          reps: entry.reps!,
          weightKg: exerciseHasLoad ? (entry.loadKg ?? 0.0) : 0.0,
          exerciseHasLoad: exerciseHasLoad,
          extraWeightKg: exerciseHasLoad ? 0.0 : (entry.loadKg ?? 0.0),
          atMs: at,
        );
      case WatchInboxEntry.kindTimed:
        await _createTimedInstance(entry, effortId, index);
        observations = LoggedEntryRows.timedObservations(
          effortId: effortId,
          entryIndex: entryIndex,
          distanceMeters: entry.distanceMeters ?? 0.0,
          // A distance that arrives without a source was dialled by hand: an
          // older or hand-entering wrist names none. A wrist that measured it
          // names 'gps' (plan 2026-10-10-19e, D-2206), and 'gps' and
          // 'estimated' are stored as sent.
          distanceSource: (entry.distanceMeters ?? 0.0) > 0
              ? entry.distanceSource ?? EffortObservation.sourceEntered
              : null,
          atMs: at,
        );
      case WatchInboxEntry.kindHold:
        await _createTimedInstance(entry, effortId, index);
        observations = LoggedEntryRows.drillObservations(
          effortId: effortId,
          entryIndex: entryIndex,
          extraWeightKg: entry.extraLoadKg ?? 0.0,
          atMs: at,
        );
      default:
        await _createRoundInstance(entry, effortId, index);
        observations = const [];
    }
    for (final observation in observations) {
      await _repository.createObservation(
        _stampedByCorrections(
          observation,
          entry,
          exerciseHasLoad: exerciseHasLoad,
        ),
      );
    }
    changed = true;
  }

  Future<void> _createTimedInstance(
    _Entry entry,
    String effortId,
    int index,
  ) async {
    final id = WatchSessionImporter.timedInstanceIdFor(
      sessionId,
      entry.entryId,
    );
    if (await _timedInstance(effortId, id) == null) {
      await _repository.createTimedInstance(
        TimedInstance(
          id: id,
          effortId: effortId,
          entryIndex: index,
          actualDurationSecs: entry.activeSecs(),
          startedAtMs: entry.startedAtMs!,
          finishedAtMs: entry.endedAtMs!,
          state: TimedState.finished,
          createdAtMs: entry.loggedAtMs,
          updatedAtMs: entry.windowStampMs,
        ),
      );
    }
    await _attach(
      () => SensorSummary(
        sessionId: sessionId,
        scope: SensorSummary.scopeTimedInstance,
        targetId: id,
        windowStartMs: entry.measuredStartMs!,
        windowEndMs: entry.measuredEndMs!,
        avgHeartRateBpm: entry.avgHeartRateBpm,
        maxHeartRateBpm: entry.maxHeartRateBpm,
        steps: entry.steps,
        createdAtMs: entry.loggedAtMs,
      ),
      when: entry.hasSummary,
    );
  }

  Future<void> _createRoundInstance(
    _Entry entry,
    String effortId,
    int index,
  ) async {
    final id = WatchSessionImporter.roundInstanceIdFor(
      sessionId,
      entry.entryId,
    );
    if (await _roundInstance(effortId, id) == null) {
      final actual = entry.activeSecs();
      await _repository.createRoundInstance(
        RoundInstance(
          id: id,
          effortId: effortId,
          roundIndex: index,
          plannedDurationSecs: actual,
          actualDurationSecs: actual,
          startedAtMs: entry.startedAtMs!,
          finishedAtMs: entry.endedAtMs!,
          completed: true,
          state: RoundState.finished,
          totalPausedDurationMs: entry.pausedMs,
          createdAtMs: entry.loggedAtMs,
          updatedAtMs: entry.windowStampMs,
        ),
      );
    }
    await _attach(
      () => SensorSummary(
        sessionId: sessionId,
        scope: SensorSummary.scopeRoundInstance,
        targetId: id,
        windowStartMs: entry.measuredStartMs!,
        windowEndMs: entry.measuredEndMs!,
        avgHeartRateBpm: entry.avgHeartRateBpm,
        maxHeartRateBpm: entry.maxHeartRateBpm,
        createdAtMs: entry.loggedAtMs,
      ),
      when: entry.hasSummary,
    );
  }

  /// A correction staged after the import edits the imported row: only the
  /// metrics it names, so an edit the user made to another stays (D-137).
  ///
  /// [index] is where the entry's rows are, or null when they cannot be found
  /// — then a set's correction has nothing to edit. With [ownRowsOnly] a row
  /// is edited only if it carries the entry's own stamp (A-51).
  Future<void> _applyCorrections(
    _Entry entry,
    String effortId,
    int? index,
    Set<String> fields, {
    bool ownRowsOnly = false,
  }) async {
    final windowCorrected =
        (fields.contains('startedAt') || fields.contains('endedAt')) &&
        entry.windowCorrected;
    switch (entry.wireKind) {
      case WatchInboxEntry.kindSet:
        if (index == null) return;
        // A set of an exercise without `load` keeps its load in the extra-weight
        // row (52c D-3).
        final extraId = LoggedEntryRows.observationId(
          effortId,
          index,
          'extra-weight',
        );
        final hasExtra = (await _repository.getEffortObservations(
          effortId,
        )).any((o) => o.id == extraId);
        for (final (key, metricKey) in [
          ('reps', 'reps'),
          ('loadKg', hasExtra ? 'extra-weight' : 'weight'),
        ]) {
          if (!fields.contains(key) || !entry.correctedAtMs.containsKey(key)) {
            continue;
          }
          final id = LoggedEntryRows.observationId(effortId, index, metricKey);
          EffortObservation? row;
          for (final o in await _repository.getEffortObservations(effortId)) {
            if (o.id == id) row = o;
          }
          if (row == null) continue;
          if (ownRowsOnly && row.createdAtMs != entry.loggedAtMs) continue;
          final updated = EffortObservation.fromMap({
            ...row.toMap(),
            if (key == 'reps') 'value_int': entry.reps,
            if (key == 'loadKg') 'value_real': entry.loadKg ?? 0.0,
            'updated_at_ms': entry.stampFor(key),
          });
          await _repository.updateObservation(updated);
          changed = true;
        }
      case WatchInboxEntry.kindTimed:
      case WatchInboxEntry.kindHold:
        if (!windowCorrected) return;
        final instance = await _timedInstance(
          effortId,
          WatchSessionImporter.timedInstanceIdFor(sessionId, entry.entryId),
        );
        if (instance == null) return;
        await _repository.updateTimedInstance(
          instance.copyWith(
            startedAtMs: entry.startedAtMs,
            finishedAtMs: entry.endedAtMs,
            actualDurationSecs: entry.activeSecs(),
            updatedAtMs: entry.windowStampMs,
          ),
        );
        changed = true;
      default:
        if (!windowCorrected) return;
        final instance = await _roundInstance(
          effortId,
          WatchSessionImporter.roundInstanceIdFor(sessionId, entry.entryId),
        );
        if (instance == null) return;
        final actual = entry.activeSecs();
        await _repository.updateRoundInstance(
          instance.copyWith(
            startedAtMs: entry.startedAtMs,
            finishedAtMs: entry.endedAtMs,
            actualDurationSecs: actual,
            plannedDurationSecs: actual,
            updatedAtMs: entry.windowStampMs,
          ),
        );
        changed = true;
    }
  }

  /// A row a correction touched is stamped with the correction's staging time;
  /// the same stamp whether the correction arrived before or after the import.
  static EffortObservation _stampedByCorrections(
    EffortObservation row,
    _Entry entry, {
    bool exerciseHasLoad = true,
  }) {
    // The load's row is `weight` with `load`, `extra-weight` without (52c D-1).
    final field = switch (row.metricId) {
      MetricIds.reps => 'reps',
      MetricIds.weight => exerciseHasLoad ? 'loadKg' : null,
      MetricIds.extraWeight => exerciseHasLoad ? null : 'loadKg',
      _ => null,
    };
    if (field == null || !entry.correctedAtMs.containsKey(field)) return row;
    return EffortObservation.fromMap({
      ...row.toMap(),
      'updated_at_ms': entry.stampFor(field),
    });
  }

  Future<TimedInstance?> _timedInstance(String effortId, String id) async {
    for (final instance in await _repository.getTimedInstances(effortId)) {
      if (instance.id == id) return instance;
    }
    return null;
  }

  Future<RoundInstance?> _roundInstance(String effortId, String id) async {
    for (final instance in await _repository.getRoundInstances(effortId)) {
      if (instance.id == id) return instance;
    }
    return null;
  }

  // --- Summaries --------------------------------------------------------------

  /// Summaries attach when their target is created — which may be long after
  /// the summary itself arrived (a set block travels in `session_end`).
  Future<void> _attachSessionSummary() async {
    final end = this.end!;
    final before = writes;
    await _attach(
      () => SensorSummary(
        sessionId: sessionId,
        scope: SensorSummary.scopeSession,
        targetId: sessionId,
        windowStartMs: end.startedAtMs,
        windowEndMs: end.endedAtMs,
        avgHeartRateBpm: end.avgHeartRateBpm,
        maxHeartRateBpm: end.maxHeartRateBpm,
        createdAtMs: end.loggedAtMs,
      ),
      when: end.avgHeartRateBpm != null || end.maxHeartRateBpm != null,
    );
    if (writes > before) summaryWritten = true;
    await _attachMeasuredEnergy();
    // Only an end that carries a route or a series awaits anything here: an
    // extra await on every end shifts the order of frames the replay corpus
    // pins (`watch/sync_protocol/fixtures/replay/trace-f4.json`).
    if (end.route != null) await _attachRoute();
    if (end.heartRate != null) await _attachHeartRate();
  }

  /// The wrist's measured active energy replaces any estimate and is never
  /// replaced by one (plan 134c, D-13463). Nothing is stored for an end that
  /// is not completed or carries no positive finite figure.
  Future<void> _attachMeasuredEnergy() async {
    final end = this.end!;
    final kcal = end.activeEnergyKcal;
    if (end.status != WatchSessionImporter._completed) return;
    if (kcal == null || !kcal.isFinite || kcal <= 0) return;
    final existing = await _repository.getSessionEnergy(sessionId);
    if (existing != null &&
        existing.source == SessionEnergy.sourceMeasured &&
        existing.activeKcal == kcal) {
      return;
    }
    final SessionEnergy energy;
    try {
      energy = SessionEnergy(
        sessionId: sessionId,
        activeKcal: kcal,
        source: SessionEnergy.sourceMeasured,
        bodyWeightKg: null,
        updatedAtMs: end.loggedAtMs,
      );
    } on ArgumentError {
      return;
    }
    if (await _repository.putSessionEnergy(energy)) {
      changed = true;
      summaryWritten = true;
    }
  }

  /// The route the wrist's completed end carried, stored with the session
  /// (plan 328, D-32805). Nothing is stored for an end that is not completed
  /// or carries no valid route; a re-delivered end changes nothing.
  Future<void> _attachRoute() async {
    final end = this.end!;
    final points = end.route;
    if (end.status != WatchSessionImporter._completed) return;
    if (points == null) return;
    final SessionRoute route;
    try {
      route = SessionRoute(
        sessionId: sessionId,
        startedAtMs: end.startedAtMs,
        points: points,
        updatedAtMs: end.loggedAtMs,
      );
    } on ArgumentError {
      return;
    }
    if (await _repository.putSessionRoute(route)) routeWritten = true;
  }

  /// The heart-rate series the wrist's completed end carried, stored with the
  /// session (plan 349, D-34905). Nothing is stored for an end that is not
  /// completed or carries no valid series; a re-delivered end changes nothing.
  Future<void> _attachHeartRate() async {
    final end = this.end!;
    final points = end.heartRate;
    if (end.status != WatchSessionImporter._completed) return;
    if (points == null) return;
    final SessionHeartRate series;
    try {
      series = SessionHeartRate(
        sessionId: sessionId,
        startedAtMs: end.startedAtMs,
        points: points,
        updatedAtMs: end.loggedAtMs,
      );
    } on ArgumentError {
      return;
    }
    if (await _repository.putSessionHeartRate(series)) heartRateWritten = true;
  }

  Future<void> _attachSetBlockSummary(_Key key, String effortId) async {
    final end = this.end!;
    for (final block in end.setBlocks) {
      if (block.sessionExerciseId != key.sessionExerciseId ||
          block.exerciseId != key.exerciseId) {
        continue;
      }
      await _attach(
        () => SensorSummary(
          sessionId: sessionId,
          scope: SensorSummary.scopeEffort,
          targetId: effortId,
          windowStartMs: block.startedAtMs,
          windowEndMs: block.endedAtMs,
          avgHeartRateBpm: block.avgHeartRateBpm,
          maxHeartRateBpm: block.maxHeartRateBpm,
          createdAtMs: end.loggedAtMs,
        ),
        when: true,
      );
    }
  }

  /// Stores a summary unless one is already there. A summary the model
  /// refuses (D-131: absence is never zero, the pair travels together) is a
  /// measurement the phone does not keep, never a reason to stop the import.
  Future<void> _attach(
    SensorSummary Function() build, {
    required bool when,
  }) async {
    if (!when) return;
    final SensorSummary summary;
    try {
      summary = build();
    } on ArgumentError {
      return;
    }
    if (await _repository.createSensorSummary(summary)) changed = true;
  }

  static Map<_Key, List<_Entry>> _byKey(List<_Entry> entries) {
    final grouped = <_Key, List<_Entry>>{};
    for (final entry in entries) {
      (grouped[entry.key] ??= []).add(entry);
    }
    for (final list in grouped.values) {
      list.sort(_Entry.compare);
    }
    return grouped;
  }
}

// -----------------------------------------------------------------------------
// Whose rows an imported effort holds (A-51)
// -----------------------------------------------------------------------------

/// One imported effort's rows as a pass finds them, told apart into the
/// importer's and the user's.
///
/// Every row the importer writes carries its entry's `loggedAt` as its
/// `createdAtMs` (A-40), which no edit through the phone changes; and while
/// nobody else has added to the effort, its entries sit in logged order. So a
/// row is the importer's when it carries the stamp of the entry that order
/// puts at its index, or of an entry not yet placed (rows a pass that did not
/// finish wrote); an instance is the importer's when its id is one the
/// importer gives a staged entry. Anything else was made by the user.
class _EffortRows {
  _EffortRows._({
    required this.holdsUserRows,
    required this.lastIndex,
    required String sessionId,
    required Map<int, List<EffortObservation>> byIndex,
    required Map<int, Set<int>> indicesByStamp,
    required Map<int, int> stagedPerStamp,
    required Map<String, int> instanceIndex,
    required Map<int, int> instancesAt,
  }) : _sessionId = sessionId,
       _byIndex = byIndex,
       _indicesByStamp = indicesByStamp,
       _stagedPerStamp = stagedPerStamp,
       _instanceIndex = instanceIndex,
       _instancesAt = instancesAt;

  /// Whether the effort holds a row or an instance the user made.
  final bool holdsUserRows;

  /// The highest position any row or instance of the effort holds, or -1.
  final int lastIndex;

  final String _sessionId;
  final Map<int, List<EffortObservation>> _byIndex;
  final Map<int, Set<int>> _indicesByStamp;
  final Map<int, int> _stagedPerStamp;
  final Map<String, int> _instanceIndex;
  final Map<int, int> _instancesAt;

  static Future<_EffortRows> read(
    WorkoutRepository repository, {
    required String sessionId,
    required String effortId,
    required List<_Entry> before,
    required List<_Entry> now,
  }) async {
    final placedIds = {for (final entry in before) entry.entryId};
    final laidOut = {
      for (var i = 0; i < before.length; i++) i: before[i].loggedAtMs,
    };
    final unplacedStamps = {
      for (final entry in now)
        if (!placedIds.contains(entry.entryId)) entry.loggedAtMs,
    };
    final staged = {
      for (final entry in [...before, ...now]) entry.entryId: entry,
    };
    final stagedPerStamp = <int, int>{};
    for (final entry in staged.values) {
      stagedPerStamp[entry.loggedAtMs] =
          (stagedPerStamp[entry.loggedAtMs] ?? 0) + 1;
    }
    final ownInstanceIds = {
      for (final entry in staged.values) ...{
        WatchSessionImporter.timedInstanceIdFor(sessionId, entry.entryId),
        WatchSessionImporter.roundInstanceIdFor(sessionId, entry.entryId),
      },
    };

    var holdsUserRows = false;
    var lastIndex = -1;
    final byIndex = <int, List<EffortObservation>>{};
    final indicesByStamp = <int, Set<int>>{};
    final grouped = _Pass._observationsByIndex(
      effortId,
      await repository.getEffortObservations(effortId),
    );
    for (final MapEntry(key: index, value: rows) in grouped.entries) {
      if (index > lastIndex) lastIndex = index;
      for (final (:observation, metricKey: _) in rows) {
        final stamp = observation.createdAtMs;
        (byIndex[index] ??= []).add(observation);
        (indicesByStamp[stamp] ??= {}).add(index);
        if (stamp != laidOut[index] && !unplacedStamps.contains(stamp)) {
          holdsUserRows = true;
        }
      }
    }

    final instanceIndex = <String, int>{};
    final instancesAt = <int, int>{};
    void instance(String id, int index) {
      if (index > lastIndex) lastIndex = index;
      instanceIndex[id] = index;
      instancesAt[index] = (instancesAt[index] ?? 0) + 1;
      if (!ownInstanceIds.contains(id)) holdsUserRows = true;
    }

    for (final timed in await repository.getTimedInstances(effortId)) {
      instance(timed.id, timed.entryIndex);
    }
    for (final round in await repository.getRoundInstances(effortId)) {
      instance(round.id, round.roundIndex);
    }

    return _EffortRows._(
      holdsUserRows: holdsUserRows,
      lastIndex: lastIndex,
      sessionId: sessionId,
      byIndex: byIndex,
      indicesByStamp: indicesByStamp,
      stagedPerStamp: stagedPerStamp,
      instanceIndex: instanceIndex,
      instancesAt: instancesAt,
    );
  }

  /// Where [entry]'s rows are: the one position holding rows with its stamp,
  /// when no other staged entry of the effort shares that stamp. Null when it
  /// has none, or they cannot be told apart from another entry's.
  int? indexOf(_Entry entry) {
    if (_stagedPerStamp[entry.loggedAtMs] != 1) return null;
    final indices = _indicesByStamp[entry.loggedAtMs];
    return indices != null && indices.length == 1 ? indices.single : null;
  }

  /// [entry]'s own rows — found by [indexOf], and carrying its stamp.
  List<EffortObservation> ownRowsOf(_Entry entry) {
    final index = indexOf(entry);
    if (index == null) return const [];
    return [
      for (final row in _byIndex[index] ?? const <EffortObservation>[])
        if (row.createdAtMs == entry.loggedAtMs) row,
    ];
  }

  /// Where a pass that did not finish already put [entry], which is not yet
  /// placed — so placing it again rewrites its own rows instead of adding a
  /// second copy. Null when it was never put anywhere, or when the position
  /// holds anything that might not be its own.
  ///
  /// Its own instance, written first, says where; a set has none, so a
  /// position holding its stamp is taken only when every row there holds
  /// exactly what the entry would write, which rewriting cannot change.
  int? unfinishedPlaceOf(_Entry entry) {
    bool onlyStamped(int index) =>
        (_byIndex[index] ?? const <EffortObservation>[]).every(
          (row) => row.createdAtMs == entry.loggedAtMs,
        );

    final instanceAt = _ownInstanceIndex(entry);
    if (instanceAt != null) {
      return (_instancesAt[instanceAt] ?? 0) == 1 && onlyStamped(instanceAt)
          ? instanceAt
          : null;
    }
    final index = indexOf(entry);
    if (index == null || (_instancesAt[index] ?? 0) != 0) return null;
    final rows = _byIndex[index] ?? const <EffortObservation>[];
    // A position written for an exercise without `load` has an extra-weight
    // row, which is how the check knows where the load went (52c D-2).
    final hasExtra = rows.any((row) => row.metricId == MetricIds.extraWeight);
    return rows.every(
          (row) => _holdsWhatItWrites(row, entry, hasExtra: hasExtra),
        )
        ? index
        : null;
  }

  static bool _holdsWhatItWrites(
    EffortObservation row,
    _Entry entry, {
    required bool hasExtra,
  }) {
    if (row.createdAtMs != entry.loggedAtMs) return false;
    return switch (row.metricId) {
      MetricIds.reps => row.valueInt == entry.reps,
      MetricIds.weight =>
        row.valueReal == (hasExtra ? 0.0 : (entry.loadKg ?? 0.0)),
      MetricIds.extraWeight => row.valueReal == (entry.loadKg ?? 0.0),
      _ => false,
    };
  }

  int? _ownInstanceIndex(_Entry entry) =>
      _instanceIndex[WatchSessionImporter.timedInstanceIdFor(
        _sessionId,
        entry.entryId,
      )] ??
      _instanceIndex[WatchSessionImporter.roundInstanceIdFor(
        _sessionId,
        entry.entryId,
      )];
}

// -----------------------------------------------------------------------------
// What the staged rows say
// -----------------------------------------------------------------------------

/// An effort's identity (D-134): the slot, the exercise and the phone's kind.
class _Key {
  const _Key(this.sessionExerciseId, this.exerciseId, this.effortKind);

  final String sessionExerciseId;
  final String exerciseId;
  final String effortKind;

  String effortId(String sessionId) => WatchSessionImporter.effortIdFor(
    sessionId,
    sessionExerciseId,
    exerciseId,
    effortKind,
  );

  @override
  bool operator ==(Object other) =>
      other is _Key &&
      other.sessionExerciseId == sessionExerciseId &&
      other.exerciseId == exerciseId &&
      other.effortKind == effortKind;

  @override
  int get hashCode => Object.hash(sessionExerciseId, exerciseId, effortKind);
}

/// One wrist effort entry as history will hold it: the event as the wrist
/// sent it, with the phone's live corrections applied (D-137).
class _Entry {
  _Entry._({
    required this.row,
    required this.key,
    required this.loggedAtMs,
    required this.reps,
    required this.loadKg,
    required this.startedAtMs,
    required this.endedAtMs,
    required this.measuredStartMs,
    required this.measuredEndMs,
    required this.pausedMs,
    required this.distanceMeters,
    required this.distanceSource,
    required this.extraLoadKg,
    required this.avgHeartRateBpm,
    required this.maxHeartRateBpm,
    required this.steps,
    required this.correctedAtMs,
  });

  final WatchInboxEntry row;
  final _Key key;
  final int loggedAtMs;
  final int? reps;
  final double? loadKg;

  /// The entry's window, corrections applied.
  final int? startedAtMs;
  final int? endedAtMs;

  /// The window the wrist measured its summary over: the event's own.
  final int? measuredStartMs;
  final int? measuredEndMs;
  final int pausedMs;
  final double? distanceMeters;

  /// Where the distance came from, as the wrist sent it. Null when the event
  /// carried no source, or carried one that is not a known value.
  final String? distanceSource;
  final double? extraLoadKg;
  final double? avgHeartRateBpm;
  final double? maxHeartRateBpm;
  final int? steps;

  /// Wire field → the staging time of the latest correction that set it.
  final Map<String, int> correctedAtMs;

  String get entryId => row.entryId;
  String get wireKind => row.kind;

  bool get hasSummary =>
      measuredStartMs != null &&
      measuredEndMs != null &&
      (avgHeartRateBpm != null || maxHeartRateBpm != null || steps != null);

  bool get windowCorrected =>
      correctedAtMs.containsKey('startedAt') ||
      correctedAtMs.containsKey('endedAt');

  /// A row's `updatedAtMs`: the entry's `loggedAt`, or the latest correction
  /// of [field] staged after it.
  int stampFor(String field) {
    final corrected = correctedAtMs[field];
    return corrected == null || corrected < loggedAtMs ? loggedAtMs : corrected;
  }

  int get windowStampMs {
    final a = stampFor('startedAt');
    final b = stampFor('endedAt');
    return a > b ? a : b;
  }

  /// Seconds of active time in the window: the window, less any pause.
  int activeSecs() {
    final ms = endedAtMs! - startedAtMs! - pausedMs;
    return ms <= 0 ? 0 : (ms / Duration.millisecondsPerSecond).round();
  }

  static int compare(_Entry a, _Entry b) {
    final byTime = a.loggedAtMs.compareTo(b.loggedAtMs);
    return byTime != 0 ? byTime : a.entryId.compareTo(b.entryId);
  }

  /// The entry [row] describes, or null when the row cannot be read — which
  /// the inbox's staging filter makes rare, and which leaves the row to be
  /// consumed without history rather than stop the pass.
  static _Entry? parse(WatchInboxEntry row, List<WatchInboxEntry> corrections) {
    final payload = row.payload;
    final loggedAtMs = _ms(payload['loggedAt']);
    final slot = payload['sessionExerciseId'];
    final exerciseId = payload['exerciseId'];
    if (loggedAtMs == null ||
        slot is! String ||
        slot.isEmpty ||
        exerciseId is! String ||
        exerciseId.isEmpty) {
      return null;
    }

    final effective = Map<String, dynamic>.of(payload);
    final correctedAtMs = <String, int>{};
    for (final correction in corrections) {
      final change = correction.payload;
      if (change['entryId'] != row.entryId) continue;
      final values = change['correction'];
      if (values is! Map) continue;
      for (final field in const ['reps', 'loadKg', 'startedAt', 'endedAt']) {
        final value = values[field];
        final valid = switch (field) {
          'reps' => value is int && value >= 1,
          // A correction to a band-assisted set carries its sign; below the
          // wire's floor it is refused rather than clamped (D-63).
          'loadKg' => value is num && value >= WireLimits.minLoadKg,
          _ => _ms(value) != null,
        };
        if (!valid) continue;
        effective[field] = value;
        final at = correctedAtMs[field];
        if (at == null || correction.receivedAtMs > at) {
          correctedAtMs[field] = correction.receivedAtMs;
        }
      }
    }

    final reps = effective['reps'];
    final startedAtMs = _ms(effective['startedAt']);
    final endedAtMs = _ms(effective['endedAt']);
    switch (row.kind) {
      case WatchInboxEntry.kindSet:
        if (reps is! int || reps < 1) return null;
      default:
        if (startedAtMs == null || endedAtMs == null) return null;
    }
    final pausedMs = payload['pausedMs'];

    return _Entry._(
      row: row,
      key: _Key(slot, exerciseId, WatchSessionImporter.effortKindFor(row.kind)),
      loggedAtMs: loggedAtMs,
      reps: reps is int ? reps : null,
      loadKg: _real(effective['loadKg']),
      startedAtMs: startedAtMs,
      endedAtMs: endedAtMs,
      measuredStartMs: _ms(payload['startedAt']),
      measuredEndMs: _ms(payload['endedAt']),
      pausedMs: pausedMs is int && pausedMs > 0 ? pausedMs : 0,
      distanceMeters: _real(payload['distanceMeters']),
      distanceSource: _knownDistanceSource(payload['distanceSource']),
      extraLoadKg: _real(payload['extraLoadKg']),
      avgHeartRateBpm: _real(payload['avgHeartRateBpm']),
      maxHeartRateBpm: _real(payload['maxHeartRateBpm']),
      steps: payload['steps'] is int ? payload['steps'] as int : null,
      correctedAtMs: correctedAtMs,
    );
  }
}

/// A set block's heart rate, as `session_end` carries it.
class _SetBlock {
  const _SetBlock({
    required this.sessionExerciseId,
    required this.exerciseId,
    required this.startedAtMs,
    required this.endedAtMs,
    required this.avgHeartRateBpm,
    required this.maxHeartRateBpm,
  });

  final String sessionExerciseId;
  final String exerciseId;
  final int startedAtMs;
  final int endedAtMs;
  final double? avgHeartRateBpm;
  final double? maxHeartRateBpm;
}

/// What the wrist's `session_end` says about the session.
class _End {
  const _End({
    required this.row,
    required this.loggedAtMs,
    required this.startedAtMs,
    required this.endedAtMs,
    required this.status,
    required this.modality,
    required this.followed,
    required this.avgHeartRateBpm,
    required this.maxHeartRateBpm,
    required this.activeEnergyKcal,
    required this.route,
    required this.heartRate,
    required this.setBlocks,
    this.clampedFromMs,
  });

  final WatchInboxEntry row;
  final int loggedAtMs;
  final int startedAtMs;
  final int endedAtMs;

  /// The instant the wrist's end named before this phone's bound shortened it
  /// (plan 174, D-17402), so the diagnostics log can say what was cut; null
  /// when the end arrived inside the bound.
  final int? clampedFromMs;
  final String status;
  final String? modality;

  /// True when the wrist only followed a session the phone started: the end
  /// carries its heart rate and nothing the phone lacks, plan 71.
  final bool followed;
  final double? avgHeartRateBpm;
  final double? maxHeartRateBpm;
  final List<_SetBlock> setBlocks;

  /// The active energy the wrist's workout measured over the whole session,
  /// in kilocalories, when it carried one (plan 134c, D-13463).
  final double? activeEnergyKcal;

  /// The route the end carried, parsed strictly (plan 328, D-32805); null
  /// when absent or invalid.
  final List<SessionRoutePoint>? route;

  /// The heart-rate series the end carried, parsed strictly (plan 349,
  /// D-34905); null when absent or invalid.
  final List<SessionHeartRatePoint>? heartRate;

  static _End? parse(WatchInboxEntry row, {required int nowMs}) {
    final payload = row.payload;
    final loggedAtMs = _ms(payload['loggedAt']);
    final startedAtMs = _ms(payload['startedAt']);
    final endedAtMs = _ms(payload['endedAt']);
    final status = payload['status'];
    if (loggedAtMs == null ||
        startedAtMs == null ||
        endedAtMs == null ||
        status is! String) {
      return null;
    }
    final modality = payload['modality'];
    final blocks = payload['setBlockHeartRates'];
    // Plan 164 (D-16401, D-16408): an arriving end is bounded by this phone's
    // clock at decision time, and never sits before the wrist's own start — a
    // frame that claims both stamps in the future imports as a zero-length
    // workout instead of a negative one. Plan 174 (D-17402): the raw instant
    // stays on the end, so a clamp can be named.
    final boundedEndMs = math.max(
      startedAtMs,
      math.min(endedAtMs, nowMs + kFutureEndClampMs),
    );
    return _End(
      row: row,
      loggedAtMs: loggedAtMs,
      startedAtMs: startedAtMs,
      endedAtMs: boundedEndMs,
      clampedFromMs: boundedEndMs == endedAtMs ? null : endedAtMs,
      status: status,
      modality: modality is String && modality.isNotEmpty ? modality : null,
      followed: payload['followed'] == true,
      avgHeartRateBpm: _real(payload['avgHeartRateBpm']),
      maxHeartRateBpm: _real(payload['maxHeartRateBpm']),
      activeEnergyKcal: _real(payload['activeEnergyKcal']),
      route: _routePoints(payload['route']),
      heartRate: _heartRatePoints(payload['heartRate']),
      setBlocks: [
        if (blocks is List)
          for (final block in blocks)
            if (block is Map) ?_setBlock(block.cast<String, dynamic>()),
      ],
    );
  }

  static _SetBlock? _setBlock(Map<String, dynamic> block) {
    final slot = block['sessionExerciseId'];
    final exerciseId = block['exerciseId'];
    final startedAtMs = _ms(block['startedAt']);
    final endedAtMs = _ms(block['endedAt']);
    if (slot is! String ||
        exerciseId is! String ||
        startedAtMs == null ||
        endedAtMs == null) {
      return null;
    }
    return _SetBlock(
      sessionExerciseId: slot,
      exerciseId: exerciseId,
      startedAtMs: startedAtMs,
      endedAtMs: endedAtMs,
      avgHeartRateBpm: _real(block['avgHeartRateBpm']),
      maxHeartRateBpm: _real(block['maxHeartRateBpm']),
    );
  }

  /// The wire's `route`, or null when it is absent or any part of it is not
  /// what the contract says (a list of 2 to 1000 `{tMs, lat, lon}` maps, `tMs`
  /// an integer of at least 0 and strictly increasing, coordinates finite and
  /// in range). A bad route is no route; the rest of the end imports as before.
  static List<SessionRoutePoint>? _routePoints(Object? raw) {
    if (raw is! List ||
        raw.length < SessionRoute.minPoints ||
        raw.length > SessionRoute.maxPoints) {
      return null;
    }
    final points = <SessionRoutePoint>[];
    int? previous;
    for (final item in raw) {
      if (item is! Map) return null;
      final tMs = item['tMs'];
      final lat = item['lat'];
      final lon = item['lon'];
      if (tMs is! int || lat is! num || lon is! num) return null;
      if (tMs < 0 || (previous != null && tMs <= previous)) return null;
      final latitude = lat.toDouble();
      final longitude = lon.toDouble();
      if (!latitude.isFinite ||
          !longitude.isFinite ||
          latitude < -90 ||
          latitude > 90 ||
          longitude < -180 ||
          longitude > 180) {
        return null;
      }
      previous = tMs;
      points.add(SessionRoutePoint(tMs: tMs, lat: latitude, lon: longitude));
    }
    return points;
  }

  /// The wire's `heartRate`, or null when it is absent or any part of it is not
  /// what the contract says (a list of 2 to 360 `{tMs, bpm}` maps, `tMs` an
  /// integer of at least 0 and not smaller than the one before, `bpm` finite
  /// from 1 to 300). A bad series is no series; the rest of the end imports as
  /// before.
  static List<SessionHeartRatePoint>? _heartRatePoints(Object? raw) {
    if (raw is! List ||
        raw.length < SessionHeartRate.minPoints ||
        raw.length > SessionHeartRate.maxPoints) {
      return null;
    }
    final points = <SessionHeartRatePoint>[];
    int? previous;
    for (final item in raw) {
      if (item is! Map) return null;
      final tMs = item['tMs'];
      final bpm = item['bpm'];
      if (tMs is! int || bpm is! num) return null;
      if (tMs < 0 || (previous != null && tMs < previous)) return null;
      final rate = bpm.toDouble();
      if (!rate.isFinite || rate < 1 || rate > 300) return null;
      previous = tMs;
      points.add(SessionHeartRatePoint(tMs: tMs, bpm: rate));
    }
    return points;
  }
}

int? _ms(Object? iso) => iso is String
    ? DateTime.tryParse(iso)?.toUtc().millisecondsSinceEpoch
    : null;

/// An instant as the diagnostics log reads it (plan 174, D-17402).
String _noteIso(int ms) =>
    DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();

/// Plan 174 (D-17402): the wrist's own start replaced the instant the phone's
/// row carried, and [path] names which branch made the correction.
void _noteStartCorrected(
  DiagnosticsLog? diagnostics,
  String sessionId, {
  required int from,
  required int to,
  required String path,
}) {
  diagnostics?.note(
    'session_start_corrected',
    session: sessionId,
    detail: 'from=${_noteIso(from)} to=${_noteIso(to)} path=$path',
  );
}

double? _real(Object? value) =>
    value is num && value.isFinite ? value.toDouble() : null;

/// The wire's `distanceSource` when it names one of the sources a distance row
/// may carry, and null otherwise (D-334). An unknown value never reaches a
/// row, where it would be refused at construction (D-311).
String? _knownDistanceSource(Object? value) =>
    value is String && EffortObservation.valueSources.contains(value)
    ? value
    : null;
