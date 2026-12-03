import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'app.dart';
import 'app/startup_root.dart';
import 'core/models/app_version_info.dart';
import 'core/platform/screen_awake_channel.dart';
import 'core/platform/watch_transport.dart';
import 'core/services/bundled_catalog_source.dart';
import 'core/services/backup_file_gateway.dart';
import 'core/services/backup_service.dart';
import 'core/services/catalog_refresh_service.dart';
import 'core/services/exercise_library_service.dart';
import 'core/services/active_energy_service.dart';
import 'core/services/diagnostics_lifecycle_observer.dart';
import 'core/services/diagnostics_log.dart';
import 'core/services/diagnostics_storage_default.dart';
import 'core/services/health_platform_gateway.dart';
import 'core/services/health_platform_service.dart';
import 'core/services/health_sync_service.dart';
import 'core/services/image_storage_service.dart';
import 'core/services/preferences_service.dart';
import 'core/services/routine_session_service.dart';
import 'core/services/session_summary_service.dart';
import 'core/services/startup_failure_diagnostic_writer.dart';
import 'core/services/stats_progress_service.dart';
import 'data/repositories/hive_workout_repository.dart';
import 'data/repositories/workout_repository.dart';
import 'state/workout/workout_state.dart';
import 'state/home/home_state.dart';
import 'state/routine/routine_state.dart';
import 'state/calendar/calendar_state.dart';
import 'state/period/period_state.dart';
import 'state/profile/profile_state.dart';
import 'core/constants/diagnostics_entry.dart';
import 'core/constants/health_constants.dart';
import 'core/constants/omni_theme.dart';
import 'core/constants/profile_measurements.dart';
import 'state/settings/settings_state.dart';
import 'state/nutrition_state.dart';
import 'state/food_library_state.dart';
import 'state/nutrition/nutrition_primer_state.dart';
import 'state/stats/stats_primer_state.dart';
import 'state/exercise/exercise_library_state.dart';
import 'state/watch/watch_sync_wiring.dart';
import 'state/watch/watch_rest_ping_wiring.dart';
import 'core/utils/timer_alert_service.dart';
import 'core/services/crash_reporting_service.dart';
import 'core/utils/rest_notification_service.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

final _startupDiagnosticWriter = StartupFailureDiagnosticWriter.create();

/// App-lifetime listener driving the platform health read pipeline on
/// every foreground. Held at library scope so nothing collects it; a
/// retry startup pass disposes and replaces it so reads never run
/// through a stale service graph.
AppLifecycleListener? _healthLifecycleListener;

typedef StartupRepositoryFactory = Future<WorkoutRepository> Function();
typedef StartupPreferencesServiceFactory = PreferencesService Function();
typedef StartupTimerAlertServiceFactory = TimerAlertService Function();
typedef StartupRestNotificationServiceFactory =
    RestNotificationService Function();
typedef StartupImageStorageServiceFactory =
    Future<ImageStorageService?> Function();
typedef StartupHealthPlatformServiceFactory = HealthPlatformService Function();
typedef StartupAppVersionInfoLoader = Future<AppVersionInfo> Function();
typedef StartupNonFatalIssueHandler =
    Future<void> Function(Object error, StackTrace stackTrace);

class StartupNotificationInitializationError implements Exception {
  StartupNotificationInitializationError(this.cause);

  final Object cause;

  @override
  String toString() {
    return 'Non-fatal startup notification initialization failure: $cause';
  }
}

/// Build the app's storage engine.
///
/// One repository implementation, `HiveWorkoutRepository`, services every
/// platform — web, iOS, and Android. Hive-backed persistence is web-safe
/// and works natively too, so there is no platform-branching repository
/// choice. Adding a new platform later will reuse this same constructor.
Future<WorkoutRepository> _createRepository() async {
  return HiveWorkoutRepository();
}

/// Imports body weight from the platform health store and refreshes the
/// Profile measurement view so the imported rows are visible without a
/// manual reload. Never throws — [HealthSyncService.syncOnForeground]
/// reports failure as an empty result.
@visibleForTesting
Future<void> syncHealthBodyWeight(
  HealthSyncService healthSync,
  ProfileState profileState,
) async {
  final imported = await healthSync.syncOnForeground();
  if (imported.isEmpty) return;
  await profileState.loadLatestMeasurements([
    ProfileMeasurements.bodyweight.type,
  ]);
}

/// Builds the app-lifetime listener that drives [syncHealthBodyWeight] on
/// every foreground. Exposed so the read trigger can be exercised in a test
/// through the same construction the app uses.
@visibleForTesting
AppLifecycleListener createHealthLifecycleListener(
  HealthSyncService healthSync,
  ProfileState profileState,
) {
  return AppLifecycleListener(
    onResume: () => unawaited(syncHealthBodyWeight(healthSync, profileState)),
  );
}

Future<void> _initializeLocalTimezone() async {
  tzdata.initializeTimeZones();
  if (kIsWeb) {
    return;
  }

  try {
    final timezoneName = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(timezoneName));
  } catch (_) {
    // Keep tz.local as the default fallback when platform timezone lookup fails.
  }
}

Future<void> _reportNonFatalStartupIssue(
  Object error,
  StackTrace stackTrace,
) async {
  debugPrint('OmniTrain startup non-fatal issue: $error');
  debugPrintStack(stackTrace: stackTrace);

  try {
    await CrashReportingService.recordError(
      error,
      stackTrace: stackTrace,
      errorContext: 'startup.notificationInitialization',
    );
  } catch (reportError, reportStack) {
    debugPrint('Startup non-fatal reporter hook failed: $reportError');
    debugPrintStack(stackTrace: reportStack);
  }

  await _startupDiagnosticWriter.writeLatestFailure(error, stackTrace);
}

Future<RestNotificationService> _initializeRestNotificationServiceSafely({
  required StartupRestNotificationServiceFactory createRestNotificationService,
  required StartupNonFatalIssueHandler onNonFatalStartupIssue,
}) async {
  final restNotificationService = createRestNotificationService();
  try {
    await restNotificationService.initialize();
    return restNotificationService;
  } catch (error, stackTrace) {
    await onNonFatalStartupIssue(
      StartupNotificationInitializationError(error),
      stackTrace,
    );
    return RestNotificationService.noop();
  }
}

Future<AppVersionInfo> _loadAppVersionInfo() async {
  try {
    final packageInfo = await PackageInfo.fromPlatform();
    return AppVersionInfo(
      version: packageInfo.version,
      build: packageInfo.buildNumber,
    );
  } catch (e, st) {
    debugPrint('Failed to read PackageInfo: $e');
    debugPrintStack(stackTrace: st);
    return const AppVersionInfo(version: '0.0.0', build: '0');
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _initializeLocalTimezone();

  // Crash reporting bootstrap. Release builds only — debug and
  // profile builds skip the install path entirely so the debug overlay
  // continues to surface errors directly. The DSN is injected via
  // `--dart-define` at release-build time; on a developer machine the
  // empty string simply produces a no-op Sentry init that the wrapper
  // logs once via debugPrint and continues. The wrapper itself never
  // blocks startup: a missing DSN, a Sentry outage, or a malformed
  // payload drops the event instead of crashing the launch.
  const sentryDsn = String.fromEnvironment('SENTRY_DSN', defaultValue: '');
  // Resolve the installed app version once via package_info_plus so
  // every emitted event carries the same canonical value. A plugin
  // failure (rare on supported platforms) falls back to "0.0.0" — the
  // reporting layer prefers a known-but-imprecise value over no value.
  // 'version-unavailable+0' is the designated fallback: it is greppable
  // in the Sentry dashboard and visibly not a real version string, so
  // it is distinguishable from a genuine build (unlike '0.0.0+0').
  var appVersion = 'version-unavailable+0';
  try {
    final pkg = await PackageInfo.fromPlatform();
    appVersion = '${pkg.version}+${pkg.buildNumber}';
  } catch (e, st) {
    debugPrint('Crash-reporting metadata: PackageInfo unavailable: $e');
    debugPrintStack(stackTrace: st);
  }
  await CrashReportingService.bootstrap(
    reporter: SentryCrashReporter(dsn: sentryDsn),
    // kReleaseMode is true only for `--release` builds. debug and
    // profile builds stay at `enabled: false` and install no handlers.
    enabled: kReleaseMode,
    buildMetadata: () => defaultDeviceMetadata(appVersion: appVersion),
  );

  runApp(StartupRoot(startupRunner: _runStartup));
}

/// One full pass through OmniTrain's startup work.
///
/// Builds the repository, hydrates every state object, and returns
/// the [MyApp] widget that should be mounted on success. Throws if
/// any step fails — [StartupRoot] catches the throw and re-runs
/// this routine when the user taps Retry. Every step is
/// intentionally re-executed on retry; no state is cached across
/// attempts because a partial init can leave state holders
/// holding stale references.
Future<Widget> _runStartup() async {
  return runStartup();
}

@visibleForTesting
Future<Widget> runStartup({
  StartupRepositoryFactory createRepository = _createRepository,
  StartupPreferencesServiceFactory createPreferencesService =
      PreferencesServiceImpl.new,
  StartupTimerAlertServiceFactory createTimerAlertService =
      TimerAlertService.new,
  StartupRestNotificationServiceFactory createRestNotificationService =
      RestNotificationService.new,
  StartupImageStorageServiceFactory? createImageStorageService,
  StartupHealthPlatformServiceFactory? createHealthPlatformGateway,
  StartupAppVersionInfoLoader loadAppVersionInfo = _loadAppVersionInfo,
  StartupNonFatalIssueHandler onNonFatalStartupIssue =
      _reportNonFatalStartupIssue,

  /// The wrist link. Null asks the platform (iOS and Android get the real
  /// one); a test that does not want a wrist passes a `NoWatchTransport`.
  WatchTransport? watchTransport,
}) async {
  // Initialize services
  final preferencesService = createPreferencesService();
  await preferencesService.init();

  // Initialize repository (injectable, can be swapped per environment)
  final repository = await createRepository();
  await repository.initialize();

  // Adopt the user's saved theme as soon as it is readable — before the
  // catalog refresh below, which can hit the network. `MyApp` sets this
  // again from `SettingsState`; doing it here only moves the moment
  // earlier, so the preparing screen renders in the user's palette
  // instead of flashing the default theme for the length of startup.
  OmniTheme.activeTheme = await SettingsState.readPersistedTheme(repository);

  // Reconcile the device's stored catalog against the bundled
  // catalog. Runs at app start (after repository.initialize, before
  // state construction) so every state class sees the post-refresh
  // catalog. Failures are logged but do NOT block app startup —
  // a transient I/O error will be retried on the next launch.
  final catalogRefresh = CatalogRefreshService(
    repository,
    const BundledCatalogSource(),
  );
  try {
    await catalogRefresh.refresh();
  } catch (e, st) {
    debugPrint('Catalog refresh failed (will retry next launch): $e');
    debugPrintStack(stackTrace: st);
  }

  // Check first-launch onboarding flag
  final onboardingComplete = await repository.getPreferenceBool(
    'onboarding_complete',
  );
  final showOnboarding = !onboardingComplete;

  // Native-only image storage helper (Phase 2 of the
  // image-persistence fix plan). Owns the managed directory
  // `<applicationDocumentsDirectory>/omni_images/` and is the
  // sole gate for the pick-and-store flow on profile avatars and
  // food photos. Construction resolves the documents directory
  // once at app start; the same instance is shared by every
  // state and screen that needs it (D-8).
  // On web, skip initialization as it's not supported there.
  final imageStorageServiceFactory =
      createImageStorageService ??
      () async => kIsWeb ? null : ImageStorageService.create();
  final imageStorageService = await imageStorageServiceFactory();

  // Platform health gateway (Apple Health / Health Connect). Self-selects
  // a no-op on web and desktop — see `health_platform_gateway.dart`.
  final healthPlatform =
      (createHealthPlatformGateway ?? createHealthPlatformService)();

  // Create state with repository
  final homeState = HomeState(repository);
  await homeState.init();
  final settingsState = SettingsState(
    repository,
    preferencesService,
    healthPlatform: healthPlatform,
    activeEnergySource: healthPlatform is HealthActiveEnergySource
        ? healthPlatform as HealthActiveEnergySource
        : null,
  );
  await settingsState.initialize();
  final profileState = ProfileState(
    repository,
    imageStorage: imageStorageService,
  );

  final healthSyncService = HealthSyncService(
    platform: healthPlatform,
    repository: repository,
    isWriteEnabled: () =>
        settingsState.healthWriteWorkouts == HealthToggleState.on,
    isReadEnabled: () =>
        settingsState.healthReadBodyWeight == HealthToggleState.on,
  );

  // Foreground trigger for the health body-weight read. Reads never
  // prompt for permission, so this is safe to fire on every resume.
  _healthLifecycleListener?.dispose();
  _healthLifecycleListener = createHealthLifecycleListener(
    healthSyncService,
    profileState,
  );

  final routineState = RoutineState(repository);
  final calendarState = CalendarState(repository);
  final periodState = PeriodState(repository);
  final nutritionState = NutritionState(repository, settings: settingsState);
  await nutritionState.loadNutritionTarget();
  final foodLibraryState = FoodLibraryState(
    repository,
    imageStorage: imageStorageService,
  );
  // One-shot Daily Nutrition primer state. Hydrated eagerly
  // so the first home-strip tap consults the persisted
  // seen-flag from frame 1 (no flicker of the auto-show).
  final nutritionPrimerState = NutritionPrimerState(repository);
  await nutritionPrimerState.init();
  // One-shot Stats primer state. Hydrated eagerly, exactly like the
  // Nutrition primer, so the first Stats tap from Home consults the
  // persisted seen-flag from frame 1.
  final statsPrimerState = StatsPrimerState(repository);
  await statsPrimerState.init();
  final timerAlertService = createTimerAlertService();
  await timerAlertService.initialize();
  final restNotificationService =
      await _initializeRestNotificationServiceSafely(
        createRestNotificationService: createRestNotificationService,
        onNonFatalStartupIssue: onNonFatalStartupIssue,
      );
  // Plan 134: one estimate store for the phone's own end and the watch import.
  final activeEnergy = ActiveEnergyService(repository, () => StatsProgressService(repository));

  // Plan 143: the phone's own record of the watch link. Built once, noted at
  // launch, handed to the watch transport below.
  final diagnostics = DiagnosticsLog(storage: await openDefaultDiagnosticsStorage());
  final received = await openWatchReceivedStorage();
  diagnostics.attachWatchReceived(received.storage, received.receivedAt);
  diagnostics.noteLaunch();
  WidgetsBinding.instance.addObserver(DiagnosticsLifecycleObserver(diagnostics));

  // Create service with repository
  final routineSessionService = RoutineSessionService(repository);
  final sessionSummaryService = SessionSummaryService(repository);
  final exerciseLibraryService = ExerciseLibraryService(repository);

  // The watch graph, when this platform has a watch to talk to. Null on web and
  // desktop, and null on Android and iOS when the transport cannot be set up —
  // a wrist that is not there is not a reason to refuse to start.
  final watchSync = await createWatchSync(
    repository: repository,
    nutritionState: nutritionState,
    foodLibraryState: foodLibraryState,
    settingsState: settingsState,
    transport: watchTransport,
    // A wrist session that lands in history shows in the calendar's month.
    onHistoryChanged: calendarState.refresh,
    // The plan a wrist started is marked started on the calendar (plan 129,
    // D-8973).
    onPlanStarted: calendarState.completePlannedSession,
    // A wrist rating becomes the Fitness workout's effort (plan 90 D-4).
    healthSync: healthSyncService,
    activeEnergy: activeEnergy,
    diagnostics: diagnostics,
    onFailure: (error, stackTrace) {
      debugPrint('Watch transport unavailable: $error');
      debugPrintStack(stackTrace: stackTrace);
    },
  );

  // Built after the watch graph: the graph's recovery handle is what lets an
  // Edit Session Discard keep a watch entry that arrived while the screen was
  // open (D-811).
  final workoutState = WorkoutState(
    repository,
    healthSync: healthSyncService,
    watchLateEntryRecovery: watchSync?.lateEntryRecovery,
    // Plan 89c1 D-2: a session the wrist is running gets its Fitness workout
    // from the watch, so the phone's own end does not write a second one.
    wristRunsSession: watchSync?.mirror.wristRunsSession,
    // Plan 307: the Apple watch saves its own workout; a Wear watch does not,
    // so on Android the phone writes the workout for a wrist-run session.
    wristSavesOwnWorkout: defaultTargetPlatform != TargetPlatform.android,
    // Plan 218: the phone's end of a wrist-linked workout drops its planned
    // sets behind the inbox's queued import passes.
    afterPendingWristImports: watchSync?.afterPendingImports,
    // Plan 251: a routine workout finished anywhere completes its day's plan.
    onSessionEnded: calendarState.completePlanFor,
    activeEnergy: activeEnergy,
    // Plan 135 (D-13522): the wrist's running energy total fills the open
    // session screen's Calories chip while the wrist reports it.
    wristEnergy: watchSync?.liveEnergy.latest,
    // Plan 120: the phone screen stays awake while a live session runs.
    screenAwake: createScreenAwakePort(),
  );

  // The session the wrist is running becomes this phone's own (D-2): the graph
  // adopts a snapshot into the state built just above, once the mirror has
  // reconciled it.
  watchSync?.adoption.bindWorkoutState(workoutState);
  // The phone's own session reaches the wrist by itself (D-75): the graph's one
  // push listens to the same state.
  watchSync?.autoPush.bindWorkoutState(workoutState);
  watchSync?.timerPush.bindWorkoutState(workoutState);
  watchSync?.timerAdoption.bindWorkoutState(workoutState);
  // Plan 357: a plan finished, made, moved or removed on this phone reaches the
  // wrist's list at once, durably.
  watchSync?.plannedPush.bind(Listenable.merge([calendarState, routineState]));
  // Plan 86 D-3/D-8: while the wrist is connected and mirroring this phone's
  // session it owns the rest pings; the wiring listens for the flips. With no
  // watch graph both states are null and the gate stays null.
  bindRestPingGate(
    service: restNotificationService,
    link: watchSync?.link,
    mirror: watchSync?.mirror,
    workoutState: workoutState,
  );
  final exerciseLibraryState = ExerciseLibraryState(
    service: exerciseLibraryService,
    workoutState: workoutState,
  );

  // Build-metadata for the Settings footer.
  //
  // Source of truth = `pubspec.yaml`'s `version:` line, compiled into
  // the native bundle and surfaced at runtime via `package_info_plus`.
  // Reading once at startup is sufficient — the values are static for
  // the lifetime of the process. A plugin failure (rare on supported
  // platforms) falls back to a "0.0.0+0" placeholder so the footer
  // remains renderable while the app keeps running. We deliberately
  // do NOT bake any version literal into `lib/` — the placeholder
  // string lives in this catch block only, never reaches a widget.
  final appVersionInfo = await loadAppVersionInfo();

  final backupService = BackupService(repository, appVersionInfo);
  final backupFileGateway = PlatformBackupFileGateway();

  return MyApp(
    repository: repository,
    showOnboarding: showOnboarding,
    workoutState: workoutState,
    homeState: homeState,
    routineState: routineState,
    routineSessionService: routineSessionService,
    sessionSummaryService: sessionSummaryService,
    calendarState: calendarState,
    periodState: periodState,
    profileState: profileState,
    settingsState: settingsState,
    nutritionState: nutritionState,
    foodLibraryState: foodLibraryState,
    nutritionPrimerState: nutritionPrimerState,
    statsPrimerState: statsPrimerState,
    exerciseLibraryState: exerciseLibraryState,
    timerAlertService: timerAlertService,
    restNotificationService: restNotificationService,
    appVersionInfo: appVersionInfo,
    // Plan 278b D-27828: the Settings DATA section's export and import.
    backupService: backupService,
    backupFileGateway: backupFileGateway,
    // D-96: the phone asks the wrist for its session once per resume. Null
    // without a watch graph, so no observer is mounted at all.
    onWatchResume: watchSync?.sync,
    // 47c D-3: the Settings row's status, null without a watch graph.
    watchLinkState: watchSync?.link,
    // Plan 177 D-17702/D-17707: a debugging tool, so the row is there only in
    // a debug or profile build, or with the owner override. The log built above
    // keeps recording either way.
    diagnostics: kDiagnosticsEntryVisible ? diagnostics : null,
  );
}
