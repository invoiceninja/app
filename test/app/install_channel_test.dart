import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/install_channel.dart';
import 'package:admin/app/linux_package.dart';

/// Pins the install channel a sign-up reports as `signup_channel`
/// (docs/signup-attribution.md). The values are stored by the server as
/// sent, so they are frozen once a build ships.
void main() {
  String release(
    TargetPlatform platform, {
    bool isStoreBuild = true,
    String? iosInstallerStore,
    LinuxPackage linuxPackage = LinuxPackage.none,
    bool isAppImage = false,
  }) => installChannelFor(
    isWeb: false,
    isRelease: true,
    platform: platform,
    isStoreBuild: isStoreBuild,
    iosInstallerStore: iosInstallerStore,
    linuxPackage: linuxPackage,
    isAppImage: isAppImage,
  );

  test('the values are the frozen wire strings', () {
    expect(InstallChannel.web, 'web');
    expect(InstallChannel.appStore, 'app_store');
    expect(InstallChannel.testFlight, 'testflight');
    expect(InstallChannel.macAppStore, 'mac_app_store');
    expect(InstallChannel.googlePlay, 'google_play');
    expect(InstallChannel.androidFoss, 'android_foss');
    expect(InstallChannel.microsoftStore, 'microsoft_store');
    expect(InstallChannel.snap, 'snap');
    expect(InstallChannel.flatpak, 'flatpak');
    expect(InstallChannel.appImage, 'appimage');
    expect(InstallChannel.unknown, 'unknown');
  });

  test('web is web, whatever else is true', () {
    expect(
      installChannelFor(
        isWeb: true,
        isRelease: false,
        platform: TargetPlatform.iOS,
        isStoreBuild: true,
      ),
      InstallChannel.web,
    );
  });

  test('a debug or profile build is unknown (a dev iPhone reads as '
      'TestFlight)', () {
    for (final platform in TargetPlatform.values) {
      expect(
        installChannelFor(
          isWeb: false,
          isRelease: false,
          platform: platform,
          isStoreBuild: true,
          iosInstallerStore: 'com.apple.testflight',
        ),
        InstallChannel.unknown,
        reason: '$platform',
      );
    }
  });

  group('iOS reads the receipt kind', () {
    test('TestFlight', () {
      expect(
        release(TargetPlatform.iOS, iosInstallerStore: 'com.apple.testflight'),
        InstallChannel.testFlight,
      );
    });
    test('the App Store (the plugin\'s com.apple fallback, or none)', () {
      expect(
        release(TargetPlatform.iOS, iosInstallerStore: 'com.apple'),
        InstallChannel.appStore,
      );
      expect(release(TargetPlatform.iOS), InstallChannel.appStore);
    });
    test('the simulator', () {
      expect(
        release(TargetPlatform.iOS, iosInstallerStore: 'com.apple.simulator'),
        InstallChannel.unknown,
      );
    });
  });

  test('macOS is always the Mac App Store build', () {
    expect(release(TargetPlatform.macOS), InstallChannel.macAppStore);
  });

  test('Android follows the build, never the installer', () {
    expect(release(TargetPlatform.android), InstallChannel.googlePlay);
    expect(
      release(TargetPlatform.android, isStoreBuild: false),
      InstallChannel.androidFoss,
    );
  });

  test('Windows ships only through the Microsoft Store', () {
    expect(release(TargetPlatform.windows), InstallChannel.microsoftStore);
  });

  group('Linux', () {
    test('Flatpak and Snap', () {
      expect(
        release(TargetPlatform.linux, linuxPackage: LinuxPackage.flatpak),
        InstallChannel.flatpak,
      );
      expect(
        release(TargetPlatform.linux, linuxPackage: LinuxPackage.snap),
        InstallChannel.snap,
      );
    });
    test('an AppImage, else unknown (a source build)', () {
      expect(
        release(TargetPlatform.linux, isAppImage: true),
        InstallChannel.appImage,
      );
      expect(release(TargetPlatform.linux), InstallChannel.unknown);
    });
  });

  test('the live lookup never throws and is remembered', () async {
    final first = resolveInstallChannel();
    expect(identical(first, resolveInstallChannel()), isTrue);
    // A `flutter test` run is a debug build.
    expect(await first, InstallChannel.unknown);
  });

  test('runsFromAppImage reads APPIMAGE', () {
    expect(
      runsFromAppImage(environment: {'APPIMAGE': '/a/b.AppImage'}),
      isTrue,
    );
    expect(runsFromAppImage(environment: {'APPIMAGE': ''}), isFalse);
    expect(runsFromAppImage(environment: const {}), isFalse);
  });
}
