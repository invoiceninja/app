import java.util.Properties
import java.io.FileInputStream
import com.android.build.gradle.internal.api.ApkVariantOutputImpl
import org.gradle.api.artifacts.component.ModuleComponentIdentifier
import org.gradle.api.attributes.Attribute
import javax.inject.Inject

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}
// Real keystore when key.properties is present (local/release machines); fall
// back to debug signing so CI and keystore-less contributors can still run the
// release compile gate. Chosen here, not inline, so the release type's
// `signingConfig` stays the one space-free line F-Droid's build strips — its
// APK must come out unsigned, not debug-signed (docs/fdroid.md § F-Droid's
// signing stripper must leave an unsigned build).
val releaseSigningConfig = if (keystorePropertiesFile.exists()) "release" else "debug"

// Stripe Terminal (mek_stripe_terminal, store builds only) ships consumer
// ProGuard rules that keep whole third-party libraries — `-keep class
// kotlin.** { *; }`, `kotlinx.**`, `okio.**`, `javax.**`, `dagger.**`,
// `com.squareup.**`, `com.google.android.gms.**`, `com.google.android.play.**`
// — unoptimized and unobfuscated in every app that links it. That is what held
// Play's DEX optimization score at 13% (docs/android-code-shrinking.md). R8
// cannot override a keep rule, so the release build ignores these AARs' rules
// and feeds R8 a copy with just those blanket blocks removed. What Stripe's
// encrypted Tap to Pay code reaches in those libraries by name is still kept:
// its rules list each such class on its own (Play Integrity, gms Tasks,
// coroutines, OkHttp…), and those lines stay. Every rule about Stripe's own
// code, the payment kernels, Tink, Jackson, Gson, Wire and OkHttp stays
// verbatim. A module added to this list must be on the classpath, or the
// filter task fails the build.
val stripeTerminalModules = listOf(
    "com.stripe:stripeterminal-core",
    "com.stripe:stripeterminal-external",
    "com.stripe:stripeterminal-internal-common",
    "com.stripe:stripeterminal-appsondevices",
    "com.stripe:stripeterminal-taptopay",
)
// The FOSS build deletes store_services' Android half, so mek_stripe_terminal
// is never a Gradle project there (docs/fdroid.md).
val hasStripeTerminal = rootProject.findProject(":mek_stripe_terminal") != null

android {
    namespace = "com.invoiceninja.admin"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // flutter_local_notifications (the time-tracking reminders) needs
        // core library desugaring, whatever the minSdk.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.invoiceninja.admin"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // Stripe Terminal needs API 26 (docs/in-person-payments.md); never
        // below Flutter's own floor.
        minSdk = maxOf(flutter.minSdkVersion, 26)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = keystoreProperties["storeFile"]?.let { file(it) }
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(releaseSigningConfig)
            // Stripe Terminal's consumer rules are replaced by a filtered copy
            // (filterStripeTerminalRules below). Store builds only: the F-Droid
            // graph has no Stripe, and its build stays exactly as it was.
            if (hasStripeTerminal) {
                optimization {
                    keepRules {
                        ignoreFrom(*stripeTerminalModules.toTypedArray())
                    }
                }
            }
        }
    }

    // The dependency-metadata block AGP writes into a signed APK is encrypted
    // to Google, so F-Droid flags it. Play reads the bundle's copy, which stays.
    dependenciesInfo {
        includeInApk = false
    }

    // Robolectric's widget, notification and receiver tests read the app's
    // own layouts and strings (docs/native-tests.md).
    testOptions {
        unitTests.isIncludeAndroidResources = true
    }
}

// F-Droid's split-APK versionCode: build * 10 + ABI digit, overriding Flutter's
// <digit> * 1000 + build so a new release outranks every ABI of an old one
// (docs/fdroid.md § The F-Droid recipe). Runs after Flutter's own override,
// which the plugin registers when it is applied above. The build number is
// read from `flutter.versionCode` (pubspec's +N): since Flutter 3.50
// `variant.versionCode` already carries Flutter's ABI offset (2029 for build
// 29 on arm64), which made 20292 where F-Droid expects 292.
val abiCodes = mapOf("armeabi-v7a" to 1, "arm64-v8a" to 2, "x86_64" to 3)
android.applicationVariants.configureEach {
    val variant = this
    variant.outputs.forEach { output ->
        val abiVersionCode = abiCodes[output.filters.find { it.filterType == "ABI" }?.identifier]
        if (abiVersionCode != null) {
            (output as ApkVariantOutputImpl).versionCodeOverride = flutter.versionCode * 10 + abiVersionCode
        }
    }
}

/**
 * Writes Stripe Terminal's consumer rules, minus the blocks that keep whole
 * third-party libraries, for R8 to read in their place (see
 * [stripeTerminalModules]). Reads the `proguard.txt` of every resolved
 * `com.stripe:stripeterminal-*` AAR, so a version bump needs no edit here.
 */
abstract class FilterStripeTerminalRules : DefaultTask() {
    @get:InputFiles
    @get:PathSensitive(PathSensitivity.NAME_ONLY)
    abstract val aars: ConfigurableFileCollection

    /** `group:module` of every artifact whose rules the release build ignores. */
    @get:Input
    abstract val modules: ListProperty<String>

    @get:Input
    abstract val droppedPackages: ListProperty<String>

    @get:OutputFile
    abstract val output: RegularFileProperty

    @get:Inject
    abstract val archives: ArchiveOperations

    @TaskAction
    fun filter() {
        val dropped = droppedPackages.get().toSet()
        // Braces spelled as escapes: fdroid_recipe_test counts this file's
        // literal braces to prove F-Droid's stripped copy still balances.
        val openBrace = '{'
        val closeBrace = '}'
        val blockStart = Regex("""^-keep\s+class\s+(\S+)\s*(.*)$""")
        val out = StringBuilder()
        var removed = 0
        val files = aars.files.sortedBy { it.name }
        // Every ignored artifact must be read here, or its rules would reach R8
        // nowhere at all and Tap to Pay would break with no build error.
        for (module in modules.get()) {
            val name = module.substringAfter(':')
            check(files.count { it.name.startsWith("$name-") && it.name.endsWith(".aar") } == 1) {
                "$module is ignored by keepRules but its AAR was not resolved; " +
                    "update stripeTerminalModules (docs/android-code-shrinking.md)."
            }
        }
        for (aar in files) {
            val rules = archives.zipTree(aar).matching { include("proguard.txt") }.files.singleOrNull()
            checkNotNull(rules) { "${aar.name} has no proguard.txt" }
            out.append("# ---- ${aar.name}, filtered (android/app/build.gradle.kts) ----\n")
            var skipping = false
            for (line in rules.readLines()) {
                if (skipping) {
                    if (line.contains(closeBrace)) skipping = false
                    continue
                }
                val match = blockStart.find(line.trim())
                val body = match?.groupValues?.get(2).orEmpty()
                if (match != null && match.groupValues[1] in dropped && body.startsWith(openBrace)) {
                    removed++
                    skipping = !body.contains(closeBrace)
                    continue
                }
                out.append(line).append('\n')
            }
        }
        check(removed > 0) {
            "No blanket keep found in Stripe Terminal's rules; their format changed. " +
                "Re-check docs/android-code-shrinking.md before shipping."
        }
        // Stripe Terminal 6.x still keeps coroutines whole; so do we. And the
        // annotation Kotlin reflection reads.
        out.append("-keep class kotlinx.coroutines.** { *; }\n")
        out.append("-keep class kotlin.Metadata { *; }\n")
        output.get().asFile.writeText(out.toString())
    }
}

if (hasStripeTerminal) {
    androidComponents {
        onVariants(selector().withBuildType("release")) { variant ->
            val name = variant.name.replaceFirstChar { it.uppercase() }
            val filter = tasks.register<FilterStripeTerminalRules>("filter${name}StripeTerminalRules") {
                aars.from(
                    variant.runtimeConfiguration.incoming
                        .artifactView {
                            attributes {
                                attribute(Attribute.of("artifactType", String::class.java), "aar")
                            }
                            componentFilter { id ->
                                id is ModuleComponentIdentifier &&
                                    "${id.group}:${id.module}" in stripeTerminalModules
                            }
                        }.files,
                )
                modules.set(stripeTerminalModules)
                droppedPackages.set(
                    listOf(
                        "kotlin.**",
                        "kotlinx.**",
                        "okio.**",
                        "javax.**",
                        "dagger.**",
                        "com.squareup.**",
                        "com.google.android.gms.**",
                        "com.google.android.play.**",
                    ),
                )
                output.set(layout.buildDirectory.file("intermediates/stripe_terminal_rules/${variant.name}/proguard.txt"))
            }
            variant.proguardFiles.add(filter.flatMap { it.output })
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // JVM unit tests only (`./gradlew :app:testDebugUnitTest`) — never on the
    // app's runtime classpath, so the F-Droid build ships nothing new. org.json
    // because android.jar's copy is a stub that throws on the JVM.
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
    // The widgets drawn from their RemoteViews, the timer notification posted
    // on each Android it styles differently, and the receivers' intents, on
    // the JVM (docs/native-tests.md). Test-only, like the two above.
    testImplementation("org.robolectric:robolectric:4.18.1")
    testImplementation("androidx.test:core:1.7.0")
}
