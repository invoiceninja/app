// The Wear OS app (docs/watch-apps.md § The Wear OS app): its own Gradle
// build, never included by android/settings.gradle.kts, so the phone's APK and
// AAB and the F-Droid build are exactly what they were. It talks to the phone
// through Play services' Wearable Data Layer, which is non-free:
// tools/prepare_foss.sh deletes this folder before F-Droid's scan.
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "invoice-ninja-wear"
