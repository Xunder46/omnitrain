# OmniTrain Documentation Index

> **Doc freshness:** This index and every doc linked below were re-derived from the `lib/` source tree. The current-state docs in this folder are not hand-maintained — they are derived from source. Past-snapshot / superseded docs live under [`docs/history/`](history/) with a `HISTORY` banner so they cannot be mistaken for current state.
> **When the source disagrees with this index, the source wins.**
>
> **Audit pass — 2026-07-26.** A full audit against `lib/` corrected several
> documents that had drifted. Highlights: nutrition tracking was still listed
> as an explicit non-goal; six screens were missing from the inventory; four
> data models were undocumented; and the two largest docs exceeded the size
> ceiling of the tools that index this folder and have been split. See
> [`docs-audit-2026-07-26.md`](docs-audit-2026-07-26.md) for the full summary
> and the list of things left unresolved.
>
> **Size ceiling:** no file in this folder may exceed **64 KiB** — larger files
> are silently skipped by the indexers that serve these docs to agents.
> Enforced by `test/docs_indexing_contract_test.dart`.

## What This Is

This documentation describes the architecture, features, and conventions of OmniTrain — a universal fitness tracking Flutter app. It is written for **AI pair programming agents and human developers** to understand the codebase quickly and make safe changes.

---

## Quick Start

**OmniTrain** is a Flutter workout logging app that supports any athlete and any sport. Users select a training modality (Cardio, Resistance, Sports, Isometric, or Free Training), add exercises, and track their workout with adaptive UI controls that change based on the modality.

- **Tech stack**: Flutter (Dart), Hive (persistence), ChangeNotifier (state), Constructor DI
- **No** Provider/Riverpod/Bloc — all dependencies are injected manually from `main.dart`
- **Repository pattern**: `WorkoutRepository` interface with `HiveWorkoutRepository` (runtime) and `MockWorkoutRepository` (tests/dev); the SQLite runtime is retired
- **Navigation**: Imperative, but always through `OmniNavigator` (`lib/core/navigation/`) — no named routes or declarative routers, and raw `MaterialPageRoute` / `PageRouteBuilder` outside that module is a build break

Beyond training, the app also ships **nutrition tracking** (daily calorie
target, a food catalog and personal food library, per-day consumed log, water
tracking) and **calendar planning** (month view, planned sessions, and
non-overlapping training periods).

---

## Documentation Map

### Shared Conventions
| Document | Description |
|----------|-------------|
| [Global Conventions](global_conventions.md) | Cross-cutting rules that apply to every task: units and canonical storage, theme tokens, effort-kind analytics, timestamps, and product guardrails |
| [Documentation Standard](documentation_standard.md) | What these documents may and may not contain; the required top-of-document scope block; the rule that behaviour is pointed at, not described |

### Product & Philosophy
| Document | Description |
|----------|-------------|
| [App Philosophy](app_philosophy.md) | Core product goals, UX principles, entity model, MVP boundary, home screen layout |
| [Design System](design_system.md) | Visual identity, color tokens, typography, spacing, animation rules, component patterns, accessibility |

### Feature Documentation
| Document | Description |
|----------|-------------|
| [Modality Tracking](modality_tracking.md) | How exercise capabilities, modalities, and effort kinds work together — the core differentiator |
| [Modality-Based Exercise UI](modality_based_exercise_ui.md) | The adaptive workout session screen — per-modality controls, timer management, swipe gestures. Set navigation and the list/detail toggle: [part page](modality_based_exercise_ui/set_navigation_and_list_view.md) |
| [Exercise Info & Notes](exercise_info_and_notes.md) | Workout session detail header sheets: exercise info reference and persistent per-exercise notes |
| [Exercise Ranking](exercise_ranking.md) | How exercises are scored and sorted for the exercise picker |
| [Create New Exercise](create_new_exercise.md) | Modality-aware custom exercise creation and editing |
| [My Routines](my_routines.md) | Reusable workout template system — CRUD, template-to-session conversion, UI |
| [Calendar & Periods](calendar_periods.md) | Month calendar planning, day-session management, and non-overlapping training periods |
| [Session Summary](session_summary.md) | Post-workout analytics — per-group comparison vs the last comparable session, inline PRs, session effort rating (automatic prompt + EFFORT row), save-as-routine. (The earlier standalone "volume comparison" surface was removed; progress is shown as per-group delta chips.) |
| [Distance Source & Pairing](distance_source.md) | Where a stored distance's value came from (GPS, entered, estimated), which entry a distance row belongs to, and the one write that changes a distance |
| [Profile & Measurements](profile_and_measurements.md) | Profile identity, avatar flow, body measurement logging, and history chart behavior |
| [Theme & Settings](theme_and_settings.md) | Theme system, measurement/calendar preferences, timer alerts, workout toggles, and Settings screen behavior |
| [Rolling Sessions](rolling_sessions.md) | Rolling/continuous free session format, segment block grouping, isRolling flag, and inline start-sheet guidance |
| [Stats Screen](stats_screen.md) | The Mix, Signals, Instruments, Fuel and Weight blocks: the Instruments list (one section per kind of work, one row per exercise, enumerating the work in the current window), and the Fuel row (intake averaged over its own logged-days window, split by training and rest days). The Instruments list is selected from a "current-state window" (active training period or the most recent training days). Its list ends with a [Records & Trends](records_and_trends.md) row that opens it. |
| [Stats Screen — Signals Layer](stats_screen/signals_layer.md) | Part of the Stats Screen doc, split out to keep that page under the indexing ceiling: the Signals layer's place on the screen, the rated-weeks gate, the cards, the quiet line (and its shorter form above waiting lines), the waiting lines, dismissal and how it loads with the rest of the screen. |
| [Records & Trends](records_and_trends.md) | Per-exercise all-time bests, grouped by effort kind, with a search field and one exercise's progress page (best, series, recent training days). Reached from the Records & Trends row at the end of the Stats list. |
| [Stats Best-Load Investigation](stats_best_load_investigation.md) | Investigation finding (2026-08-16), not a feature doc. Traces every computation that produces a per-exercise best/heaviest-load figure and every surface that displays one. Records what the deleted Records section's "Heaviest load" actually computed (one set's `weight × reps`), which mislabeled figures are still live (Recent PRs and the session-summary PR line show an *estimated* 1RM as a bare weight), and why rep records came out uniformly `10` (a persisted default, not a cap). |
| [Training Load & Mix](training_load.md) | The pure definitions behind the training-load figures — session load, the effort-to-modality rule, the per-modality time and load splits, the segment rounding and order, the baseline period's calendar blocks, and the week-start helper. The single home for the arithmetic a caller imports rather than restates. |
| [Signals](signals.md) | The pure Signals framework (`lib/core/models/signals.dart`, `lib/core/services/signals/`) and `SignalsService`: the rated-weeks gate, the card cap and priority rule, the quiet line, the kind vocabulary, the `Signal` contract, and the repository-backed dismissal store with its local-calendar-day window and pruning. |
| [Registered Signals](signals_registered.md) | The ten registered signals' definitions, adapters, gates, copy and the tests that pin them (Progression Rate, Modality Mix Shift, Cross-Modality Interference, Fuel vs Load, Protein Consistency, Sustained High Load, Cardio Efficiency Drift, Consistency, Training Gap, Hold Progress), split out of [Signals](signals.md). |
| [Nutrition](nutrition.md) | Daily food and water logging, the food library and the shipped catalog, nutrition targets, the full-history trend with its target line, and the first-run primer. Behaviour owner for the nutrition screens. |

### Release & Operations
| Document | Description | Status |
|----------|-------------|--------|
| [iOS TestFlight Release Checklist](releases/ios-testflight.md) | Release workflow, archive/upload steps, and pre-release checks | **Current — operational** |
| [May 2026 Plan Review](releases/2026-05-plan-review.md) | Summary of the implementation plans reviewed for Apr 17-May 17, 2026 and the docs they affected | **History snapshot** (frozen window) |
| [PR-Surface Verification — June 27, 2026](releases/2026-06-27-pr-surface-verification.md) | Read-only verification of the personal-record definition divergence across the in-workout toast, Stats screen, and Session Summary. The divergence it documents is real and unresolved. | **History report** (single-purpose) |

### Architecture & Technical
| Document | Description |
|----------|-------------|
| [Navigation & Screens](navigation_and_screens.md) | Complete screen map, navigation flow, dependency injection pattern |
| [State Management & Services](state_management.md) | **Index** — ChangeNotifier classes, service classes, dependency graph. Split into [Workout](state_management/workout_state.md), [Nutrition](state_management/nutrition_state.md), [Routine/Calendar/Home/Profile/Settings](state_management/app_state.md), [Services & Utilities](state_management/services_and_utils.md), [`StatsProgressService`](state_management/stats_progress_service.md), [The Watch Surface](state_management/watch_surface.md), [The Watch Surface — the Wrist's Half](state_management/watch_surface_wrist.md) (including the sync progress spinner), [The Watch Surface — the Wrist's Logging Session](state_management/watch_surface_wrist_logging.md), [The Watch Surface — the Wrist's Exercise Pager](state_management/watch_surface_wrist_pager.md), [The Watch Surface — Nutrition and Water](state_management/watch_surface_nutrition.md), [The Watch Surface — the Transport and the Link](state_management/watch_surface_transport.md), [The Watch Diagnostics Log](state_management/watch_diagnostics.md), [The Watch Sensors and the Platform Workout](state_management/watch_sensors.md), and [The Watch's Reference Data](state_management/watch_reference_data.md) |
| [Data Models](data_models.md) | All domain models — sessions, exercises, templates, measurements, relationships Watch capture and session energy models are in [part page](data_models_watch.md) |
| [Constants & Configuration](constants_reference.md) | Modalities, capabilities, metrics, effort kinds, intents, design tokens |
| [DB Integration](db_integration.md) | Database setup, schema, seed data, dual-backend strategy Water log and food library storage are in [part page](db_integration_nutrition.md); the backup file format is a section of the main page |
| [Widget Catalog](widget_catalog.md) | **Index** — reusable UI components. Split into [Layout & Inputs](widget_catalog/layout_and_inputs.md), [Home & Nutrition Cards](widget_catalog/home_screen.md), [Session/Pickers](widget_catalog/session_widgets.md), [Nutrition Widgets](widget_catalog/nutrition_widgets.md), and [Routine/Profile/Brand](widget_catalog/feature_primitives.md) |
| [Rest Tracking](rest_tracking.md) | Wall-clock rest tracking architecture, EntryRest model, Hive-backed rest records between sets, and the rest-is-a-count-up rule on both devices |
| [Watch Session Capture](watch_session_capture.md) | How a session run on the watch becomes phone history — what the wrist sends (session end, effort rating, heart-rate and step summaries, the preferences it asks by), the watch session inbox, the import, rating precedence, the phone-ended rating question, tombstones, receipts, history liveness |
| [Watch Session Sync](watch_session_sync.md) | The one-session model across the two devices — which session becomes the phone's, both directions of ending, the conflict rule, and what does not sync |
| [The Wear OS App](wear_os_app.md) | The Android wrist app — its flavor and entry point, the shell that hosts the wrist surfaces, the radio over the Wear data layer, and what is verified without a watch |
| [The Wear OS App: the exercise menu](wear_os_app_exercise_menu.md) | The Wear wrist's session menu: its rows and current-exercise mark, the jump to an exercise, the End and Discard questions, adding an exercise, and the QA harness that shows the menu on a desktop |
| [The Wear OS App: the Start screen](wear_os_app_start.md) | The Wear wrist's Start screen: its layout on a small watch, the planned-workout button, and the four modality start buttons with the cancel rule |
| [The Wear OS App on a round watch](wear_os_app_round.md) | How the Wear wrist fits a round face: the Start diamond, the primary buttons and rest line pulled inside the circle, and the round room around lists and fitted screens |
| [The Wear OS App: the phone's settings](wear_os_app_phone_settings.md) | The Wear wrist's reading of the phone's weight and distance units, Rest Ping, effort-rating setting and accent colour, the effort-rating prompt, and the colour theme |
| [The Wear OS App: sensors](wear_os_app_sensors.md) | The Wear wrist's sensors: the Dart seam and its channels, the heart rate, the distance, the platform workout and its foreground service, and the watch-face chip |
| [The Wear OS App: owner checks for the Apple-parity series](wear_os_app_parity_checks.md) | The numbered checks (44 onwards) a person with a real Wear OS watch makes for the plans that bring the wrist level with the Apple Watch |
| [The Wear OS App: the personal bests and the water count](wear_os_app_water_and_bests.md) | The Wear wrist's reading of the phone's standing bests and the new-PR banner, and the day's water: the water bar, its taps and how they reach the phone |
| [The Wear OS App: calories](wear_os_app_calories.md) | The Wear wrist's calorie count: the optional energy source, the stored `energy` samples, the live `energy_live` frame and its rule, the `kcal burned` line on the rest screen, the session total on `session_end`, and the contract the native half implements |
| [The Wear OS App: how it is verified](wear_os_app_verification.md) | The test files that prove the Wear wrist without a watch, grouped by what they cover: transport, queue, router, stores, screens, sensors |
| [Navigation Contract](navigation_contract.md) | The single source of truth for screen-level navigation. Enforced by `test/navigation_contract_enforcement_test.dart`; raw `MaterialPageRoute` / `PageRouteBuilder` outside `lib/core/navigation/` is a build break. The historical migration audit lives under [history/route-migration-audit.md](history/route-migration-audit.md). |

---

## Architecture Overview

Re-derived from `lib/` on 2026-07-26. The previous version of this tree was
missing the entire `features/nutrition/`, `features/calendar/`,
`features/period/`, `features/stats/`, `features/onboarding/` and
`features/startup/` areas, the `state/nutrition/` classes, and four
`widgets/` subdirectories.

```
lib/
├── core/
│   ├── constants/        # Modalities, capabilities, metrics, theme tokens
│   ├── errors/           # (placeholder — reserved)
│   ├── models/           # Session summary, stats progress, food draft, routine manifest
│   ├── navigation/       # OmniNavigator, OmniRoute — the navigation contract
│   ├── services/         # RoutineSessionService, SessionSummaryService, ActiveEnergyService, StatsProgressService,
│   │                     #   CatalogRefreshService, ImageStorageService, CrashReportingService, …
│   └── utils/            # ObservationGrouper, ExerciseHelpers, TimerAlertService,
│                         #   UnitFormatter, FuzzySearch, OmniDateUtils, …
├── data/
│   ├── models/           # 30+ pure Dart model classes (models.dart)
│   └── repositories/     # WorkoutRepository interface + Hive and Mock implementations
├── features/
│   ├── calendar/         # CalendarScreen, DaySessionListScreen
│   ├── exercise/         # ExerciseEditorScreen, ExercisePickerScreen, ExerciseDetailScreen (wrapper)
│   ├── home/             # HomeScreen + widgets/, MaintenancePlaceholderScreen (dead)
│   ├── nutrition/        # NutritionScreen, NutritionTargetScreen, AddFoodScreen,
│   │                     #   EditFoodScreen + widgets/
│   ├── onboarding/       # OnboardingScreen
│   ├── period/           # PeriodListScreen, CreatePeriodScreen
│   ├── profile/          # ProfileScreen + widgets/
│   ├── routine/          # MyRoutinesScreen, RoutineSetupScreen + widgets/
│   ├── session/          # WorkoutSessionScreen, SessionSummaryScreen
│   ├── settings/         # SettingsScreen
│   ├── splash/           # OmniSplashScreen (disabled)
│   ├── startup/          # StartupFailureScreen
│   ├── stats/            # StatsScreen + widgets/ (ScrollableTrendChart, StatsPrimerSheet)
│   └── workout/          # (empty — reserved)
├── mock/                 # SeedData for development
├── state/
│   ├── calendar/         # CalendarState (month/day session management)
│   ├── home/             # HomeState (maintenance hint)
│   ├── nutrition/        # NutritionPrimerState (one-shot primer seen-flag)
│   ├── period/           # PeriodState (training period lifecycle + overlap guards)
│   ├── profile/          # ProfileState (profile + measurement flows)
│   ├── routine/          # RoutineState (template CRUD)
│   ├── settings/         # SettingsState (theme, unit, and preference state)
│   ├── stats/            # StatsPrimerState (one-shot primer seen-flag)
│   ├── workout/          # WorkoutState (session lifecycle)
│   ├── nutrition_state.dart     # NutritionState (targets, consumed log, water)
│   └── food_library_state.dart  # FoodLibraryState (catalog + groups + personal library)
├── widgets/
│   ├── buttons/          # OmniHeaderAddButton (the one header "+")
│   ├── cards/            # EnergyTile, EnergyCore, MaintenanceTile
│   ├── chart/            # Shared chart primitives
│   ├── common/           # InteractiveLogo
│   ├── icons/            # Custom icon widgets
│   ├── inputs/           # SelectAllOnFocus, NumericFieldWithDoneBar
│   ├── layout/           # OmniGradientBackground, OmniSurface, OmniCardHeader, NoiseOverlay
│   ├── logo/             # AnimatedZenHalo, ZenHaloPainter
│   ├── models/           # UiSetData (presentation model)
│   ├── pickers/          # MetricChooserDialog, ModalityPickerDialog
│   └── session/          # InlineMetricEditor, DominantMetricWidget, ValueStepperRow
├── app.dart              # MyApp, theme construction
└── main.dart             # Entry point, DI setup
```

---

## Key Concepts for New Contributors

### 1. Modality → Effort Kind → UI Controls
The entire app adapts based on modality:
- `resistance_lifting` → effort kind `set` → reps + weight editors
- `cardio_endurance` → effort kind `timed` → duration timer + distance
- `sports` → effort kind `round` → round counter + countdown timer
- `isometric_stretching` → effort kind `drill` → hold timer + extra weight

### 2. Capabilities Are Flags, Not Joins
Exercises have capability flags (`time`, `reps`, `load`, `hold`, `rounds`, `distance`, `sets`) that determine which modalities they can serve. This means:
- Barbell Squat (`[reps, sets, load, time]`) can be tracked by reps in resistance OR by time in cardio
- No duplicate exercises needed for different modalities

### 3. Repository Pattern Is Law
All data access goes through the `WorkoutRepository` interface. State classes never import concrete repository implementations. `HiveWorkoutRepository` is the runtime implementation on every platform; `MockWorkoutRepository` provides in-memory test/dev compatibility. The SQLite runtime has been retired.

### 4. Immediate Persistence
Every metric change is persisted immediately via the repository — no "save" button, no unsaved state. If the app crashes mid-workout, data is preserved.

### 5. Round Efforts Are Special
Round efforts (`effortKind == 'round'`) use `RoundInstance` records with wall-clock timestamps, not observation rows. This makes them background-resilient (timer survives app suspension). They follow a strict state machine: `notStarted → active ⇄ paused → finished` (terminal).

### 6. Profile Is Live In Maintenance
The maintenance sheet no longer routes Profile to a placeholder. It now pushes `ProfileScreen`, which is backed by `ProfileState` and repository APIs for `UserProfile` and `BodyMeasurementEntry`.

Profile measurement rules implemented in code:
- Primary rows: bodyweight, height
- Additional rows (always visible): body fat %, lean mass, waist, chest, hips, thigh, arm
- Save-time timestamping for logs (no date input UI)
- Chart-based history sheet with point selection and "Log New Entry" stacking behavior
- Avatar path persistence is native-first; web degrades safely to fallback icon

---

## Agent-Specific Notes

### For the Conductor Agent
- Always reference the relevant feature docs before planning changes
- Hand off database changes to the DBA agent, UI changes to the Developer agent
- After implementation, hand off to the Code Reviewer agent

### For the Developer Agent
- Never import concrete repository classes — only the interface
- All buttons must have explicit `shape:` overrides (no Material 3 default StadiumBorder)
- Check `WorkoutConstants` before hardcoding any numeric values
- Round efforts use `WorkoutState.startRound/pauseRound/etc.` — never `updateEntryValue`

### For the DBA Agent
- Every schema change must update the `WorkoutRepository` interface first
- Then implement in `HiveWorkoutRepository` (in-memory boxes)
- Update `scripts/sqlite_schema.sql` and `scripts/sqlite_seed.sql` when the canonical data-model contract changes, even though SQLite is not a runtime backend
- Models in `lib/data/models/models.dart` must be pure Dart (no Flutter imports)

### For the Designer Agent
- All design tokens live in `OmniTheme` — see [Design System](design_system.md)
- The Splash Screen Litmus Test: if it slows down starting a workout, it doesn't belong
- Aesthetic is "spacecraft interior" — precision instruments, not cosmic wallpaper

### For the Code Reviewer Agent
- Check the review checklist in your agent file
- Verify buttons have `shape:` overrides
- Verify state classes only use repository interface
- Look for hardcoded colors (should use `theme.colorScheme`)

---
2026-07-26 (full audit against source; see the audit note at the top of this file
and [`docs-audit-2026-07-26.md`](docs-audit-2026-07-26.md))

---

## History

Documents that describe a past snapshot, a superseded design, or a single-purpose report live under [`docs/history/`](history/) with a `HISTORY` banner so they cannot be mistaken for the current state of the product. The history folder is read-only and is not refreshed when the product changes.

Current contents:

- [`history/route-migration-audit.md`](history/route-migration-audit.md) — the original `centralized-route-system` migration audit (May–June 2026). Superseded as the enforcement mechanism by [`test/navigation_contract_enforcement_test.dart`](../test/navigation_contract_enforcement_test.dart); the test wins on disagreement.
- [`history/feedback-pack-baseline-2026-07-27.md`](history/feedback-pack-baseline-2026-07-27.md) — the source baseline recorded on 2026-07-27, immediately before the 2026-07-27 feedback pack (PRs 2–8). Frozen as of that date and no longer accurate: PRs 2, 4, 5 and 6 have since shipped.

**Last Updated**: July 27, 2026

---

> **Doc freshness** — Last reconciled against source: 2026-07-27. This doc is derived from source, not hand-maintained. Source of truth: the `lib/` tree as it exists on the reconciliation date. If you find a claim here that disagrees with `lib/`, `lib/` wins — please flag the drift in a fresh chat with the Coordinator agent.
