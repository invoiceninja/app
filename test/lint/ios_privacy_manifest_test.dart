import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// docs/going-live.md: App Store Connect checks each binary in the app
/// against the privacy manifests in its own bundle, and an upload whose code
/// calls a required-reason API its manifest doesn't declare gets ITMS-91053.
/// The Runner and the HomeWidgets extension both compile
/// `ios/HomeWidgets/TimerActivity.swift`, so both carry a manifest; so do the
/// Apple Watch app and its complications.
void main() {
  /// A required-reason category, and the Swift that reaches it.
  const categories = {
    'NSPrivacyAccessedAPICategoryUserDefaults': r'\bUserDefaults\b',
    'NSPrivacyAccessedAPICategoryFileTimestamp':
        r'\b(creationDate|contentModificationDate|modificationDate|attributesOfItem)',
    'NSPrivacyAccessedAPICategorySystemBootTime':
        r'\b(systemUptime|mach_absolute_time)\b',
    'NSPrivacyAccessedAPICategoryDiskSpace':
        r'\b(volumeAvailableCapacity|systemFreeSize|statfs)\b',
  };

  String code(Iterable<File> files) => [
    for (final f in files)
      for (final line in f.readAsLinesSync())
        if (!line.trimLeft().startsWith('//')) line,
  ].join('\n');

  List<File> swiftIn(String dir) =>
      Directory(dir)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.swift'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  /// The HomeWidgets files the Runner compiles too.
  List<File> sharedWithRunner() {
    final script = File('tools/add_home_widgets_target.rb').readAsStringSync();
    final list = RegExp(
      r'SHARED_WITH_RUNNER = %w\[([^\]]*)\]',
    ).firstMatch(script)!.group(1)!;
    return [
      for (final name in list.trim().split(RegExp(r'\s+')))
        File('ios/HomeWidgets/$name'),
    ];
  }

  void expectDeclared(String label, String swift, String manifestPath) {
    for (final MapEntry(key: category, value: pattern) in categories.entries) {
      if (!RegExp(pattern).hasMatch(swift)) continue;
      final manifest = File(manifestPath);
      expect(
        manifest.existsSync(),
        isTrue,
        reason: '$label calls a $category API but has no $manifestPath',
      );
      expect(
        manifest.readAsStringSync(),
        contains('<string>$category</string>'),
        reason: '$label calls a $category API; declare it in $manifestPath',
      );
    }
  }

  test('the Runner declares every required-reason API its Swift calls', () {
    expectDeclared(
      'Runner',
      code([...swiftIn('ios/Runner'), ...sharedWithRunner()]),
      'ios/Runner/PrivacyInfo.xcprivacy',
    );
  });

  test('the HomeWidgets extension declares every one it calls', () {
    expectDeclared(
      'HomeWidgets',
      code(swiftIn('ios/HomeWidgets')),
      'ios/HomeWidgets/PrivacyInfo.xcprivacy',
    );
  });

  test('the Share Extension declares every one it calls', () {
    expectDeclared(
      'ShareExtension',
      code(swiftIn('ios/ShareExtension')),
      'ios/ShareExtension/PrivacyInfo.xcprivacy',
    );
  });

  // The Apple Watch app and its complications (docs/watch-apps.md): each
  // binary is checked on its own, so each carries its own manifest. Both
  // compile the shared watch files, the core and the ninja.
  List<File> watchShared() => [
    ...swiftIn('ios/WatchShared'),
    ...swiftIn('ios/WatchCore/Sources/WatchCore'),
    File('ios/HomeWidgets/NinjaView.swift'),
    File('ios/HomeWidgets/NinjaCast.swift'),
  ];

  test('the Apple Watch app declares every one it calls', () {
    expectDeclared(
      'InvoiceNinjaWatch',
      code([
        ...swiftIn('ios/InvoiceNinjaWatch'),
        ...swiftIn('ios/InvoiceNinjaWatch/Views'),
        ...watchShared(),
      ]),
      'ios/InvoiceNinjaWatch/PrivacyInfo.xcprivacy',
    );
  });

  test('the Apple Watch complications declare every one they call', () {
    expectDeclared(
      'WatchWidgets',
      code([...swiftIn('ios/WatchWidgets'), ...watchShared()]),
      'ios/WatchWidgets/PrivacyInfo.xcprivacy',
    );
  });

  test('every manifest is copied into its bundle', () {
    final pbx = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    expect(
      RegExp(
        r'PrivacyInfo\.xcprivacy in Resources \*/,',
      ).allMatches(pbx).length,
      4,
      reason:
          'the Runner, HomeWidgets, InvoiceNinjaWatch and WatchWidgets '
          'Resources phases each list one',
    );
  });
}
