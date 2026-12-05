import 'package:flutter/foundation.dart';

import '../../core/constants/health_constants.dart';
import '../../core/constants/omni_theme.dart';
import '../../core/services/health_platform_service.dart';
import '../../core/services/preferences_service.dart';
import '../../data/repositories/workout_repository.dart';

/// The number controls of the logger that carry a `tap to type` hint. Each
/// kind is learned once, across every exercise, set and session.
enum TapHintControl {
  reps('hint_seen_tap_to_type_reps'),
  weight('hint_seen_tap_to_type_weight'),
  roundLength('hint_seen_tap_to_type_round_length'),
  elapsed('hint_seen_tap_to_type_elapsed');

  const TapHintControl(this.preferenceKey);

  /// The preference key the learned flag is stored under.
  final String preferenceKey;
}

class SettingsState extends ChangeNotifier {
  static const String _themeKey = 'app_theme';
  static const String _preferredWeightUnitKey = 'preferred_weight_unit';
  static const String _preferredDistanceUnitKey = 'preferred_distance_unit';
  static const String _preferredHeightUnitKey = 'preferred_height_unit';
  static const String _preferredStartOfWeekKey = 'preferred_start_of_week';
  static const String _showFeelingSurveyKey = 'show_feeling_survey';
  static const String _effortTimerSoundKey = 'effort_timer_sound';
  static const String _restPingIntervalKey = 'rest_ping_interval';
  static const String _restPingSoundKey = 'rest_ping_sound';
  static const String _notificationPermissionAskedKey =
      'notification_permission_asked';
  static const String _exactAlarmPromptAskedKey = 'exact_alarm_prompt_asked';

  final PreferencesService _preferencesService;
  int _hubOpenCount = 0;

  static const List<String> validSoundIds = [
    'boxing_bell',
    'digital_buzzer',
    'soft_chime',
    'double_tap',
    'signal_tone',
  ];

  static const Map<String, String> soundDisplayNames = {
    'boxing_bell': 'Boxing Bell',
    'digital_buzzer': 'Digital Buzzer',
    'soft_chime': 'Soft Chime',
    'double_tap': 'Double Tap',
    'signal_tone': 'Signal Tone',
  };

  static const List<({int value, String label})> restPingIntervalOptions = [
    (value: 0, label: 'Off'),
    (value: 30, label: '30s'),
    (value: 45, label: '45s'),
    (value: 60, label: '1 min'),
    (value: 90, label: '1.5 min'),
    (value: 120, label: '2 min'),
    (value: 180, label: '3 min'),
  ];

  final WorkoutRepository _repository;

  /// Platform health gateway used to resolve permission prompts when the
  /// user flips a health toggle. Null (tests, unsupported platforms)
  /// resolves every enable attempt to the denied state, which is the
  /// honest answer when no health store is reachable.
  final HealthPlatformService? _healthPlatform;

  /// Source for the daily active-energy read (Apple Health / Health
  /// Connect). Null (tests, unsupported platforms) resolves every enable
  /// attempt to denied and every read to `{}`.
  final HealthActiveEnergySource? _activeEnergySource;

  SettingsState(
    this._repository,
    this._preferencesService, {
    HealthPlatformService? healthPlatform,
    HealthActiveEnergySource? activeEnergySource,
  }) : _healthPlatform = healthPlatform,
       _activeEnergySource = activeEnergySource;

  AppTheme _appTheme = AppTheme.abyssalNeon;
  String _preferredWeightUnit = 'kg';
  String _preferredDistanceUnit = 'km';
  String _preferredHeightUnit = 'cm';
  String _startOfWeek = 'monday';
  bool _showFeelingSurvey = true;
  String _effortTimerSound = 'boxing_bell';
  int _restPingInterval = 0;
  String _restPingSound = 'soft_chime';
  bool _notificationPermissionAsked = false;
  bool _exactAlarmPromptAsked = false;
  HealthToggleState _healthWriteWorkouts = HealthToggleState.off;
  HealthToggleState _healthReadBodyWeight = HealthToggleState.off;
  HealthToggleState _healthReadActiveEnergy = HealthToggleState.off;
  final Set<TapHintControl> _learnedTapHints = {};

  AppTheme get appTheme => _appTheme;
  String get preferredWeightUnit => _preferredWeightUnit;
  String get preferredDistanceUnit => _preferredDistanceUnit;
  String get preferredHeightUnit => _preferredHeightUnit;
  String get startOfWeek => _startOfWeek;
  bool get showFeelingSurvey => _showFeelingSurvey;
  String get effortTimerSound => _effortTimerSound;
  int get restPingInterval => _restPingInterval;
  String get restPingSound => _restPingSound;
  bool get notificationPermissionAsked => _notificationPermissionAsked;

  /// Whether the Android "exact rest pings" explainer has been shown once
  /// (answered either way); the Settings row stays available afterwards.
  bool get exactAlarmPromptAsked => _exactAlarmPromptAsked;
  HealthToggleState get healthWriteWorkouts => _healthWriteWorkouts;
  HealthToggleState get healthReadBodyWeight => _healthReadBodyWeight;
  HealthToggleState get healthReadActiveEnergy => _healthReadActiveEnergy;
  bool get showHubLabel => _hubOpenCount < 2;

  /// Whether the user has already tapped this kind of number to type.
  bool isTapHintLearned(TapHintControl control) =>
      _learnedTapHints.contains(control);

  /// Remembers that the user tapped this kind of number; the hint stays gone.
  Future<void> markTapHintLearned(TapHintControl control) async {
    if (!_learnedTapHints.add(control)) return;
    notifyListeners();
    await _repository.setPreferenceBool(control.preferenceKey, true);
  }

  Future<void> initialize() async {
    await _loadFromPrefs();
    _hubOpenCount = _preferencesService.getHubOpenCount();
    notifyListeners();
  }

  Future<void> incrementHubOpenCount() async {
    await _preferencesService.incrementHubOpenCount();
    _hubOpenCount = _preferencesService.getHubOpenCount();
    notifyListeners();
  }

  Future<void> setAppTheme(AppTheme theme) async {
    _appTheme = theme;
    await _repository.setPreferenceString(_themeKey, theme.name);
    notifyListeners();
  }

  Future<void> setPreferredWeightUnit(String unit) async {
    final normalized = unit.toLowerCase().trim();
    _preferredWeightUnit = normalized == 'lb' || normalized == 'lbs'
        ? 'lbs'
        : 'kg';
    await _repository.setPreferenceString(
      _preferredWeightUnitKey,
      _preferredWeightUnit,
    );
    notifyListeners();
  }

  Future<void> setPreferredDistanceUnit(String unit) async {
    final normalized = unit.toLowerCase().trim();
    _preferredDistanceUnit =
        normalized == 'mile' || normalized == 'miles' || normalized == 'mi'
        ? 'miles'
        : 'km';
    await _repository.setPreferenceString(
      _preferredDistanceUnitKey,
      _preferredDistanceUnit,
    );
    notifyListeners();
  }

  Future<void> setPreferredHeightUnit(String unit) async {
    // Normalize the raw input against the two accepted values.
    // Anything that isn't recognized (`cm`, `ftin`, or close
    // variants) collapses to `cm` so the rest of the codebase can
    // rely on the two valid keys without re-validating.
    final normalized = unit.toLowerCase().trim();
    if (normalized == 'ftin' ||
        normalized == 'ft_in' ||
        normalized == 'ft' ||
        normalized == 'feet_inches' ||
        normalized == 'imperial') {
      _preferredHeightUnit = 'ftin';
    } else {
      _preferredHeightUnit = 'cm';
    }
    await _repository.setPreferenceString(
      _preferredHeightUnitKey,
      _preferredHeightUnit,
    );
    notifyListeners();
  }

  Future<void> setStartOfWeek(String value) async {
    final normalized = value.toLowerCase().trim();
    _startOfWeek = normalized == 'sunday' || normalized == 'sun'
        ? 'sunday'
        : 'monday';
    await _repository.setPreferenceString(
      _preferredStartOfWeekKey,
      _startOfWeek,
    );
    notifyListeners();
  }

  Future<void> setShowFeelingSurvey(bool value) async {
    _showFeelingSurvey = value;
    await _repository.setPreferenceString(
      _showFeelingSurveyKey,
      value.toString(),
    );
    notifyListeners();
  }

  Future<void> setEffortTimerSound(String soundId) async {
    final v = validSoundIds.contains(soundId) ? soundId : 'boxing_bell';
    _effortTimerSound = v;
    await _repository.setPreferenceString(_effortTimerSoundKey, v);
    notifyListeners();
  }

  Future<void> setRestPingInterval(int seconds) async {
    final validValues = restPingIntervalOptions.map((o) => o.value).toList();
    final v = validValues.contains(seconds) ? seconds : 0;
    _restPingInterval = v;
    await _repository.setPreferenceString(_restPingIntervalKey, v.toString());
    notifyListeners();
  }

  Future<void> setRestPingSound(String soundId) async {
    final v = validSoundIds.contains(soundId) ? soundId : 'soft_chime';
    _restPingSound = v;
    await _repository.setPreferenceString(_restPingSoundKey, v);
    notifyListeners();
  }

  Future<void> setNotificationPermissionAsked() async {
    _notificationPermissionAsked = true;
    await _repository.setPreferenceString(
      _notificationPermissionAskedKey,
      'true',
    );
    notifyListeners();
  }

  Future<void> setExactAlarmPromptAsked() async {
    _exactAlarmPromptAsked = true;
    await _repository.setPreferenceString(_exactAlarmPromptAskedKey, 'true');
    notifyListeners();
  }

  /// Enables or disables writing completed workouts to the platform
  /// health store. Enabling asks the OS for permission: a denial is
  /// persisted as [HealthToggleState.permissionDenied] so the toggle can
  /// show the denied state and re-prompt on the next attempt (S-005).
  Future<void> setHealthWriteWorkoutsEnabled(bool enabled) async {
    _healthWriteWorkouts = await _resolveHealthToggle(
      enabled,
      () => _healthPlatform?.requestWritePermission() ?? Future.value(false),
    );
    await _repository.setPreferenceString(
      HealthPrefs.writeWorkoutsKey,
      healthToggleStateValue(_healthWriteWorkouts),
    );
    notifyListeners();
  }

  /// Enables or disables reading body weight from the platform health
  /// store. Same permission contract as [setHealthWriteWorkoutsEnabled].
  Future<void> setHealthReadBodyWeightEnabled(bool enabled) async {
    _healthReadBodyWeight = await _resolveHealthToggle(
      enabled,
      () => _healthPlatform?.requestReadPermission() ?? Future.value(false),
    );
    await _repository.setPreferenceString(
      HealthPrefs.readBodyWeightKey,
      healthToggleStateValue(_healthReadBodyWeight),
    );
    notifyListeners();
  }

  /// Enables or disables reading daily active energy from the platform health
  /// store for the Stats Fuel card's "Burned per day" line (plan 208 D-9).
  Future<void> setHealthReadActiveEnergyEnabled(bool enabled) async {
    _healthReadActiveEnergy = await _resolveHealthToggle(
      enabled,
      () =>
          _activeEnergySource?.requestActiveEnergyReadPermission() ??
          Future.value(false),
    );
    await _repository.setPreferenceString(
      HealthPrefs.readActiveEnergyKey,
      healthToggleStateValue(_healthReadActiveEnergy),
    );
    notifyListeners();
  }

  /// The user's active energy per local day, read fresh from the platform
  /// health store; `{}` unless the switch is on and a source exists (D-13).
  Future<Map<int, double>> readDailyActiveEnergy(
    List<DateTime> dayStarts,
  ) async {
    final source = _activeEnergySource;
    if (_healthReadActiveEnergy != HealthToggleState.on || source == null) {
      return const {};
    }
    return source.readDailyActiveEnergy(dayStarts);
  }

  Future<HealthToggleState> _resolveHealthToggle(
    bool enabled,
    Future<bool> Function() requestPermission,
  ) async {
    if (!enabled) return HealthToggleState.off;
    final granted = await requestPermission();
    return granted ? HealthToggleState.on : HealthToggleState.permissionDenied;
  }

  /// Resolves a persisted theme name to an [AppTheme], falling back to the
  /// canonical theme for a missing or unrecognised value.
  static AppTheme _parseTheme(String? savedTheme) {
    if (savedTheme == null) return AppTheme.abyssalNeon;
    return AppTheme.values.firstWhere(
      (t) => t.name == savedTheme,
      orElse: () => AppTheme.abyssalNeon,
    );
  }

  /// Reads the saved theme straight from the repository, without
  /// constructing a [SettingsState].
  ///
  /// The startup path uses this to adopt the user's theme as soon as the
  /// repository is up — before the slow part of startup (the catalog
  /// refresh, which can hit the network) — so the preparing screen renders
  /// in their palette instead of flashing the default. It shares the key
  /// and the parsing with [_loadFromPrefs] so the two cannot drift.
  static Future<AppTheme> readPersistedTheme(
    WorkoutRepository repository,
  ) async {
    return _parseTheme(await repository.getPreferenceString(_themeKey));
  }

  Future<void> _loadFromPrefs() async {
    _appTheme = _parseTheme(await _repository.getPreferenceString(_themeKey));

    final savedWeightUnit = await _repository.getPreferenceString(
      _preferredWeightUnitKey,
      defaultValue: 'kg',
    );
    final normalized = savedWeightUnit?.toLowerCase().trim();
    _preferredWeightUnit = normalized == 'lb' || normalized == 'lbs'
        ? 'lbs'
        : 'kg';

    final savedDistanceUnit = await _repository.getPreferenceString(
      _preferredDistanceUnitKey,
      defaultValue: 'km',
    );
    final normalizedDistance = savedDistanceUnit?.toLowerCase().trim();
    _preferredDistanceUnit =
        normalizedDistance == 'mile' ||
            normalizedDistance == 'miles' ||
            normalizedDistance == 'mi'
        ? 'miles'
        : 'km';

    final savedHeightUnit = await _repository.getPreferenceString(
      _preferredHeightUnitKey,
      defaultValue: 'cm',
    );
    final normalizedHeight = savedHeightUnit?.toLowerCase().trim();
    _preferredHeightUnit =
        normalizedHeight == 'ftin' ||
            normalizedHeight == 'ft_in' ||
            normalizedHeight == 'ft' ||
            normalizedHeight == 'feet_inches' ||
            normalizedHeight == 'imperial'
        ? 'ftin'
        : 'cm';

    final savedStartOfWeek = await _repository.getPreferenceString(
      _preferredStartOfWeekKey,
      defaultValue: 'monday',
    );
    final normalizedSow = savedStartOfWeek?.toLowerCase().trim();
    _startOfWeek = normalizedSow == 'sunday' || normalizedSow == 'sun'
        ? 'sunday'
        : 'monday';

    final savedShowFeelingSurvey = await _repository.getPreferenceString(
      _showFeelingSurveyKey,
      defaultValue: 'true',
    );
    _showFeelingSurvey = savedShowFeelingSurvey != 'false';

    final savedEffortSound = await _repository.getPreferenceString(
      _effortTimerSoundKey,
    );
    _effortTimerSound =
        savedEffortSound != null && validSoundIds.contains(savedEffortSound)
        ? savedEffortSound
        : 'boxing_bell';

    final savedPingIntervalStr = await _repository.getPreferenceString(
      _restPingIntervalKey,
    );
    final parsedInterval = int.tryParse(savedPingIntervalStr ?? '');
    final validIntervalValues = restPingIntervalOptions
        .map((o) => o.value)
        .toList();
    _restPingInterval =
        parsedInterval != null && validIntervalValues.contains(parsedInterval)
        ? parsedInterval
        : 0;

    final savedRestSound = await _repository.getPreferenceString(
      _restPingSoundKey,
    );
    _restPingSound =
        savedRestSound != null && validSoundIds.contains(savedRestSound)
        ? savedRestSound
        : 'soft_chime';

    final savedPermissionAsked = await _repository.getPreferenceString(
      _notificationPermissionAskedKey,
      defaultValue: 'false',
    );
    _notificationPermissionAsked = savedPermissionAsked == 'true';

    final savedExactPromptAsked = await _repository.getPreferenceString(
      _exactAlarmPromptAskedKey,
      defaultValue: 'false',
    );
    _exactAlarmPromptAsked = savedExactPromptAsked == 'true';

    // Health toggles default to off. They live in the same store as every
    // other setting, so a reinstall wipes them (S-006).
    _healthWriteWorkouts = parseHealthToggleState(
      await _repository.getPreferenceString(HealthPrefs.writeWorkoutsKey),
    );
    _healthReadBodyWeight = parseHealthToggleState(
      await _repository.getPreferenceString(HealthPrefs.readBodyWeightKey),
    );
    _healthReadActiveEnergy = parseHealthToggleState(
      await _repository.getPreferenceString(HealthPrefs.readActiveEnergyKey),
    );

    _learnedTapHints.clear();
    for (final control in TapHintControl.values) {
      if (await _repository.getPreferenceBool(control.preferenceKey)) {
        _learnedTapHints.add(control);
      }
    }

    notifyListeners();
  }
}
