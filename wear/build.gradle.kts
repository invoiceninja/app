import java.io.FileInputStream
import java.util.Properties

// The Wear OS app for the task timer (docs/watch-apps.md § The Wear OS app).
// Same application id and signing key as the phone app: the Data Layer
// connects only those, and Play ships it as the Wear OS form factor of the
// same listing (standalone=false).
plugins {
    id("com.android.application") version "9.1.1"
    id("org.jetbrains.kotlin.android") version "2.4.20"
    id("org.jetbrains.kotlin.plugin.compose") version "2.4.20"
}

// Outputs beside the phone's (build/app), never inside the source tree, so
// prepare_foss.sh's snapshot of this folder stays small.
layout.buildDirectory.set(file("../build/wear"))

// One version for both apps: pubspec.yaml's `version: 5.1.44+47`. The Wear
// bundle's versionCode is the build number plus kWearVersionOffset, so it never
// collides with the phone bundle's (the build number) in the same Play listing.
val pubspecVersion: String =
    file("../pubspec.yaml").readLines()
        .first { it.startsWith("version:") }
        .substringAfter("version:")
        .trim()
val wearVersionOffset = 1_000_000
val appVersionName = pubspecVersion.substringBefore('+')
val appBuildNumber = pubspecVersion.substringAfter('+', "1").trim().toInt()

// The phone's release keystore (android/key.properties, its storeFile relative
// to android/app, as the phone build reads it). Absent: debug signing, which is
// also what lets a debug phone build and a debug watch build pair, since both
// use the machine's debug key.
val keystoreProperties = Properties()
val keystorePropertiesFile = file("../android/key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.invoiceninja.admin.wear"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.invoiceninja.admin"
        // Wear OS 4: Material 3 on the wrist and the M3 tile.
        minSdk = 33
        targetSdk = 36
        versionCode = wearVersionOffset + appBuildNumber
        versionName = appVersionName
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = keystoreProperties["storeFile"]?.let { file("../android/app/$it") }
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.getByName(if (keystorePropertiesFile.exists()) "release" else "debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    testOptions {
        unitTests {
            // Robolectric renders the screens with the app's resources.
            isIncludeAndroidResources = true
            all {
                it.maxHeapSize = "2g"
                // Where the screen renders go (WearScreensTest).
                it.systemProperty("wear.renders", layout.buildDirectory.dir("renders").get().asFile.path)
                it.systemProperty("wear.fixtures", file("../test/fixtures/home_widgets").path)
            }
        }
    }

    sourceSets {
        // The phone's own envelope check (android/app/.../WatchRelayCheck.kt),
        // compiled into this module's tests only: every command the watch
        // builds must be one the phone queues (CommandsContractTest).
        getByName("test").java.srcDir(file("../build/wear/generated/phoneContract"))
    }
}

val copyPhoneContract by tasks.registering(Copy::class) {
    from("../android/app/src/main/kotlin/com/invoiceninja/admin/homewidgets/WatchRelayCheck.kt")
    into(layout.buildDirectory.dir("generated/phoneContract/com/invoiceninja/admin/homewidgets"))
}
tasks.matching { it.name.startsWith("compile") && it.name.contains("UnitTest") }
    .configureEach { dependsOn(copyPhoneContract) }

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2025.12.01")
    implementation(composeBom)
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.wear.compose:compose-material3:1.5.6")
    implementation("androidx.wear.compose:compose-foundation:1.5.6")
    implementation("androidx.wear.compose:compose-navigation:1.5.6")
    implementation("androidx.activity:activity-compose:1.10.1")
    implementation("androidx.core:core-ktx:1.16.0")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.4")
    implementation("androidx.lifecycle:lifecycle-process:2.9.4")

    // Ambient mode, the Ongoing Activity, bridging off, opening the phone.
    implementation("androidx.wear:wear:1.3.0")
    implementation("androidx.wear:wear-ongoing:1.1.0")
    implementation("androidx.wear:wear-phone-interactions:1.1.0")
    implementation("androidx.wear:wear-remote-interactions:1.1.0")

    // The tile and the complications.
    implementation("androidx.wear.tiles:tiles:1.5.0")
    implementation("androidx.wear.protolayout:protolayout:1.3.0")
    implementation("androidx.wear.protolayout:protolayout-expression:1.3.0")
    implementation("androidx.wear.protolayout:protolayout-material3:1.3.0")
    implementation("androidx.wear.watchface:watchface-complications-data-source-ktx:1.2.1")
    implementation("androidx.concurrent:concurrent-futures:1.2.0")

    // The Data Layer: non-free, which is why this whole build is store-only.
    implementation("com.google.android.gms:play-services-wearable:19.0.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-play-services:1.10.2")

    testImplementation("junit:junit:4.13.2")
    // The plain JVM tests' JSON (android.jar's org.json is a stub that throws).
    testImplementation("org.json:json:20240303")
    testImplementation("org.robolectric:robolectric:4.18.1")
    testImplementation("androidx.test:core:1.6.1")
    testImplementation(composeBom)
    testImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
    // The tile layout as text, for TileAndFaceTest.
    testImplementation("androidx.wear.protolayout:protolayout-proto:1.3.0")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.10.2")
}
