# State Management & Services

**Scope.** The state layer as a whole: the `ChangeNotifier` classes under
`lib/state/`, the service and utility classes under `lib/core/services/` and
`lib/core/utils/`, and the dependency graph that `lib/main.dart` wires between
them. It also covers the watch's own state classes and services under
`lib/watch/` (`WatchSessionEngine`, `WatchLoggingState`, the sensor layer), which
mirror `lib/state/`'s responsibilities on the wrist and are documented in
[The Watch Surface](state_management/watch_surface.md),
[The Watch Sensors and the Platform Workout](state_management/watch_sensors.md)
and [The Watch's Reference Data](state_management/watch_reference_data.md). Screens and
widgets are documented under
[navigation_and_screens.md](navigation_and_screens.md) and
[widget_catalog.md](widget_catalog.md) instead.

> **This page is an index.** The state documentation was split into four part
> pages on 2026-07-26 so that no single documentation file sits near the
> per-file size ceiling that the tools indexing this folder enforce. Nothing
> was dropped in the split — every section moved verbatim into one of the
> pages below, and the previously-missing `PeriodState` and five
> service/utility classes were added. On 2026-10-10 the watch sensor layer
> moved from [The Watch Surface](state_management/watch_surface.md) into its
> own fifth part page,
> [The Watch Sensors and the Platform Workout](state_management/watch_sensors.md). On 2026-10-20 the wrist's half of the watch surface moved into
> [The Watch Surface — the Wrist's Half](state_management/watch_surface_wrist.md).
>
> Links to `state_management.md` from plans and other docs still resolve here.

## Overview

OmniTrain uses **ChangeNotifier** classes for state management. There is no Provider, Riverpod, or Bloc — all dependencies are injected via constructors from `main.dart`.

State classes follow strict rules:
- Depend only on `WorkoutRepository` interface (never concrete implementations)
- No Flutter/UI imports
- No direct storage/DB access
- Private state fields with public getters
- Call `notifyListeners()` after state changes

---

## Pages

| Page | Covers |
|------|--------|
| [Workout Session State](state_management/workout_state.md) | `WorkoutState` facade + `SessionCore`, `SessionBlockManager`, `SessionSummaryBuilder`, `TimerManager`, `ExerciseLibrary` |
| [Nutrition State](state_management/nutrition_state.md) | `NutritionState`, `FoodLibraryState`, `NutritionPrimerState` |
| [Routine, Calendar, Home, Profile & Settings State](state_management/app_state.md) | `RoutineState`, `CalendarState`, `HomeState`, `ProfileState`, `SettingsState`, `PeriodState` |
| [Service & Utility Classes](state_management/services_and_utils.md) | `CrashReportingService`, `RoutineSessionService`, `SessionSummaryService`, `ActiveEnergyService`, `HealthSyncService` (+ `HealthPlatformService` gateway), `ObservationGrouper`, `TimerAlertService`, `RestNotificationService`, `WorkoutSessionTimerMixin`, plus `CatalogSource` / `BundledCatalogSource`, `DemoRoutinesValidator`, `StartupFailureDiagnosticWriter`, `OmniDateUtils`, `FuzzySearch` |
| [`StatsProgressService`](state_management/stats_progress_service.md) | The Stats screen's aggregation service (split from the Service & Utility Classes page, 2026-11-27) |
| [The Watch Surface](state_management/watch_surface.md) · [the wrist's half](state_management/watch_surface_wrist.md) · [the logging session](state_management/watch_surface_wrist_logging.md) · [the exercise pager](state_management/watch_surface_wrist_pager.md) · [nutrition and water](state_management/watch_surface_nutrition.md) · [the transport and the link](state_management/watch_surface_transport.md) · [the diagnostics log](state_management/watch_diagnostics.md) | The watch↔phone mirror (`LiveSessionMirrorState`, `WatchSyncOrchestrator`, `WatchNutritionState`, `WatchWaterState`, `WatchNutritionLogBridge`, `WatchWaterLogBridge`, `WatchIncomingRouter`, `WatchSyncRequestHandler`, `WatchReferenceSync`, `WatchTransport` and its channel/factory, the two reconcilers, `WatchDiagnosticsLog`) |
| [The Watch Sensors and the Platform Workout](state_management/watch_sensors.md) | The watch's sensor layer and platform workout (`WatchPlatformWorkout`, `WatchSensorRecorder`, `WatchSessionSensors`, `WatchGpsPolicy`, `WatchActivityTypes`, `WatchSensorSummaries`) |
| [The Watch's Reference Data](state_management/watch_reference_data.md) | What the phone pushes down and what the wrist does with it: `routines_down`, the batched `exercises_down` exercise list and its completeness/activation rule, the list `WatchSessionStartPaths` offers offline, the version echoed back in the sync request, and the batch prune |

---

## Class → Page Lookup

| Class | Page |
|-------|------|
| `BundledCatalogSource` | [Services & Utilities](state_management/services_and_utils.md) |
| `CalendarState` | [App State](state_management/app_state.md) |
| `CatalogSource` | [Services & Utilities](state_management/services_and_utils.md) |
| `CrashReportingService` | [Services & Utilities](state_management/services_and_utils.md) |
| `DemoRoutinesValidator` | [Services & Utilities](state_management/services_and_utils.md) |
| `ExerciseLibrary` | [Workout Session State](state_management/workout_state.md) |
| `FoodLibraryState` | [Nutrition State](state_management/nutrition_state.md) |
| `FuzzySearch` | [Services & Utilities](state_management/services_and_utils.md) |
| `HealthSyncService` | [Services & Utilities](state_management/services_and_utils.md) |
| `HomeState` | [App State](state_management/app_state.md) |
| `LiveSessionMirrorState` | [The Watch Surface](state_management/watch_surface.md) |
| `NutritionPrimerState` | [Nutrition State](state_management/nutrition_state.md) |
| `NutritionState` | [Nutrition State](state_management/nutrition_state.md) |
| `ObservationGrouper` | [Services & Utilities](state_management/services_and_utils.md) |
| `OmniDateUtils` | [Services & Utilities](state_management/services_and_utils.md) |
| `PeriodState` | [App State](state_management/app_state.md) |
| `ProfileState` | [App State](state_management/app_state.md) |
| `RestNotificationService` | [Services & Utilities](state_management/services_and_utils.md) |
| `RoutineSessionService` | [Services & Utilities](state_management/services_and_utils.md) |
| `RoutineState` | [App State](state_management/app_state.md) |
| `ScreenAwakePort` | [Services & Utilities](state_management/services_and_utils.md) |
| `SessionBlockManager` | [Workout Session State](state_management/workout_state.md) |
| `SessionCore` | [Workout Session State](state_management/workout_state.md) |
| `SessionScreenAwake` | [Workout Session State](state_management/workout_state.md) |
| `SyncSessionReconciler` | [The Watch Surface](state_management/watch_surface.md) |
| `WatchActivityTypes` | [The Watch Sensors and the Platform Workout](state_management/watch_sensors.md) |
| `WatchCatalogExercise` | [The Watch's Reference Data](state_management/watch_reference_data.md) |
| `WatchExerciseBatchRecord` | [The Watch's Reference Data](state_management/watch_reference_data.md) |
| `WatchGpsPolicy` | [The Watch Sensors and the Platform Workout](state_management/watch_sensors.md) |
| `WatchLoggingState` | [The Watch Surface — the Wrist's Half](state_management/watch_surface_wrist.md) |
| `WatchNutritionState` | [The Watch Surface — Nutrition and Water](state_management/watch_surface_nutrition.md) |
| `WatchWaterState` | [The Watch Surface — Nutrition and Water](state_management/watch_surface_nutrition.md) |
| `WatchNutritionLogBridge` | [The Watch Surface — Nutrition and Water](state_management/watch_surface_nutrition.md) |
| `WatchWaterLogBridge` | [The Watch Surface](state_management/watch_surface.md) |
| `WatchIncomingRouter` | [The Watch Surface](state_management/watch_surface.md) |
| `WatchMessageChannel` | [The Watch Surface — the Transport and the Link](state_management/watch_surface_transport.md) |
| `WatchSyncRequestHandler` | [The Watch Surface](state_management/watch_surface.md) |
| `createWatchSync` | [The Watch Surface](state_management/watch_surface.md) |
| `createPlatformWatchTransport` | [The Watch Surface — the Transport and the Link](state_management/watch_surface_transport.md) |
| `WatchPlatformWorkout` | [The Watch Sensors and the Platform Workout](state_management/watch_sensors.md) |
| `WatchReferenceSync` | [The Watch Surface](state_management/watch_surface.md) |
| `WatchSensorRecorder` | [The Watch Sensors and the Platform Workout](state_management/watch_sensors.md) |
| `WatchSessionEngine` | [The Watch Surface](state_management/watch_surface.md) |
| `WatchSessionStartPaths` | [The Watch's Reference Data](state_management/watch_reference_data.md) |
| `WatchSessionSensors` | [The Watch Sensors and the Platform Workout](state_management/watch_sensors.md) |
| `WatchSyncOrchestrator` | [The Watch Surface](state_management/watch_surface.md) |
| `SessionSummaryBuilder` | [Workout Session State](state_management/workout_state.md) |
| `SessionSummaryService` | [Services & Utilities](state_management/services_and_utils.md) |
| `SettingsState` | [App State](state_management/app_state.md) |
| `StartupFailureDiagnosticWriter` | [Services & Utilities](state_management/services_and_utils.md) |
| `StatsPrimerState` | [Stats Screen](stats_screen.md) |
| `TimerAlertService` | [Services & Utilities](state_management/services_and_utils.md) |
| `TimerManager` | [Workout Session State](state_management/workout_state.md) |
| `WorkoutSessionTimerMixin` | [Services & Utilities](state_management/services_and_utils.md) |
| `WorkoutState` | [Workout Session State](state_management/workout_state.md) |

---

## Dependency Graph

Every injectable state/service object is constructed in `main.dart` and passed
to `MyApp` via constructor. Verified against `lib/main.dart` on 2026-07-26.

```
WorkoutRepository (interface, → HiveWorkoutRepository at runtime)
  │
  ├─ WorkoutState(repository)
  ├─ HomeState(repository)
  ├─ RoutineState(repository)
  ├─ CalendarState(repository)
  ├─ PeriodState(repository)
  ├─ ProfileState(repository, …)
  ├─ NutritionState(repository)
  ├─ FoodLibraryState(repository, …)
  ├─ NutritionPrimerState(repository)
  ├─ StatsPrimerState(repository)
  ├─ CatalogRefreshService(repository, …)
  ├─ RoutineSessionService(repository)
  └─ SessionSummaryService(repository)

SettingsState(repository, preferencesService)
  └─ preference persistence (theme, units, alerts, calendar, workout toggles)

Platform-selected services (no repository dependency):
  ├─ createRestNotificationService()
  ├─ createTimerAlertService()
  └─ createPreferencesService()
```

---

## Related Documentation

- [Navigation & Screens](navigation_and_screens.md) — How state objects flow to screens
- [Data Models](data_models.md) — The models that state classes manage
- [My Routines](my_routines.md) — RoutineState + RoutineSessionService details
- [Modality Tracking](modality_tracking.md) — WorkoutState modality logic
- [Theme & Settings](theme_and_settings.md) — SettingsState, theme tokens, AppTheme enum
- [Rest Tracking](rest_tracking.md) — EntryRest model and wall-clock rest architecture
- [Calendar & Periods](calendar_periods.md) — PeriodState product behavior

---

> **Doc freshness** — Last reconciled against source: 2026-07-26. This doc is derived from source, not hand-maintained. Source of truth: the `lib/` tree as it exists on the reconciliation date. If you find a claim here that disagrees with `lib/`, `lib/` wins — please flag the drift in a fresh chat with the Coordinator agent.
