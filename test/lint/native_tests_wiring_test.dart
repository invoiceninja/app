import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// CI lint: the native unit tests still compile the shipping code and still
/// run in CI (docs/native-tests.md).
///
/// `native_tests/apple` compiles `ios/HomeWidgets` and the menu bar timer's
/// files through symlinks. A Swift file added to the extension without a link
/// would leave the package unable to build the files that use it — or, worse,
/// leave a widget untested without anyone noticing — and a CI step that goes
/// missing runs nothing and fails nothing.
void main() {
  const apple = 'native_tests/apple/Sources';

  /// The links in [dir], by name, to where each points.
  Map<String, String> links(String dir) => {
    for (final e in Directory(dir).listSync(followLinks: false))
      if (e is Link) e.uri.pathSegments.last: e.targetSync(),
  };

  test(
    'every Swift file of the widget extension is compiled by the package',
    () {
      final sources = {
        for (final f in Directory('ios/HomeWidgets').listSync())
          if (f is File && f.path.endsWith('.swift')) f.uri.pathSegments.last,
      };
      final linked = links('$apple/HomeWidgets');
      expect(
        linked.keys.toSet(),
        sources,
        reason:
            'native_tests/apple/Sources/HomeWidgets holds one symlink per '
            'ios/HomeWidgets/*.swift (docs/native-tests.md, the package '
            'compiles the shipping files)',
      );
      for (final MapEntry(:key, :value) in linked.entries) {
        expect(value, '../../../../ios/HomeWidgets/$key', reason: key);
        expect(
          File('$apple/HomeWidgets/$key').existsSync(),
          isTrue,
          reason: key,
        );
      }
    },
  );

  test('the menu bar timer files are compiled by the package', () {
    final linked = links('$apple/MenuBar');
    expect(linked.keys.toSet(), {
      'NinjaGlobalHotkeys.swift',
      'NinjaMenuBarIcon.swift',
      'NinjaMenuBarMoves.swift',
      'NinjaMenuBarTimer.swift',
      'NinjaMenuToggle.swift',
      'NinjaTaskPrompt.swift',
    });
    for (final MapEntry(:key, :value) in linked.entries) {
      expect(value, '../../../../macos/Runner/$key', reason: key);
      expect(File('$apple/MenuBar/$key').existsSync(), isTrue, reason: key);
    }
  });

  test(
    'the Foundation-only half of Get distance is compiled by the package',
    () {
      final linked = links('$apple/MileageDistance');
      expect(linked, {
        'MileageDistanceCore.swift':
            '../../../../ios/Runner/MileageDistanceCore.swift',
      });
      expect(
        File('$apple/MileageDistance/MileageDistanceCore.swift').existsSync(),
        isTrue,
      );
    },
  );

  test("automatic timesheets' span builder is compiled by the package", () {
    expect(links('$apple/Activity'), {
      'NinjaActivityCore.swift':
          '../../../../macos/Runner/NinjaActivityCore.swift',
      'NinjaActivityRecorder.swift':
          '../../../../macos/Runner/NinjaActivityRecorder.swift',
    });
    expect(
      File('$apple/Activity/NinjaActivityCore.swift').existsSync(),
      isTrue,
    );
  });

  test('the pure half of records in Spotlight is compiled by the package', () {
    final linked = links('$apple/SystemSearch');
    expect(linked, {
      'SystemSearchCore.swift': '../../../../ios/Runner/SystemSearchCore.swift',
    });
    expect(
      File('$apple/SystemSearch/SystemSearchCore.swift').existsSync(),
      isTrue,
    );
  });

  test('the Foundation-only half of the Focus filter is compiled by the '
      'package', () {
    expect(links('$apple/FocusFilter'), {
      'FocusFilterCore.swift': '../../../../ios/Runner/FocusFilterCore.swift',
    });
    expect(
      File('$apple/FocusFilter/FocusFilterCore.swift').existsSync(),
      isTrue,
    );
  });

  test('CI runs every native suite', () {
    final ci = File('.github/workflows/ci.yaml').readAsStringSync();
    String job(String name) {
      final start = ci.indexOf(RegExp('^  $name:', multiLine: true));
      expect(start, isNot(-1), reason: 'ci.yaml job $name');
      final next = ci.indexOf(
        RegExp(r'^  [a-z-]+:', multiLine: true),
        start + 1,
      );
      return ci.substring(start, next == -1 ? ci.length : next);
    }

    expect(job('apple-macos'), contains('tools/native_tests_apple.sh macos'));
    expect(job('apple-ios'), contains('tools/native_tests_apple.sh ios'));
    expect(job('build-linux'), contains('tools/native_tests_cpp.sh'));
    expect(job('build-linux'), contains('tools/native_tests_linux_desktop.sh'));
    expect(job('build-windows'), contains('tools/native_tests_cpp.sh'));
    expect(job('build-android'), contains(':store_services:testDebugUnitTest'));
    expect(job('build-android-foss'), contains(':app:testDebugUnitTest'));
    // A failure must fail the job: no step of theirs may be let off.
    for (final name in [
      'apple-macos',
      'apple-ios',
      'build-linux',
      'build-windows',
      'build-android',
      'build-android-foss',
    ]) {
      final code = job(name)
          .split('\n')
          .where((line) => !line.trimLeft().startsWith('#'))
          .join('\n');
      expect(code, isNot(contains('continue-on-error:')), reason: name);
    }
  });

  test('the C++ suite builds every test file', () {
    final cmake = File('native_tests/cpp/CMakeLists.txt').readAsStringSync();
    for (final f in Directory('native_tests/cpp').listSync()) {
      final name = f.uri.pathSegments.last;
      if (name.endsWith('_test.cc')) {
        expect(cmake, contains(name), reason: name);
      }
    }
  });
}
