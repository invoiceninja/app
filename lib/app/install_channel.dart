import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:store_services/store_services.dart';

import 'package:admin/app/linux_package.dart';

/// Where this copy of the app was installed from, sent with a sign-up as
/// `signup_channel` so the server can tell a Play install from an F-Droid one
/// (docs/signup-attribution.md). `X-CLIENT-PLATFORM` / `platform` already say
/// which operating system; this says which store.
///
/// The values are frozen once a build ships — the server stores whatever
/// arrives — so never rename one.
abstract final class InstallChannel {
  static const String web = 'web';
  static const String appStore = 'app_store';
  static const String testFlight = 'testflight';
  static const String macAppStore = 'mac_app_store';
  static const String googlePlay = 'google_play';

  /// The F-Droid build. The GitHub Release APKs are the same F-Droid-built,
  /// F-Droid-signed binary (`.github/workflows/appimage.yml`), so the two are
  /// one channel.
  static const String androidFoss = 'android_foss';
  static const String microsoftStore = 'microsoft_store';
  static const String snap = 'snap';
  static const String flatpak = 'flatpak';
  static const String appImage = 'appimage';

  /// A debug or profile build, an unknown platform, or a lookup that failed.
  static const String unknown = 'unknown';
}

/// The pure half of [resolveInstallChannel], with every input explicit.
///
/// - Web is always [InstallChannel.web].
/// - A debug or profile build is [InstallChannel.unknown]: on an iPhone even
///   `flutter run` installs a sandbox receipt, which would read as TestFlight.
/// - iOS reads the receipt's kind ([iosInstallerStore], `package_info_plus`'s
///   `installerStore`): `com.apple.testflight` is TestFlight (App Review's
///   installs too), the simulator is unknown, and anything else is the App
///   Store — iOS ships nowhere else, and `com.apple` is only the plugin's
///   "not a sandbox" fallback.
/// - macOS is always the Mac App Store build (`store_build.dart`,
///   docs/setup.md); the plugin cannot tell Mac TestFlight apart.
/// - Android is decided by the build, never by the installer: reading the
///   installer is unreliable (Aurora, backups, Smart Switch) and is not
///   something an F-Droid app should do.
/// - Windows ships only through the Microsoft Store.
/// - Linux: Flatpak, Snap or AppImage, else unknown (a source build).
String installChannelFor({
  required bool isWeb,
  required bool isRelease,
  required TargetPlatform platform,
  required bool isStoreBuild,
  String? iosInstallerStore,
  LinuxPackage linuxPackage = LinuxPackage.none,
  bool isAppImage = false,
}) {
  if (isWeb) return InstallChannel.web;
  if (!isRelease) return InstallChannel.unknown;
  return switch (platform) {
    TargetPlatform.iOS => switch (iosInstallerStore) {
      'com.apple.testflight' => InstallChannel.testFlight,
      'com.apple.simulator' => InstallChannel.unknown,
      _ => InstallChannel.appStore,
    },
    TargetPlatform.macOS => InstallChannel.macAppStore,
    TargetPlatform.android =>
      isStoreBuild ? InstallChannel.googlePlay : InstallChannel.androidFoss,
    TargetPlatform.windows => InstallChannel.microsoftStore,
    TargetPlatform.linux => switch (linuxPackage) {
      LinuxPackage.flatpak => InstallChannel.flatpak,
      LinuxPackage.snap => InstallChannel.snap,
      LinuxPackage.none =>
        isAppImage ? InstallChannel.appImage : InstallChannel.unknown,
    },
    TargetPlatform.fuchsia => InstallChannel.unknown,
  };
}

Future<String>? _resolved;

/// This copy's [InstallChannel], looked up once and remembered.
///
/// Never on the launch path: `AuthService` asks only inside a sign-up, after
/// any sign-in window has opened. Bounded and caught, so a slow or failing
/// lookup reads as [InstallChannel.unknown] and never fails a sign-up. The
/// only platform call is `installerStore` on a release iOS build; web never
/// touches `PackageInfo` (it would fetch `version.json`).
Future<String> resolveInstallChannel() => _resolved ??= _resolve();

Future<String> _resolve() async {
  try {
    String? iosInstallerStore;
    final isIosRelease =
        !kIsWeb && kReleaseMode && defaultTargetPlatform == TargetPlatform.iOS;
    if (isIosRelease) {
      final info = await PackageInfo.fromPlatform().timeout(
        const Duration(milliseconds: 500),
      );
      iosInstallerStore = info.installerStore;
    }
    final isLinux = !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;
    return installChannelFor(
      isWeb: kIsWeb,
      isRelease: kReleaseMode,
      platform: defaultTargetPlatform,
      isStoreBuild: StoreReview.isStoreBuild,
      iosInstallerStore: iosInstallerStore,
      linuxPackage: isLinux ? detectLinuxPackage() : LinuxPackage.none,
      isAppImage: isLinux && runsFromAppImage(),
    );
  } catch (_) {
    return InstallChannel.unknown;
  }
}
