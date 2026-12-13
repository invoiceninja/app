import 'dart:convert';
import 'dart:io';

import 'package:admin/domain/home_widgets/watch_state.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Apple Watch app (docs/watch-apps.md § Apple Watch app): what keeps it
/// embedded, signable and inside the contract, read from the files themselves
/// — none of it fails a build until an archive or a device does.
void main() {
  String read(String path) => File(path).readAsStringSync();
  final pbx = read('ios/Runner.xcodeproj/project.pbxproj');

  List<File> swiftUnder(String dir) =>
      Directory(dir)
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.swift'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  /// Every Swift file the watch app or its complications compile.
  List<File> watchSwift() => [
    ...swiftUnder('ios/InvoiceNinjaWatch'),
    ...swiftUnder('ios/WatchShared'),
    ...swiftUnder('ios/WatchWidgets'),
    ...swiftUnder('ios/WatchCore/Sources'),
  ];

  String plistString(String plist, String key) =>
      RegExp(
        '<key>$key</key>\\s*<string>([^<]*)</string>',
      ).firstMatch(plist)?.group(1) ??
      '';

  test('the Runner embeds the watch app in Watch/, ahead of Thin Binary', () {
    final runnerPhases = RegExp(
      r'97C146ED1CF9000F007C117D /\* Runner \*/ = \{.*?buildPhases = \((.*?)\);',
      dotAll: true,
    ).firstMatch(pbx)?.group(1);
    expect(runnerPhases, isNotNull);
    final embed = runnerPhases!.indexOf('Embed Watch Content');
    expect(embed, greaterThanOrEqualTo(0));
    expect(embed, lessThan(runnerPhases.indexOf('Thin Binary')));
    final phase = RegExp(
      r'/\* Embed Watch Content \*/ = \{(.*?)\};',
      dotAll: true,
    ).firstMatch(pbx)?.group(1);
    expect(phase, contains(r'dstPath = "$(CONTENTS_FOLDER_PATH)/Watch";'));
    expect(phase, contains('dstSubfolderSpec = 16;'));
    expect(phase, contains('InvoiceNinjaWatch.app'));
  });

  test('the watch app names the iPhone app as its companion', () {
    // Also how `flutter build ios` finds it (containsWatchCompanion reads
    // ios/<target>/Info.plist) and leaves -sdk off.
    final plist = read('ios/InvoiceNinjaWatch/Info.plist');
    expect(
      plistString(plist, 'WKCompanionAppBundleIdentifier'),
      'com.invoiceninja.admin',
    );
    expect(plist, contains('<key>WKApplication</key>'));
    expect(
      plist,
      isNot(contains('<key>WKRunsIndependentlyOfCompanionApp</key>')),
    );
    expect(
      pbx,
      contains(
        'PRODUCT_BUNDLE_IDENTIFIER = com.invoiceninja.admin.watchkitapp;',
      ),
    );
    expect(
      pbx,
      contains(
        'PRODUCT_BUNDLE_IDENTIFIER = com.invoiceninja.admin.watchkitapp.WatchWidgets;',
      ),
    );
  });

  test('every signed watch target has its App Store profile', () {
    final export = read('ios/ExportOptions.plist');
    final pins = read('tools/ci_ios_target_profiles.rb');
    for (final (target, id) in [
      ('InvoiceNinjaWatch', 'com.invoiceninja.admin.watchkitapp'),
      ('WatchWidgets', 'com.invoiceninja.admin.watchkitapp.WatchWidgets'),
    ]) {
      final name = RegExp(
        '<key>${RegExp.escape(id)}</key>\\s*<string>([^<]+)</string>',
      ).firstMatch(export)?.group(1);
      expect(name, isNotNull, reason: '$id in ios/ExportOptions.plist');
      expect(pins, contains("'$target' => '$name'"), reason: target);
    }
  });

  test('the watch app and its complications share the one App Group', () {
    final group = RegExp(
      r'static let appGroup = "([^"]+)"',
    ).firstMatch(read('ios/WatchShared/WatchFiles.swift'))?.group(1);
    expect(group, 'group.com.invoiceninja.admin');
    for (final path in [
      'ios/InvoiceNinjaWatch/InvoiceNinjaWatch.entitlements',
      'ios/WatchWidgets/WatchWidgets.entitlements',
    ]) {
      expect(
        read(path).replaceAll(RegExp(r'\s+'), ' '),
        contains(
          '<key>com.apple.security.application-groups</key> <array> '
          '<string>$group</string>',
        ),
        reason: path,
      );
    }
  });

  test('the watch holds no token and calls no server', () {
    for (final f in watchSwift()) {
      final code = f.readAsStringSync();
      for (final banned in [
        'URLSession',
        'URLRequest',
        'Bearer',
        'X-API-TOKEN',
        'api/v1',
        'Keychain',
        'SecItem',
      ]) {
        expect(code, isNot(contains(banned)), reason: '${f.path}: $banned');
      }
    }
  });

  test('only the watch app talks WatchConnectivity', () {
    // A widget extension has no WatchConnectivity session.
    for (final f in [
      ...swiftUnder('ios/WatchWidgets'),
      ...swiftUnder('ios/WatchShared'),
      ...swiftUnder('ios/WatchCore/Sources'),
    ]) {
      expect(
        f.readAsStringSync(),
        isNot(contains('import WatchConnectivity')),
        reason: f.path,
      );
    }
  });

  test('the fixture loader is in Debug builds only', () {
    final app = read(
      'ios/InvoiceNinjaWatch/InvoiceNinjaWatchApp.swift',
    ).split('\n').where((l) => !l.trimLeft().startsWith('//')).join('\n');
    for (final m in RegExp('-INWatchFixture').allMatches(app)) {
      final before = app.substring(0, m.start);
      expect(
        before.lastIndexOf('#if DEBUG'),
        greaterThan(before.lastIndexOf('#endif')),
        reason: 'every use of -INWatchFixture sits inside #if DEBUG',
      );
    }
  });

  test("the watch's English for the phone's words is the app's", () {
    final words = read('ios/WatchCore/Sources/WatchCore/WatchWords.swift');
    final block = RegExp(
      r'static let phoneEnglish: \[String: String\] = \[(.*?)\n  \]',
      dotAll: true,
    ).firstMatch(words)!.group(1)!;
    final swift = {
      for (final m in RegExp(r'"(\w+)": "((?:[^"\\]|\\.)*)"').allMatches(block))
        m.group(1)!: m.group(2)!.replaceAll(r'\"', '"'),
    };
    final en = {
      ...(jsonDecode(read('assets/i18n/_app_pending.json')) as Map)
          .cast<String, Object?>(),
      ...(jsonDecode(read('assets/i18n/en.json')) as Map)
          .cast<String, Object?>(),
    };
    for (final key in kWatchStringKeys) {
      expect(
        swift.containsKey(key),
        isTrue,
        reason: '$key has no English on the watch',
      );
      expect(swift[key], en[key], reason: key);
    }
  });
}
