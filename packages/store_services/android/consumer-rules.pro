# Not Stripe's own class: com.google.android.play:review-ktx (from in_app_review)
# references this annotation, which no Play Services jar here defines. R8 let it
# pass until Stripe Terminal's consumer rules (`-keepattributes *Annotation*`,
# via mek_stripe_terminal) kept class annotations, and then failed the release
# build on the missing class. Store builds only.
-dontwarn com.google.android.gms.common.annotation.NoNullnessRewrite

# The barcode scanner (play-services-code-scanner 16.1.0, BarcodeScannerPlugin;
# docs/barcode-scanning.md). Its AAR ships no consumer rules, and until 5.1.44
# Stripe Terminal's blanket `com.google.android.gms.**` keep hid that. Read
# from its classes.jar, the scanner reaches three things by name, and these pin
# each one here rather than leaning on another library's rules:
#  - the delegate activity its manifest names (it launches
#    com.google.android.gms.mlkit.ACTION_SCAN_BARCODE from there);
#  - the result, a SafeParcelable read back from the `extra_barcode_result`
#    bytes through its CREATOR field;
#  - ML Kit's component registrars, which ML Kit's discovery service
#    instantiates from manifest meta-data names.
# Everything else (the module install check, the "barcode_ui" download, the
# telemetry encoders) is plain calls and Binder IPC, so R8 may rename it.
-keep class com.google.mlkit.vision.codescanner.internal.GmsBarcodeScanningDelegateActivity { <init>(); }
-keepclassmembers class com.google.android.gms.internal.mlkit_code_scanner.** implements android.os.Parcelable {
    public static final android.os.Parcelable$Creator CREATOR;
}
-keep class com.google.mlkit.** implements com.google.firebase.components.ComponentRegistrar { <init>(); }
