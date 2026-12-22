import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The calendar permission text, in the user's language
/// (docs/device-meetings.md § The calendar permission text is in the user's
/// language).
void main() {
  const keys = {
    'NSCalendarsFullAccessUsageDescription',
    'NSCalendarsUsageDescription',
  };

  Map<String, dynamic> strings(String path) =>
      (jsonDecode(File(path).readAsStringSync()) as Map)['strings']
          as Map<String, dynamic>;
  Map<String, String> texts(String path, String key) => {
    for (final e
        in ((strings(path)[key] as Map)['localizations'] as Map).entries)
      e.key as String:
          ((e.value as Map)['stringUnit'] as Map)['value'] as String,
  };
  const ios = 'ios/Runner/InfoPlist.xcstrings';

  test('iOS has it in every language, a translation in each', () {
    final all = {...texts(ios, 'New Task').keys, 'en'};
    expect(all, hasLength(45));
    final [a, b] = [for (final k in keys) texts(ios, k)];
    expect(a, b);
    expect(a.keys.toSet(), all);
    for (final MapEntry(key: lang, value: text) in a.entries) {
      expect(text, contains('Invoice Ninja'), reason: lang);
      expect(text.contains('\n'), isFalse, reason: lang);
      if (lang != 'en') expect(text, isNot(a['en']), reason: lang);
    }
    expect(RegExp(r'[\u0400-\u04FF]').hasMatch(a['sr-Latn']!), isFalse);
  });

  test('Info.plist has the English text', () {
    for (final dir in ['ios', 'macos']) {
      final plist = File('$dir/Runner/Info.plist').readAsStringSync();
      for (final k in keys) {
        final text = RegExp(
          '<key>$k</key>\\s*<string>([^<]*)</string>',
        ).firstMatch(plist)?.group(1);
        expect(text, texts(ios, k)['en'], reason: '$dir $k');
      }
    }
  });

  test('the Mac app declares no language but English', () {
    // One catalog would do it, and AppKit would write its menu items in the
    // user's language beside the English ones.
    expect(
      Directory('macos/Runner')
          .listSync(recursive: true)
          .map((f) => f.path)
          .where(
            (p) =>
                p.endsWith('.xcstrings') ||
                p.endsWith('.strings') ||
                (p.endsWith('.lproj') && !p.endsWith('Base.lproj')),
          ),
      isEmpty,
    );
    final plist = File('macos/Runner/Info.plist').readAsStringSync();
    expect(plist, isNot(contains('CFBundleLocalizations')));
    final project = File(
      'macos/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    final app =
        RegExp(
              r'isa = PBXResourcesBuildPhase;.*?files = \((.*?)\);',
              dotAll: true,
            )
            .allMatches(project)
            .map((m) => m.group(1)!)
            .singleWhere((p) => p.contains('MainMenu.xib'));
    expect(app, isNot(contains('strings')));
  });
}
