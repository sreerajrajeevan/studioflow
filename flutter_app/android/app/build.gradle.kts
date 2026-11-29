import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing. The upload keystore NEVER lives in git. It is read from
// (1) android/key.properties (local builds, git-ignored) or
// (2) environment variables set by CI from repository secrets:
//     STUDIOFLOW_KEYSTORE_PATH, STUDIOFLOW_KEYSTORE_PASSWORD,
//     STUDIOFLOW_KEY_ALIAS, STUDIOFLOW_KEY_PASSWORD.
// Without either, release builds fall back to the debug key so they still
// build — such APKs are for testing only and cannot update a Play install.
val keyProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) FileInputStream(file).use { load(it) }
}

fun signingValue(property: String, env: String): String? =
    (keyProperties.getProperty(property) ?: System.getenv(env))?.takeIf { it.isNotBlank() }

val releaseStoreFile = signingValue("storeFile", "STUDIOFLOW_KEYSTORE_PATH")
val hasReleaseKey = releaseStoreFile != null && file(releaseStoreFile).exists()

android {
    namespace = "com.studioflow.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Neutral, studio-independent identity (the D POISE-era id was
        // com.dpoise.studioflow). Changing this id makes a separate app.
        applicationId = "com.studioflow.app"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                storeFile = file(releaseStoreFile!!)
                storePassword = signingValue("storePassword", "STUDIOFLOW_KEYSTORE_PASSWORD")
                keyAlias = signingValue("keyAlias", "STUDIOFLOW_KEY_ALIAS")
                keyPassword = signingValue("keyPassword", "STUDIOFLOW_KEY_PASSWORD")
            }
        }
    }

    lint {
        // AGP's release-time lint crashes while analysing a plugin's own
        // Java source (image_picker_android ExifDataCopier.java: "bug in
        // lint"). It analyses third-party code we don't ship changes to,
        // so it is skipped for release builds rather than blocking them.
        checkReleaseBuilds = false
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKey) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            // Code shrinking stays off until it has been verified on a
            // device with every plugin (sqlite3, pdf, image_picker, share).
            isMinifyEnabled = false
            isShrinkResources = false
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
