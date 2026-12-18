@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// CI lint: every Siri phrase in `ios/Runner/AppShortcuts.swift` is
/// translated in every `ios/Runner/<lang>.lproj/AppShortcuts.strings`, with
/// `${applicationName}` exactly once and the same parameters, and no file
/// keeps a phrase the app no longer has (docs/home-screen-widgets.md § Quick
/// actions, controls and Siri). Xcode doesn't check any of this: a missing
/// key is a phrase Siri only knows in English, and an extra or a dropped
/// `${applicationName}` fails App Shortcuts' validation at upload.
void main() {
  final swift = File('ios/Runner/AppShortcuts.swift').readAsStringSync();
  // "Start \(\.$pin) in \(.applicationName)" → "Start ${pin} in ${applicationName}"
  final phrases = {
    for (final m in RegExp(
      r'"((?:[^"\\]|\\.)*\\\(\.applicationName\)(?:[^"\\]|\\.)*)"',
    ).allMatches(swift))
      m
          .group(1)!
          .replaceAll(r'\(.applicationName)', r'${applicationName}')
          .replaceAllMapped(
            RegExp(r'\\\(\\\.\$(\w+)\)'),
            (p) => '\${${p.group(1)}}',
          ),
  };
  Set<String> params(String text) => {
    for (final m in RegExp(r'\$\{(\w+)\}').allMatches(text)) m.group(1)!,
  };

  test('the phrases are read', () {
    expect(phrases, contains(r'Start my timer in ${applicationName}'));
    expect(phrases, contains(r'Start ${pin} in ${applicationName}'));
    expect(phrases.length, lessThanOrEqualTo(10 * 10));
  });

  final files =
      Directory('ios/Runner')
          .listSync()
          .whereType<Directory>()
          .where((d) => d.path.endsWith('.lproj'))
          .map((d) => File('${d.path}/AppShortcuts.strings'))
          .where((f) => f.existsSync())
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  test('every language has a phrase file', () {
    expect(files.length, greaterThanOrEqualTo(45));
  });

  for (final file in files) {
    test(file.path, () {
      final entries = {
        for (final m in RegExp(
          r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";',
          multiLine: true,
        ).allMatches(file.readAsStringSync()))
          m.group(1)!: m.group(2)!,
      };
      expect(
        phrases.difference(entries.keys.toSet()),
        isEmpty,
        reason: 'untranslated phrases',
      );
      expect(
        entries.keys.toSet().difference(phrases),
        isEmpty,
        reason: 'phrases the app no longer has',
      );
      for (final e in entries.entries) {
        expect(
          RegExp(r'\$\{applicationName\}').allMatches(e.value).length,
          1,
          reason: e.value,
        );
        expect(params(e.value), params(e.key), reason: e.value);
      }
    });
  }
}
