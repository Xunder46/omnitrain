part of 'workout_session_screen.dart';

/// List-view builders for [WorkoutSessionScreen].
///
/// Extension on [_WorkoutSessionScreenState] — because this file is a `part of`
/// the same library, all private fields and methods of the state class are
/// directly accessible without any forwarding or getters.
extension _SessionListViewBuilders on _WorkoutSessionScreenState {
  // ── Session time widget ───────────────────────────────────────────────────

  Widget _buildSessionTimeWidget(ThemeData theme) {
    final chip = Container(
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Session Time',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: OmniTheme.colors.textSecondary,
                ),
              ),
              if (widget.editMode) ...[
                const SizedBox(width: 4),
                Icon(Icons.edit, size: 12, color: theme.colorScheme.primary),
              ],
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(
                Icons.timer,
                size: 16,
                color: OmniTheme.colors.textSecondary,
              ),
              const SizedBox(width: 8),
              Text(
                _elapsedFormatted,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: widget.editMode
                      ? theme.colorScheme.primary
                      : OmniTheme.colors.textDominant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
    if (!widget.editMode) return chip;
    return GestureDetector(onTap: _editSessionDuration, child: chip);
  }

  /// The live Calories chip (plan 134d): mirrors the time chip's label/value
  /// stack, aligned to the bar's trailing edge. Hidden in edit mode.
  ///
  /// The [FittedBox] only matters on the narrowest supported surface, where
  /// the bar cannot fit both chips at their natural width (test-font metrics
  /// put the two labels ~2 dp over the 280 dp bar): the chip scales down
  /// instead of overflowing. At 390x844 both chips fit and nothing scales.
  Widget _buildSessionCaloriesWidget(ThemeData theme) {
    return Container(
      key: const Key('omni_session_live_calories'),
      margin: const EdgeInsets.only(bottom: 8),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerRight,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              'Calories',
              style: theme.textTheme.titleSmall?.copyWith(
                color: OmniTheme.colors.textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.local_fire_department_outlined,
                  size: 16,
                  color: OmniTheme.colors.textSecondary,
                ),
                const SizedBox(width: 8),
                Text(
                  _liveCaloriesLabel(),
                  key: const Key('omni_session_live_calories_value'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: OmniTheme.colors.textDominant,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ── List view dispatcher ──────────────────────────────────────────────────

  Widget _buildListView(ThemeData theme) {
    if (widget.workoutState.isRollingSession) {
      return _buildRollingSessionListView(theme);
    }
    return _buildStandardSessionListView(theme);
  }

  // ── Exercise subtitle (used by _buildExerciseTile) ────────────────────────

  /// How many of the exercise's entries are logged (plan 255): the app's own
  /// rule, the same one the detail view's dots use (`_isSetLogged`).
  int _loggedEntryCount(Map<String, dynamic> exercise) {
    final entries = exercise['entries'] as List<dynamic>? ?? const [];
    final effortId = exercise['id'] as String;
    final effortKind = exercise['effortKind'] as String? ?? 'set';
    var logged = 0;
    for (var i = 0; i < entries.length; i++) {
      if (_isSetLogged(effortId, i, effortKind)) logged++;
    }
    return logged;
  }

  /// True when a set or hold exercise has at least one entry and every entry
  /// is logged; never while editing a finished workout (plan 255).
  bool _exerciseProgressDone(Map<String, dynamic> exercise) {
    if (widget.editMode) return false;
    final effortKind = exercise['effortKind'] as String? ?? 'set';
    if (effortKind != 'set' && effortKind != 'drill') return false;
    final entries = exercise['entries'] as List<dynamic>? ?? const [];
    return entries.isNotEmpty && _loggedEntryCount(exercise) == entries.length;
  }

  String _buildExerciseSubtitle(Map<String, dynamic> exercise) {
    final entries = exercise['entries'] as List<dynamic>? ?? [];
    final effortKind = exercise['effortKind'] as String? ?? 'set';
    final effortId = exercise['id'] as String;

    switch (effortKind) {
      case 'set':
        if (widget.editMode || entries.isEmpty) {
          return '${entries.length} set${entries.length != 1 ? 's' : ''}';
        }
        return '${_loggedEntryCount(exercise)} of ${entries.length} '
            'set${entries.length != 1 ? 's' : ''}';
      case 'timed':
        int totalDuration = 0;
        for (int i = 0; i < entries.length; i++) {
          final instance = _getTimedInstance(effortId, i);
          if (instance != null) {
            if (instance.state == TimedState.finished) {
              totalDuration += instance.actualDurationSecs;
            } else {
              totalDuration += (instance.elapsedMs / 1000).round();
            }
          } else {
            final e = entries[i] as dynamic;
            final elapsed = e['elapsedSecs'] as int? ?? 0;
            final target = e['duration'] as int? ?? 0;
            totalDuration += (elapsed > 0 ? elapsed : target);
          }
        }
        return '${OmniDateUtils.formatTimerDigits(totalDuration)} total';
      case 'round':
        final totalRounds = widget.workoutState
            .getRoundsForEffort(effortId)
            .length;
        return ModalityDisplay.roundCount(
          widget.workoutState.currentSession?.modality,
          totalRounds,
        );
      case 'drill':
        if (widget.editMode || entries.isEmpty) {
          return '${entries.length} hold${entries.length != 1 ? 's' : ''}';
        }
        return '${_loggedEntryCount(exercise)} of ${entries.length} '
            'hold${entries.length != 1 ? 's' : ''}';
      default:
        return '${entries.length} ${entries.length != 1 ? 'entries' : 'entry'}';
    }
  }

  // ── Exercise tile ─────────────────────────────────────────────────────────

  /// The card of one exercise, registered so back from its detail can bring it
  /// back into view (plan 139). Shared by the block cards and the standalone
  /// rows of both the standard and the rolling list. A loose row gets side
  /// padding here; a row inside a block ([inBlock]) gets none, the block card's
  /// own padding places it (plan 342).
  Widget _buildExerciseTile(
    Map<String, dynamic> exercise,
    ThemeData theme, {
    bool inBlock = false,
    int? dragIndex,
  }) {
    return _rowFocus.track(
      exercise['id'] as String,
      Padding(
        padding: EdgeInsets.fromLTRB(
          inBlock ? 0 : 16,
          0,
          inBlock ? 0 : 16,
          kExerciseRowGap,
        ),
        child: _buildExerciseTileCard(exercise, theme, dragIndex: dragIndex),
      ),
    );
  }

  Widget _buildExerciseTileCard(
    Map<String, dynamic> exercise,
    ThemeData theme, {
    int? dragIndex,
  }) {
    final subtitle = _buildExerciseSubtitle(exercise);
    final effortId = exercise['id'] as String;
    final idx = _exercises.indexWhere((e) => e['id'] == effortId);

    final tileColors = OmniTheme.colorsForTheme(widget.settingsState.appTheme);
    final moves = _moveAvailability(exercise);
    return OmniExerciseRow(
      title: exercise['name'] as String,
      subtitle: subtitle,
      leading: dragIndex == null
          ? null
          : ReorderableDragStartListener(
              key: Key('exercise_tile_drag_$effortId'),
              index: dragIndex,
              child: Semantics(
                label: 'Reorder',
                child: Icon(
                  Icons.drag_indicator,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                  size: 20,
                ),
              ),
            ),
      status: _exerciseProgressDone(exercise)
          ? Icon(
              Icons.check_circle,
              key: Key('exercise_tile_done_$effortId'),
              color: tileColors.primary,
              semanticLabel: 'Done',
            )
          : null,
      menuKey: Key('exercise_tile_menu_$effortId'),
      onMenuSelected: (value) {
        if (value == 'remove') {
          unawaited(_confirmAndRemoveExercise(exercise));
        } else if (value == 'up') {
          unawaited(_moveExercise(exercise, -1));
        } else if (value == 'down') {
          unawaited(_moveExercise(exercise, 1));
        }
      },
      menuItems: (context) => [
        PopupMenuItem<String>(
          key: Key('exercise_tile_up_$effortId'),
          value: 'up',
          enabled: moves.up,
          child: const Row(
            children: [
              Icon(Icons.arrow_upward, size: 18),
              SizedBox(width: 8),
              Text('Move up'),
            ],
          ),
        ),
        PopupMenuItem<String>(
          key: Key('exercise_tile_down_$effortId'),
          value: 'down',
          enabled: moves.down,
          child: const Row(
            children: [
              Icon(Icons.arrow_downward, size: 18),
              SizedBox(width: 8),
              Text('Move down'),
            ],
          ),
        ),
        PopupMenuItem<String>(
          key: Key('exercise_tile_remove_$effortId'),
          value: 'remove',
          child: Row(
            children: [
              Icon(Icons.delete, size: 18, color: theme.colorScheme.error),
              const SizedBox(width: 8),
              const Text('Remove exercise'),
            ],
          ),
        ),
      ],
      onTap: idx == -1
          ? null
          : () => unawaited(
              _focusExerciseDetail(
                idx,
                setNumber: _initialSetForExerciseIndex(idx),
              ),
            ),
    );
  }

  /// Whether the exercise has a neighbour to swap places with (plan 270):
  /// inside a block, among that block's exercises; outside one, among the
  /// blocks and loose exercises of the list (a rolling list has none outside
  /// a block).
  ({bool up, bool down}) _moveAvailability(Map<String, dynamic> exercise) {
    final effortId = exercise['id'] as String;
    final blockId = exercise['blockId'] as String?;
    if (blockId != null) {
      final group = _sortExercisesForBlock(
        _exercises.where((e) => e['blockId'] == blockId).toList(),
      );
      final at = group.indexWhere((e) => e['id'] == effortId);
      return (up: at > 0, down: at != -1 && at < group.length - 1);
    }
    if (widget.workoutState.isRollingSession) return (up: false, down: false);
    final items = _buildNonRollingTopLevelItems(_exercises);
    final at = items.indexWhere((i) => i.exercise?['id'] == effortId);
    return (up: at > 0, down: at != -1 && at < items.length - 1);
  }

  /// Plan 270: moves an exercise one place earlier or later and redraws.
  Future<void> _moveExercise(Map<String, dynamic> exercise, int delta) =>
      _applyMove(
        () => widget.workoutState.moveExercise(exercise['id'] as String, delta),
      );

  /// Plan 343: a drag drops an exercise at [toIndex] of its list (its block's
  /// list, or the page's top-level list where a block counts as one item).
  Future<void> _moveExerciseTo(String effortId, int toIndex) =>
      _applyMove(() => widget.workoutState.moveExerciseTo(effortId, toIndex));

  /// The one place a move (menu or drag) is applied: Edit Session notes the
  /// structural change, the list reloads from state so the exercise detail's
  /// previous/next follows the list, and the screen redraws.
  Future<void> _applyMove(Future<bool> Function() move) async {
    final dropIds = _dropIds;
    final moved = await move();
    if (moved && mounted) {
      if (widget.editMode) _hasStructuralChanges = true;
      await _loadExercises();
    }
    if (!mounted) return;
    _updateUi(() {
      // A newer drop keeps its own order until its own move ends (D-34503).
      if (identical(_dropIds, dropIds)) {
        _dropScope = null;
        _dropIds = null;
      }
    });
  }

  /// [rows] of [scope] in the order of a drop that is still being saved; the
  /// rows unchanged when no drop is pending or the ids no longer match
  /// (plan 345).
  List<T> _withDropOrder<T>(
    String scope,
    List<T> rows,
    String Function(T row) idOf,
  ) {
    final ids = _dropIds;
    if (_dropScope != scope || ids == null || ids.length != rows.length) {
      return rows;
    }
    final byId = {for (final row in rows) idOf(row): row};
    if (byId.length != ids.length || !ids.every(byId.containsKey)) return rows;
    return [for (final id in ids) byId[id] as T];
  }

  /// A drop on the list [scope] whose rows are [ids] in drawn order: shows the
  /// dropped order at once, then saves it (plan 345).
  void _dropOnList(
    String scope,
    List<String> ids,
    int oldIndex,
    int newIndex,
    String effortId,
  ) {
    if (newIndex > oldIndex) newIndex -= 1;
    if (newIndex == oldIndex) return;
    final next = [...ids];
    next.insert(newIndex, next.removeAt(oldIndex));
    _updateUi(() {
      _dropScope = scope;
      _dropIds = next;
    });
    _moveQueue = _moveQueue
        .then((_) => _moveExerciseTo(effortId, newIndex))
        .catchError((Object _) {});
    unawaited(_moveQueue);
  }

  /// The id a top-level item carries in a drop order.
  String _topItemId(
    ({SessionBlock? block, Map<String, dynamic>? exercise}) i,
  ) => i.block != null ? 'b:${i.block!.id}' : 'e:${i.exercise!['id']}';

  /// Plan 269: removes a whole exercise from the workout after asking, without
  /// having to delete its sets one by one. Everything logged for it goes too.
  Future<void> _confirmAndRemoveExercise(Map<String, dynamic> exercise) async {
    final effortId = exercise['id'] as String;
    final name = exercise['name'] as String;
    final confirmed = await ConfirmationDialog.showTwoChoice(
      context: context,
      title: 'Remove Exercise?',
      body: Text(
        'Remove "$name" and everything logged for it from this workout? '
        'This cannot be undone.',
      ),
      dismissLabel: 'Cancel',
      confirmLabel: 'Remove',
      dismissKey: const Key('exercise-tile-remove-cancel'),
      confirmKey: const Key('exercise-tile-remove-confirm'),
      isDestructive: true,
    );
    if (!confirmed || !mounted) return;

    if (widget.editMode) _hasStructuralChanges = true;
    final openRest = widget.workoutState
        .getEntryRests(effortId)
        .any((rest) => rest.restEndMs == null);
    _dropTimerStateForEffort(effortId);
    _loggedSetKeys.removeWhere((k) => k.startsWith('$effortId-'));
    _editBuffer.removeWhere((k, _) => k.startsWith('$effortId-'));
    await widget.workoutState.removeExerciseFromSession(effortId);
    if (openRest) {
      unawaited(widget.restNotificationService.cancelRestNotifications());
      _lastRestPingFiredAt.remove(effortId);
    }
    await _loadExercises();
    if (!mounted) return;
    _updateUi(() {
      _showListView = true;
      _currentExerciseIndex = 0;
      _currentSet = 1;
    });
  }

  // ── Block card ────────────────────────────────────────────────────────────

  Widget _buildSessionBlockCard(SessionBlock block, ThemeData theme) {
    final blockExercises = _sortExercisesForBlock(
      _exercises.where((e) => e['blockId'] == block.id).toList(),
    );
    final rows = _withDropOrder(
      block.id,
      blockExercises,
      (e) => e['id'] as String,
    );
    final segmentId = widget.workoutState.segments.isNotEmpty
        ? widget.workoutState.segments.first.id
        : null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: OmniBlockCard(
        title: block.name,
        onAdd: () => _addExercise(segmentId: segmentId, blockId: block.id),
        onMenuSelected: (value) async {
          switch (value) {
            case 'edit':
              await _showBlockRenameDialog(block);
            case 'clone':
              await widget.workoutState.cloneSessionBlock(block.id);
              await _loadExercises();
            case 'delete':
              await _confirmAndDeleteBlock(block);
          }
        },
        menuItems: (context) => [
          PopupMenuItem<String>(
            value: 'edit',
            child: Row(
              children: [
                Icon(Icons.edit, size: 18, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                const Text('Edit'),
              ],
            ),
          ),
          PopupMenuItem<String>(
            value: 'clone',
            child: Row(
              children: [
                Icon(Icons.copy, size: 18, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                const Text('Clone'),
              ],
            ),
          ),
          PopupMenuItem<String>(
            value: 'delete',
            child: Row(
              children: [
                Icon(Icons.delete, size: 18, color: theme.colorScheme.error),
                const SizedBox(width: 8),
                const Text('Delete'),
              ],
            ),
          ),
        ],
        isEmpty: blockExercises.isEmpty,
        children: [
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: rows.length,
            proxyDecorator: omniReorderProxyDecorator,
            onReorder: (oldIndex, newIndex) => _dropOnList(
              block.id,
              [for (final e in rows) e['id'] as String],
              oldIndex,
              newIndex,
              rows[oldIndex]['id'] as String,
            ),
            itemBuilder: (context, i) => KeyedSubtree(
              key: ValueKey('row-${rows[i]['id']}'),
              child: _buildExerciseTile(
                rows[i],
                theme,
                inBlock: true,
                dragIndex: i,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Add exercise + block bar ──────────────────────────────────────────────

  /// PR 6 — Add Exercise and Add Block are ALWAYS secondary
  /// (OutlinedButton) CTAs, regardless of whether the session is empty
  /// or already has content. Neither choice should ever look like the
  /// "primary" action: the bottom Finish Workout CTA is the only
  /// FilledButton in the session screen. Visual consistency across
  /// empty-state and populated sessions keeps the user's attention on
  /// the logged work, not on chrome that competes with it.
  ///
  /// The picker only opens when the user explicitly taps Add Exercise.
  /// Add Block calls `workoutState.addSessionBlock()` directly.
  Widget _buildAddExerciseAndBlockBar(ThemeData theme, {String? segmentId}) {
    final addExercise = SizedBox(
      width: double.infinity,
      height: OmniTheme.buttonPrimaryHeight,
      child: OutlinedButton(
        key: const Key('add-exercise'),
        onPressed: () => _addExercise(segmentId: segmentId),
        style: ButtonStyle(
          shape: WidgetStateProperty.all(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(OmniTheme.buttonBorderRadius),
            ),
          ),
        ),
        child: const FittedBox(
          fit: BoxFit.scaleDown,
          child: Text('Add Exercise'),
        ),
      ),
    );

    final addBlock = SizedBox(
      width: double.infinity,
      height: OmniTheme.buttonPrimaryHeight,
      child: OutlinedButton(
        key: const Key('add-block'),
        onPressed: () async {
          await widget.workoutState.addSessionBlock();
          _updateUi(() {});
        },
        style: ButtonStyle(
          shape: WidgetStateProperty.all(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(OmniTheme.buttonBorderRadius),
            ),
          ),
        ),
        child: const FittedBox(fit: BoxFit.scaleDown, child: Text('Add Block')),
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [addExercise, const SizedBox(height: 12), addBlock],
      ),
    );
  }

  // ── Rolling session list view ─────────────────────────────────────────────

  Widget _buildRollingSessionListView(ThemeData theme) {
    final blocks = widget.workoutState.getSessionBlocks();
    final segmentId = widget.workoutState.segments.isNotEmpty
        ? widget.workoutState.segments.first.id
        : null;

    final showRestStrip = _shouldShowRestOverlay();
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBody: true,
      body: Stack(
        children: [
          SafeArea(
            child: Column(
              children: [
                _buildHeader(theme),
                const SizedBox(height: 16),
                Expanded(
                  child: blocks.isEmpty
                      ? Center(
                          child: AnimatedPadding(
                            duration: _kRestStripAnimationDuration,
                            curve: Curves.easeOut,
                            padding: EdgeInsets.only(
                              bottom:
                                  _kBottomControlsClearance +
                                  (showRestStrip
                                      ? OmniTheme.restStripHeight
                                      : 0),
                            ),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 480),
                              child: _buildAddExerciseAndBlockBar(
                                theme,
                                segmentId: segmentId,
                              ),
                            ),
                          ),
                        )
                      : ListView(
                          controller: _listScrollController,
                          cacheExtent: _rowFocus.cacheExtent,
                          padding: EdgeInsets.fromLTRB(
                            0,
                            0,
                            0,
                            _kBottomControlsClearance +
                                (showRestStrip ? OmniTheme.restStripHeight : 0),
                          ),
                          children: [
                            for (int i = 0; i < blocks.length; i++)
                              _buildSessionBlockCard(blocks[i], theme),
                            const SizedBox(height: 24),
                            _buildAddExerciseAndBlockBar(
                              theme,
                              segmentId: segmentId,
                            ),
                            const SizedBox(height: 8),
                          ],
                        ),
                ),
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RestTimerStrip(
                  visible: showRestStrip,
                  child: _buildRestOverlayChip(
                    theme,
                    _formatGlobalRestElapsed(),
                  ),
                ),
                OmniBottomCTA(
                  label: widget.editMode ? 'Save Changes' : 'Finish Workout',
                  onPressed: widget.editMode
                      ? _saveEditChanges
                      : _showFinishSessionDialog,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Standard (non-rolling) session list view ──────────────────────────────

  Widget _buildStandardSessionListView(ThemeData theme) {
    final blocks = widget.workoutState.getSessionBlocks();
    final segmentId = widget.workoutState.segments.isNotEmpty
        ? widget.workoutState.segments.first.id
        : null;

    if (_exercises.isEmpty && blocks.isEmpty) {
      // PR 6 / S-003 + S-004 — new workouts (modality or Free Training
      // start) land on the balanced empty state; routine-populated
      // sessions bypass it entirely (no neutral prompt mid-context).
      final isRoutineSession =
          widget.workoutState.currentSession?.routineTemplateId != null;
      if (isRoutineSession) {
        // Fall through to the populated list view — a routine session
        // should never show the neutral empty state, even if its manifest
        // happens to resolve to zero visible exercises. The bottom CTA
        // and rest overlay still mount in the populated path below.
      } else {
        return Scaffold(
          backgroundColor: Colors.transparent,
          extendBody: true,
          body: Stack(
            children: [
              SafeArea(
                child: Column(
                  children: [
                    _buildHeader(theme),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Row(
                        children: [
                          _buildSessionTimeWidget(theme),
                          const Spacer(),
                          if (!widget.editMode)
                            // The chip must own almost the whole remaining
                            // width so its content (a FittedBox) can shrink to
                            // the tight bar instead of overflowing it; the
                            // Spacer keeps only a leading gap (plan 134d).
                            Flexible(
                              fit: FlexFit.tight,
                              flex: 20,
                              child: _buildSessionCaloriesWidget(theme),
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.only(
                            bottom: _kBottomControlsClearance,
                          ),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 480),
                            child: _buildAddExerciseAndBlockBar(
                              theme,
                              segmentId: segmentId,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: OmniBottomCTA(
                  label: widget.editMode ? 'Save Changes' : 'Finish Workout',
                  onPressed: widget.editMode
                      ? _saveEditChanges
                      : _showFinishSessionDialog,
                ),
              ),
            ],
          ),
        );
      }
    }

    final items = _withDropOrder(
      'top',
      _buildNonRollingTopLevelItems(_exercises),
      _topItemId,
    );
    final showRestStrip = _shouldShowRestOverlay();

    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBody: true,
      body: Stack(
        children: [
          SafeArea(
            child: Column(
              children: [
                _buildHeader(theme),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      _buildSessionTimeWidget(theme),
                      const Spacer(),
                      if (!widget.editMode)
                        // See _buildSessionCaloriesWidget: the chip owns almost
                        // the whole remaining width and shrinks when too tight.
                        Flexible(
                          fit: FlexFit.tight,
                          flex: 20,
                          child: _buildSessionCaloriesWidget(theme),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: ReorderableListView.builder(
                    scrollController: _listScrollController,
                    cacheExtent: _rowFocus.cacheExtent,
                    padding: EdgeInsets.fromLTRB(
                      0,
                      8,
                      0,
                      _kBottomControlsClearance +
                          (showRestStrip ? OmniTheme.restStripHeight : 0),
                    ),
                    buildDefaultDragHandles: false,
                    itemCount: items.length,
                    proxyDecorator: omniReorderProxyDecorator,
                    onReorder: (oldIndex, newIndex) {
                      final dragged = items[oldIndex].exercise;
                      if (dragged == null) return; // a block cannot be dragged
                      _dropOnList(
                        'top',
                        [for (final i in items) _topItemId(i)],
                        oldIndex,
                        newIndex,
                        dragged['id'] as String,
                      );
                    },
                    itemBuilder: (context, i) {
                      final item = items[i];
                      if (item.block != null) {
                        return KeyedSubtree(
                          key: ValueKey('top-block-${item.block!.id}'),
                          child: _buildSessionBlockCard(item.block!, theme),
                        );
                      }
                      return KeyedSubtree(
                        key: ValueKey('top-ex-${item.exercise!['id']}'),
                        child: _buildExerciseTile(
                          item.exercise!,
                          theme,
                          dragIndex: i,
                        ),
                      );
                    },
                    footer: Column(
                      children: [
                        const SizedBox(height: 24),
                        _buildAddExerciseAndBlockBar(
                          theme,
                          segmentId: segmentId,
                        ),
                        const SizedBox(height: 8),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RestTimerStrip(
                  visible: showRestStrip,
                  child: _buildRestOverlayChip(
                    theme,
                    _formatGlobalRestElapsed(),
                  ),
                ),
                OmniBottomCTA(
                  label: widget.editMode ? 'Save Changes' : 'Finish Workout',
                  onPressed: widget.editMode
                      ? _saveEditChanges
                      : _showFinishSessionDialog,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Rest overlay chip ─────────────────────────────────────────────────────

  /// Returns the most-recent open rest's `(effortId, entryIndex)` key
  /// for the live chip. Centralised here so the chip's tap handler
  /// and the underlying state plumbing stay in sync.
  ({String effortId, int entryIndex})? _openRestKeyForChip() =>
      _getMostRecentOpenRestKey();

  /// Toggles the live rest between running and stopped. Tap-stops
  /// within one second (the chip's underlying state-machine method
  /// completes in O(1) and the next _ticker tick, at most 1s later,
  /// repaints the chip with the new state). Tap-resumes without
  /// resetting the counted time — the elapsed formula subtracts
  /// the accumulated `restPausedDurationMs` so the resumption
  /// continues from where the rest was paused.
  Future<void> _toggleRestChip() async {
    final key = _openRestKeyForChip();
    if (key == null) return;
    final isPaused = widget.workoutState.isRestPaused(
      key.effortId,
      key.entryIndex,
    );
    if (isPaused) {
      await widget.workoutState.resumeRest(key.effortId, key.entryIndex);
    } else {
      await widget.workoutState.pauseRest(key.effortId, key.entryIndex);
    }
  }

  /// Tappable rest timer overlay.
  ///
  /// Three visually distinct states (spec: "Three rest states are
  /// visually distinct without reading the number"):
  ///   - **not started** — no chip shown (handled by
  ///     [_shouldShowRestOverlay], not the chip builder).
  ///   - **running** — the theme's tonal container, *pause* icon (tap
  ///     pauses), primary icon and digits.
  ///   - **paused** — muted surface, *play-arrow* icon (tap resumes),
  ///     primary icon and digits.
  ///
  /// Tap behaviour: whole-tile Material + InkWell, no visual chrome
  /// outside the chip's own padding. Tap toggles the persisted
  /// pause/resume state on the underlying [EntryRest] record.
  Widget _buildRestOverlayChip(ThemeData theme, String elapsedText) {
    final key = _openRestKeyForChip();
    final isPaused = key == null
        ? false
        : widget.workoutState.isRestPaused(key.effortId, key.entryIndex);
    final tileColors = OmniTheme.colorsForTheme(widget.settingsState.appTheme);

    // Plan 44 D-2: the chip is a tonal button that never competes with the
    // solid primary action below it. Running: pause icon (tap pauses) on the
    // theme's tonal container. Paused: play icon (tap resumes) on the muted
    // surface. Icon and digits are the theme's primary in both states.
    final baseColor = isPaused
        ? tileColors.surface.withOpacity(0.85)
        : theme.colorScheme.primaryContainer;
    final foregroundColor = theme.colorScheme.primary;
    final iconData = isPaused ? Icons.play_arrow : Icons.pause;
    // No box shadow and no border in either state — both would
    // add spread/stroke padding to the bounding rect and make the
    // two states different sizes. Visual distinction between
    // running and paused is carried solely by background tint and
    // icon swap, which is sufficient (and per spec, the chip must
    // stay the same size across states).
    final boxShadow = null;
    final border = null;

    return Semantics(
      button: true,
      label: isPaused ? 'Resume rest' : 'Pause rest',
      child: Material(
        key: const Key('rest-overlay-chip'),
        color: Colors.transparent,
        // No MaterialTappability constraints — the whole chip is tappable
        // (PR 4 spec: "whole-tile tap"), but stays inside the natural
        // chip area thanks to the InkWell boundary below.
        child: InkWell(
          onTap: _toggleRestChip,
          borderRadius: BorderRadius.circular(12),
          child: Ink(
            decoration: BoxDecoration(
              color: baseColor,
              borderRadius: BorderRadius.circular(12),
              border: border,
              boxShadow: boxShadow,
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 12, // taller than before so the chip hits the
                // 48-dp touch-target floor (vertical: 24 + 24 = 48)
              ),
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(iconData, size: 24, color: foregroundColor),
                  const SizedBox(width: 12),
                  Text(
                    elapsedText,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: foregroundColor,
                      fontWeight: FontWeight.w600,
                      // Fixed-width digits so the chip does not resize
                      // (and shift the strip) as the seconds tick.
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── Screen content and header builders ───────────────────────────────────

  /// The muted "Last (Nov 12): ..." line of a reps-and-sets exercise, or nothing
  /// while the lookup runs, fails or finds no earlier finished workout (plan 249).
  Widget _lastSetsLine(String? exerciseId) {
    if (exerciseId == null || exerciseId.isEmpty) {
      return const SizedBox.shrink();
    }
    return FutureBuilder<LastSets?>(
      future: _lastSetsFor(exerciseId),
      builder: (context, snapshot) {
        final last = snapshot.data;
        if (last == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: LastSetsLine(
            lastSets: last,
            settingsState: widget.settingsState,
          ),
        );
      },
    );
  }

  Widget _buildContent(ThemeData theme) {
    if (_isLoading) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        extendBody: true,
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_hasError) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        extendBody: true,
        body: SafeArea(
          child: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 64,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(height: 16),
                Text(
                  'Error Loading Session',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Text(
                    'Could not load your workout. Try again.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: OmniTheme.colors.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(height: 32),
                FilledButton(
                  onPressed: _loadExercises,
                  style: ButtonStyle(
                    shape: WidgetStateProperty.all(
                      RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(
                          OmniTheme.buttonBorderRadius,
                        ),
                      ),
                    ),
                  ),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_showListView) {
      return _buildListView(theme);
    }

    if (_exercises.isEmpty) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        extendBody: true,
        body: SafeArea(
          child: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'No exercises yet',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    color: OmniTheme.colors.textDominant,
                  ),
                ),
                const SizedBox(height: 32),
                FilledButton(
                  onPressed: _addExercise,
                  style: ButtonStyle(
                    shape: WidgetStateProperty.all(
                      RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(
                          OmniTheme.buttonBorderRadius,
                        ),
                      ),
                    ),
                  ),
                  child: const Text('Add First Exercise'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final exercise = _exercises[_currentExerciseIndex];
    final entries = exercise['entries'] as List<Map<String, dynamic>>;
    final effortKind = exercise['effortKind'] as String? ?? 'set';
    final currentEntry = entries.isNotEmpty && _currentSet <= entries.length
        ? entries[_currentSet - 1]
        : (effortKind == 'set' ? {'reps': 0, 'weight': 0.0} : {'duration': 0});

    final showRestStrip = _shouldShowRestOverlay();
    final metricBody = _buildMetricWidget(
      exercise,
      currentEntry,
      effortKind,
      theme,
    );
    final setCountStepper = SetCountStepper(
      text: _setCountText(entries.length, effortKind),
      canAdd: entries.length < WorkoutConstants.maxEntriesPerEffort,
      removeIsExercise: entries.length == 1,
      onAdd: _addSet,
      onRemove: () => _deleteSetAt(_currentSet - 1),
    );
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBody: true,
      // PR 2 (Launch Quality Hotfix): removed the screen-level
      // GestureDetector that previously interpreted horizontal and
      // vertical drags as set / exercise navigation. Those gestures
      // fought the number-scroller (InlineMetricEditor) drag-to-edit
      // affordance and were a frequent source of accidental jumps
      // mid-set. Navigation is now exclusively via the explicit
      // Previous / Next arrows, the set dots, and the per-set
      // controls at the bottom of the detail view. See
      // `docs/plans/2026-07-27-02-pr2-launch-quality-hotfix-plan.md`
      // scenario S-003.
      body: Stack(
        children: [
          SafeArea(
            child: Column(
              children: [
                _buildHeader(theme),

                // D-8: the set bar is pinned under the header, outside the
                // scroll view, so it neither scrolls away nor sits in a 48 dp
                // cell below the header.
                _buildSetBar(entries.length, effortKind),

                Expanded(
                  child: Column(
                    children: [
                      Expanded(
                        // The docked RestTimerStrip below already reserves
                        // OmniTheme.restStripHeight in this Column, so the
                        // scroll area must not reserve it a second time: the
                        // second reservation (a leftover from the earlier
                        // Stack-overlay strip) pushed the sets control off the
                        // bottom of the screen whenever a rest was up.
                        child: effortKind == 'set'
                            // Plan 44 D-7: the reps controls (from the REPS row
                            // to the sets stepper) sit slightly below the
                            // centre of the free area: 60 % of the spare space
                            // above them, 40 % below. When they do not fit
                            // (small phone, rest strip up) the group is
                            // top-anchored and the area scrolls.
                            ? LayoutBuilder(
                                builder: (context, constraints) =>
                                    SingleChildScrollView(
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(
                                          minHeight: constraints.maxHeight,
                                        ),
                                        child: Align(
                                          alignment: const Alignment(0, 0.2),
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              _lastSetsLine(
                                                exercise['exerciseId']
                                                    as String?,
                                              ),
                                              metricBody,
                                              const SizedBox(height: 24),
                                              setCountStepper,
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                              )
                            : SingleChildScrollView(
                                child: Padding(
                                  padding: const EdgeInsets.only(
                                    top: 8,
                                    bottom: 16,
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.start,
                                    children: [
                                      metricBody,
                                      const SizedBox(height: 24),
                                      setCountStepper,
                                      SizedBox(
                                        height: 24 + _kSessionScrollBottomExtra,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                      ),

                      // Docked rest-timer strip directly above the
                      // set controls. Visibility is governed by the
                      // shared _shouldShowRestOverlay() helper
                      // (covers edit-mode, running effort, and
                      // cross-effort rest scenarios in one rule).
                      // The strip's height is reserved once, here in the
                      // flow; it collapses to zero when no rest is open, so
                      // the scroll area above it takes the room back.
                      RestTimerStrip(
                        visible: showRestStrip,
                        child: _buildRestOverlayChip(
                          theme,
                          _formatGlobalRestElapsed(),
                        ),
                      ),

                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                        child: _buildSetControls(theme),
                      ),

                      const SizedBox(height: 32),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Discard Session ────────────────────────────────────────────────────

  /// Confirmation dialog: states permanence.
  Future<void> _showDiscardDialog() async {
    if (!mounted) return;
    final confirmed = await ConfirmationDialog.showTwoChoice(
      context: context,
      title: 'Discard session?',
      body: const Text(
        'This will permanently delete this session and all its data. '
        'You will return to Home.',
      ),
      dismissLabel: 'Cancel',
      confirmLabel: 'Discard',
      dismissKey: const Key('session-list-discard-cancel'),
      confirmKey: const Key('session-list-discard-confirm'),
      isDestructive: true,
    );
    if (confirmed) {
      await _discardCurrentSession();
    }
  }

  /// Performs the discard + navigates home. Idempotent: if the user
  /// cancels mid-flow we don't pop anything; if the discard succeeds we
  /// unwind to the bottom of the navigation stack (the hub / home).
  Future<void> _discardCurrentSession() async {
    _leaving = true;
    await widget.workoutState.discardCurrentSession();
    if (!mounted) return;
    // The session was pushed on top of the home stack; pop until first
    // so the user lands on Home. Safe when there's only the session
    // route — `popUntil((route) => route.isFirst)` pops exactly the
    // session and stops.
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  /// Compact hollow red "Discard" button for the header (PR 4 spec:
  /// secondary destructive, away from logging controls, error-tinted,
  /// utility radius). Replaces the trash-can icon button that PR 4
  /// originally introduced. Only the session-details (list) header
  /// renders it; the exercise-details (detail) header is unaffected
  /// so its action row stays focused on notes / info.
  ///
  /// Sized via `VisualDensity.compact` + utility radius — the same
  /// compact header-button style used by the calendar `+` button
  /// and the period-list add button — so it matches the notes /
  /// info [IconButton]s in the exercise-details header at exactly
  /// [OmniTheme.headerSecondaryActionSize] (40 dp). Do **not**
  /// set `tapTargetSize: shrinkWrap`; that would drop the button
  /// below the 40-dp floor (the VisualDensity.compact adjustment
  /// already keeps it there).
  Widget _buildDiscardHeaderButton(ThemeData theme) {
    return OutlinedButton(
      onPressed: widget.editMode ? null : _showDiscardDialog,
      style: OutlinedButton.styleFrom(
        foregroundColor: widget.editMode
            ? OmniTheme.colors.textDisabled
            : theme.colorScheme.error,
        side: BorderSide(
          color: widget.editMode
              ? OmniTheme.colors.textDisabled
              : theme.colorScheme.error,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        visualDensity: VisualDensity.compact,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OmniTheme.buttonUtilityRadius),
        ),
      ),
      child: const Text('Discard'),
    );
  }

  /// Identity of the session for the list-view header.
  ///
  /// Routine sessions carry the routine name in `title` and the routine's
  /// Focus as `modality` (null when the routine has no Focus); every other
  /// entry point leaves `title` empty and carries the modality, which
  /// renders as 'Free Training' when it too is null.
  String get _sessionDisplayName {
    final session = widget.workoutState.currentSession;
    final title = session?.title?.trim() ?? '';
    if (title.isNotEmpty) return title;
    return ModalityDisplay.getName(session?.modality);
  }

  Widget _buildHeader(ThemeData theme) {
    final currentSegmentName = !_showListView && _exercises.isNotEmpty
        ? _exercises[_currentExerciseIndex]['segmentName'] as String?
        : null;

    return Padding(
      key: const Key('session-detail-header'),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.arrow_back, color: OmniTheme.colors.textDominant),
            tooltip: 'Back',
            onPressed: () {
              // Detail view → back to list view
              // List view   → exit (with unsaved-changes check in edit mode)
              if (!_showListView) {
                _returnToList();
              } else if (widget.editMode) {
                _handleEditModeBack();
              } else {
                Navigator.of(context).pop();
              }
            },
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _showListView
                      ? (widget.editMode ? 'Edit Session' : _sessionDisplayName)
                      : (_exercises.isNotEmpty
                            ? _exercises[_currentExerciseIndex]['name']
                                  as String
                            : ''),
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: OmniTheme.colors.textDominant,
                  ),
                  maxLines: _showListView ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  _showListView
                      ? '${widget.editMode ? '$_sessionDisplayName · ' : ''}${_exercises.length} exercise${_exercises.length != 1 ? 's' : ''}'
                      : (_exercises.isNotEmpty
                            ? 'Exercise ${_currentExerciseIndex + 1} / ${_exercises.length}'
                                  '${currentSegmentName?.isNotEmpty ?? false ? ' · $currentSegmentName' : ''}'
                            : ''),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: widget.editMode
                        ? Theme.of(context).colorScheme.primary
                        : OmniTheme.colors.textSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          // PR 4 spec: Discard lives in the session-details (list)
          // header — replacing the trash-can icon button. Hidden in the
          // exercise-details (detail) header so its action row stays
          // focused on notes / info.
          if (_showListView) _buildDiscardHeaderButton(theme),
          if (!_showListView && _exercises.isNotEmpty)
            _buildExerciseHeaderActions(theme),
        ],
      ),
    );
  }
}
