# Android code shrinking

Companion to CLAUDE.md § Strict rules. Why Play rated the store APK's DEX optimization "Low", which keep rules caused it, how the release build filters them, how to measure the score before uploading, and what a Stripe Terminal bump has to re-check.

## Stripe Terminal's consumer keep rules reach R8 only through the filtered copy built in `android/app/build.gradle.kts`

**The finding.** Play Console's App bundle explorer rated 5.1.43 (46.aab) "Low": Optimization 13%, Obfuscation 13%, Shrinking 30%, R8 full mode, 35.4 MB of DEX. Play warns that under 25% in any category "may impact your visibility and publishing capabilities", and gave until February 2027.

**What caused it.** Not our rules: `android/app` has no `proguard-rules.pro`, and every plugin's consumer rules are narrow (`jni` keeps its own package; `sentry_flutter` keeps the ~30 classes its JNI bindings name). It was Stripe Terminal 5.8.2, which `mek_stripe_terminal` brings into the store build. Its five AARs (`stripeterminal-core`, `-external`, `-internal-common`, `-appsondevices`, `-taptopay`) each ship consumer rules with blanket keeps of whole third-party libraries, applied to the entire app:

```
-keep class kotlin.** { *; }        -keep class kotlinx.** { *; }
-keep class okio.** { *; }          -keep class okhttp3.** { *; }
-keep class javax.** { *; }         -keep class dagger.** { *; }
-keep class com.squareup.** { *; }  -keep class com.google.gson.** { *; }
-keep class com.google.android.gms.** { ... }   -keep class com.google.android.play.** { ... }
-keep class com.google.crypto.tink.** { ... }   -keep class com.fasterxml.jackson.** { ... }
```

`com.google.android.gms.**` alone kept 5,614 classes un-renamed (all of Play Services, ML Kit's internals included), `kotlin.**` another ~2,700 (kotlin-reflect is on the classpath). R8 cannot override a keep rule from a later file, and `-keep,allowoptimization,allowobfuscation` in the app's own rules only adds a weaker keep beside the strong one.

**How it is filtered.** AGP 9's `optimization { keepRules { ignoreFrom("group:module") } }` on the release build type drops those five artifacts' consumer rules, and a `FilterStripeTerminalRules` task feeds R8 a copy of them (`variant.proguardFiles`, so the task dependency is wired) with exactly the blanket blocks for `kotlin.**`, `kotlinx.**`, `okio.**`, `javax.**`, `dagger.**`, `com.squareup.**`, `com.google.android.gms.**` and `com.google.android.play.**` removed. It then adds `-keep class kotlinx.coroutines.** { *; }` (Stripe Terminal 6.x still keeps coroutines whole) and `-keep class kotlin.Metadata`. Everything else stays verbatim: Stripe's own packages, the payment kernels (Visa, Mastercard, Discover, Amadis, UnionPay, JCB), bbpos, Tink, Jackson, Gson, Wire, OkHttp, the Serializable rules, `-keepattributes` and the ~18,000 lines of class-by-class keeps. The task is gated on `:mek_stripe_terminal` existing, so the F-Droid build (which has no Stripe) is untouched, and it fails the build if a listed module is not resolved (its rules would otherwise reach R8 nowhere) or if no blanket block matched (Stripe changed the format).

**Why the removed blocks are safe.** Tap to Pay's code is DexGuard-protected: of its 1,991 visible classes not one references `kotlin/`, `okhttp3`, `com/google/android/gms` or `com/google/android/play` (a grep of the AAR's `classes.jar`; its native libraries carry no such names either), so everything it uses from those libraries is reached by name from encrypted code. DexGuard lists each such class in the same rules file: 199 `kotlin.*`, 89 `kotlinx.*`, 59 `okhttp3.*`, 10 `okio.*`, the dagger and `javax.inject` annotations, gms `Task` and its listeners, `ApiException` / `Status`, `SafeParcelable`, and Play Integrity's `IntegrityManagerFactory` and friends. Those lines are kept, and all 299 of them were present under their own names in the filtered build. Stripe itself dropped the `kotlin.**`, `okio.**`, `javax.**`, `dagger.**` and `com.squareup.**` blankets in Terminal 6.x. Play Services, ML Kit, Google Sign-In and Credential Manager ran with R8 renaming them before Stripe Terminal landed in 5.1.24, on their own consumer rules, which still apply. Tink and Jackson stay kept whole: neither ships consumer rules here, and both read their own classes by reflection (Tink's protobuf-lite schemas read field names).

**Measured** (arm64 release APK, `-printmapping` / `-printseeds`, class counts from `dexdump`):

| | before | after |
|---|---|---|
| DEX | 35.6 MB | 29.1 MB |
| classes in the DEX | 31,058 | 25,916 |
| classes renamed (Play's "Obfuscation") | 3,929 (12.6%) | 7,415 (28.6%) |
| classes matched by a keep rule | 28,049 | 19,895 |

Play's 13% matched the before figure. What still keeps names is almost all Stripe: its own ~12,500 classes (pre-obfuscated, reached from native code), Tink 1,878, Jackson 1,072, coroutines 878, kotlin-reflect's own rules ~520. Dropping the coroutines keep too would give about 32%; it stays because Stripe 6.x still keeps it.

**Measuring it.** Add a temporary `android/app/proguard-rules.pro` (Flutter's Gradle plugin picks it up) with `-printconfiguration`, `-printseeds`, `-printusage` and `-printmapping` into a scratch folder, build `flutter build apk --release --target-platform android-arm64` (with `org.gradle.workers.max=2` on a busy machine), then count the class lines in `mapping.txt` whose name changed against `class_defs_size` from `dexdump -f` on each `classes*.dex`. The filtered rules land in `build/app/intermediates/stripe_terminal_rules/release/proguard.txt`; `-printconfiguration` shows them in place of the five AARs' sections.

**On a Stripe Terminal or mek bump.** Re-read the new AARs' `proguard.txt`: a new artifact goes into `stripeTerminalModules`, a renamed blanket into the dropped list, and the DexGuard section must still list the classes it reaches in the packages we drop. Then rebuild and smoke-test Tap to Pay and a Bluetooth reader on a phone. If Stripe stops shipping the blankets, delete the filter (`docs/upstream-workarounds.md` entry 34).

**What to smoke-test on a device after a change here:** Tap to Pay (device check, a test-mode collection, cancel), a Bluetooth reader if one is at hand, receipt OCR (ML Kit), the barcode scanner, Google sign-in, a passkey, Sentry (a test event reaches the project, symbolicated with the mapping), the file picker, the home-screen widgets and their Stop command, sharing a file into the app, and the in-app purchase sheet.
