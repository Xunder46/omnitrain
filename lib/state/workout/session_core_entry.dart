part of 'session_core.dart';

/// One item of the list an exercise moves within (plan 343): a block with the
/// efforts it holds, or one loose exercise. [primary] is the index the list
/// sorts by; [secondary] carries the block-internal order only the block
/// branch sorts by.
typedef _OrderItem =
    ({
      String id,
      bool isBlock,
      int primary,
      int? secondary,
      List<SegmentEffort> efforts,
    });

extension SessionCoreEntryMethods on SessionCore {
  Future<String> addExerciseToSession(
    Exercise exercise, {
    String? chosenMetric,
    String? effortKindOverride,
    String? segmentId,
  }) async {
    if (_segments.isEmpty) return '';

    _clearError();

    try {
      final segment = segmentId != null
          ? _segments.firstWhere(
              (s) => s.id == segmentId,
              orElse: () => _segments.first,
            )
          : _segments.first;
      final now = _clock().millisecondsSinceEpoch;

      String effortKind;
      if (effortKindOverride != null) {
        effortKind = effortKindOverride;
      } else if (_currentModalityConfig != null &&
          _currentSession?.modality != null) {
        effortKind = _currentModalityConfig!.effortKind;
      } else if (chosenMetric != null) {
        effortKind = ModalityConfig.effortKindFromMetric(chosenMetric);
      } else {
        effortKind = 'set';
      }

      // Hydrate through the repository so the cached exercise carries the
      // canonical capabilities (matches how the exercise browser presents
      // them). The caller's Exercise is used as a fallback if the id is not
      // yet known to the repository.
      final hydrated =
          (await _repository.getExerciseById(exercise.id)) ?? exercise;
      _exerciseCache[exercise.id] = hydrated;

      final currentEfforts = _efforts[segment.id] ?? [];
      final effortId = 'effort-$now-${currentEfforts.length}';
      final effort = SegmentEffort(
        id: effortId,
        segmentId: segment.id,
        orderIndex: currentEfforts.length,
        effortKind: effortKind,
        exerciseId: exercise.id,
        createdAtMs: now,
        updatedAtMs: now,
      );

      await _repository.createEffort(effort);
      final stored = await _storedEffort(segment.id, effortId);
      _efforts.putIfAbsent(segment.id, () => []).add(stored ?? effort);

      await addEntry(effortId, fromHistory: true);

      _notify();
      return effortId;
    } catch (e) {
      _setError('Failed to add exercise: $e');
      return '';
    }
  }

  /// The effort as the store holds it now (plan 344), so the cache carries the
  /// indexes the store assigned; null when it cannot be read.
  Future<SegmentEffort?> _storedEffort(
    String segmentId,
    String effortId,
  ) async {
    try {
      for (final e in await _repository.getSegmentEfforts(segmentId)) {
        if (e.id == effortId) return e;
      }
    } catch (_) {}
    return null;
  }

  /// Appends [efforts] to the segment each one names, then notifies once
  /// (D-94).
  ///
  /// This is the write a wrist snapshot's add-only reconcile runs: the phone's
  /// ladder grows by the slots the wrist added, and nothing else moves. The
  /// session's `status` and position are untouched, and no timer is cleared —
  /// it never calls [loadSessionData] or `clearAll`, so every running rest and
  /// timed timer survives. Nothing is written for a session the phone is not
  /// holding, or for an empty list.
  ///
  /// A failed append is reported on the state's own error channel — a UI-level
  /// error the session screens show — and does not reach the watch graph's
  /// failure hook; because the caller marks a slot seen before it is written,
  /// nothing retries it for the rest of this run.
  Future<void> appendSessionSlots(
    List<SegmentEffort> efforts, {
    required String sessionId,
  }) async {
    if (efforts.isEmpty || _currentSession?.id != sessionId) return;

    _clearError();

    try {
      for (final effort in efforts) {
        await _repository.createEffort(effort);
        _efforts.putIfAbsent(effort.segmentId, () => []).add(effort);

        // A slot the wrist added names an exercise this state has never read:
        // without the cache entry the session screens render the slot's title
        // as the summary builder's fallback until the session is reopened
        // (the same fill `loadSessionData` and `refreshEfforts` do).
        if (effort.exerciseId != null &&
            !_exerciseCache.containsKey(effort.exerciseId)) {
          final exercise = await _repository.getExerciseById(
            effort.exerciseId!,
          );
          if (exercise != null) _exerciseCache[effort.exerciseId!] = exercise;
        }
        await seedFirstEntry(effort.id, notify: false);
      }

      _watchRefreshRevision++;
      _notify();
    } catch (e) {
      _setError('Failed to append session slots: $e');
    }
  }

  /// Gives an effort its first entry when it holds none.
  ///
  /// A slot adopted off the watch arrives with no entries, unlike an exercise
  /// the phone adds itself; without one the session screen reads "Set 1 of 0"
  /// (or "Interval 1 of 0"), the exercise cannot be removed, and a timer the
  /// watch starts has nothing to land on. A set effort gets one unlogged set,
  /// which the wrist's first logged set fills (D-4) rather than adding a
  /// second. Safe to call twice: an effort that already holds an entry is
  /// untouched.
  ///
  /// [atMs] stamps the seeded rows; a caller with its own clock passes it so
  /// the rows it adopts carry one time (the default is the real clock).
  /// [notify] false leaves the notification to a caller that sends one for the
  /// whole change.
  Future<void> seedFirstEntry(
    String effortId, {
    int? atMs,
    bool notify = true,
  }) async {
    final effort = _findEffort(effortId);
    if (effort == null) return;

    final held = switch (effort.effortKind) {
      'round' => _timerManager.getRoundsForEffort(effortId).length,
      'timed' ||
      'drill' => _timerManager.getTimedInstancesForEffort(effortId).length,
      _ => (_observations[effortId] ?? const <EffortObservation>[]).length,
    };
    if (held != 0) return;

    await addEntry(effortId, atMs: atMs, notify: notify);
  }

  Future<void> addEntry(
    String effortId, {
    Map<String, dynamic>? previousValues,
    int? atMs,
    bool notify = true,
    bool fromHistory = false,
  }) async {
    _clearError();

    try {
      final effort = _findEffort(effortId);
      if (effort == null) {
        _setError('Effort not found');
        return;
      }

      final now = atMs ?? _clock().millisecondsSinceEpoch;
      final existingObservations =
          _observations[effortId] ?? <EffortObservation>[];
      // Every kind of new entry is numbered above every number the effort
      // holds (D-325), so an add after a delete can never land on a stored
      // row the way a count-based index did (F-5).
      final entryNumber = EntryRows.nextNumber(existingObservations);

      final existingEntryCount = effort.effortKind == 'round'
          ? _timerManager.getRoundsForEffort(effortId).length
          : ((effort.effortKind == 'timed' || effort.effortKind == 'drill')
                ? _timerManager.getTimedInstancesForEffort(effortId).length
                : existingObservations
                      .where((o) => o.metricId == MetricIds.reps)
                      .length);
      if (existingEntryCount >= WorkoutConstants.maxEntriesPerEffort) {
        return;
      }

      if (effort.effortKind == 'round') {
        final existingRounds = _timerManager.getRoundsForEffort(effortId);
        final exerciseDefault =
            _exerciseCache[effort.exerciseId]?.defaultRoundDurationSecs;
        final previousDuration = existingRounds.isNotEmpty
            ? existingRounds.last.plannedDurationSecs
            : (previousValues?['round-duration'] as int?) ??
                  exerciseDefault ??
                  WorkoutConstants.defaultRoundDurationSecs;
        await _timerManager.addRound(
          effortId,
          plannedDurationSecs: previousDuration,
        );
        return;
      }

      if (effort.effortKind == 'timed' || effort.effortKind == 'drill') {
        final targetDuration = (previousValues?['duration'] as int?) ?? 0;

        await _timerManager.addTimedEntry(
          effortId,
          targetDurationSecs: targetDuration,
        );

        final extraWeightKg =
            (previousValues?['extra-weight'] as double?) ?? 0.0;
        // A new timed entry starts at zero metres with no source: a distance
        // is something someone enters, never something carried forward
        // (D-701, D-702).
        final obsToCreate = effort.effortKind == 'timed'
            ? LoggedEntryRows.timedObservations(
                effortId: effortId,
                entryIndex: entryNumber,
                distanceMeters: 0.0,
                extraWeightKg: extraWeightKg,
                atMs: now,
              )
            : LoggedEntryRows.drillObservations(
                effortId: effortId,
                entryIndex: entryNumber,
                extraWeightKg: extraWeightKg,
                atMs: now,
              );
        for (final obs in obsToCreate) {
          await _repository.createObservation(obs);
        }
        _observations.putIfAbsent(effortId, () => []).addAll(obsToCreate);

        if (notify) _notify();
        return;
      }

      // Plan 250: an entry the caller did not seed from a previous set starts
      // from the same-numbered set of the last finished workout of the exercise.
      var seed = previousValues;
      if (fromHistory && seed == null && effort.effortKind == 'set') {
        seed = await _lastTimeValues(effort, existingEntryCount);
      }

      final observations = <EffortObservation>[];

      switch (effort.effortKind) {
        case 'set':
          final hasLoad =
              _exerciseCache[effort.exerciseId]?.capabilities.contains(
                'load',
              ) ??
              false;
          observations.addAll(
            LoggedEntryRows.setObservations(
              effortId: effortId,
              entryIndex: entryNumber,
              reps: (seed?['reps'] as int?) ?? 10,
              weightKg: (seed?['weight'] as double?) ?? 0.0,
              exerciseHasLoad: hasLoad,
              extraWeightKg: (seed?['extra-weight'] as double?) ?? 0.0,
              atMs: now,
            ),
          );
          break;
        default:
          observations.add(
            EffortObservation(
              id: LoggedEntryRows.observationId(effortId, entryNumber, 'reps'),
              effortId: effortId,
              metricId: MetricIds.reps,
              unitId: MetricIds.unitReps,
              valueInt: 10,
              createdAtMs: now,
              updatedAtMs: now,
            ),
          );
      }

      for (final obs in observations) {
        await _repository.createObservation(obs);
      }

      _observations.putIfAbsent(effortId, () => []).addAll(observations);

      if (notify) _notify();
    } catch (e) {
      _setError('Failed to add entry: $e');
    }
  }

  /// Set number [entryIndex] (0-based) of the last finished workout of the
  /// effort's exercise, clamped to its final set, as `{'reps', 'weight'}` (kg);
  /// null when there is no earlier workout or the lookup fails: a missing
  /// history never fails an add (plan 250 D-25001, D-25004).
  Future<Map<String, dynamic>?> _lastTimeValues(
    SegmentEffort effort,
    int entryIndex,
  ) async {
    final exerciseId = effort.exerciseId;
    final session = _currentSession;
    if (exerciseId == null || session == null) return null;
    try {
      if (_lastPerformanceSessionId != session.id) {
        _lastPerformance = LastPerformanceService(
          _repository,
          cacheHistory: true,
        );
        _lastPerformanceSessionId = session.id;
      }
      final last = await _lastPerformance!.lastSetsFor(
        exerciseId,
        excludeSessionId: session.id,
      );
      if (last == null || last.sets.isEmpty) return null;
      final index = entryIndex < last.sets.length
          ? entryIndex
          : last.sets.length - 1;
      final set = last.sets[index];
      return {'reps': set.reps, 'weight': set.weightKg};
    } catch (_) {
      return null;
    }
  }

  Future<void> updateEntryValue(
    String effortId,
    int entryIndex,
    String metricKey,
    dynamic value,
  ) async {
    _clearError();

    try {
      final effort = _findEffort(effortId);
      if (effort == null) return;

      if (metricKey == 'round-duration' && effort.effortKind == 'round') {
        await _timerManager.updateRoundPlannedDuration(
          effortId,
          entryIndex,
          value as int,
        );
        return;
      }

      if (metricKey == 'duration' &&
          (effort.effortKind == 'timed' || effort.effortKind == 'drill')) {
        await _timerManager.updateTimedTargetDuration(
          effortId,
          entryIndex,
          value as int,
        );
        return;
      }

      final observations = _observations[effortId];
      if (observations == null) return;

      final metricId = MetricIds.keyToMetricId[metricKey];
      if (metricId == null) return;

      final obsIndex = _rowIndexEntryOwns(
        effort,
        observations,
        metricId,
        entryIndex,
      );

      if (obsIndex >= 0) {
        final oldObs = observations[obsIndex];
        final shouldClearSkipMarker =
            metricKey == 'reps' && value is int && value > 0;
        final newReal = (value is double) ? value : oldObs.valueReal;
        final newObs = EffortObservation(
          id: oldObs.id,
          effortId: oldObs.effortId,
          metricId: oldObs.metricId,
          unitId: oldObs.unitId,
          valueInt: (value is int) ? value : oldObs.valueInt,
          valueReal: newReal,
          valueText: (value is String) ? value : oldObs.valueText,
          valueBool: shouldClearSkipMarker
              ? false
              : ((value is bool) ? value : oldObs.valueBool),
          valueSource: _sourceAfterWrite(
            oldObs.metricId,
            newReal,
            oldObs.valueSource,
          ),
          rpeRating: oldObs.rpeRating,
          restDurationMs: oldObs.restDurationMs,
          createdAtMs: oldObs.createdAtMs,
          updatedAtMs: _clock().millisecondsSinceEpoch,
        );

        await _repository.updateObservation(newObs);
        observations[obsIndex] = newObs;

        _notify();
      } else if (metricKey == 'extra-weight') {
        final now = _clock().millisecondsSinceEpoch;
        final number = effort.effortKind == 'set'
            // A set's row joins the set it was entered for, by that set's own
            // number (D-325), so a gap left by an old delete cannot move it to
            // another set.
            ? _setNumberAt(observations, entryIndex) ??
                  EntryRows.nextNumber(observations)
            // A hold's or a timed entry's row is the k-th of its metric, so its
            // missing predecessors are filled first and it is numbered past
            // every stored row — never onto one (F-4).
            : await _fillEntriesBefore(
                paired: EntryRows.companions(
                  rows: observations,
                  metricId: metricId,
                  entryCount: _timerManager
                      .getTimedInstancesForEffort(effortId)
                      .length,
                ),
                entryIndex: entryIndex,
                observations: observations,
                buildRow: (position) => _newExtraWeightRow(
                  effortId: effortId,
                  number: position,
                  value: 0.0,
                  atMs: now,
                ),
              );

        final newObservation = _newExtraWeightRow(
          effortId: effortId,
          number: number,
          value: value is double ? value : (value as num).toDouble(),
          atMs: now,
        );

        await _repository.createObservation(newObservation);
        observations.add(newObservation);
        _notify();
      }
    } catch (e) {
      _setError('Failed to update entry: $e');
    }
  }

  /// The source a write leaves on a distance row (D-311, D-334): the one the
  /// row already carries, or `entered` for a value a person wrote. A zero
  /// distance carries none, which is how a distance is removed — the same rule
  /// the distance dialog's own write follows.
  ///
  /// Every other metric carries no source at all, so its row is returned as
  /// it was.
  static String? _sourceAfterWrite(
    String metricId,
    double? metres,
    String? stored,
  ) {
    if (metricId != MetricIds.distance) return stored;
    if ((metres ?? 0) <= 0) return null;
    return stored ?? EffortObservation.sourceEntered;
  }

  /// Added load in kilograms, named for [number] as every writer names it.
  EffortObservation _newExtraWeightRow({
    required String effortId,
    required int number,
    required double value,
    required int atMs,
  }) => EffortObservation(
    id: LoggedEntryRows.observationId(effortId, number, 'extra-weight'),
    effortId: effortId,
    metricId: MetricIds.extraWeight,
    unitId: MetricIds.unitKg,
    valueReal: value,
    createdAtMs: atMs,
    updatedAtMs: atMs,
  );

  /// Gives every entry before [entryIndex] that holds no row of its own a
  /// zero-valued one, numbered upward, and returns the number the caller's own
  /// row takes (D-313's filling, D-325's numbering).
  ///
  /// [paired] is the entry-to-row pairing of the metric being written; a run of
  /// rows is what makes the caller's row the k-th of that metric, so a value
  /// typed on a later entry cannot land on an earlier one.
  Future<int> _fillEntriesBefore({
    required List<EffortObservation?> paired,
    required int entryIndex,
    required List<EffortObservation> observations,
    required EffortObservation Function(int number) buildRow,
  }) async {
    var number = EntryRows.nextNumber(observations);
    for (var i = 0; i < entryIndex && i < paired.length; i++) {
      if (paired[i] != null) continue;
      final filled = buildRow(number);
      number++;
      await _repository.createObservation(filled);
      observations.add(filled);
    }
    return number;
  }

  /// Writes the distance of one entry, in metres (D-307, D-313).
  ///
  /// A value greater than zero is stored as given, with source `entered`; zero
  /// stores 0.0 with no source, which is how a distance is removed. An
  /// existing row keeps its id and `createdAtMs` and gets a new `updatedAtMs`.
  ///
  /// [entryIndex] is the entry's position among the effort's entries: its
  /// timed instances. An effort that is not timed has no distance entries, so
  /// there is nothing to write (D-703).
  Future<void> setEntryDistance(
    String effortId,
    int entryIndex,
    double metres,
  ) async {
    _clearError();

    try {
      await _writeEntryDistance(effortId, entryIndex, metres);
    } catch (e) {
      _setError('Failed to set distance: $e');
    }
  }

  /// An effort's distance entries, each with its own row or none (D-328).
  ///
  /// The Summary builds its DISTANCE rows from this, and every distance write
  /// addresses the same list, so a row on screen and the row an edit lands on
  /// are the same entry. Only a `timed` effort has distance entries: a
  /// distance belongs to a timed entry, and a row stored on another kind is
  /// not one (D-703).
  List<DistanceEntry> getEffortDistanceEntries(String effortId) {
    final effort = _findEffort(effortId);
    if (effort == null) return const [];
    if (effort.effortKind != 'timed') return const <DistanceEntry>[];
    return EntryRows.distanceEntries(
      rows: _observations[effortId] ?? const <EffortObservation>[],
      instanceCount: _timerManager.getTimedInstancesForEffort(effortId).length,
    );
  }

  /// Records the distance an entry already holds as entered, keeping the
  /// stored metres exactly (D-307). Confirming the value the dialog pre-filled
  /// is what turns an estimate into a confirmed entry; an entry with no
  /// distance has nothing to confirm and is left alone.
  Future<void> confirmEntryDistance(String effortId, int entryIndex) async {
    _clearError();

    try {
      final entries = getEffortDistanceEntries(effortId);
      if (entryIndex < 0 || entryIndex >= entries.length) return;

      final stored = entries[entryIndex].row;
      if (stored == null) return;

      await _writeEntryDistance(effortId, entryIndex, stored.valueReal ?? 0.0);
    } catch (e) {
      _setError('Failed to set distance: $e');
    }
  }

  Future<void> _writeEntryDistance(
    String effortId,
    int entryIndex,
    double metres,
  ) async {
    final observations = _observations[effortId];
    if (observations == null) return;

    final entries = getEffortDistanceEntries(effortId);
    if (entryIndex < 0 || entryIndex >= entries.length) return;

    final now = _clock().millisecondsSinceEpoch;
    final hasDistance = metres > 0;

    // Every entry before the edited one that has no row yet gets a
    // zero-valued row with no source, so the row the edit writes is the k-th
    // and lands on the entry the user chose (D-313).
    final number = await _fillEntriesBefore(
      paired: [for (final entry in entries) entry.row],
      entryIndex: entryIndex,
      observations: observations,
      buildRow: (position) =>
          _newDistanceRow(effortId: effortId, number: position, atMs: now),
    );

    final stored = entries[entryIndex].row;
    if (stored == null) {
      final created = _newDistanceRow(
        effortId: effortId,
        number: number,
        atMs: now,
        metres: hasDistance ? metres : 0.0,
        source: hasDistance ? EffortObservation.sourceEntered : null,
      );
      await _repository.createObservation(created);
      observations.add(created);
    } else {
      final updated = EffortObservation(
        id: stored.id,
        effortId: stored.effortId,
        metricId: stored.metricId,
        unitId: stored.unitId,
        valueInt: stored.valueInt,
        valueReal: hasDistance ? metres : 0.0,
        valueText: stored.valueText,
        valueBool: stored.valueBool,
        valueSource: hasDistance ? EffortObservation.sourceEntered : null,
        rpeRating: stored.rpeRating,
        restDurationMs: stored.restDurationMs,
        createdAtMs: stored.createdAtMs,
        updatedAtMs: now,
      );
      await _repository.updateObservation(updated);
      final index = observations.indexWhere((o) => o.id == stored.id);
      if (index >= 0) observations[index] = updated;
    }

    _notify();
  }

  /// A distance row named as every writer names one
  /// (`obs-<effortId>-<n>-distance`). [number] comes from the effort's own
  /// rows (D-325), so a new row never takes an id a stored row holds and no
  /// suffix is ever minted.
  EffortObservation _newDistanceRow({
    required String effortId,
    required int number,
    required int atMs,
    double metres = 0.0,
    String? source,
  }) => EffortObservation(
    id: LoggedEntryRows.observationId(effortId, number, 'distance'),
    effortId: effortId,
    metricId: MetricIds.distance,
    unitId: MetricIds.unitMeters,
    valueReal: metres,
    valueSource: source,
    createdAtMs: atMs,
    updatedAtMs: atMs,
  );

  Future<void> markSetSkipped(String effortId, int entryIndex) async {
    _clearError();
    try {
      final observations = _observations[effortId];
      final effort = _findEffort(effortId);
      if (observations == null || effort == null) return;

      final repsId = MetricIds.keyToMetricId['reps'];
      if (repsId == null) return;

      final obsIndex = _rowIndexEntryOwns(
        effort,
        observations,
        repsId,
        entryIndex,
      );
      if (obsIndex < 0) return;

      final oldObs = observations[obsIndex];
      final newObs = EffortObservation(
        id: oldObs.id,
        effortId: oldObs.effortId,
        metricId: oldObs.metricId,
        unitId: oldObs.unitId,
        valueInt: 0,
        valueReal: oldObs.valueReal,
        valueText: oldObs.valueText,
        valueBool: true,
        valueSource: oldObs.valueSource,
        rpeRating: oldObs.rpeRating,
        restDurationMs: oldObs.restDurationMs,
        createdAtMs: oldObs.createdAtMs,
        updatedAtMs: _clock().millisecondsSinceEpoch,
      );
      await _repository.updateObservation(newObs);
      observations[obsIndex] = newObs;
      _notify();
    } catch (e) {
      _setError('Failed to mark set as skipped: $e');
    }
  }

  /// The index in [rows] of the row entry [entryIndex] owns for [metricId]
  /// (D-324), or -1 when the entry holds none.
  ///
  /// Every entry is addressed by its number: a `timed` or `drill` entry owns
  /// its own companion row, and any other kind owns the row of the set numbered
  /// *k*. There is no positional fallback (D-706).
  int _rowIndexEntryOwns(
    SegmentEffort effort,
    List<EffortObservation> rows,
    String metricId,
    int entryIndex,
  ) {
    final EffortObservation? owned;
    if (effort.effortKind == 'timed' || effort.effortKind == 'drill') {
      final paired = EntryRows.companions(
        rows: rows,
        metricId: metricId,
        entryCount: _timerManager.getTimedInstancesForEffort(effort.id).length,
      );
      owned = entryIndex < paired.length ? paired[entryIndex] : null;
    } else {
      owned = _setRowsAt(rows, entryIndex)?.rowFor(metricId);
    }

    final row = owned;
    if (row == null) return -1;
    return rows.indexWhere((candidate) => candidate.id == row.id);
  }

  /// Set entry [entryIndex] (D-324), or null when the effort holds none.
  SetRows? _setRowsAt(List<EffortObservation> rows, int entryIndex) {
    final groups = EntryRows.setGroups(rows);
    if (entryIndex < 0 || entryIndex >= groups.length) return null;
    return groups[entryIndex];
  }

  /// The number set entry [entryIndex] carries (D-324), or null when the
  /// effort has no such entry or cannot be read that way.
  int? _setNumberAt(List<EffortObservation> rows, int entryIndex) =>
      _setRowsAt(rows, entryIndex)?.number;

  Future<void> deleteEntry(String effortId, int entryIndex) async {
    _clearError();

    try {
      final effort = _findEffort(effortId);
      if (effort == null) return;

      // D-1: whichever kind the entry was, the rest that marked it goes with it
      // and every rest above it moves down one, or the deleted entry comes back
      // as logged on the next load. A delete that found no such entry leaves the
      // rests alone.
      if (effort.effortKind == 'round') {
        if (await _timerManager.deleteRound(effortId, entryIndex)) {
          await _timerManager.rekeyEntryRestsAfterDelete(effortId, entryIndex);
        }
        return;
      }

      if (effort.effortKind == 'timed' || effort.effortKind == 'drill') {
        if (await _timerManager.deleteTimedEntry(effortId, entryIndex)) {
          await _timerManager.rekeyEntryRestsAfterDelete(effortId, entryIndex);
        }
        return;
      }

      final observations = _observations[effortId];
      if (observations == null) return;

      // D-326: exactly the rows of the set the caller chose — the k-th group,
      // not the rows whose id happens to start with the display position. An
      // entry is addressed by its number, so there is no positional fallback
      // (D-706).
      final group = _setRowsAt(observations, entryIndex);
      if (group == null) return;

      final doomed = {for (final row in group.rows) row.id};
      for (final id in doomed) {
        await _repository.deleteObservation(id);
      }
      observations.removeWhere((row) => doomed.contains(row.id));
      await _timerManager.rekeyEntryRestsAfterDelete(effortId, entryIndex);
      _notify();
    } catch (e) {
      _setError('Failed to delete entry: $e');
    }
  }

  Future<void> removeExerciseFromSession(String effortId) async {
    _clearError();

    try {
      await _repository.deleteEffort(effortId);

      _observations.remove(effortId);
      _timerManager.removeEffort(effortId);
      for (final effortList in _efforts.values) {
        effortList.removeWhere((e) => e.id == effortId);
      }

      _notify();
    } catch (e) {
      _setError('Failed to remove exercise: $e');
    }
  }

  /// Moves an exercise one place earlier ([delta] -1) or later (+1) among the
  /// items beside it (plan 270): inside a block, among that block's exercises;
  /// outside any block, among the blocks and loose exercises of the list.
  /// Positions are renumbered 0..n-1 in the order the list shows them, which
  /// also settles any legacy ties. Returns false when there is nothing to move
  /// or the write failed.
  Future<bool> moveExercise(String effortId, int delta) async {
    if (delta != -1 && delta != 1) return false;
    final moving = _findEffort(effortId);
    if (moving == null) return false;

    try {
      final fresh = [for (final list in _efforts.values) ...list];
      final located = _orderedItemsFor(moving, fresh);
      if (located.from == -1) return false;
      return moveExerciseTo(effortId, located.from + delta);
    } catch (e) {
      _setError('Failed to move exercise: $e');
      return false;
    }
  }

  /// Moves an exercise to position [toIndex] of the list it sits in (plan
  /// 343): inside a block, that block's exercises; outside any block, the
  /// top-level items where a block counts as one item. The list is built
  /// from the in-memory efforts of every segment — the list the session
  /// screen shows (a routine-started session has one segment per routine
  /// block and its top-level list spans them all), re-sorted in the same
  /// canonical order the screen sorts by; the cache can differ from the
  /// store's stored indices until the next reload, and a move rewrites
  /// the moved group's indices in both.
  /// One renumber per call, never one per step. Returns false and writes
  /// nothing for an unknown id, an out-of-range index, or [toIndex] equal to
  /// the exercise's current index, or when the write failed.
  Future<bool> moveExerciseTo(String effortId, int toIndex) async {
    final moving = _findEffort(effortId);
    if (moving == null) return false;
    _clearError();

    try {
      final fresh = [for (final list in _efforts.values) ...list];
      final located = _orderedItemsFor(moving, fresh);
      if (located.from == -1) return false;
      if (toIndex == located.from ||
          toIndex < 0 ||
          toIndex >= located.items.length) {
        return false;
      }
      final items = [...located.items];
      items.insert(toIndex, items.removeAt(located.from));
      final inBlock = moving.blockId != null;

      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        if (item.isBlock) {
          final block = _blockManager
              .getSessionBlocks()
              .firstWhere((b) => b.id == item.id);
          if ((block.topLevelOrderIndex ?? block.orderIndex) != i) {
            await _blockManager.updateSessionBlock(
              SessionBlock(
                id: block.id,
                sessionId: block.sessionId,
                name: block.name,
                orderIndex: block.orderIndex,
                topLevelOrderIndex: i,
                createdAtMs: block.createdAtMs,
                updatedAtMs: DateTime.now().millisecondsSinceEpoch,
              ),
            );
          }
          // A block's exercises carry its top-level place.
          for (final inside in item.efforts) {
            await _writeEffort(inside, top: i);
          }
        } else if (inBlock) {
          await _writeEffort(item.efforts.single, inBlock: i);
        } else {
          await _writeEffort(item.efforts.single, top: i);
        }
      }
      _notify();
      return true;
    } catch (e) {
      _setError('Failed to move exercise: $e');
      return false;
    }
  }

  /// The effort's top-level place, as the list sorts by it.
  int _effortTop(SegmentEffort e) => e.topLevelOrderIndex ?? e.orderIndex;

  /// The effort's place inside its block, as the list sorts by it.
  int _effortBlock(SegmentEffort e) => e.blockOrderIndex ?? e.orderIndex;

  /// The items of the list the exercise [moving] sits in, in the same
  /// canonical order the screen sorts by, and the index [moving]'s own
  /// item holds there. [efforts] is the in-memory efforts of every
  /// segment — the list the session screen shows (a routine-started
  /// session has one segment per routine block and its top-level list
  /// spans them all); the cache can differ from the store's stored
  /// indices until the next reload, and a move rewrites the moved
  /// group's indices in both. Inside a block, the list is that block's
  /// exercises, sorted by block order, then top-level order, then id;
  /// outside any block it is the top-level items — blocks and loose
  /// exercises together, sorted by top-level order, a block after a loose
  /// exercise on a tie, then id (plan 270).
  ({List<_OrderItem> items, int from}) _orderedItemsFor(
    SegmentEffort moving,
    List<SegmentEffort> efforts,
  ) {
    if (moving.blockId != null) {
      final items =
          <_OrderItem>[
            for (final e in efforts.where((e) => e.blockId == moving.blockId))
              (
                id: e.id,
                isBlock: false,
                primary: _effortBlock(e),
                secondary: _effortTop(e),
                efforts: <SegmentEffort>[e],
              ),
          ]..sort(_compareOrderItems);
      return (items: items, from: items.indexWhere((i) => i.id == moving.id));
    }

    final blocks = _blockManager.getSessionBlocks();
    final items =
        <_OrderItem>[
          for (final b in blocks)
            (
              id: b.id,
              isBlock: true,
              primary: b.topLevelOrderIndex ?? b.orderIndex,
              secondary: null,
              efforts: [for (final e in efforts.where((e) => e.blockId == b.id)) e],
            ),
          for (final e in efforts.where((e) => e.blockId == null))
            (
              id: e.id,
              isBlock: false,
              primary: _effortTop(e),
              secondary: null,
              efforts: <SegmentEffort>[e],
            ),
        ]..sort(_compareOrderItems);
    return (
      items: items,
      from: items.indexWhere((i) => !i.isBlock && i.id == moving.id),
    );
  }

  /// One ordering for both branches: [primary] first, then the block-internal
  /// [secondary] only the block branch sorts by, then a block after a loose
  /// exercise, then id. Each branch leaves the other's keys uniform, so no
  /// tie-break it does not use ever fires.
  int _compareOrderItems(_OrderItem a, _OrderItem b) {
    final byPrimary = a.primary.compareTo(b.primary);
    if (byPrimary != 0) return byPrimary;
    final bySecondary = (a.secondary ?? 0).compareTo(b.secondary ?? 0);
    if (bySecondary != 0) return bySecondary;
    if (a.isBlock != b.isBlock) return a.isBlock ? 1 : -1;
    return a.id.compareTo(b.id);
  }

  /// Writes [e]'s new positions; no write at all when none changed.
  Future<void> _writeEffort(
    SegmentEffort e, {
    int? top,
    int? inBlock,
  }) async {
    final next = SegmentEffort(
      id: e.id,
      segmentId: e.segmentId,
      orderIndex: e.blockId == null
          ? (top ?? e.orderIndex)
          : (inBlock ?? e.orderIndex),
      topLevelOrderIndex: top ?? e.topLevelOrderIndex,
      blockOrderIndex: e.blockId == null
          ? null
          : (inBlock ?? e.blockOrderIndex),
      effortKind: e.effortKind,
      exerciseId: e.exerciseId,
      note: e.note,
      blockId: e.blockId,
      createdAtMs: e.createdAtMs,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    if (next.orderIndex == e.orderIndex &&
        next.topLevelOrderIndex == e.topLevelOrderIndex &&
        next.blockOrderIndex == e.blockOrderIndex) {
      return;
    }
    await _repository.updateEffort(next);
    final list = _efforts[e.segmentId];
    final at = list?.indexWhere((x) => x.id == e.id) ?? -1;
    if (list != null && at != -1) list[at] = next;
  }
}
