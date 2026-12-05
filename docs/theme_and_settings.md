# Theme & Settings — Feature Documentation

## Overview

OmniTrain's Settings screen is fully implemented. It owns persisted preferences for:

- calendar display and the weeks the Consistency signal counts (`Start of Week`) — verified by `test/consistency_test.dart`, group `S-17802 the week ends on the day the setting says`, and `test/signals_layer_screen_test.dart`, group `S-17812 the Start of Week setting reaches the signals`
- the Stats screen following `Start of Week`: changing `Start of Week` while Stats is open, or underneath another screen, refreshes Stats in the background with no spinner, so the Mix strip's week columns and the signals' week and waiting lines follow at once; no other setting reloads Stats, and setting Start of Week to the value it already has does not either, and a card dismissed a moment before the change stays dismissed — verified by `test/signals_layer_screen_test.dart`, group `S-182 Stats follows Start of Week while it is open` (`S-18201`, `S-18202`, `S-18204`), group `S-18206 a card dismissed just before the flip stays dismissed`, and `test/mix_layer_screen_test.dart`, group `S-18205 the strip follows Start of Week while Stats is open`
- measurement units (`Weight`, `Distance`, `Height`): there is no separate Volume setting and no Volume row in Preferences — the water control's unit follows the Weight preference (weight `lbs` shows the water total and step in fl oz, `kg` shows ml) — verified by `test/utils_test.dart` (group `UnitFormatter volume (S-13201, S-13202, S-13203)`: `volumeUnitForWeightUnit follows the weight unit (S-13217)`), `test/state_test.dart` (group `NutritionState volume unit`: `S-13218 the water unit follows the weight setting: lbs flips to floz, kg back to ml; the distance unit is silent (plan 132 Rev 1)`), and `test/interaction_flow_test.dart` (group `SettingsScreen interactions`: `S-13219 the Settings screen has no Volume row`)
- timer alert behavior (`Effort Timer Sound`, `Rest Ping`, `Rest Ping Sound`): the rest ping is a count-up nudge about the open rest, never a rest timer and never an end-of-rest alarm, and the one Rest Ping setting drives it on the phone and a haptic tap on the watch with no sound there, while Rest Ping Sound stays phone-only — round and hold timer alerts are unchanged ([Global Conventions](global_conventions.md), "Rest rule: rest is a count-up"; `WatchLoggingTimersTests.testS164ARestIsNeverOwedAnAlert`, `WatchRestPingTests.testS241AnIntervalTapsAtItsMultiplesAndNowhereElse`)
- notification permission copy that covers both rest reminders and effort-expiry alerts
- workout follow-up (`Effort Rating`, the automatic post-workout effort-rating prompt; copy verified by `test/omni_bottom_cta_widget_test.dart`, `settings screen keeps the streamlined section layout`)
- appearance (`AppTheme` selection)

All settings apply immediately. There is no save button and no staged draft state.

---

## Theme System

**File**: `lib/core/constants/omni_theme.dart`

### Available Themes

The `AppTheme` enum in `lib/core/constants/omni_theme.dart` declares six themes: Abyssal Neon,
Forge & Ember, Obsidian Volt, Void Pulse, Crimson Dojo, and Malachite
Core. Their palettes and the reasoning behind each are in [Design System](design_system.md); the
values themselves live only in `lib/core/constants/omni_theme.dart`.

### `OmniTheme` Token Resolver

`OmniTheme.colorsForTheme(AppTheme theme)` returns the `OmniThemeColors`
record defined by the typedef of the same name in
`lib/core/constants/omni_theme.dart` — one field per token group
(gradient stops, surface, primary and secondary accents, text tiers,
divider, surface border, macro chart palette, strip macros, intensity
ramp). The field list is the typedef's own; read it there rather than
restating it here.

### Helper API

| Member | Purpose |
|--------|---------|
| `OmniTheme.colorsForTheme(theme)` | Returns the token record for a theme |
| `OmniTheme.displayNameForTheme(theme)` | Returns the user-facing theme name |
| `OmniTheme.activeTheme` | Global fallback for widgets not passed `SettingsState` |

`MyApp` rebuilds `MaterialApp` through a `ListenableBuilder` watching `SettingsState`, so theme changes propagate immediately without restart.

---

## SettingsState

**File**: `lib/state/settings/settings_state.dart`

`SettingsState` is a `ChangeNotifier` backed by `WorkoutRepository` preference
storage. It owns the preference set, the default each preference falls back to,
and the key each is stored under — read them off the class. Each setter
normalises what it is handed before persisting, so a value that is not one of
its own is stored as the default rather than kept as given. Both the sound
vocabulary and the rest-ping interval options are the state's own closed sets
(`validSoundIds`, `restPingIntervalOptions`). The defaults, the keys, the
normalisation and the fallbacks are pinned by `test/settings_state_test.dart`.

**The Effort Rating toggle still stores under `show_feeling_survey`.** The key
was published before the feature was named for the rating it feeds, and
renaming it would silently reset the choice of every user who has ever answered
the prompt. `test/settings_state_test.dart` pins the persisted key.

**The Effort Rating toggle is also the wrist's.** `showFeelingSurvey` travels as
`preferences_down`'s `effortRatingPrompt`, which `watch/sync_protocol/PROTOCOL.md`
defines as whether a session ended on the wrist asks for the rating. The phone
never pushes it: a change reaches the wrist with the answer to the wrist's next
sync request. Verified by `test/watch_transport_test.dart` (`S-253`).

**The weight and distance units are the wrist's too.** The Units setting
(`preferredWeightUnit`: kg or lbs; `preferredDistanceUnit`: km or miles) travels
as `preferences_down`'s `weightUnit` and `distanceUnit`, so the watch's logging
screens show and step in the units the phone does. Like the effort rating, a
change reaches the wrist with its next sync; a wrist that has never synced shows
kg and km. Verified by `test/watch_sync_request_handler_test.dart` (`S-3903`) and
`WatchUnitsTests.swift`.

---

## Settings Screen

**File**: `lib/features/settings/settings_screen.dart`

Entry path: `HomeScreen` → Maintenance sheet → `SettingsScreen`

The screen's section labels are rendered by `OmniCardHeader`. The label set and
order are pinned by the Settings section test in `test/header_standardization_test.dart` rather than
enumerated here — the list is presentation, and prose enumeration of it drifts.

### Sections

The screen groups preferences, sound and alert behaviour, data export and import, workout follow-up, appearance, the
platform-health sync toggles, and the watch's link status. Two
rules matter beyond the row list:

- **Height is stored canonically in centimetres regardless of the display unit.** Switching the
  unit toggle never rewrites a saved height; only the input shape and the rendered form change.
  This is the general units rule from [Global Conventions](global_conventions.md) applied to the
  one measurement with a compound display form.
- **Sound choices preview immediately on tap** through `TimerAlertService.playPreview`, and audio
  playback no-ops safely on web rather than throwing.
- **Silent mode:** the phone's silent switch silences the **rest ping** sound (the haptic tap still
  fires), because the ping is a nudge, not an alarm. The effort-timer alert and the sound preview
  still play with the switch on, since the user asked to hear them (`TimerAlertAudio.nudge` /
  `.alarm` in `TimerAlertService`). Not yet confirmed on a device. An interval, hold or round the
  screen notices more than 3 seconds after it ended (the phone was locked) plays no in-app alert,
  because the scheduled notification already announced it (plan 275,
  `test/late_expiry_quiet_test.dart`).

There is no setting for the Weight block on Stats: it shows whenever the
weigh-in rule is met (see [Stats Screen](stats_screen.md#weight-block)).

The APPLE WATCH section (WEAR OS WATCH on an Android phone) is the watch's status readout (one read-only row, plus the diagnostics row below it), built only when the platform's
transport can report a link: one `Apple Watch` row (`Wear OS watch` on Android), not tappable, with the link phase on the
right — `Connected`, `Not reachable`, `Not paired` or `Watch app not installed` — and the
last-synced line under the label (`Never synced` until the phone first hears a frame). Verified
by `test/settings_watch_status_test.dart` (S-6910 no section without a link state; S-6911 the
row per phase; S-6912 the row offers no tap target; S-6913 the section sits between WORKOUT and
HEALTH; S-6914 a heard frame updates the line while the screen is open). The
names per platform are verified by `test/settings_watch_wrist_name_test.dart`
(S-32401, S-32402).

Under that row, when the app built a diagnostics log, a `Diagnostics` row shows the number of events
and a `Copy` label; tapping it copies the log as text (app version, platform, event count, then one line per
event) and says `Diagnostics copied`; with nothing recorded it reads `Nothing recorded yet` and does nothing.
Copy diagnostics is verified by `test/settings_diagnostics_test.dart` (S-14315). The row itself is a
debugging tool, so `lib/main.dart` passes the log only when `kDiagnosticsEntryVisible`
(`lib/core/constants/diagnostics_entry.dart`) is true — in debug and profile builds, and in a release
build made with `--dart-define=OMNITRAIN_DIAGNOSTICS=true`; the log keeps recording either way (plan 177,
D-17702). Hiding the row is verified by `test/settings_diagnostics_test.dart`, group
`S-17703 the entry flag hides the Diagnostics row in a release build and shows it in debug`, and
`test/diagnostics_wiring_source_test.dart`, group `S-17702 main.dart gates the Settings diagnostics
argument`. See [The Watch Diagnostics Log](state_management/watch_diagnostics.md).

### About: privacy policy (Android)

On Android, an ABOUT section above the version footer carries one `Privacy policy` row with an `Open`
label; a tap opens the policy page in the browser (`openPrivacyPolicy`,
`lib/core/platform/privacy_policy_channel.dart`, over the `omnitrain/privacy_policy` channel in
`MainActivity.kt`) and says `Could not open a browser` when none can. The page address is the Android
string resource `privacy_policy_url`, the same page Health Connect opens from its permission screens
(`PrivacyPolicyActivity`). iOS shows no ABOUT section: its policy is linked from the App Store listing.
Not covered by a widget test (the row is gated on the platform); seen on an Android 14 emulator on
2026-12-01.

### Version Footer

The footer reports the installed app version and build, resolved once at startup from
`package_info_plus` and threaded in as `AppVersionInfo`. The string is built by
`AppVersionInfo.formatVersionLine()` so the screen and its tests share one formatter.

**No version literal is baked into `lib/features/settings/`.** A version bump is picked up from
`pubspec.yaml` with zero source changes. A placeholder exists only in the startup catch block so
the footer stays renderable if the platform lookup fails; it never reaches a widget under normal
operation.

### Removed Surface

The Settings screen does not include account-management rows such as sign-in or account-removal actions; data export and import live in the DATA section.

The platform-health toggles are the one settings area that can fail to take effect: an OS permission
denial is persisted as its own toggle state (rather than silently reading as off) so the row can
point the user at system settings. They also include a third row, `Read active energy` below
`Read body weight`, on iPhone and Android only — absent on web and desktop — and off by default.
Turning it on asks Health once for read access to active energy; the granted / refused / denied
result persists like the other toggles' and a denial shows the same notice pointing at system
settings. iOS never reports a refused read: the read simply comes back empty and the Fuel row's
burned-per-day line stays hidden, while Health Connect on Android does report the refusal. The
Android path is verified by host tests only, not on a device, and the manifest carries
`READ_ACTIVE_CALORIES_BURNED`. Verified by `test/health_active_energy_settings_screen_test.dart`
(`S-20829 iOS shows Read active energy below Read body weight`, `S-20829 Android shows it too`,
`S-20829 macOS shows no Read active energy row`, `S-20829 turning it on asks Health once and
persists`, `S-20829 Read body weight is unchanged on all three platforms`) and by
`test/health_active_energy_read_test.dart` (`S-20823 the active-energy switch lifecycle — asks
once, persists, disables without asking, refusal is denied`, `S-20824 readDailyActiveEnergy only
when the switch is on and a source exists`, `S-20846 the Android manifest declares the
active-calories read permission beside the Health permissions`). The gate each pipeline reads is owned by `SettingsState`; see
[State Management](state_management.md). With Write workouts on, deleting a finished session also
asks Health to remove the workout this phone saved for it; with it off, Health is left alone.
With it on, a finished session's effort rating is also sent as that workout's Workout Effort, and
a delete clears it first (plan 90). Switching Write workouts on asks Health for Workout Effort in the same sheet; iOS 18 and later only. On Android it then asks Health Connect once more for exercise routes and reading exercise (plan 329); that answer never decides the toggle — declining it only loses the map — and someone who already has Write workouts on gets no route until they switch it off and on once (test/wear_route_health_gateway_test.dart, groups `S-32902 requestWritePermission asks the route second` and `S-32902 the manifest (source guard)`).
A session the watch runs gets its workout from the watch, never also from the phone: the phone
writes nothing when the wrist ends it, or when the phone ends a session the wrist is running with an
exercise in it (plan 89c1; `S-89c1-*` in `test/health_platform_test.dart`).

---

## Data: export and import

The Settings screen's DATA section — after HEALTH, before APPEARANCE — carries two rows,
`Export data` and `Import data`, backed by `BackupService`
([Service & Utility Classes](state_management/services_and_utils.md)) and the
`BackupFileGateway` port (`lib/core/services/backup_file_gateway.dart`, the only file allowed to
import `share_plus`/`file_picker`). The section renders only when both a service and a gateway
reach the screen, and each row announces its full action label to screen readers. Verified by
`test/settings_data_section_test.dart` (group `DATA section rows`:
`S-27821 the DATA header and both rows render between HEALTH and APPEARANCE`; group
`DATA section layout`: `S-27831 the DATA section scrolls at 390x844 with no overflow and labelled
rows`, `S-27831b the rows announce their full action labels, not the plain text`).

`Export data` hands one backup file to the share sheet under the file name the local date builds
(`BackupService.fileName`); a failed export shows `Could not export. Try again.` as a message,
never the share sheet, and a second tap while a share is pending shares nothing more. Verified by
`test/settings_data_section_test.dart` (group `Export data flow`:
`S-27822 tapping the export row shares one backup file with today's name`,
`S-27834 a service whose export throws shows the error message and never shares`; group
`Export re-entry guard`:
`S-27822b a second tap while the first share is pending does not share twice`).

`Import data` reads the picked file as text through the gateway and runs the service's checks
before anything is shown: a file that is not a backup, cannot be read, or was made by a newer app
answers with the service's refusal reason as an error and opens no dialog. A file that passes opens
a `Replace all data?` confirmation whose body names the file's date and counts; Cancel, a barrier
tap and a closed picker restore nothing; while a restore runs a non-dismissible progress is shown
and a second import is refused. Verified by `test/settings_data_section_test.dart` (group
`Import data flow`: `S-27823 the picker returning null does nothing`,
`S-27824 a picked text that is not a backup shows the reason, opens no dialog and changes nothing`,
`S-27835 a backup from a newer build shows the newer-app reason and restores nothing`,
`S-27833 the confirmation body names the file's date and counts, plural and singular`,
`S-27825 Cancel and a barrier tap restore nothing; Replace restores the file's data`,
`S-27827 the restore holds the blocking progress and blocks re-entry until it resolves`,
`S-27824b a picker that throws shows the open-failure message and no dialog`,
`S-27827b the import handler ignores a second call while a restore runs`).

Confirming the dialog replaces the whole store, and when the restore resolves the running app is
swapped for the Restore-complete screen — `Restore complete`, then
`Close OmniTrain and open it again to finish. Your data is restored.` — with no way back, so none
of the old in-memory data stays usable. The swap is deliberate rather than an in-process restart:
re-running startup inside the live process would run the diagnostics observer, the audio players,
the repository listeners and the watch stream twice. Verified by
`test/restore_complete_screen_test.dart` (`S-27828 — showRestartRequired replaces the fake running
app, disposes it and renders the Restore-complete screen`,
`S-27828 — the restore-complete screen offers no way out: no back button, no action button,
system back does nothing`) and by `test/backup_restore_end_to_end_test.dart`
(`S-27829 the whole chain: repo A exports, repo B restores through the Settings flow inside
StartupRoot`,
`S-27836 the next launch's flag read sees the restored onboarding_complete and data version`).
With an Apple Watch connected, the next launch after a restore sends the phone's reference data
to the wrist as at any launch; the restore itself touches nothing on the watch. This is an owner
device check, unguarded by a test: export on one phone, restore on another (or after deleting a
workout), reopen the app, and confirm the wrist shows the restored routines.
The file itself, what it carries and what a restore refuses are
[DB Integration](db_integration.md#backup-file)'s.

---

## Theme Wiring Summary

| Surface | Theme Source |
|---------|--------------|
| `MaterialApp` | `buildTheme(appTheme: settingsState.appTheme)` |
| `OmniGradientBackground` | `OmniTheme.colorsForTheme(OmniTheme.activeTheme)` |
| `OmniSurface` | Active theme surface + border tokens |
| Maintenance sheet and tiles | Active theme token resolver |
| Session / summary / settings screens | Constructor-injected `SettingsState` with `OmniTheme.activeTheme` fallback where needed |

---

## Related Documentation

- [Design System](design_system.md) — visual identity, palette intent, and token usage
- [Navigation & Screens](navigation_and_screens.md) — where Settings lives in the app flow
- [State Management](state_management.md) — `SettingsState` in the dependency graph

---

**Document Version**: 2.0
**Last Updated**: May 17, 2026


---

> **Doc freshness** — Last reconciled against source: 2026-11-15. This doc is derived from source, not hand-maintained. Source of truth: the `lib/` tree as it exists on the reconciliation date. If you find a claim here that disagrees with `lib/`, `lib/` wins — please flag the drift in a fresh chat with the Coordinator agent.
