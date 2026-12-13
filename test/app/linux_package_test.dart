import 'package:admin/app/linux_package.dart';
import 'package:admin/app/linux_package_io.dart' as io;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('detectLinuxPackage', () {
    LinuxPackage detect(Map<String, String> env, {bool flatpakInfo = false}) =>
        io.detectLinuxPackage(
          environment: env,
          fileExists: (path) => flatpakInfo && path == '/.flatpak-info',
        );

    test('FLATPAK_ID or /.flatpak-info is a Flatpak', () {
      expect(
        detect({'FLATPAK_ID': 'com.invoiceninja.InvoiceNinja'}),
        LinuxPackage.flatpak,
      );
      expect(detect({}, flatpakInfo: true), LinuxPackage.flatpak);
    });

    test('SNAP is a Snap', () {
      expect(detect({'SNAP': '/snap/invoiceninja/42'}), LinuxPackage.snap);
    });

    test('neither (an AppImage, a dev run) is no package', () {
      expect(detect({'APPIMAGE': '/tmp/x.AppImage'}), LinuxPackage.none);
      expect(detect({'FLATPAK_ID': '', 'SNAP': ''}), LinuxPackage.none);
    });

    test('a probe that throws reads as no package', () {
      expect(
        io.detectLinuxPackage(
          environment: const {},
          fileExists: (_) => throw const FileSystemExceptionStub(),
        ),
        LinuxPackage.none,
      );
    });
  });
}

class FileSystemExceptionStub implements Exception {
  const FileSystemExceptionStub();
}
