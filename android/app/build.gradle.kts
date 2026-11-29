import java.util.Properties

plugins {
    id("org.jetbrains.kotlin.plugin.compose") version "2.4.0"
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The versionCode is derived deterministically from the SemVer `versionName`
// (e.g. "0.4.0" → 400, "1.2.43" → 10243) with the formula
// `major*10000 + minor*100 + patch`, so `pubspec.yaml` stays the single source
// of truth and every build of a given tag gets the identical versionCode that
// update_manifest.json and the release automation expect.
val pubspecVersionName = flutter.versionName ?: "0.0.0"
// Only the numeric core contributes to versionCode. Parsing the raw name with
// `toIntOrNull() ?: 0` silently turned a prerelease such as `1.1.2-beta.1`
// into code 10100, so an installed beta looked older than the manifest's
// 10101 and the OTA updater kept offering it. Fail loudly instead: a bad name
// must be caught at build time, never shipped as a wrong identity.
val versionCore = pubspecVersionName.substringBefore('+').substringBefore('-')
val versionParts = versionCore.split('.')
require(
    versionParts.size == 3 &&
        versionParts.all { it.isNotEmpty() && it.toIntOrNull() != null },
) {
    "Invalid Flutter version '$pubspecVersionName': expected major.minor.patch[-prerelease]."
}
val derivedVersionCode =
    versionParts[0].toInt() * 10000 +
    versionParts[1].toInt() * 100 +
    versionParts[2].toInt()
// `+<build number>` in pubspec is the figure the updater reads, so a mismatch
// would make every release look like a downgrade even though Gradle had its own
// perfectly consistent code. Reject it here rather than letting the two drift.
check(flutter.versionCode == derivedVersionCode) {
    "Flutter versionCode ${flutter.versionCode} disagrees with versionName " +
        "$pubspecVersionName (expected $derivedVersionCode)."
}

android {
    namespace = "com.freesoftware.mawaqit"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // The published application id. It stems from a domain the project
        // actually controls, which is why this is `com.freesoftware.mawaqit`
        // rather than a doubled-up `com.mawaqit.mawaqit` — that shape resolves
        // to the non-existent domain `mawaqit.mawaqit.com`.
        applicationId = "com.freesoftware.mawaqit"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Derived from SemVer (major*10000 + minor*100 + patch) so the code
        // matches the OTA manifest exactly. When building split APKs, 1000 *
        // ABI_VERSION is added automatically by Flutter; you can force the
        // single derived value with `-P force-version-code-ignoring-abi=true`.
        versionCode = derivedVersionCode
        versionName = pubspecVersionName
    }

    signingConfigs {
        create("release") {
            val props = Properties()
            val propsFile = rootProject.file("key.properties")
            if (propsFile.exists()) {
                propsFile.inputStream().use { props.load(it) }
            }
            if (props["storeFile"] != null) {
                storeFile = file(props["storeFile"] as String)
                storePassword = props["storePassword"] as String
                keyAlias = props["keyAlias"] as String
                keyPassword = props["keyPassword"] as String
            } else {
                // Local dev fallback: reuse the debug signature.
                storeFile = file("${System.getProperty("user.home")}/.android/debug.keystore")
                storePassword = "android"
                keyAlias = "androiddebugkey"
                keyPassword = "android"
            }
        }
    }

    buildTypes {
        release {
            // Signed with the stable release keystore provisioned by ./build.sh
            // (android/key.properties, written from the MAWAQIT_* secrets or
            // reused locally). Falls back to the debug key when no keystore is
            // present so `flutter run --release` still works on a fresh clone.
            signingConfig = signingConfigs.getByName("release")
            // R8 + resource shrinking keep the APK lean: unused Dart/Java code
            // and unreferenced resources are stripped. Entry points are pinned
            // in proguard-rules.pro.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
    buildFeatures {
        compose = true
    }

    androidResources {
        // AndroidX, Material and the Compose libraries each ship their own
        // translations for ~80 locales, and aapt2 bundles every one of them into
        // the APK. This app only ever renders Arabic or English, so the rest are
        // dead weight the platform will never pick — it resolves against the
        // device locale at runtime, and a locale with no entry simply falls back
        // to the default. `fr` is kept because the app ships a French locale.
        //
        // This is a whitelist: adding a language to `lib/l10n/` means adding it
        // here too, or it will be missing from the native chrome (date and time
        // pickers, permission dialogs) even though the Flutter side has it.
        localeFilters += listOf("en", "ar", "fr")
    }

    packaging {
        resources {
            // The licence texts Flutter's own engine library ships. Harmless,
            // but they are dead weight in every APK, and some stores flag an
            // APK that redistributes someone else's licence file verbatim.
            excludes += "/META-INF/{AL2.0,LGPL2.1}"
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.glance:glance-appwidget:1.2.0")
    // The workmanager plugin keeps work-runtime to itself, so BootReceiver
    // cannot enqueue the post-reboot re-arm without declaring it here. Pinned to
    // the version the plugin resolves, so Gradle picks a single artifact.
    implementation("androidx.work:work-runtime:2.10.2")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
