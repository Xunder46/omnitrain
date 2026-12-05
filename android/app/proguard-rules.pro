# ProGuard / R8 rules for OmniTrain release builds.
#
# R8 runs automatically because `isMinifyEnabled = true` is set on
# `release` in `android/app/build.gradle.kts`. The mapping file the
# build produces (`app/build/outputs/mapping/release/mapping.txt`)
# is uploaded to Sentry by the Sentry Android Gradle plugin (also
# applied in `build.gradle.kts`) so that JVM stack traces captured
# by `sentry-android` can be symbolicated in the dashboard.
#
# Sentry's AAR ships a `consumer-rules.pro` that supplies the
# `-keep` directives the SDK needs at runtime — no manual keeps are
# required from this app. We only need to suppress a couple of
# R8 warnings that come from reflective access into native code
# paths the app does not use.

# Quiet the "missing class" warnings for native senders/protos that
# are not bundled into the release build. The optional integrations
# (`sentry-android-fragment`, `sentry-android-timber`,
# `sentry-compose-android`) are not on the dependency graph, so R8
# sees their classes as unreachable.
-dontwarn io.sentry.android.fragment.**
-dontwarn io.sentry.android.timber.**
-dontwarn io.sentry.compose.**

# Flutter deferred components (Play Core) — unused, safe to ignore
-dontwarn com.google.android.play.core.**

# Sentry
-dontwarn io.sentry.**
-keep class io.sentry.** { *; }

# flutter_local_notifications uses Gson TypeTokens to deserialize queued
# notification payloads stored in SharedPreferences. R8 strips the generic
# Signature attribute on `com.google.gson.reflect.TypeToken` by default,
# which causes `loadScheduledNotifications()` to throw
# `Missing type parameter.` from `cancel()` / `zonedSchedule()` (see
# flutter_local_notifications #2014). Keep the type token itself, its
# anonymous subclasses, the plugin models, and the generic signature
# metadata so the cancel/schedule hot paths cannot break in release builds.
-keepattributes Signature,*Annotation*,InnerClasses,EnclosingMethod
-keep class com.google.gson.reflect.TypeToken { *; }
-keep class * extends com.google.gson.reflect.TypeToken { *; }
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keep class com.dexterous.flutterlocalnotifications.models.** { *; }
-dontwarn com.google.gson.reflect.TypeToken
# Wear OS Health Services (wear flavor: heart rate, calories, steps, the
# platform workout). Its messages are protobuf-lite classes, and the
# protobuf-lite runtime finds their fields by NAME (`exerciseInfo_` and so on)
# when it reads a message back from the Health Services binder. R8 renamed
# those fields, so in a release build every Health Services call failed with
# "Field exerciseInfo_ for ... not found" (seen on the Wear emulator,
# 2026-12-01); debug builds are not shrunk and never showed it. The library
# ships no consumer rules, so keep the messages' fields here.
-keep class androidx.health.services.client.proto.** { *; }
-keepclassmembers class * extends com.google.protobuf.GeneratedMessageLite { <fields>; }
