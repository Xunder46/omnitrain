# Android Google Play Release Checklist

> **Who is this for?** You, on Windows, shipping OmniTrain to Google Play after the iOS release.
> **Application ID:** `dev.sasha.omnitrain` · **Upload key:** `C:\Webapps\omnitrain-upload.jks` (alias `omnitrain-upload`, passwords in the gitignored `android/key.properties`)

---

## Updating the app that is already on Play (read this first)

OmniTrain is already published, so the account, the app entry and the closed-test requirement below are done. For an update:

1. **Check the live version code.** Console → Test and release → App bundle explorer. The new bundle's version code (the number after `+` in `pubspec.yaml`) must be higher than every code ever uploaded, on any track. If the live code is 23 or more, bump the build number before building.
2. **Health Connect declaration.** This build asks for Health Connect permissions (workouts, route, heart rate, distance, calories, weight). Complete or update the Health Connect declaration under App content before rollout, or Play blocks the release. See the permission table in step 4.
3. **Data safety form.** Re-check it against what the build collects, so it matches the iOS App Privacy answers.
4. **Exact alarms.** Decision (2026-12-05): keep `SCHEDULE_EXACT_ALARM` and declare it, reason *"rest-timer notification at the exact moment rest ends"*. The app asks the user once (after rest pings are turned on) to allow "Alarms & reminders" and has an Exact Rest Pings row in Settings; without the switch it falls back to approximate pings. See step 5.
5. **Listing refresh.** Text, screenshots and feature graphic are drafted in `.work/store/play/` (untracked): `listing.md`, `phone/01.png` to `08.png` at 1080×1920, `tablet/01.png` to `05.png` at 1600×2400, `wear/01.png` to `03.png` at 1024×1024, and `feature_graphic_1024x500.png`. Play rejects screenshots whose long side is more than twice the short side, so raw 1080×2400 emulator shots will not upload; the composed ones do. Keep the text in step with the App Store listing (Wear OS replaces Apple Watch, Health Connect replaces Apple Health).
6. **Wear OS bundle.** The Wear OS app ships in the same Play listing as a second bundle. Add the Wear OS form factor (Console → Test and release → Advanced settings → Form factors), then upload `app-wear-release.aab` to the Wear OS track. Its version code is `100000 +` the pubspec build number and must also exceed anything uploaded before. Rebuild it first; a bundle older than the latest commits must not be uploaded. Upload the three Wear screenshots (1:1, at least 384 px) under the Wear OS listing.
7. **Tablet screenshots.** The app is portrait-locked, so on a tablet it shows as a centred column. The tablet shots show exactly that. Play may rate large-screen support lower for it; unlocking landscape is a product decision, not a listing one.
8. Build, upload to Production (or a closed/internal track first), review, roll out staged.

The sections below are the first-release reference.

## One-time setup (already done for OmniTrain; kept as reference)

### 1. Back up the upload key — before anything else

`C:\Webapps\omnitrain-upload.jks` and `android/key.properties` are not in git. Copy both to a password manager or an encrypted drive now. If the key is lost, Google can reset it, but only through a support request that takes days.

Google Play App Signing (on by default for new apps) holds the real signing key. The `.jks` is only the *upload* key that proves a bundle came from you.

### 2. Play Console developer account

- Sign up at https://play.google.com/console ($25 one-time). Identity verification (ID document and a payment profile) can take a few days.
- **Personal accounts created after 13 Nov 2023 must run a closed test with at least 12 testers opted in for 14 continuous days before applying for production.** Organization accounts skip this. Start the closed test early; it is the longest step.

### 3. Create the app

Console → Create app. Name `OmniTrain`, default language, App (not game), Free. The application ID is taken from the first bundle you upload and cannot change afterwards.

### 4. App content declarations (Console → Policy → App content)

Fill in every card; Play blocks the release until all are done.

| Card | What to answer |
|---|---|
| Privacy policy | `https://xunder46.github.io/omnitrain_policy/` (the same URL the app opens from Settings) |
| App access | All functionality available without login |
| Ads | No ads |
| Content rating | IARC questionnaire, category *Utility / Reference* or *Health & Fitness*; no violence, no user-generated content shared |
| Target audience | 18+ (avoids the Families policy) |
| Data safety | Declare what the app collects (see below) |
| Health apps | Tick the health-features declaration: fitness tracking, nutrition, Health Connect |
| Health Connect | List each permission and why (see below) |
| Government / financial / news | Not applicable |

**Data safety — answer from what the build really does.** Crash reports go to Sentry in builds that carry `SENTRY_DSN`; workouts, food and measurements stay on the device (Hive) unless you add sync. Match whatever the iOS App Privacy answers said so the two stores agree.

**Health Connect permissions to justify** (the declaration form asks for a reason per permission):

| Permission | Reason to give |
|---|---|
| `WRITE_EXERCISE` | Save finished workouts to Health Connect |
| `READ_EXERCISE`, `WRITE_EXERCISE_ROUTE` | Attach the GPS route of a watch-recorded run |
| `WRITE_TOTAL_CALORIES_BURNED`, `WRITE_DISTANCE`, `WRITE_HEART_RATE` | Save the totals and heart rate a watch measured with the workout |
| `READ_WEIGHT` | Optional body-weight import |
| `READ_ACTIVE_CALORIES_BURNED` | Show calories burned per day on Stats |

All of these are off until the user turns the matching setting on. The privacy-policy link is already wired to Health Connect's rationale screen.

### 5. Exact alarms

The manifest declares `SCHEDULE_EXACT_ALARM` for rest-timer pings. Play asks for a declaration for it, and a rest timer is not an alarm clock or calendar, so a reviewer may refuse it. The app already falls back to inexact scheduling when the permission is missing. Either declare it with the reason *"rest-timer notification at the exact moment rest ends"* or remove the permission and accept pings that can arrive a little late on Android 14+.

### 6. Store listing

Console → Grow → Store presence → Main store listing:

- Short description (80 characters) and full description (4000)
- App icon 512×512 PNG
- Feature graphic 1024×500
- Phone screenshots, at least 2 (use 1080×1920 or similar from a real device or the emulator)
- Wear OS screenshots (required only if you publish the Wear OS bundle)
- Category *Health & Fitness*, contact email, optional website

---

## Every release

### Step 1 — Bump the version in `pubspec.yaml`

```
version: 1.1.0+24
```

The number after `+` is the Play `versionCode`; it must go up on every upload. The Wear OS bundle uses `100000 +` that number automatically, so keep the build number below 100000.

### Step 2 — Build the signed bundle

Phone:

```powershell
flutter build appbundle --release --flavor phone --dart-define=SENTRY_DSN=<your dsn>
```

Output: `build\app\outputs\bundle\phoneRelease\app-phone-release.aab`

Wear OS (only once you want it on the listing):

```powershell
flutter build appbundle --release --flavor wear -t lib/watch/wear_main.dart --dart-define=SENTRY_DSN=<your dsn>
```

Output: `build\app\outputs\bundle\wearRelease\app-wear-release.aab`

Leave `--dart-define=SENTRY_DSN=...` out and the build still works, but crash reports are off. The GitHub **Release build** workflow does the same builds with the secrets and uploads both bundles as artifacts; it needs the `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD` secrets set.

### Step 3 — Upload

- First time: Console → Testing → Closed testing → Create track → Create new release → upload the `.aab`. On the first upload, accept Play App Signing.
- Add release notes, save, review, **Start rollout**. Add your 12+ testers by email list or Google Group and send them the opt-in link.
- Later releases: same screen, or Internal testing for a fast check by yourself.

### Step 4 — Production

After 14 days with 12 opted-in testers: Console → Dashboard → Apply for production, answer the short questionnaire, wait for approval (usually a few days), then create the production release by promoting the tested one. Use a staged rollout (for example 20%) the first time.

### Step 5 — Record the released build

Write the released version and build number in a commit, as for iOS.

---

## Common first-time mistakes

- Uploading a bundle signed with the debug key: Play rejects it. The release build config signs with the upload key automatically when `android/key.properties` exists.
- Reusing a `versionCode`: Play rejects the upload. Bump the build number.
- Forgetting a declaration card: the release page shows "Fix errors" until every App content card is complete.
- Running out of the 14-day closed-test window by restarting it: testers must stay opted in continuously.

---

> **Doc freshness** — Last reconciled against source: 2026-12-05. This doc is derived from source, not hand-maintained. Source of truth: `android/app/build.gradle.kts`, `android/app/src/**/AndroidManifest.xml`, `.github/workflows/release.yml`. If you find a claim here that disagrees with them, they win.
