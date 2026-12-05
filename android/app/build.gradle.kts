import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    // NOTE: `io.sentry.android.gradle` is NOT applied here, and is NOT
    // injected by `sentry_dart_plugin` — that package is a standalone
    // Dart CLI with no Gradle integration whatsoever. An earlier comment
    // in this file claimed otherwise, which hid the gap.
    //
    // Consequence: the R8 `mapping.txt` this build produces is never
    // uploaded, so JVM stack traces arrive in Sentry obfuscated. Dart
    // stack traces — the large majority of Flutter crashes — are
    // unaffected, and native/dSYM symbols DO upload via the
    // `dart run sentry_dart_plugin` step in the release workflow.
    //
    // To close the gap, apply the plugin here and configure it:
    //     id("io.sentry.android.gradle") version "<latest>"
    // Left unapplied deliberately for now: it changes the Android build
    // graph and must be validated on a machine with the Android SDK
    // before it goes anywhere near a release.
}

// The wrist bundle's version code is this plus the pubspec build number (see
// the `wear` flavor). Keep the pubspec build number below it.
val WEAR_VERSION_CODE_OFFSET = 100000

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "dev.sasha.omnitrain"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String
            keyPassword = keystoreProperties["keyPassword"] as String
            storeFile = file(keystoreProperties["storeFile"] as String)
            storePassword = keystoreProperties["storePassword"] as String
        }
    }

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "dev.sasha.omnitrain"
        minSdk = 26
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Two devices, one project (plan 280). `phone` is the app as it has always
    // shipped; `wear` is the wrist app, which runs `lib/watch/wear_main.dart`
    // instead of `lib/main.dart` and adds the watch feature in its own manifest.
    //
    // They share the application id on purpose: one Play listing is meant to
    // carry both, and the `android.hardware.type.watch` feature in the wear
    // flavor is what makes Play offer that APK to a watch. Distributing the
    // wrist APK through Play is a follow-up — today it is built and installed
    // directly (`flutter build apk --flavor wear -t lib/watch/wear_main.dart`).
    flavorDimensions += "device"

    productFlavors {
        create("phone") {
            dimension = "device"
        }
        create("wear") {
            dimension = "device"
            // Wear OS 3 and later.
            minSdk = 30
            // Play needs a distinct version code for every bundle uploaded to
            // one listing, across all tracks; the phone and wrist bundles share
            // the application id, so the wrist's code is the pubspec build
            // number plus a fixed offset. The phone keeps the build number.
            versionCode = WEAR_VERSION_CODE_OFFSET + flutter.versionCode
        }
    }

    buildTypes {
        release {
            // ProGuard is required so the Sentry Android plugin can
            // upload the resulting `mapping.txt` to Sentry for
            // symbolication of JVM stack traces. The contract is
            // enforced by `scripts/pre_release_check.sh` — a release
            // without mapping upload fails the pre-release gate.
            isMinifyEnabled = true
            isShrinkResources = true
            signingConfig = signingConfigs.getByName("release")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // The wrist's heart rate (plan 298): the phone flavor does not carry it.
    "wearImplementation"("androidx.health:health-services-client:1.0.0")
    // Its futures are Guava's `ListenableFuture`, which the client library does not export.
    "wearImplementation"("com.google.guava:guava:33.0.0-android")
    // The wrist's distance (plan 299): fused location.
    "wearImplementation"("com.google.android.gms:play-services-location:21.3.0")
    // The watch-face chip of a running workout (plan 309): the Ongoing Activity
    // builder takes a NotificationCompat builder.
    "wearImplementation"("androidx.wear:wear-ongoing:1.0.0")
    "wearImplementation"("androidx.core:core:1.13.1")
    // The always-on (ambient) display of the rest screen (plan 336b): the lifecycle observer.
    "wearImplementation"("androidx.wear:wear:1.3.0")
}