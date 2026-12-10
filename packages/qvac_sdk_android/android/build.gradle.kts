// qvac_sdk_android, the Android side of qvac_sdk: runs the QVAC worker in the app on Bare Kit and
// pipes its IPC bytes to Dart. The worker, its add-ons and Bare Kit come from
// Tether's own Android archive (io.tether:qvac-sdk-android*), which is not on
// Maven Central: `dart run qvac:install_android_runtime <profile>` puts it in
// ~/.qvac_sdk/android/<version> once per machine.
//
// An app picks the profile in its android/gradle.properties:
//   qvacAndroidProfile=llm   (default) aio, assistant, llm, speech, vision, media or robotics
//   qvacAndroidMaven=/path   (optional) another folder holding the extracted archive

group = "io.github.liberalite.qvac_sdk"
version = "0.1.0"

buildscript {
    val kotlinVersion = "2.4.0"
    repositories {
        google()
        mavenCentral()
    }

    dependencies {
        classpath("com.android.tools.build:gradle:9.1.0")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:$kotlinVersion")
    }
}

// Keep equal to supportedSdkVersion in packages/qvac/lib/src/io/runtime.dart
// (a test in packages/qvac_sdk_android checks it).
val qvacSdkVersion = "0.26.0"

val qvacProfile = (findProperty("qvacAndroidProfile") as String?)?.trim()?.ifEmpty { null } ?: "llm"
val qvacArtifact = when (qvacProfile) {
    "aio" -> "qvac-sdk-android"
    "assistant", "llm", "speech", "vision", "media", "robotics" -> "qvac-sdk-android-$qvacProfile"
    else -> throw GradleException(
        "qvacAndroidProfile=$qvacProfile: expected aio, assistant, llm, speech, vision, media or robotics",
    )
}
val qvacMaven: File = file(
    (findProperty("qvacAndroidMaven") as String?)
        ?: System.getenv("QVAC_ANDROID_MAVEN")
        ?: "${System.getProperty("user.home")}/.qvac_sdk/android/$qvacSdkVersion",
)
if (!qvacMaven.resolve("io/tether/$qvacArtifact/$qvacSdkVersion/$qvacArtifact-$qvacSdkVersion.aar").isFile) {
    throw GradleException(
        "QVAC's Android runtime ($qvacArtifact $qvacSdkVersion) is not in $qvacMaven.\n" +
            "Install it once with: dart run qvac:install_android_runtime $qvacProfile",
    )
}

rootProject.allprojects {
    repositories {
        maven {
            url = uri(qvacMaven)
            content { includeGroup("io.tether") }
        }
        // Holepunch's Bare Kit and bare-stow host libraries are published on JitPack only.
        exclusiveContent {
            forRepository { maven { url = uri("https://jitpack.io") } }
            filter { includeGroupByRegex("com\\.github\\.holepunchto\\..*") }
        }
    }
}

plugins {
    id("com.android.library")
}

android {
    namespace = "io.github.liberalite.qvac_sdk"

    // Bare Kit needs compileSdk 36 or newer.
    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            java.srcDirs("src/main/kotlin")
        }
    }

    defaultConfig {
        // Flutter's minimum. The QVAC archive asks for 29; the manifest overrides
        // that, and the plugin refuses to start a worker below API 29.
        minSdk = 24
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("io.tether:$qvacArtifact:$qvacSdkVersion")
    // The archive asks for `v0.2.+` of both; these are the newest tags published
    // before QVAC 0.26.0 was released (2026-12-05), held exactly.
    implementation("com.github.holepunchto.bare-kit-kotlin:bare-kit-kotlin") { version { strictly("v0.2.10") } }
    implementation("com.github.holepunchto.bare-stow-host-kotlin:bare-stow-host-kotlin") { version { strictly("v0.2.3") } }
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
}
