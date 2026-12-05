PRAGMA foreign_keys = ON;
BEGIN TRANSACTION;

-- Note: IDs are TEXT (UUID hex), timestamps in INTEGER (ms), booleans as INTEGER (0/1).
--
-- UNIFIED SPORTS MODALITY (Feb 2026 Refactor):
-- ============================================== 
-- The 'sports' modality now encompasses all sports disciplines, including martial arts.
-- Home screen shows a unified "Sports" tile with a martial arts icon.
-- Exercise ranking for sports modality pulls exercises from:
--   - category-sports (Boxing, BJJ, Muay Thai, soccer, basketball, tennis, team sports)
-- Feature constraints supported by sports modality:
--   - Primary metric: time (round duration)
--   - Secondary metrics: rounds (periods/halves/rounds)
--   - Optional metrics: distance, rpe
-- See Modality.modalityToCategoryIds in lib/core/constants/modality.dart
-- Migration: SqliteWorkoutRepository.getExercisesRankedForModality() must filter by
--   categoryIds IN ('category-sports') when modality='sports'
--
-- DELETE OPERATIONS (Phase 1 Implementation - Feb 2026):
-- =========================================================
-- The repository interface now supports deletion operations for session management:
--
-- 1. DELETE INDIVIDUAL OBSERVATIONS (remove sets/entries):
--    - WorkoutRepository.deleteObservation(String id)
--    - Use case: Remove a single set from an exercise
--    - SQLite: DELETE FROM app_effort_observation WHERE id = ?;
--
-- 2. DELETE ALL OBSERVATIONS FOR AN EFFORT (batch delete):
--    - WorkoutRepository.deleteObservationsForEffort(String effortId)
--    - Use case: Clear all entries when removing an exercise
--    - SQLite: DELETE FROM app_effort_observation WHERE effort_id = ?;
--
-- 3. DELETE EFFORT (remove exercise from session):
--    - WorkoutRepository.deleteEffort(String id)
--    - Must delete observations first (or use CASCADE)
--    - SQLite: DELETE FROM app_segment_effort WHERE id = ?;
--    - Note: Foreign keys configured with ON DELETE CASCADE for automatic cleanup
--
-- 4. UPDATE SESSION (end workout):
--    - WorkoutRepository.updateSession(TrainingSession session)
--    - Use case: Set ended_at_ms when finishing a workout
--    - SQLite: UPDATE app_training_session SET ended_at_ms = ?, updated_at_ms = ? WHERE id = ?;
--
-- CASCADE BEHAVIOR:
-- - app_effort_observation.effort_id → ON DELETE CASCADE
--   Deleting an effort automatically removes all its observations
-- - app_segment_effort.segment_id → ON DELETE CASCADE
--   Deleting a segment automatically removes all its efforts (and their observations)
--
-- SOFT DELETE ALTERNATIVE:
-- - For production sync/history preservation, consider using deleted_at_ms field
-- - Current implementation uses hard deletes (removes from Maps in MockWorkoutRepository)
-- - Future SqliteWorkoutRepository can implement soft deletes for sync conflict resolution
--
-- SESSION SUMMARY COMPUTATION (Feb 2026):
-- =========================================
-- SessionSummary and ExerciseSummary are computed in-memory models (not persisted tables).
-- Future SqliteWorkoutRepository.computeSessionSummary() should derive these aggregates via:
--
-- Per-exercise (ExerciseSummary):
--   executionOrder  → ROW_NUMBER() OVER (ORDER BY ss.order_index, se.order_index)
--   totalDurationMs → SUM(eo.value_int) * 1000 WHERE eo.metric_id = 'metric-duration'
--                      (for effortKind IN ('timed', 'drill') only)
--   totalRounds     → COUNT(*) FROM app_round_instance WHERE effort_id = se.id
--                      (for effortKind = 'round' only)
--
-- Session-level aggregates (SessionSummary):
--   totalRounds          → SUM of per-effort round counts
--   totalCardioDurationMs → SUM of totalDurationMs for effortKind = 'timed'
--   totalDrillDurationMs  → SUM of totalDurationMs for effortKind = 'drill'
--
-- These aggregates power modality-grouped exercise display on the summary screen.
-- Grouping logic maps effortKind → modality group:
--   'set'   → Strength
--   'timed' → Cardio
--   'round' → Rounds
--   'drill' → Intervals (Isometric)
--
-- EDIT-MODE SNAPSHOT / ROLLBACK (Mar 2026):
-- ==========================================
-- When the user enters edit mode from the summary screen (SessionSummaryScreen →
-- Edit Session → WorkoutSessionScreen(editMode: true)), structural mutations
-- (add/remove exercise via addExerciseToSession/removeExerciseFromSession, and
-- add/remove sets via addEntry/deleteEntry) are persisted to the repository
-- immediately — they bypass the metric _editBuffer.
--
-- If the user presses Back without saving, WorkoutState.restoreSessionSnapshot()
-- rolls back these changes using the following repository primitives (all already
-- implemented in both HiveWorkoutRepository and future SqliteWorkoutRepository):
--
--   deleteEffort(effortId)           → DELETE FROM app_segment_effort WHERE id = ?
--   createEffort(effort)             → INSERT INTO app_segment_effort ...
--   deleteObservationsForEffort(id)  → DELETE FROM app_effort_observation WHERE effort_id = ?
--   createObservation(obs)           → INSERT INTO app_effort_observation ...
--   deleteRoundInstancesForEffort(id)→ DELETE FROM app_round_instance WHERE effort_id = ?
--   createRoundInstance(ri)          → INSERT INTO app_round_instance ...
--   deleteTimedInstancesForEffort(id)→ DELETE FROM app_timed_instance WHERE effort_id = ?
--   createTimedInstance(ti)          → INSERT INTO app_timed_instance ...
--
-- No new repository methods are required. WorkoutState.restoreSessionSnapshot()
-- orchestrates the restore entirely through the above existing abstract interface
-- methods. SqliteWorkoutRepository only needs correct ON DELETE CASCADE foreign
-- keys (already present in schema below) for deleteEffort cascade to work.
--
-- Snapshot is stored in-memory in WorkoutSessionScreen as a SessionEditSnapshot
-- (lib/core/models/session_edit_snapshot.dart). It is discarded on Save;
-- used for rollback on Back without Save.
--
CREATE TABLE app_sport_category (
  id TEXT NOT NULL PRIMARY KEY,
  key TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  description TEXT,
  icon_name TEXT,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  deleted_at_ms INTEGER,
  row_version INTEGER NOT NULL DEFAULT 0,
  is_dirty INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE app_discipline (
  id TEXT NOT NULL PRIMARY KEY,
  category_id TEXT NOT NULL,
  key TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  deleted_at_ms INTEGER,
  row_version INTEGER NOT NULL DEFAULT 0,
  is_dirty INTEGER NOT NULL DEFAULT 0,
  FOREIGN KEY(category_id) REFERENCES app_sport_category(id)
);
CREATE INDEX IF NOT EXISTS IX_discipline_category ON app_discipline(category_id);

CREATE TABLE app_exercise (
  id TEXT NOT NULL PRIMARY KEY,
  owner_user_id TEXT,
  modality TEXT, -- Exercise modality: 'cardio_endurance', 'resistance_lifting', 'isometric_stretching', 'sports', or NULL for legacy exercises
  discipline_id TEXT,
  name TEXT NOT NULL,
  description TEXT,
  movement_pattern TEXT,
  is_archived INTEGER NOT NULL DEFAULT 0,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  deleted_at_ms INTEGER,
  -- Default duration (seconds) for a single round/period when effortKind == 'round'.
  -- NULL = use app-wide default (WorkoutConstants.defaultRoundDurationSecs = 180).
  -- Set per-sport: e.g. Soccer Match = 2700 (45-min half), Ice Hockey = 1200 (20-min period).
  -- Migration note: ALTER TABLE app_exercise ADD COLUMN default_round_duration_secs INTEGER;
  default_round_duration_secs INTEGER,
  -- Content fields added in migration v5
  -- Migration note: ALTER TABLE app_exercise ADD COLUMN how_to_steps TEXT;
  -- Migration note: ALTER TABLE app_exercise ADD COLUMN image_asset_path TEXT;
  how_to_steps TEXT,
  image_asset_path TEXT,
  row_version INTEGER NOT NULL DEFAULT 0,
  is_dirty INTEGER NOT NULL DEFAULT 0,
  FOREIGN KEY(discipline_id) REFERENCES app_discipline(id)
);
CREATE UNIQUE INDEX IF NOT EXISTS UX_exercise_owner_name ON app_exercise(owner_user_id, name);

CREATE TABLE app_exercise_alias (
  id TEXT NOT NULL PRIMARY KEY,
  exercise_id TEXT NOT NULL,
  alias TEXT NOT NULL,
  created_at_ms INTEGER NOT NULL,
  FOREIGN KEY(exercise_id) REFERENCES app_exercise(id)
);

CREATE TABLE app_equipment (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL UNIQUE,
  created_at_ms INTEGER NOT NULL
);

CREATE TABLE app_exercise_equipment (
  exercise_id TEXT NOT NULL,
  equipment_id TEXT NOT NULL,
  PRIMARY KEY (exercise_id, equipment_id),
  FOREIGN KEY(exercise_id) REFERENCES app_exercise(id),
  FOREIGN KEY(equipment_id) REFERENCES app_equipment(id)
);

CREATE TABLE app_training_session (
  id TEXT NOT NULL PRIMARY KEY,
  owner_user_id TEXT NOT NULL,
  routine_template_id TEXT,
  started_at_ms INTEGER NOT NULL,
  ended_at_ms INTEGER,
  title TEXT,
  note TEXT,
  location_text TEXT,
  modality TEXT, -- Functional training type: 'cardio_endurance', 'resistance_lifting', 'isometric_stretching', 'sports', or NULL for 'Free Training'
  intent TEXT,
  perceived_session_rpe REAL,
  session_feeling INTEGER, -- session effort rating 1-5, nullable (1=Very easy, 5=Max effort)
  quality_rating INTEGER, -- Reserved for computed session quality score, nullable
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  deleted_at_ms INTEGER,
  row_version INTEGER NOT NULL DEFAULT 0,
  is_dirty INTEGER NOT NULL DEFAULT 1
);
CREATE INDEX IF NOT EXISTS IX_session_started_at ON app_training_session(started_at_ms);
CREATE INDEX IF NOT EXISTS IX_session_owner_dirty ON app_training_session(owner_user_id, is_dirty);

-- Profile data for the single-user MVP.
-- Future SqliteWorkoutRepository contract:
--   getProfile()            → SELECT * FROM app_user_profile WHERE id = 'local-user' LIMIT 1;
--   saveProfile(profile)    → INSERT ... ON CONFLICT(id) DO UPDATE
CREATE TABLE app_user_profile (
  id TEXT NOT NULL PRIMARY KEY,
  display_name TEXT,
  avatar_path TEXT,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  deleted_at_ms INTEGER,
  row_version INTEGER NOT NULL DEFAULT 0,
  is_dirty INTEGER NOT NULL DEFAULT 1
);

-- SESSION HISTORY QUERY NOTES (Feb 2026):
-- - WorkoutRepository.getAllSessions():
--   SELECT * FROM app_training_session ORDER BY started_at_ms DESC;
-- - WorkoutRepository.getSessionsByDateRange(fromMs, toMs):
--   SELECT * FROM app_training_session WHERE started_at_ms BETWEEN ? AND ? ORDER BY started_at_ms ASC;
-- - WorkoutRepository.updateSessionFeeling(sessionId, feeling):
--   UPDATE app_training_session SET session_feeling = ?, updated_at_ms = ? WHERE id = ?;
-- - WorkoutRepository.getPersonalRecordCandidates(exerciseId, metricId?):
--   SELECT MAX(COALESCE(o.value_real, o.value_int))
--   FROM app_effort_observation o
--   JOIN app_segment_effort e ON e.id = o.effort_id
--   JOIN app_session_segment s ON s.id = e.segment_id
--   JOIN app_training_session t ON t.id = s.session_id
--   WHERE e.exercise_id = ?
--     AND t.ended_at_ms IS NOT NULL
--     AND (? IS NULL OR o.metric_id = ?);
--
-- ACTIVE SESSION PERSISTENCE (May 2026):
-- - WorkoutRepository.getInProgressSessions():
--   SELECT * FROM app_training_session
--   WHERE ended_at_ms IS NULL
--   ORDER BY started_at_ms DESC;
--
--   Used at cold-start to detect dangling in-progress sessions.
--   The caller (WorkoutState.checkForInProgressSession) keeps only the most
--   recent result and calls deleteSession() for any older duplicates.
--   Malformed rows should be caught by the Dart parse layer, not the query.

CREATE TABLE app_session_discipline (
  session_id TEXT NOT NULL,
  discipline_id TEXT NOT NULL,
  is_primary INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (session_id, discipline_id),
  FOREIGN KEY(session_id) REFERENCES app_training_session(id),
  FOREIGN KEY(discipline_id) REFERENCES app_discipline(id)
);

CREATE TABLE app_session_segment (
  id TEXT NOT NULL PRIMARY KEY,
  session_id TEXT NOT NULL,
  order_index INTEGER NOT NULL,
  segment_type TEXT NOT NULL,
  discipline_id TEXT,
  name TEXT,
  note TEXT,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  deleted_at_ms INTEGER,
  row_version INTEGER NOT NULL DEFAULT 0,
  is_dirty INTEGER NOT NULL DEFAULT 1,
  FOREIGN KEY(session_id) REFERENCES app_training_session(id),
  FOREIGN KEY(discipline_id) REFERENCES app_discipline(id)
);
CREATE INDEX IF NOT EXISTS IX_segment_session_order ON app_session_segment(session_id, order_index);

CREATE TABLE app_segment_effort (
  id TEXT NOT NULL PRIMARY KEY,
  segment_id TEXT NOT NULL,
  order_index INTEGER NOT NULL,
  effort_kind TEXT NOT NULL,
  exercise_id TEXT,
  note TEXT,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  deleted_at_ms INTEGER,
  row_version INTEGER NOT NULL DEFAULT 0,
  is_dirty INTEGER NOT NULL DEFAULT 1,
  FOREIGN KEY(segment_id) REFERENCES app_session_segment(id) ON DELETE CASCADE,
  FOREIGN KEY(exercise_id) REFERENCES app_exercise(id)
);
CREATE INDEX IF NOT EXISTS IX_effort_segment_order ON app_segment_effort(segment_id, order_index);
CREATE INDEX IF NOT EXISTS IX_effort_exercise ON app_segment_effort(exercise_id);

-- DELETE NOTES for app_segment_effort:
-- When deleting an effort:
--   1. Set deleted_at_ms for soft delete (preserves history)
--   2. For hard delete, must first delete all app_effort_observation rows for this effort
--   3. OR use ON DELETE CASCADE foreign key on app_effort_observation.effort_id

CREATE TABLE app_unit (
  id TEXT NOT NULL PRIMARY KEY,
  key TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  unit_type TEXT,
  created_at_ms INTEGER NOT NULL
);

-- Timestamped profile measurement history.
-- Future SqliteWorkoutRepository contract:
--   getMeasurementHistory(type) → filter by measurement_type, ORDER BY recorded_at_ms DESC
--   getLatestMeasurement(type)  → same query with LIMIT 1
CREATE TABLE app_body_measurement_entry (
  id TEXT NOT NULL PRIMARY KEY,
  user_profile_id TEXT NOT NULL,
  measurement_type TEXT NOT NULL,
  value REAL NOT NULL,
  unit_id TEXT NOT NULL,
  recorded_at_ms INTEGER NOT NULL,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  deleted_at_ms INTEGER,
  row_version INTEGER NOT NULL DEFAULT 0,
  is_dirty INTEGER NOT NULL DEFAULT 1,
  FOREIGN KEY(user_profile_id) REFERENCES app_user_profile(id),
  FOREIGN KEY(unit_id) REFERENCES app_unit(id)
);
CREATE INDEX IF NOT EXISTS IX_body_measurement_type_recorded
  ON app_body_measurement_entry(measurement_type, recorded_at_ms DESC);
CREATE INDEX IF NOT EXISTS IX_body_measurement_user_recorded
  ON app_body_measurement_entry(user_profile_id, recorded_at_ms DESC);

CREATE TABLE app_metric_definition (
  id TEXT NOT NULL PRIMARY KEY,
  key TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  data_type TEXT NOT NULL,
  default_unit_id TEXT,
  is_core INTEGER NOT NULL DEFAULT 0,
  applies_to_effort_kind TEXT,
  created_at_ms INTEGER NOT NULL,
  FOREIGN KEY(default_unit_id) REFERENCES app_unit(id)
);

CREATE TABLE app_metric_applicability (
  metric_id TEXT NOT NULL,
  effort_kind TEXT NOT NULL,
  PRIMARY KEY (metric_id, effort_kind),
  FOREIGN KEY(metric_id) REFERENCES app_metric_definition(id)
);

CREATE TABLE app_effort_observation (
  id TEXT NOT NULL PRIMARY KEY,
  effort_id TEXT NOT NULL,
  metric_id TEXT NOT NULL,
  unit_id TEXT,
  value_int INTEGER,
  value_real REAL,
  value_text TEXT,
  value_bool INTEGER,
  value_source TEXT, -- 'gps' | 'entered' | 'estimated', metric-distance rows only (D-311)
  rpe_rating INTEGER, -- RPE 1-10, nullable, reserved for future use
  rest_duration_ms INTEGER, -- Rest before this set in ms, nullable
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  deleted_at_ms INTEGER,
  row_version INTEGER NOT NULL DEFAULT 0,
  is_dirty INTEGER NOT NULL DEFAULT 1,
  FOREIGN KEY(effort_id) REFERENCES app_segment_effort(id) ON DELETE CASCADE,
  FOREIGN KEY(metric_id) REFERENCES app_metric_definition(id),
  FOREIGN KEY(unit_id) REFERENCES app_unit(id),
  -- At most one value column carries the value. `value_bool` is a flag the
  -- model writes on every row (0 or 1), so it does not count as a value: a
  -- skipped set stores reps in `value_int` and the marker in `value_bool`
  -- (D-330).
  CHECK (
    (CASE WHEN value_int IS NOT NULL THEN 1 ELSE 0 END)
    + (CASE WHEN value_real IS NOT NULL THEN 1 ELSE 0 END)
    + (CASE WHEN value_text IS NOT NULL THEN 1 ELSE 0 END) <= 1
  ),
  -- A source belongs to a distance row and is one of the three the model
  -- accepts, so a row can never claim a provenance that does not exist.
  CHECK (
    value_source IS NULL OR (
      metric_id = 'metric-distance'
      AND value_source IN ('gps', 'entered', 'estimated')
    )
  )
);
CREATE INDEX IF NOT EXISTS IX_obs_effort ON app_effort_observation(effort_id);
CREATE INDEX IF NOT EXISTS IX_obs_metric ON app_effort_observation(metric_id);

-- DELETE NOTES for app_effort_observation:
-- Individual observations can be deleted to remove sets/entries from an effort
-- When deleting by effort_id (removing entire exercise from session):
--   DELETE FROM app_effort_observation WHERE effort_id = ?;
--   Then: DELETE FROM app_segment_effort WHERE id = ?;
-- With ON DELETE CASCADE, deleting an effort automatically deletes its observations

CREATE TABLE app_exercise_pr (
  id TEXT NOT NULL PRIMARY KEY,
  exercise_id TEXT NOT NULL,
  metric_id TEXT NOT NULL,
  best_value_real REAL,
  best_value_int INTEGER,
  best_session_id TEXT,
  best_effort_id TEXT,
  computed_at_ms INTEGER NOT NULL,
  FOREIGN KEY(exercise_id) REFERENCES app_exercise(id),
  FOREIGN KEY(metric_id) REFERENCES app_metric_definition(id),
  FOREIGN KEY(best_session_id) REFERENCES app_training_session(id),
  FOREIGN KEY(best_effort_id) REFERENCES app_segment_effort(id)
);
CREATE INDEX IF NOT EXISTS IX_exercise_pr_ex_metric ON app_exercise_pr(exercise_id, metric_id);

CREATE TABLE app_training_plan (
  id TEXT NOT NULL PRIMARY KEY,
  owner_user_id TEXT NOT NULL,
  name TEXT NOT NULL,
  description TEXT,
  is_archived INTEGER NOT NULL DEFAULT 0,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL
);

CREATE TABLE app_focus_block (
  id TEXT NOT NULL PRIMARY KEY,
  plan_id TEXT NOT NULL,
  name TEXT NOT NULL,
  start_date TEXT NOT NULL,
  end_date TEXT NOT NULL,
  note TEXT,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  FOREIGN KEY(plan_id) REFERENCES app_training_plan(id)
);

CREATE TABLE app_plan_day (
  id TEXT NOT NULL PRIMARY KEY,
  plan_id TEXT NOT NULL,
  block_id TEXT,
  date TEXT NOT NULL,
  name TEXT,
  note TEXT,
  status TEXT NOT NULL DEFAULT 'planned',
  linked_session_id TEXT,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  FOREIGN KEY(plan_id) REFERENCES app_training_plan(id),
  FOREIGN KEY(block_id) REFERENCES app_focus_block(id),
  FOREIGN KEY(linked_session_id) REFERENCES app_training_session(id)
);
CREATE INDEX IF NOT EXISTS IX_plan_day_plan_date ON app_plan_day(plan_id, date);

CREATE TABLE app_workout_template (
  id TEXT NOT NULL PRIMARY KEY,
  owner_user_id TEXT,
  name TEXT NOT NULL,
  description TEXT,
  focus_modality TEXT,
  primary_discipline_id TEXT,
  note TEXT,
  -- 1 when this template shipped as a built-in demo via the versioned
  -- catalog refresh pipeline (see SeedEntryType.routineTemplate).
  -- Informational: deletion/edit gating is per-entry tombstone based.
  is_built_in_demo INTEGER NOT NULL DEFAULT 0,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  FOREIGN KEY(primary_discipline_id) REFERENCES app_discipline(id)
);

CREATE TABLE app_template_segment (
  id TEXT NOT NULL PRIMARY KEY,
  template_id TEXT NOT NULL,
  order_index INTEGER NOT NULL,
  segment_type TEXT NOT NULL,
  discipline_id TEXT,
  name TEXT,
  note TEXT,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  FOREIGN KEY(template_id) REFERENCES app_workout_template(id),
  FOREIGN KEY(discipline_id) REFERENCES app_discipline(id)
);

CREATE TABLE app_template_effort (
  id TEXT NOT NULL PRIMARY KEY,
  template_segment_id TEXT NOT NULL,
  order_index INTEGER NOT NULL,
  effort_kind TEXT NOT NULL,
  modality TEXT, -- Optional per-exercise modality for routine tracking
  exercise_id TEXT,
  note TEXT,
  rest_seconds INTEGER,
  rest_type TEXT,
  created_at_ms INTEGER NOT NULL,
  FOREIGN KEY(template_segment_id) REFERENCES app_template_segment(id) ON DELETE CASCADE,
  FOREIGN KEY(exercise_id) REFERENCES app_exercise(id)
);

CREATE TABLE app_template_target (
  id TEXT NOT NULL PRIMARY KEY,
  template_effort_id TEXT NOT NULL,
  metric_id TEXT NOT NULL,
  set_index INTEGER, -- 0-based set index for per-set targets
  unit_id TEXT,
  target_min REAL,
  target_max REAL,
  target_int INTEGER,
  target_text TEXT,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  FOREIGN KEY(template_effort_id) REFERENCES app_template_effort(id) ON DELETE CASCADE,
  FOREIGN KEY(metric_id) REFERENCES app_metric_definition(id),
  FOREIGN KEY(unit_id) REFERENCES app_unit(id)
);

CREATE TABLE app_plan_day_template (
  plan_day_id TEXT NOT NULL,
  template_id TEXT NOT NULL,
  PRIMARY KEY (plan_day_id, template_id),
  FOREIGN KEY(plan_day_id) REFERENCES app_plan_day(id),
  FOREIGN KEY(template_id) REFERENCES app_workout_template(id)
);

CREATE TABLE app_tag (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL UNIQUE,
  created_at_ms INTEGER NOT NULL
);

CREATE TABLE app_session_tag (
  session_id TEXT NOT NULL,
  tag_id TEXT NOT NULL,
  PRIMARY KEY (session_id, tag_id),
  FOREIGN KEY(session_id) REFERENCES app_training_session(id),
  FOREIGN KEY(tag_id) REFERENCES app_tag(id)
);

CREATE TABLE app_exercise_tag (
  exercise_id TEXT NOT NULL,
  tag_id TEXT NOT NULL,
  PRIMARY KEY (exercise_id, tag_id),
  FOREIGN KEY(exercise_id) REFERENCES app_exercise(id),
  FOREIGN KEY(tag_id) REFERENCES app_tag(id)
);

-- Exercise capabilities for modality-aware ranking
-- Maps each exercise to a set of capability flags indicating what tracking methods it supports.
-- Used for intelligent exercise recommendation in the exercise picker.
--
-- Capability flags:
--   'time'     - Continuous duration tracking (e.g., running, holding)
--   'distance' - Distance covered (e.g., running, cycling)
--   'reps'     - Repetition counting (e.g., strength exercises)
--   'sets'     - Set grouping (e.g., strength exercises)
--   'load'     - External weight/resistance (e.g., barbell exercises)
--   'bilateral' - One side at a time; log both sides as one combined set
--   'hold'     - Isometric hold duration (e.g., planks, wall sits)
--   'rounds'   - Round/period segmentation (e.g., boxing, sports)
--
-- Exercise Ranking Algorithm (in workoutRepository.getExercisesRankedForModality):
-- When a user creates a session with a specific modality (e.g., cardio_endurance), exercises
-- are ranked by their relevance to that modality using a multi-factor scoring system:
--
-- Scoring breakdown (total: 0-100):
--   1. Discipline affinity (0-40): Does the exercise's discipline belong to the modality's category?
--      - E.g., Running discipline (category-cardio) gets 40 points in cardio_endurance modality
--   2. Primary capability match (0-30): What fraction of modality's core capabilities does the exercise support?
--      - E.g., cardio_endurance has primary ['time', 'distance']; exercise with ['time'] gets 15 points
--   3. Secondary capability bonus (0-10): What fraction of modality's bonus capabilities matched?
--   4. Isometric nature bonus (0-15): Special recognition for isometric exercises (hold + time capabilities)
--      - Allows cross-category isometric exercises (e.g., calisthenics planks) to score well in isometric_stretching
--   5. Anti-capability penalty (0 to -20): Does the exercise have capabilities from conflicting modalities?
--      - E.g., 'load' capability in cardio context suggests strength focus, reduces score
--   6. No-overlap penalty (0 or -10): No primary capabilities matched AND different category
--
-- Recommendation threshold: RECOMMENDED_SCORE_THRESHOLD = 50.0 (lib/core/constants/modality_config.dart)
-- Feature: Exercise relevance score is now attached to Exercise objects returned by getExercisesRankedForModality()
-- The score is transient (computed at query time, never persisted) and used for UI partitioning:
--   - "Recommended" section: score >= 50.0
--   - "Other" section: score < 50.0
--
-- Modality configurations (lib/core/constants/modality_config.dart):
--   cardio_endurance:
--     categoryId: category-cardio
--     primaryCapabilities: ['time', 'distance']
--     secondaryCapabilities: ['rounds']
--     antiCapabilities: ['load', 'hold']
--   resistance_lifting:
--     categoryId: category-resistance
--     primaryCapabilities: ['reps', 'sets', 'load']
--     secondaryCapabilities: ['time']
--     antiCapabilities: ['distance', 'rounds', 'hold']
--   sports:
--     categoryId: category-sports
--     primaryCapabilities: ['time', 'rounds']
--     secondaryCapabilities: ['distance']
--     antiCapabilities: ['load', 'hold']
--   isometric_stretching:
--     categoryId: category-isometric
--     primaryCapabilities: ['hold', 'time']
--     secondaryCapabilities: ['sets']
--     antiCapabilities: ['load', 'distance', 'rounds']
--
-- Example: Barbell Squat with capabilities ['reps', 'sets', 'load', 'time']
--   In resistance_lifting:  Score = 40 (discipline) + 30 (all 3 primary) + 0 (secondary) + 0 (no anti) = 70 → Recommended
--   In cardio_endurance:    Score = 0 (different category) + 0 (no primary) + 0 (no secondary) + -20 (load anti) = -20 → clamp to 0 → Others
--
-- Example: Plank Hold (calisthenics discipline) with capabilities ['hold', 'time', 'sets']
--   In isometric_stretching: Score = 0 (category-resistance ≠ category-isometric) + 30 (primary 'hold', 'time')
--                                     + 10 (secondary 'sets') + 15 (isometric nature bonus) + 0 (no anti) = 55 → Recommended
--   In resistance_lifting:   Score = 0 (different category) + 0 (no primary reps/load) + 0 (no secondary)
--                                     + 0 (no isometric bonus - no 'load' primary) + 0 (no anti) + -10 (no-overlap) = -10 → clamp to 0 → Others
--
-- Isometric Nature Bonus Rationale:
-- Isometric exercises (plank, dead hang, wall sit, etc.) are bodyweight/calisthenics movements, not
-- stretching exercises. However, they share the isometric nature (hold + time capabilities) with the
-- isometric_stretching modality. The +15 point bonus recognizes this cross-category affinity, allowing
-- calisthenics isometric holds to appear in "Recommended" when creating a workout in isometric_stretching mode.
--
-- Note: The 'time' capability is present on almost all exercises because virtually anything can be
-- done for duration. This is why the isometric nature bonus specifically checks for BOTH 'hold' AND 'time'
-- and only applies in modalities that list 'hold' as a primary capability (currently: isometric_stretching).
CREATE TABLE app_exercise_capability (
  exercise_id TEXT NOT NULL,
  capability TEXT NOT NULL,
  PRIMARY KEY (exercise_id, capability),
  FOREIGN KEY(exercise_id) REFERENCES app_exercise(id)
);
CREATE INDEX IF NOT EXISTS IX_exercise_capability_cap ON app_exercise_capability(capability);

-- ROUND INSTANCES (Feb 2026 Refactor — updated with explicit state model):
-- ==========================================
-- Replaces the metric-rounds + metric-round-duration observation pair pattern for round
-- (effortKind == 'round') exercises. Each row is a single timed round of one effort.
--
-- Lifecycle / state transitions:
--   1. Created on addRound():
--        state = 'notStarted', started_at_ms = 0, total_paused_duration_ms = 0
--   2. Started on startRound():
--        state = 'active', started_at_ms = wall-clock epoch ms
--   3. Paused on pauseRound():
--        state = 'paused', paused_at_ms = wall-clock epoch ms
--   4. Resumed on resumeRound():
--        state = 'active', total_paused_duration_ms += (now - paused_at_ms), paused_at_ms = NULL
--   5. Completed naturally (countdown → 0):
--        state = 'finished', completed = 1,
--        actual_duration_secs = planned_duration_secs,
--        finished_at_ms = started_at_ms + (planned_duration_secs * 1000) + total_paused_duration_ms
--   6. Ended early (manual log) or session close:
--        state = 'finished', completed = 0,
--        actual_duration_secs = elapsed (now - started_at_ms - total_paused_duration_ms) / 1000,
--        finished_at_ms = now
--
-- Allowed state transitions:
--   notStarted → active
--   active     → paused | finished
--   paused     → active | finished
--   finished   → (none — terminal)
--
-- Rules:
--   - completed = 1 ONLY when countdown naturally reaches zero (never inferred from duration)
--   - elapsed = now - started_at_ms - total_paused_duration_ms  (always derived from timestamps)
--   - actual_duration_secs stores final elapsed; countdown is UI-only presentation
--   - Partial rounds are never discarded
--   - finished is terminal — no further mutations allowed
--   - ON DELETE CASCADE ensures automatic cleanup when the parent effort is deleted
--
-- Backward compatibility:
--   Existing rows without state/paused_at_ms/total_paused_duration_ms columns use
--   SQLite column defaults ('notStarted' / NULL / 0). The Dart fromMap() infers
--   state from finished_at_ms and started_at_ms when the state column is missing.
--
-- SqliteWorkoutRepository implementation notes:
--   getRoundInstances(effortId):
--     SELECT * FROM app_round_instance WHERE effort_id = ? ORDER BY round_index ASC;
--   createRoundInstance(instance):
--     INSERT INTO app_round_instance VALUES (...);
--   updateRoundInstance(instance):
--     UPDATE app_round_instance SET
--       planned_duration_secs=?, actual_duration_secs=?, started_at_ms=?,
--       finished_at_ms=?, completed=?, state=?, paused_at_ms=?,
--       total_paused_duration_ms=?, updated_at_ms=?
--     WHERE id = ?;
--   deleteRoundInstance(id):
--     DELETE FROM app_round_instance WHERE id = ?;
--   deleteRoundInstancesForEffort(effortId):
--     DELETE FROM app_round_instance WHERE effort_id = ?;
--
-- Migration (for existing production databases — add new columns with safe defaults):
--   ALTER TABLE app_round_instance ADD COLUMN state TEXT NOT NULL DEFAULT 'notStarted';
--   ALTER TABLE app_round_instance ADD COLUMN paused_at_ms INTEGER;
--   ALTER TABLE app_round_instance ADD COLUMN total_paused_duration_ms INTEGER NOT NULL DEFAULT 0;
--   -- Back-fill state from existing fields:
--   UPDATE app_round_instance SET state = 'finished' WHERE finished_at_ms IS NOT NULL;
--   UPDATE app_round_instance SET state = 'active'
--     WHERE finished_at_ms IS NULL AND started_at_ms > 0;
CREATE TABLE app_round_instance (
  id TEXT NOT NULL PRIMARY KEY,
  effort_id TEXT NOT NULL,
  round_index INTEGER NOT NULL,                        -- 0-based round number within the effort
  planned_duration_secs INTEGER NOT NULL DEFAULT 180,  -- User-configurable countdown target
  actual_duration_secs INTEGER NOT NULL DEFAULT 0,     -- Final elapsed secs; 0 while in-progress
  started_at_ms INTEGER NOT NULL DEFAULT 0,            -- 0 = not yet started
  finished_at_ms INTEGER,                              -- NULL = not finished
  completed INTEGER NOT NULL DEFAULT 0,                -- 1 = countdown reached zero naturally
  state TEXT NOT NULL DEFAULT 'notStarted',            -- RoundState: notStarted|active|paused|finished
  paused_at_ms INTEGER,                                -- Wall-clock ms when paused; NULL if not paused
  total_paused_duration_ms INTEGER NOT NULL DEFAULT 0, -- Accumulated pause time in ms
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  FOREIGN KEY(effort_id) REFERENCES app_segment_effort(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS IX_round_instance_effort ON app_round_instance(effort_id, round_index);

-- ENTRY REST RECORDS (March 2026 — extended June 2026 for pause/resume)
-- =================================================================
-- Tracks the actual recovery time between consecutive sets/rounds for any effort kind.
-- Created when a set is logged (rest_start_ms). Closed with rest_end_ms when the
-- next set/round is actively begun. rest_end_ms IS NULL while the athlete is resting.
-- Works uniformly for effort kinds: set, round, timed, drill, and any future kinds.
-- On DELETE CASCADE ensures automatic cleanup when the parent effort is deleted.
--
-- Pause / resume (June 2026, feedback-pack PR 4):
--   The athlete can tap the rest tile to pause (stop the counted time) and
--   resume. The pause is captured as rest_paused_at_ms; the elapsed
--   formula subtracts rest_paused_duration_ms (accumulated across all
--   pause/resume cycles) so the recorded rest duration excludes any
--   stopped interval. While paused, rest_is_paused is `true` and the
--   elapsed is frozen at the pause time; on resume, the new pause-time
--   is added to the accumulator. All three fields are persisted so the
--   pause state survives app backgrounding and reloads.
--
-- SqliteWorkoutRepository implementation notes:
--   getEntryRests(effortId):
--     SELECT * FROM app_entry_rest WHERE effort_id = ? ORDER BY entry_index ASC;
--   createEntryRest(rest):
--     INSERT INTO app_entry_rest VALUES (...);
--   updateEntryRest(rest):
--     UPDATE app_entry_rest SET
--       rest_end_ms=?, rest_is_paused=?, rest_paused_at_ms=?,
--       rest_paused_duration_ms=?, updated_at_ms=?
--     WHERE id=?;
--   deleteEntryRestsForEffort(effortId):
--     DELETE FROM app_entry_rest WHERE effort_id = ?;
--
-- Migration (for existing production databases — add new columns with safe defaults):
--   ALTER TABLE app_entry_rest ADD COLUMN rest_is_paused INTEGER NOT NULL DEFAULT 0;
--   ALTER TABLE app_entry_rest ADD COLUMN rest_paused_at_ms INTEGER;
--   ALTER TABLE app_entry_rest ADD COLUMN rest_paused_duration_ms INTEGER NOT NULL DEFAULT 0;
CREATE TABLE app_entry_rest (
  id            TEXT    NOT NULL PRIMARY KEY,
  effort_id     TEXT    NOT NULL,
  entry_index   INTEGER NOT NULL,   -- 0-based: this rest precedes this set/round
  rest_start_ms INTEGER NOT NULL,   -- wall-clock epoch ms when previous set was logged
  rest_end_ms   INTEGER,            -- wall-clock epoch ms when next set/round began; NULL = still resting
  rest_is_paused         INTEGER NOT NULL DEFAULT 0, -- 1 = rest tile tapped to stop counted time
  rest_paused_at_ms      INTEGER,                  -- wall-clock ms when paused; NULL if not paused
  rest_paused_duration_ms INTEGER NOT NULL DEFAULT 0, -- accumulated pause time in ms, excluded from recorded rest duration
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  FOREIGN KEY(effort_id) REFERENCES app_segment_effort(id) ON DELETE CASCADE
);
CREATE UNIQUE INDEX IF NOT EXISTS UX_entry_rest_effort_index
  ON app_entry_rest(effort_id, entry_index);

CREATE TABLE IF NOT EXISTS app_exercise_note (
  id              TEXT    NOT NULL PRIMARY KEY,
  exercise_id     TEXT    NOT NULL,
  note            TEXT    NOT NULL,
  last_session_id TEXT,
  created_at_ms   INTEGER NOT NULL,
  updated_at_ms   INTEGER NOT NULL,
  FOREIGN KEY(exercise_id) REFERENCES app_exercise(id) ON DELETE CASCADE
);
CREATE UNIQUE INDEX IF NOT EXISTS UX_exercise_note_exercise
  ON app_exercise_note(exercise_id);

-- TIMED INSTANCES (Feb 2026)
-- ==========================
-- Stores the full lifecycle of each timed entry for effortKind == 'timed' or 'drill' efforts.
-- Replaces the old duration EffortObservation for these effort kinds.
-- Companion metrics (distance for timed, extra weight for drill) remain as EffortObservation records.
--
-- Design mirrors app_round_instance but with key differences:
--   - entry_index instead of round_index (same semantics, different naming)
--   - target_duration_secs instead of planned_duration_secs (0 = open-ended, no alert)
--   - No completed flag (timed/drill count UP; no natural completion concept)
--   - elapsed counts up without upper clamp (rounds count down)
--
-- Lifecycle:
--   1. Created:   state = 'notStarted', started_at_ms = 0
--   2. Started:   state = 'active', started_at_ms = now
--   3. Paused:    state = 'paused', paused_at_ms = now
--   4. Resumed:   state = 'active', total_paused_duration_ms += (now - paused_at_ms), paused_at_ms = NULL
--   5. Finished:  state = 'finished', actual_duration_secs = derived from timestamps, finished_at_ms = now
--   6. Session close: same as finish (via _persistActiveTimedEntries safety net)
--
-- Rules:
--   - finished is terminal — no further mutations allowed
--   - ON DELETE CASCADE ensures automatic cleanup when the parent effort is deleted
--
-- SqliteWorkoutRepository implementation notes:
--   getTimedInstances(effortId):
--     SELECT * FROM app_timed_instance WHERE effort_id = ? ORDER BY entry_index ASC;
--   createTimedInstance(instance):
--     INSERT INTO app_timed_instance VALUES (...);
--   updateTimedInstance(instance):
--     UPDATE app_timed_instance SET
--       target_duration_secs=?, actual_duration_secs=?, started_at_ms=?,
--       finished_at_ms=?, state=?, paused_at_ms=?,
--       total_paused_duration_ms=?, updated_at_ms=?
--     WHERE id = ?;
--   deleteTimedInstance(id):
--     DELETE FROM app_timed_instance WHERE id = ?;
--   deleteTimedInstancesForEffort(effortId):
--     DELETE FROM app_timed_instance WHERE effort_id = ?;
CREATE TABLE app_timed_instance (
  id TEXT NOT NULL PRIMARY KEY,
  effort_id TEXT NOT NULL,
  entry_index INTEGER NOT NULL,                        -- 0-based entry number within the effort
  target_duration_secs INTEGER NOT NULL DEFAULT 0,     -- User-set target; 0 = open-ended (no alert)
  actual_duration_secs INTEGER NOT NULL DEFAULT 0,     -- Final elapsed secs; 0 while in-progress
  started_at_ms INTEGER NOT NULL DEFAULT 0,            -- 0 = not yet started
  finished_at_ms INTEGER,                              -- NULL = not finished
  state TEXT NOT NULL DEFAULT 'notStarted',            -- TimedState: notStarted|active|paused|finished
  paused_at_ms INTEGER,                                -- Wall-clock ms when paused; NULL if not paused
  total_paused_duration_ms INTEGER NOT NULL DEFAULT 0, -- Accumulated pause time in ms
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  FOREIGN KEY(effort_id) REFERENCES app_segment_effort(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS IX_timed_instance_effort ON app_timed_instance(effort_id, entry_index);

CREATE TABLE app_muscle_group (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL UNIQUE,
  parent_id TEXT REFERENCES app_muscle_group(id),      -- Region of a muscle; NULL for a region and for a standalone entry
  created_at_ms INTEGER NOT NULL
);

CREATE TABLE app_exercise_muscle_group (
  exercise_id TEXT NOT NULL,
  muscle_group_id TEXT NOT NULL,
  is_primary INTEGER NOT NULL DEFAULT 0,               -- 1 = primary link, 0 = secondary link
  PRIMARY KEY (exercise_id, muscle_group_id),
  FOREIGN KEY(exercise_id) REFERENCES app_exercise(id),
  FOREIGN KEY(muscle_group_id) REFERENCES app_muscle_group(id)
);
-- SqliteWorkoutRepository.setExerciseMuscleLinks(exerciseId, links)
-- should replace the exercise's existing rows with the given links, one row per link,
-- with is_primary 1 for a primary link and 0 for a secondary link.

CREATE TABLE app_sync_event (
  event_id TEXT NOT NULL PRIMARY KEY,
  device_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  created_at_ms INTEGER NOT NULL,
  event_type TEXT NOT NULL,
  entity_type TEXT,
  entity_id TEXT,
  op TEXT NOT NULL,
  payload TEXT NOT NULL,
  server_sequence INTEGER,
  pushed_at_ms INTEGER,
  applied_at_ms INTEGER
);
CREATE INDEX IF NOT EXISTS IX_sync_event_user_seq ON app_sync_event(user_id, server_sequence);
CREATE INDEX IF NOT EXISTS IX_sync_event_user_device ON app_sync_event(user_id, device_id);

CREATE TABLE app_sync_op_local_example (
  id TEXT NOT NULL PRIMARY KEY,
  device_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  op_time_ms INTEGER NOT NULL,
  entity_type TEXT NOT NULL,
  entity_id TEXT,
  op TEXT NOT NULL,
  payload TEXT NOT NULL,
  pushed INTEGER NOT NULL DEFAULT 0
);

-- PLANNED SESSIONS (Calendar & Periods Feature — Mar 2026)
-- ========================================================
-- Lightweight scheduling records for future (or past) session intents.
-- Unlike app_training_session (which holds full workout data), a planned
-- session is purely intent data: a date-tagged plan to train.
--
-- When a planned session is actually executed, linked_session_id may be set
-- to point to the resulting app_training_session row.
--
-- recurrence_rule is RESERVED for future recurrence support; store NULL now.
-- Future implementation will likely use an iCalendar-style RRULE string
-- (e.g. "FREQ=WEEKLY;BYDAY=MO,WE,FR") or a custom JSON rule object.
--
-- Calendar indicator rules (presentation only — no schema impact):
--   is_completed = 0 → outlined circle indicator (planned, not done)
--   is_completed = 1 → filled circle indicator   (completed)
--   Circle colour derived from modality in Dart (ModalityColorUtils).
--
-- SqliteWorkoutRepository implementation notes:
--   getPlannedSessions():
--     SELECT * FROM app_planned_session ORDER BY scheduled_date_ms ASC;
--
--   getPlannedSessionsForDateRange(fromMs, toMs):
--     SELECT * FROM app_planned_session
--     WHERE scheduled_date_ms >= ? AND scheduled_date_ms <= ?
--     ORDER BY scheduled_date_ms ASC;
--
--   createPlannedSession(session):
--     INSERT INTO app_planned_session VALUES (...);
--
--   updatePlannedSession(session):
--     UPDATE app_planned_session
--     SET modality=?, title=?, note=?, is_completed=?,
--         linked_session_id=?, updated_at_ms=?
--     WHERE id = ?;
--
--   deletePlannedSession(id):
--     DELETE FROM app_planned_session WHERE id = ?;
--
--   Calendar demo cleanup migration (if older beta rows exist):
--     DELETE FROM app_planned_session
--     WHERE id IN (
--       'planned-session-1', 'planned-session-2', 'planned-session-3',
--       'planned-session-4', 'planned-session-5', 'planned-session-6',
--       'planned-session-7', 'planned-session-8'
--     );
CREATE TABLE app_planned_session (
  id TEXT NOT NULL PRIMARY KEY,
  owner_user_id TEXT NOT NULL,
  scheduled_date_ms INTEGER NOT NULL,     -- Intended training day (midnight local, stored as that wall-clock time read as UTC)
  modality TEXT,                          -- Modality key or NULL for Free Training
  title TEXT,                             -- Optional short title
  note TEXT,                              -- Optional notes
  is_completed INTEGER NOT NULL DEFAULT 0, -- 0 = planned, 1 = completed
  linked_session_id TEXT,                 -- FK to app_training_session when executed
  routine_template_id TEXT,               -- FK to app_workout_template for routine-based plans
  recurrence_rule TEXT,                   -- Series rule as JSON text (RecurrenceRule.encode); NULL for a one-off plan
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  FOREIGN KEY(linked_session_id) REFERENCES app_training_session(id),
  FOREIGN KEY(routine_template_id) REFERENCES app_workout_template(id)
);
CREATE INDEX IF NOT EXISTS IX_planned_session_date
  ON app_planned_session(owner_user_id, scheduled_date_ms);

-- TRAINING PERIODS (Calendar & Periods Feature — Mar 2026)
-- =========================================================
-- Named date ranges with optional modality focus.
-- Used for training block planning (e.g. "Competition Prep", "Off-Season Strength").
--
-- OVERLAP RULE (enforced in Dart, not by a SQL constraint):
--   Periods may NOT overlap. Dart rejects creation when:
--     newPeriod.start_date_ms <= existing.end_date_ms
--     AND newPeriod.end_date_ms >= existing.start_date_ms
--
--   hasPeriodOverlap(startMs, endMs, excludeId):
--     SELECT COUNT(*) FROM app_training_period
--     WHERE (? IS NULL OR id != ?)   -- excludeId
--       AND start_date_ms <= ?       -- ? = endMs
--       AND end_date_ms   >= ?;      -- ? = startMs
--
-- focus_modalities_csv stores modality keys as a comma-separated string.
-- An empty string '' means all/unspecified modalities.
-- Example: 'cardio_endurance,resistance_lifting'
--
-- Future normalisation option:
--   A junction table app_training_period_modality(period_id TEXT, modality TEXT)
--   can replace the CSV column without changing the Dart model interface.
--   Migration: split CSV values via a UDF or script and INSERT into the junction.
--
-- SqliteWorkoutRepository implementation notes:
--   getPeriods():
--     SELECT * FROM app_training_period ORDER BY start_date_ms ASC;
--
--   getPeriodById(id):
--     SELECT * FROM app_training_period WHERE id = ?;
--
--   createPeriod(period):
--     INSERT INTO app_training_period VALUES (...);
--
--   updatePeriod(period):
--     UPDATE app_training_period
--     SET name=?, start_date_ms=?, end_date_ms=?,
--         focus_modalities_csv=?, notes=?, updated_at_ms=?
--     WHERE id = ?;
--
--   deletePeriod(id):
--     DELETE FROM app_training_period WHERE id = ?;
--
--   hasPeriodOverlap(startMs, endMs, excludeId):
--     SELECT COUNT(*) FROM app_training_period
--     WHERE (? IS NULL OR id != ?)
--       AND start_date_ms <= ?
--       AND end_date_ms   >= ?;
--
--   Calendar demo cleanup migration (if older beta rows exist):
--     DELETE FROM app_training_period WHERE id IN ('period-1', 'period-2');
CREATE TABLE app_training_period (
  id TEXT NOT NULL PRIMARY KEY,
  owner_user_id TEXT,
  name TEXT NOT NULL,
  start_date_ms INTEGER NOT NULL,          -- First day (midnight local, stored as that wall-clock time read as UTC)
  end_date_ms INTEGER NOT NULL,            -- Last day  (end-of-day local, stored as that wall-clock time read as UTC)
  focus_modalities_csv TEXT NOT NULL DEFAULT '', -- ''-separated modality keys; '' = all
  notes TEXT,
  color_hex TEXT,                          -- Hex color string (e.g. '#4CAF50') for calendar highlight; NULL = theme default
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  CHECK (end_date_ms >= start_date_ms)
);
CREATE INDEX IF NOT EXISTS IX_training_period_owner
  ON app_training_period(owner_user_id, start_date_ms);
CREATE INDEX IF NOT EXISTS IX_training_period_range
  ON app_training_period(start_date_ms, end_date_ms);

-- SESSION BLOCKS (Mar 2026)
-- =========================
-- Groups efforts within a session into named ordered blocks (e.g. "Warm-Up", "Main Work").
-- Deleting a block nulls block_id on linked efforts — does NOT delete the efforts themselves.
--
-- SESSION ORDERING (May 2026):
-- - top_level_order_index is the canonical active-session ordering key shared by
--   blocks and standalone efforts.
-- - block_order_index is the canonical ordering key for efforts inside a block.
-- - created_at_ms is never used as the primary ordering source.
--
-- SqliteWorkoutRepository implementation notes:
--   getSessionBlocks(sessionId):
--     SELECT * FROM app_session_block WHERE session_id = ?
--     ORDER BY top_level_order_index ASC, order_index ASC, created_at_ms ASC, id ASC;
--   getSegmentEfforts(segmentId):
--     SELECT * FROM app_segment_effort WHERE segment_id = ?
--     ORDER BY top_level_order_index ASC,
--              CASE WHEN block_id IS NULL THEN -1 ELSE block_order_index END ASC,
--              order_index ASC,
--              created_at_ms ASC,
--              id ASC;
--   createSessionBlock(block):
--     INSERT INTO app_session_block VALUES (...);
--   updateSessionBlock(block):
--     UPDATE app_session_block
--     SET name=?, order_index=?, top_level_order_index=?, updated_at_ms=?
--     WHERE id=?;
--   deleteSessionBlock(blockId):
--     DELETE FROM app_session_block WHERE id=?;
--     UPDATE app_segment_effort SET block_id=NULL WHERE block_id=?;
--   reorderSessionBlocks(sessionId, orderedIds): loop with index, UPDATE order_index
--   cloneSessionBlock(blockId): deep copy with new UUIDs for block + efforts + children
--
-- Migration (for existing databases):
--   ALTER TABLE app_training_session ADD COLUMN is_rolling INTEGER NOT NULL DEFAULT 0;
--   CREATE TABLE IF NOT EXISTS app_session_block (...);
--   ALTER TABLE app_segment_effort ADD COLUMN block_id TEXT REFERENCES app_session_block(id) ON DELETE SET NULL;
ALTER TABLE app_training_session ADD COLUMN is_rolling INTEGER NOT NULL DEFAULT 0;

CREATE TABLE IF NOT EXISTS app_session_block (
  id             TEXT    NOT NULL PRIMARY KEY,
  session_id     TEXT    NOT NULL,
  name           TEXT    NOT NULL,
  order_index    INTEGER NOT NULL DEFAULT 0,
  top_level_order_index INTEGER NOT NULL DEFAULT 0,
  created_at_ms  INTEGER NOT NULL,
  updated_at_ms  INTEGER NOT NULL,
  FOREIGN KEY(session_id) REFERENCES app_training_session(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS IX_session_block_session
  ON app_session_block(session_id, order_index);
CREATE INDEX IF NOT EXISTS IX_session_block_top_level
  ON app_session_block(session_id, top_level_order_index);

ALTER TABLE app_segment_effort
  ADD COLUMN block_id TEXT REFERENCES app_session_block(id) ON DELETE SET NULL;
ALTER TABLE app_segment_effort
  ADD COLUMN top_level_order_index INTEGER NOT NULL DEFAULT 0;
ALTER TABLE app_segment_effort
  ADD COLUMN block_order_index INTEGER;
CREATE INDEX IF NOT EXISTS IX_effort_segment_top_level
  ON app_segment_effort(segment_id, top_level_order_index);
CREATE INDEX IF NOT EXISTS IX_effort_block_order
  ON app_segment_effort(block_id, block_order_index);

-- NUTRITION TARGETS (June 2026)
-- ============================
-- User-defined daily nutrition goals. A single record per user, identified by
-- a fixed key 'user-targets'. All fields are nullable to support unset targets.
--
-- SqliteWorkoutRepository implementation notes:
--   getNutritionTarget():
--     SELECT * FROM app_nutrition_target WHERE id = 'user-targets';
--   saveNutritionTarget(target):
--     INSERT INTO app_nutrition_target (id, calories, protein, carbs, fat)
--     VALUES ('user-targets', ?, ?, ?, ?)
--     ON CONFLICT(id) DO UPDATE SET
--       calories=excluded.calories,
--       protein=excluded.protein,
--       carbs=excluded.carbs,
--       fat=excluded.fat;
-- NUTRITION TARGETS (June 2026 - Daily Targets Feature)
-- ======================================================
-- Stores daily nutrition targets that roll over day-by-day.
--
-- Fields:
--   id: Unique identifier (UUID)
--   date_ms: Day key (ms since epoch: the calendar date's UTC midnight, zone-independent), UNIQUE per date
--   calories, protein, carbs, fat: Target macronutrients (0.0 = unset/"no goal")
--   created_at_ms, updated_at_ms: Wall-clock timestamps
--
-- Backward-walk and forward-propagation logic:
--   When fetching a target for a date with no explicit entry, the repository
--   walks backward to find the most recent ancestor target and returns a copy
--   rolled forward to that date.
--
--   When saving a target, future dates that have identical values to the old target
--   are automatically updated to the new values (forward propagation).
--   Past targets are never modified.
--
-- Migration notes:
--   For existing installs with legacy single global target (old schema):
--   - Old record had id='user-targets', no date_ms or timestamps
--   - Migration converts nullable REAL fields to non-nullable (default 0.0)
--   - Old record is migrated to today's date in daily table
--
CREATE TABLE app_nutrition_target (
  id TEXT NOT NULL PRIMARY KEY,
  date_ms INTEGER UNIQUE,
  calories REAL NOT NULL DEFAULT 0.0,
  protein REAL NOT NULL DEFAULT 0.0,
  carbs REAL NOT NULL DEFAULT 0.0,
  fat REAL NOT NULL DEFAULT 0.0,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS IX_nutrition_target_date ON app_nutrition_target(date_ms DESC);

-- FOOD LIBRARY (June 2026)
-- ========================
-- User-created foods and food groups for nutrition logging.
-- Foods store macronutrient metadata and serving size.
-- Calories are computed (not stored): protein * 4 + carbs * 4 + fat * 9
--
-- Soft-delete via isArchived flag: archived foods do not appear in food pickers
-- but remain in storage so they can be referenced from historical consumed-food logs.
-- No hard-delete method is exposed — calorie calculations for past logs depend on
-- the original food record remaining intact.
--
-- SqliteWorkoutRepository implementation notes:
--   getFoodGroups(includeArchived=false):
--     SELECT * FROM app_food_group WHERE (? OR is_archived = 0) ORDER BY name ASC;
--   getFoodGroupById(id):
--     SELECT * FROM app_food_group WHERE id = ?;
--   createFoodGroup(group):
--     INSERT INTO app_food_group VALUES (...);
--   updateFoodGroup(group):
--     UPDATE app_food_group SET name=?, color=?, updated_at_ms=? WHERE id = ?;
--   archiveFoodGroup(id):
--     UPDATE app_food_group SET is_archived = 1, updated_at_ms = ? WHERE id = ?;
--   reassignFoodsToGroup(foodIds, targetGroupId):
--     UPDATE app_food SET group_id = ?, updated_at_ms = ?
--       WHERE id IN (?, ?, ...) AND is_catalog = 0;
--     -- Used by the Groups tab when deleting a non-empty group.
--     -- Foods are NEVER deleted by this method; their group_id is just
--     -- updated. Passing targetGroupId = NULL moves them to "Ungrouped".
--     -- Catalog foods (is_catalog = 1) are excluded by the WHERE clause.
--
--   getFoods(includeArchived=false):
--     SELECT * FROM app_food WHERE (? OR is_archived = 0) ORDER BY name ASC;
--   getFoodsByGroup(groupId, includeArchived=false):
--     SELECT * FROM app_food WHERE group_id = ? AND (? OR is_archived = 0) ORDER BY name ASC;
--   getFoodById(id):
--     SELECT * FROM app_food WHERE id = ?;
--   searchFoods(query, includeArchived=false):
--     SELECT * FROM app_food WHERE (? OR is_archived = 0)
--       AND LOWER(name) LIKE LOWER('%' || ? || '%') ORDER BY name ASC;
--   createFood(food):
--     INSERT INTO app_food VALUES (...);
--   updateFood(food):
--     UPDATE app_food SET name=?, group_id=?, serving_size=?, serving_unit=?,
--       protein=?, carbs=?, fiber=?, fat=?, sodium=?, is_archived=?, notes=?,
--       updated_at_ms=? WHERE id = ?;
--   archiveFood(id):
--     UPDATE app_food SET is_archived = 1, updated_at_ms = ? WHERE id = ?;
--
CREATE TABLE app_food_group (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  color TEXT,
  is_archived INTEGER NOT NULL DEFAULT 0,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS IX_food_group_archived ON app_food_group(is_archived);

-- Food library table: user-owned foods.
-- is_catalog = 0 for library foods; is_catalog = 1 for catalog-backed foods copied to library.
-- image_path is an optional native-first local file path for a user-picked food
-- photo. NULL when no photo is set; the column is omitted by the JSON asset
-- loader for catalog foods (which never carry user images). Mirrors the
-- UserProfile.avatarPath contract — web stores NULL even if the OS picker
-- returns a path, because the path is not replayable across reloads on web.
--
-- Category & notes contract (June 2026):
--   - The catalog's human-readable `category` string ("Proteins", "Dairy", …)
--     is resolved to a `group_id` FK at load time and is NOT stored in
--     `notes`. The `group_id` is the single source of truth for the
--     grouping label.
--   - `notes` is reserved for free-form user notes ("Info"). It is NULL
--     on catalog rows and is user-typed on library rows.
--   - The 9 default `FoodGroup` rows (Proteins, Dairy, …) are seeded by
--     the `default_food_groups_seeded_v1` migration; their ids are
--     stable (`food-group-proteins`, etc.) so the FK references stay
--     intact across re-seeds.
CREATE TABLE app_food (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  group_id TEXT,
  unit_type TEXT NOT NULL CHECK (unit_type IN ('count','grams')),
  reference_amount REAL NOT NULL,
  reference_label TEXT NOT NULL,
  is_catalog INTEGER NOT NULL DEFAULT 0,
  -- catalog_id: durable link to source catalog food. Only populated
  -- for non-catalog (is_catalog=0) foods that were copied from the
  -- catalog. This enables durable identity across edits - the library
  -- food stays linked to its catalog source even when name/macros change.
  catalog_id TEXT,
  -- Macros (protein, carbs, fat) are stored as `REAL` (not
  -- `INTEGER`) so the form can persist fractional grams like
  -- `0.5` g of fat. The column has no `CHECK` constraint, so
  -- legacy rows with integer values continue to read back
  -- correctly: the repository's `Food.fromMap` casts via
  -- `((m['k'] as num?) ?? 0.0).toDouble()` which accepts both
  -- `int` and `double` values from the same column. No row
  -- migration is required.
  protein REAL NOT NULL,
  carbs REAL NOT NULL,
  fiber REAL,
  fat REAL NOT NULL,
  sodium REAL,
  -- calories_override: the food's own kcal per reference amount. When set it
  -- replaces the macro sum (protein*4 + carbs*4 + fat*9) wherever calories are
  -- shown or added up; NULL means "computed from the macros" (plan 253).
  -- app_consumed_food freezes it with the rest of the log-time snapshot.
  -- Back-compat: rows without the key read back as NULL.
  calories_override REAL,
  is_archived INTEGER NOT NULL DEFAULT 0,
  notes TEXT,
  image_path TEXT,
  -- last_amount_consumed: remembered "last amount" the user logged
  -- for this food, in the food's own unit (grams for grams-type,
  -- count for count-type). Nullable: NULL when the food has never
  -- been logged. Drives the LogFoodRow pre-fill (June 2026, food-
  -- last-amount plan) so the user does not have to retype the
  -- same portion every day. Overwritten on every successful save
  -- through NutritionState; never mutated by an unsaved UI edit.
  -- Stored on the food row (not on app_consumed_food) so a
  -- remove-then-re-add via addCatalogFoodToLibrary (catalogId
  -- linkage) reuses the same library food and therefore the same
  -- remembered amount. Back-compat: legacy rows that lack this
  -- column read back as NULL via Food.fromMap.
  last_amount_consumed REAL,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  FOREIGN KEY(group_id) REFERENCES app_food_group(id)
);
CREATE INDEX IF NOT EXISTS IX_food_archived ON app_food(is_archived);
CREATE INDEX IF NOT EXISTS IX_food_group_id ON app_food(group_id);
CREATE INDEX IF NOT EXISTS IX_food_catalog ON app_food(is_catalog);
CREATE INDEX IF NOT EXISTS IX_food_catalog_id ON app_food(catalog_id);

-- FOOD CATALOG (June 2026)
-- =========================
-- The **global managed library** of foods that ship with the app.
-- The catalog is mutable at runtime: users can browse it on the
-- **Library** tab of `AddFoodScreen`, edit any catalog food, and
-- create new catalog foods via the **+ New Item** tab. Catalog
-- foods can be added to the user's personal library (the
-- `app_food` table with `is_catalog = 0`) for logging via the
-- **Add** button on the row. The bundled seed in
-- `assets/data/food_catalog.json` is loaded once on first
-- install (guarded by `_foodCatalogSeededKey`); user edits to
-- bundled rows and user-authored rows coexist in this table.
--
-- `group_id` is the catalog's category FK — the JSON `category`
-- string is resolved to the matching `FoodGroup.id` at load time
-- and is not stored in `notes`. `notes` is reserved for free-form
-- user info and is NULL on freshly-seeded catalog rows.
--
-- image_path is an optional native-first local file path for a
-- user-picked food photo. NULL when no photo is set. Mirrors the
-- UserProfile.avatarPath contract — web stores NULL even if the
-- OS picker returns a path, because the path is not replayable
-- across reloads on web.
--
-- SqliteWorkoutRepository implementation notes:
--   getCatalogFoods(includeArchived=false):
--     SELECT * FROM app_food_catalog WHERE (? OR is_archived = 0) ORDER BY name ASC;
--   getCatalogFoodById(id):
--     SELECT * FROM app_food_catalog WHERE id = ?;
--   createCatalogFood(food):
--     INSERT INTO app_food_catalog (id, is_catalog=1, image_path, ...) VALUES (...);
--   updateCatalogFood(food):
--     UPDATE app_food_catalog SET name=?, group_id=?, unit_type=?, reference_amount=?,
--       reference_label=?, protein=?, carbs=?, fiber=?, fat=?, sodium=?, image_path=?,
--       notes=?, updated_at_ms=? WHERE id = ?;
--   addCatalogFoodToLibrary(catalogFoodId):
--     INSERT INTO app_food SELECT * FROM app_food_catalog WHERE id = ?;
--     UPDATE app_food SET id = ?, is_catalog = 0, catalog_id = ? WHERE id = ?;
--     -- copyWith() carries group_id across by default, so the
--     -- catalog's resolved group_id propagates to the library row.
--     -- catalog_id stores the source catalog food's id for durable linkage.
--
CREATE TABLE app_food_catalog (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  group_id TEXT,
  unit_type TEXT NOT NULL CHECK (unit_type IN ('count','grams')),
  reference_amount REAL NOT NULL,
  reference_label TEXT NOT NULL,
  -- Macros: see `app_food.protein` for the REAL + back-compat
  -- rationale. `INTEGER` rows from a legacy install are still
  -- readable through `Food.fromMap`'s `((m['k'] as num?) ?? 0.0)
  -- .toDouble()` cast.
  protein REAL NOT NULL,
  carbs REAL NOT NULL,
  fiber REAL,
  fat REAL NOT NULL,
  sodium REAL,
  -- calories_override: the food's own kcal per reference amount. When set it
  -- replaces the macro sum (protein*4 + carbs*4 + fat*9) wherever calories are
  -- shown or added up; NULL means "computed from the macros" (plan 253).
  -- app_consumed_food freezes it with the rest of the log-time snapshot.
  -- Back-compat: rows without the key read back as NULL.
  calories_override REAL,
  is_archived INTEGER NOT NULL DEFAULT 0,
  notes TEXT,
  image_path TEXT,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS IX_food_catalog_archived ON app_food_catalog(is_archived);
CREATE INDEX IF NOT EXISTS IX_food_catalog_group_id ON app_food_catalog(group_id);

-- FOOD CATEGORY → GROUP_ID MIGRATION (June 2026)
-- ==============================================
-- Pre-existing catalog rows may have been loaded with the human-readable
-- category string ("Proteins", "Dairy", …) in `notes` and `group_id = NULL`.
-- The current contract moves that data into `group_id` (the FK) and frees
-- `notes` for user-typed info.
--
-- When the future SqliteWorkoutRepository imports a Hive store (or a legacy
-- SQL store) that predates this change, run the following one-shot
-- migration on first open — the equivalent of the Hive
-- `food_category_groupid_migrated_v1` migration:
--
--   -- 1. For every row in app_food_catalog with non-null `notes` and
--   --    null `group_id`, look up the active FoodGroup whose name
--   --    (case-insensitive) equals `notes` and stamp its id.
--   UPDATE app_food_catalog
--      SET group_id = (
--            SELECT id FROM app_food_group
--             WHERE LOWER(name) = LOWER(app_food_catalog.notes)
--               AND is_archived = 0
--             LIMIT 1
--          ),
--          notes = NULL
--    WHERE notes IS NOT NULL
--      AND group_id IS NULL;
--
--   -- 2. The same backfill for library rows that originated from the
--   --    catalog (heuristic: `notes` matches a known default category
--   --    name). User-typed notes are left untouched.
--   UPDATE app_food
--      SET group_id = (
--            SELECT id FROM app_food_group
--             WHERE LOWER(name) = LOWER(app_food.notes)
--               AND is_archived = 0
--             LIMIT 1
--          ),
--          notes = NULL
--    WHERE notes IS NOT NULL
--      AND group_id IS NULL
--      AND LOWER(notes) IN (
--        'proteins','dairy','grains & starches','fruits','vegetables',
--        'nuts, seeds & fats','snacks & prepared','drinks','condiments'
--      );
--
-- The lookup is built from the LIVE `app_food_group` table (not the
-- seed), so user renames are honoured: a user who renamed
-- "Proteins" → "Legumes" would no longer match catalog rows whose
-- `notes = 'Proteins'`, and those rows would simply fall through to
-- `group_id = NULL` (Ungrouped).

-- CONSUMED FOOD LOG (June 2026)
-- =============================
-- Frozen snapshot of logged foods per day. Each entry stores a complete snapshot
-- of the food's name, unit type, reference amount/label, macros, and the daily
-- targets in effect at log time. This ensures historical accuracy even if the
-- source food or targets are later edited or deleted.
--
-- SqliteWorkoutRepository implementation notes:
--   getConsumedFoodsForDate(dateMs):
--     SELECT * FROM app_consumed_food WHERE date_ms = ? ORDER BY logged_at_ms ASC;
--   createConsumedFood(entry):
--     INSERT INTO app_consumed_food VALUES (...);
--   deleteConsumedFood(id):
--     DELETE FROM app_consumed_food WHERE id = ?;
--   getConsumedFoodsInRange(fromMs, toMs):
--     SELECT * FROM app_consumed_food WHERE date_ms >= ? AND date_ms <= ? ORDER BY date_ms DESC, logged_at_ms ASC;
--
CREATE TABLE app_consumed_food (
  id TEXT NOT NULL PRIMARY KEY,
  logged_at_ms INTEGER NOT NULL,
  date_ms INTEGER NOT NULL,
  source_food_id TEXT,
  name TEXT NOT NULL,
  unit_type TEXT NOT NULL CHECK (unit_type IN ('count','grams')),
  reference_amount REAL NOT NULL,
  reference_label TEXT NOT NULL,
  -- Frozen-snapshot macros. `REAL` is the column type so the
  -- log-time snapshot can capture fractional grams; the legacy
  -- `INTEGER` rows are still readable through the
  -- `ConsumedFood.fromMap` num-cast pattern.
  protein REAL NOT NULL,
  carbs REAL NOT NULL,
  fiber REAL,
  fat REAL NOT NULL,
  sodium REAL,
  -- calories_override: the food's own kcal per reference amount. When set it
  -- replaces the macro sum (protein*4 + carbs*4 + fat*9) wherever calories are
  -- shown or added up; NULL means "computed from the macros" (plan 253).
  -- app_consumed_food freezes it with the rest of the log-time snapshot.
  -- Back-compat: rows without the key read back as NULL.
  calories_override REAL,
  amount_consumed REAL NOT NULL,
  group_id_snapshot TEXT,
  group_name_snapshot TEXT,
  target_calories REAL NOT NULL,
  target_protein REAL NOT NULL,
  target_carbs REAL NOT NULL,
  target_fat REAL NOT NULL,
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS IX_consumed_food_date ON app_consumed_food(date_ms DESC);
CREATE INDEX IF NOT EXISTS IX_consumed_food_logged ON app_consumed_food(logged_at_ms DESC);

-- ─────────────────────────────────────────────────────────────────────────────
-- app_water_log — Per-day water volume (milliliters).
-- ─────────────────────────────────────────────────────────────────────────────
--
-- One row per calendar day, keyed by `date_ms` (the date's UTC midnight, the zone-independent day key). The
-- day's water volume is stored as a real volume in milliliters so the
-- historical record stays unit-clean; the on-screen "glass count" is
-- derived at the display boundary (`volume_ml / 250`), never stored.
--
-- Water has no goal — like macros and sodium, it is tracked and stored
-- for the historical record only. Each new day starts at 0; logging takes
-- effect immediately and survives closing and reopening the app on the
-- same day. Prior days are never modified automatically.
--
-- Contract notes (WorkoutRepository):
--   getWaterVolumeForDate(dateMs):
--     SELECT volume_ml FROM app_water_log WHERE date_ms = ?;
--     (returns 0 when no row matches)
--   saveWaterVolumeForDate(dateMs, volumeMl):
--     INSERT INTO app_water_log (id, date_ms, volume_ml, created_at_ms, updated_at_ms)
--       VALUES (?, ?, ?, ?, ?)
--       ON CONFLICT(date_ms) DO UPDATE SET
--         volume_ml = excluded.volume_ml,
--         updated_at_ms = excluded.updated_at_ms;
--     (applied_tap_ids is carried through unchanged)
--   applyWaterTap(dateMs, tapId, deltaMl)  — plan 94 D-3 / D-5:
--     one write per watch tap, at most once: when tapId is not yet in the
--     day's applied_tap_ids and it holds fewer than 500 ids
--     (kWatchWaterTapsPerDay), volume_ml becomes MAX(0, volume_ml + deltaMl)
--     and tapId is appended, in the same row update; otherwise nothing
--     changes. A remove at 0 ml still writes the row and records the id.
--   getAppliedWaterTapIds(dateMs):
--     SELECT applied_tap_ids FROM app_water_log WHERE date_ms = ?;
--     (the JSON array in append order; [] when no row matches)
--
-- The `id` column is the deterministic storage key (`'water-<dateMs>'`),
-- matching WaterLogEntry.idForDate. `volume_ml` is non-negative (the state
-- layer floors at 0 ml before persisting). `applied_tap_ids` is a JSON array
-- of watch tap ids (strings); a row written before plan 94 reads as `[]`.
--
CREATE TABLE app_water_log (
  id TEXT NOT NULL PRIMARY KEY,
  date_ms INTEGER NOT NULL UNIQUE,
  volume_ml INTEGER NOT NULL CHECK (volume_ml >= 0),
  created_at_ms INTEGER NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  applied_tap_ids TEXT NOT NULL DEFAULT '[]'
);
CREATE INDEX IF NOT EXISTS IX_water_log_date ON app_water_log(date_ms DESC);

-- ─────────────────────────────────────────────────────────────────────────────
-- WATCH CAPTURE — SENSOR SUMMARIES + WATCH SESSION INBOX (September 2026)
-- ─────────────────────────────────────────────────────────────────────────────
-- Stats PR 2, D-131 and D-132 in
-- `docs/plans/2026-09-25-02-stats-pr2-watch-capture-plan.md`.
-- Models: `SensorSummary` and `WatchInboxEntry` in `lib/data/models/models.dart`.
-- Hive boxes: `sensor_summaries` and `watch_inbox`. Both tables are new and
-- start empty on every install, so they need no data migration.
--
-- app_sensor_summary: a heart-rate and step summary the wrist measured over
-- one window of a wrist session, attached to exactly one target:
--   scope 'session'        → target_id = app_training_session.id (= session_id)
--   scope 'effort'         → target_id = app_segment_effort.id (a set block)
--   scope 'timed_instance' → target_id = app_timed_instance.id (timed or hold entry)
--   scope 'round_instance' → target_id = app_round_instance.id
-- Why not `metric-heart-rate` observations: a summary is an average and
-- maximum pair (plus steps), it can target a session or a round, which an
-- observation cannot address, and it is measured, never entered. Why not
-- new columns on the targets: those rows are rebuilt field by field in
-- several places, where a new column would be silently dropped.
--
-- The CHECK constraints mirror what `SensorSummary` refuses at construction:
-- one row per (scope, target); the heart-rate pair is both-or-neither with
-- 1 <= average <= maximum (a missing reading is absent, never zero); steps
-- are >= 0 and only on a timed_instance; at least one measured value; an
-- ordered window; source 'watch'.
--
-- Cascades: session_id carries ON DELETE CASCADE. target_id is polymorphic,
-- so no foreign key can hold it; the repository deletes a summary together
-- with its target, and runs the summary delete BEFORE the target delete so
-- the subqueries below still see the target rows.
--
-- Repository → SQL contract (WorkoutRepository method: equivalent SQL):
--   createSensorSummary(summary):  -- put-if-absent; stored = (changes() = 1)
--     INSERT INTO app_sensor_summary (...) VALUES (...) ON CONFLICT DO NOTHING;
--   getSensorSummariesForSession(sessionId):
--     SELECT * FROM app_sensor_summary WHERE session_id = ?
--     ORDER BY CASE scope WHEN 'session' THEN 0 WHEN 'effort' THEN 1
--                         WHEN 'timed_instance' THEN 2 ELSE 3 END,
--              window_start_ms, target_id;
--   deleteSession(id):
--     DELETE FROM app_sensor_summary WHERE session_id = ?;
--   deleteEffort(id), and deleteSessionBlock(blockId) per effort it deletes:
--     DELETE FROM app_sensor_summary WHERE scope = 'effort' AND target_id = ?;
--     (plus the two *InstancesForEffort statements below)
--   deleteTimedInstance(id):
--     DELETE FROM app_sensor_summary
--     WHERE scope = 'timed_instance' AND target_id = ?;
--   deleteTimedInstancesForEffort(effortId):
--     DELETE FROM app_sensor_summary WHERE scope = 'timed_instance'
--       AND target_id IN (SELECT id FROM app_timed_instance WHERE effort_id = ?);
--   deleteRoundInstance(id):
--     DELETE FROM app_sensor_summary
--     WHERE scope = 'round_instance' AND target_id = ?;
--   deleteRoundInstancesForEffort(effortId):
--     DELETE FROM app_sensor_summary WHERE scope = 'round_instance'
--       AND target_id IN (SELECT id FROM app_round_instance WHERE effort_id = ?);
CREATE TABLE IF NOT EXISTS app_sensor_summary (
  id                 TEXT    NOT NULL PRIMARY KEY,  -- 'sensor-<scope>-<target_id>'
  session_id         TEXT    NOT NULL,              -- owning session, whatever the scope
  scope              TEXT    NOT NULL
    CHECK (scope IN ('session', 'effort', 'timed_instance', 'round_instance')),
  target_id          TEXT    NOT NULL,
  window_start_ms    INTEGER NOT NULL,              -- window start, inclusive
  window_end_ms      INTEGER NOT NULL,              -- window end, inclusive
  avg_heart_rate_bpm REAL,                          -- unrounded mean; NULL = not measured
  max_heart_rate_bpm REAL,                          -- NULL = not measured
  steps              INTEGER,                       -- NULL = not measured; 0 is a measured value
  source             TEXT    NOT NULL DEFAULT 'watch' CHECK (source IN ('watch')),
  created_at_ms      INTEGER NOT NULL,
  CHECK (id = 'sensor-' || scope || '-' || target_id),
  CHECK (scope <> 'session' OR target_id = session_id),
  CHECK ((avg_heart_rate_bpm IS NULL) = (max_heart_rate_bpm IS NULL)),
  CHECK (avg_heart_rate_bpm IS NULL OR avg_heart_rate_bpm >= 1),
  CHECK (avg_heart_rate_bpm IS NULL OR avg_heart_rate_bpm <= max_heart_rate_bpm),
  CHECK (steps IS NULL OR steps >= 0),
  CHECK (steps IS NULL OR scope = 'timed_instance'),
  CHECK (avg_heart_rate_bpm IS NOT NULL OR steps IS NOT NULL),
  CHECK (window_end_ms >= window_start_ms),
  FOREIGN KEY(session_id) REFERENCES app_training_session(id) ON DELETE CASCADE
);
CREATE UNIQUE INDEX IF NOT EXISTS UX_sensor_summary_scope_target
  ON app_sensor_summary(scope, target_id);
CREATE INDEX IF NOT EXISTS IX_sensor_summary_session
  ON app_sensor_summary(session_id);

-- app_watch_inbox_entry: the watch session inbox. Everything the phone
-- learns about a wrist session before it becomes history is staged here on
-- arrival: the wrist's set, timed, round, hold, effort_rating and
-- session_end events (origin 'watch'), and the phone's own annotations on
-- that session, meaning its rating and the live corrections and deletions it
-- sent for a wrist entry (origin 'phone'; kinds phone_rating,
-- phone_correction, phone_deletion; ids 'phone-rating-<sessionId>' and
-- 'phone-change-<changeId>-<index>').
--
-- Rows are put-if-absent by entry_id: the first copy is the record, and a
-- redelivered or altered copy never replaces it. Rows are never deleted and
-- carry NO foreign key into history: once applied_at_ms is set, a row is the
-- tombstone that stops a later sync from re-creating history the user
-- deleted, so it must outlive the session it describes. payload_json is the
-- event object as it arrived, or the phone's annotation, JSON-encoded.
--
-- Repository → SQL contract (WorkoutRepository method: equivalent SQL):
--   stageWatchInboxEntry(entry):  -- put-if-absent; stored = (changes() = 1)
--     INSERT INTO app_watch_inbox_entry (...) VALUES (...)
--       ON CONFLICT(entry_id) DO NOTHING;
--   getWatchInboxEntriesForSession(watchSessionId):
--     SELECT * FROM app_watch_inbox_entry WHERE watch_session_id = ?
--     ORDER BY received_at_ms, entry_id;
--   getWatchInboxEntry(entryId):
--     SELECT * FROM app_watch_inbox_entry WHERE entry_id = ?;
--   markWatchInboxEntriesApplied(entryIds, appliedAtMs):  -- first stamp wins
--     UPDATE app_watch_inbox_entry SET applied_at_ms = ?
--     WHERE entry_id IN (...) AND applied_at_ms IS NULL;
--   getWatchSessionIdsWithUnappliedEnd():
--     SELECT watch_session_id FROM app_watch_inbox_entry
--     WHERE kind = 'session_end' AND applied_at_ms IS NULL
--     GROUP BY watch_session_id
--     ORDER BY MIN(received_at_ms), watch_session_id;
--   No delete statement exists for this table.
CREATE TABLE IF NOT EXISTS app_watch_inbox_entry (
  entry_id         TEXT    NOT NULL PRIMARY KEY,
  watch_session_id TEXT    NOT NULL,
  kind             TEXT    NOT NULL CHECK (kind IN (
                     'set', 'timed', 'round', 'hold', 'effort_rating', 'session_end',
                     'phone_rating', 'phone_correction', 'phone_deletion')),
  origin           TEXT    NOT NULL CHECK (origin IN ('watch', 'phone')),
  payload_json     TEXT    NOT NULL,                -- the event or annotation, JSON-encoded
  received_at_ms   INTEGER NOT NULL,                -- when the phone staged the row
  applied_at_ms    INTEGER,                         -- NULL = waiting; stamped once on apply, unset only by clearWatchInboxApplied
  CHECK ((origin = 'phone') =
         (kind IN ('phone_rating', 'phone_correction', 'phone_deletion'))),
  CHECK (kind <> 'phone_rating' OR entry_id = 'phone-rating-' || watch_session_id),
  CHECK (kind NOT IN ('phone_correction', 'phone_deletion')
         OR entry_id LIKE 'phone-change-%')
);
CREATE INDEX IF NOT EXISTS IX_watch_inbox_session
  ON app_watch_inbox_entry(watch_session_id, received_at_ms, entry_id);
CREATE INDEX IF NOT EXISTS IX_watch_inbox_unapplied_end
  ON app_watch_inbox_entry(received_at_ms, watch_session_id)
  WHERE kind = 'session_end' AND applied_at_ms IS NULL;

-- ─────────────────────────────────────────────────────────────────────────────
-- SESSION ENERGY — THE ACTIVE ENERGY A SESSION BURNED (November 2026)
-- ─────────────────────────────────────────────────────────────────────────────
-- Plan 134a, D-13401 and D-13402 in
-- `docs/plans/2026-11-08-134-calories-burned-plan/`.
-- Model: `SessionEnergy` in `lib/data/models/models.dart`.
-- Hive box: `session_energy` (key = session_id). The table is new and starts
-- empty on every install, so it needs no data migration.
--
-- app_session_energy: one row per finished session — the active energy (above
-- resting) that session burned. source 'measured' is the watch's own number;
-- source 'estimated' is the phone's, computed from the session's duration, its
-- modality and the body weight it stores in body_weight_kg. A measured row
-- carries no body weight, and a measured row is never replaced by an estimate.
--
-- The CHECK constraints mirror what `SessionEnergy` refuses at construction:
-- source is one of the two; active_kcal is >= 0; a measured row has no body
-- weight; an estimated row has one, above 0.
--
-- Cascades: session_id carries ON DELETE CASCADE, so deleting the session
-- removes its row.
--
-- Repository → SQL contract (WorkoutRepository method: equivalent SQL):
--   putSessionEnergy(energy):  -- upsert; stored = (changes() = 1)
--     INSERT INTO app_session_energy (...) VALUES (...)
--       ON CONFLICT(session_id) DO UPDATE SET
--         active_kcal = excluded.active_kcal,
--         source = excluded.source,
--         body_weight_kg = excluded.body_weight_kg,
--         updated_at_ms = excluded.updated_at_ms
--       WHERE NOT (app_session_energy.source = 'measured'
--                  AND excluded.source = 'estimated');
--   getSessionEnergy(sessionId):
--     SELECT * FROM app_session_energy WHERE session_id = ?;
--   deleteSession(id):
--     DELETE FROM app_session_energy WHERE session_id = ?;  (the FK cascades)
CREATE TABLE IF NOT EXISTS app_session_energy (
  session_id     TEXT    NOT NULL PRIMARY KEY,
  active_kcal    REAL    NOT NULL,
  source         TEXT    NOT NULL CHECK (source IN ('estimated', 'measured')),
  body_weight_kg REAL,
  updated_at_ms  INTEGER NOT NULL,
  CHECK (active_kcal >= 0),
  CHECK (source <> 'measured' OR body_weight_kg IS NULL),
  CHECK (source <> 'estimated' OR (body_weight_kg IS NOT NULL AND body_weight_kg > 0)),
  FOREIGN KEY(session_id) REFERENCES app_training_session(id) ON DELETE CASCADE
);

-- ─────────────────────────────────────────────────────────────────────────────
-- SESSION ROUTE — THE GPS ROUTE A WRIST RUN RECORDED (November 2026)
-- ─────────────────────────────────────────────────────────────────────────────
-- Plan 328, D-32801..D-32804 in `docs/plans/2026-11-26-328-wear-route-store-plan/`.
-- Model: `SessionRoute` in `lib/data/models/models.dart`.
-- Hive box: `session_routes` (key = session_id). The table is new and starts
-- empty on every install, so it needs no data migration.
--
-- app_session_route: one row per session whose Wear wrist sent a route.
-- `points` is a JSON array of [tMs, lat, lon] (2 to 1000 entries, tMs an integer
-- of at least 0 and strictly increasing, lat -90..90, lon -180..180); the point times are offsets
-- from started_at_ms, the WRIST's start instant. Only the checks the database
-- can see are CHECK constraints; the rest are `SessionRoute`'s invariants.
--
-- Cascades: session_id carries ON DELETE CASCADE, so deleting the session
-- removes its row.
--
-- Repository → SQL contract (WorkoutRepository method: equivalent SQL):
--   putSessionRoute(route):  -- upsert; stored = the row differs or is new
--     INSERT INTO app_session_route (...) VALUES (...)
--       ON CONFLICT(session_id) DO UPDATE SET
--         started_at_ms = excluded.started_at_ms,
--         points = excluded.points,
--         updated_at_ms = excluded.updated_at_ms
--       WHERE app_session_route.started_at_ms <> excluded.started_at_ms
--          OR app_session_route.points <> excluded.points;
--   getSessionRoute(sessionId):
--     SELECT * FROM app_session_route WHERE session_id = ?;
--   deleteSession(id):
--     DELETE FROM app_session_route WHERE session_id = ?;  (the FK cascades)
CREATE TABLE IF NOT EXISTS app_session_route (
  session_id    TEXT    NOT NULL PRIMARY KEY,
  started_at_ms INTEGER NOT NULL,
  points        TEXT    NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  CHECK (started_at_ms >= 0),
  CHECK (updated_at_ms >= 0),
  CHECK (json_valid(points) AND json_array_length(points) BETWEEN 2 AND 1000),
  FOREIGN KEY(session_id) REFERENCES app_training_session(id) ON DELETE CASCADE
);

-- ─────────────────────────────────────────────────────────────────────────────
-- SESSION HEART RATE — THE HEART-RATE SERIES A WRIST RUN RECORDED (November 2026)
-- ─────────────────────────────────────────────────────────────────────────────
-- Plan 349, D-34901..D-34904 in
-- `docs/plans/2026-11-29-349-wear-heart-rate-series-store-plan/`.
-- Model: `SessionHeartRate` in `lib/data/models/models.dart`.
-- Hive box: `session_heart_rates` (key = session_id). The table is new and
-- starts empty on every install, so it needs no data migration.
--
-- app_session_heart_rate: one row per session whose Wear wrist sent a
-- heart-rate series. `points` is a JSON array of [tMs, bpm] (2 to 360 entries,
-- tMs an integer of at least 0 and non-decreasing, bpm finite from 1 to 300);
-- the point times are offsets from started_at_ms, the WRIST's start instant.
-- Only the checks the database can see are CHECK constraints; the rest are
-- `SessionHeartRate`'s invariants.
--
-- Cascades: session_id carries ON DELETE CASCADE, so deleting the session
-- removes its row.
--
-- Repository → SQL contract (WorkoutRepository method: equivalent SQL):
--   putSessionHeartRate(series):  -- upsert; stored = the row differs or is new
--     INSERT INTO app_session_heart_rate (...) VALUES (...)
--       ON CONFLICT(session_id) DO UPDATE SET
--         started_at_ms = excluded.started_at_ms,
--         points = excluded.points,
--         updated_at_ms = excluded.updated_at_ms
--       WHERE app_session_heart_rate.started_at_ms <> excluded.started_at_ms
--          OR app_session_heart_rate.points <> excluded.points;
--   getSessionHeartRate(sessionId):
--     SELECT * FROM app_session_heart_rate WHERE session_id = ?;
--   deleteSessionHeartRate(sessionId):
--     DELETE FROM app_session_heart_rate WHERE session_id = ?;
--   deleteSession(id):
--     DELETE FROM app_session_heart_rate WHERE session_id = ?;  (the FK cascades)
CREATE TABLE IF NOT EXISTS app_session_heart_rate (
  session_id    TEXT    NOT NULL PRIMARY KEY,
  started_at_ms INTEGER NOT NULL,
  points        TEXT    NOT NULL,
  updated_at_ms INTEGER NOT NULL,
  CHECK (started_at_ms >= 0),
  CHECK (updated_at_ms >= 0),
  CHECK (json_valid(points) AND json_array_length(points) BETWEEN 2 AND 360),
  FOREIGN KEY(session_id) REFERENCES app_training_session(id) ON DELETE CASCADE
);

-- ─────────────────────────────────────────────────────────────────────────────
-- CATALOG VERSION + SEED-ENTRY TOMBSTONES (July 2026)
-- ─────────────────────────────────────────────────────────────────────────────
-- The bundled app-authored catalog (sport categories, disciplines, units,
-- metrics and their effort kinds, tags, exercises + capability / muscle-group
-- relationships + the food catalog; equipment and food groups are written at
-- first install only) carries an integer version
-- (see `lib/core/constants/catalog_version.dart`). At app start,
-- `CatalogRefreshService` compares the device's stored version against
-- the bundled version and re-applies any new or changed seed entries in
-- place. Per-entry tombstones protect user edits from being overwritten.
--
-- Storage shape (Hive runtime; SQL parity noted for the future importer):
--
--   meta box key                      | type    | semantics
--   ----------------------------------|---------|---------------------------------
--   `catalog_version`                 | INTEGER | last bundled version the device
--   :                                   :        : has applied; `0` on legacy installs
--   `seed_entry_touched_<type>_<id>`  | BOOLEAN | `true` once the user mutates
--                                       a seed entry; refresh skips it forever
--                                       after that
--
-- SqliteWorkoutRepository implementation notes:
--   `catalog_version` becomes a single row in an `app_meta` key/value
--   table (`key TEXT PRIMARY KEY, value_int INTEGER`). Tombstones map to
--   one row each (`key = 'seed_entry_touched_<type>_<id>'`, `value_bool = 1`).
--   The refresh orchestrator in `lib/core/services/catalog_refresh_service.dart`
--   is identical for both runtimes — only the storage adapter differs.
--
-- ─────────────────────────────────────────────────────────────────────────────
-- DATA-MIGRATION VERSION SEQUENCE (July 2026)
-- ─────────────────────────────────────────────────────────────────────────────
-- The device's `data_version` integer is the single source of truth for
-- "which consolidated migration step the device has reached". The
-- `DataMigrationService` (`lib/core/services/data_migration_service.dart`)
-- runs on startup, advances the version only after each step succeeds,
-- and falls back to a back-compat shim on the first launch under the
-- new system to map legacy one-shot markers (`seed_loaded`,
-- `seed_units_migrated_v1`, …) to the correct starting version.
--
-- Storage shape (Hive runtime; SQL parity noted for the future importer):
--
--   meta box key           | type    | semantics
--   -----------------------|---------|----------------------------------------
--   `data_version`         | INTEGER | current data-migration version;
--                               :       : `1` on legacy installs that have not
--                               :       : yet been mapped by the shim
--   `data_version_last_from` | INTEGER | starting version of the most recent
--                               :       : migration run (diagnostic)
--   `data_version_last_to`   | INTEGER | ending version of the most recent
--                                       : migration run (diagnostic)
--
-- SqliteWorkoutRepository implementation notes:
--   `data_version`, `data_version_last_from`, and `data_version_last_to`
--   become three rows in the `app_meta` key/value table (same table as
--   the catalog-version row above). The migration orchestrator in
--   `lib/core/services/data_migration_service.dart` is identical for
--   both runtimes — only the storage adapter differs.
--
COMMIT;
