import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Opt-out marker. See the doc below.
const String _kAllowMarker = 'lint: allow-sheet-under-status-bar';

/// CI lint: every `showModalBottomSheet` that passes `isScrollControlled:`
/// also passes `useSafeArea: true`.
///
/// `showModalBottomSheet` defaults to `useSafeArea: false`, and in that mode
/// the route hands the sheet `MediaQuery.removePadding(removeTop: true)`: a
/// `SafeArea` inside the sheet then sees a top inset of 0 and pays nothing.
/// A sheet that is not scroll-controlled is capped at 9/16 of the screen and
/// never reaches the status bar, but a scroll-controlled one may be as tall
/// as the screen, so a long list (or a sheet the keyboard pushes up) draws
/// its title under the clock and the notch. That shipped in 5.1.36's Upgrade
/// sheet, whose own `SafeArea` was doing nothing at the top. With
/// `useSafeArea: true` the route wraps the sheet in `SafeArea(bottom: false)`;
/// the bottom inset is still the sheet's own to pay (`SafeArea(top: false)`).
/// The evidence is in `docs/bottom-sheet-safe-area.md`.
///
/// Opt out with `// $_kAllowMarker <reason>` on the call's line or the one
/// above it.
///
/// Limits: the scan reads the call's own top-level arguments, so a sheet
/// shown through a wrapper that forwards `isScrollControlled` from a variable
/// is still caught (any value but a literal `false` counts), while a helper
/// that calls `showModalBottomSheet` with neither argument is not a
/// scroll-controlled sheet and is left alone.
void main() {
  final scanned = <String>[];
  final offenders = <String>[];

  for (final file in _dartFiles('lib')) {
    final raw = file.readAsStringSync();
    if (!raw.contains('showModalBottomSheet')) continue;
    final source = _stripComments(raw);
    final lines = raw.split('\n');
    for (final call in _sheetCalls(source)) {
      if (!_isScrollControlled(call.args)) continue;
      final line = lines[call.line - 1];
      final above = call.line > 1 ? lines[call.line - 2] : '';
      if (line.contains(_kAllowMarker) || above.contains(_kAllowMarker)) {
        continue;
      }
      scanned.add('${file.path}:${call.line}');
      if (!_paysTopInset(call.args)) {
        offenders.add('${file.path}:${call.line}');
      }
    }
  }

  test('a scroll-controlled sheet stays below the status bar', () {
    expect(
      offenders,
      isEmpty,
      reason:
          'these sheets pass `isScrollControlled:` without '
          '`useSafeArea: true`, so a tall one draws under the status bar: '
          'the route strips the top inset, and no SafeArea inside the sheet '
          'can see it. Add `useSafeArea: true`, or '
          '`// $_kAllowMarker <reason>` on that line or the one above.',
    );
  });

  test('the scan is not blind', () {
    expect(
      scanned.length,
      greaterThanOrEqualTo(30),
      reason:
          'only ${scanned.length} scroll-controlled sheets found; lib/ has '
          'about 40, so the call pattern has gone blind',
    );
    expect(
      scanned.where((s) => s.contains('upgrade_launcher.dart')),
      isNotEmpty,
      reason: 'the Upgrade sheet, where this shipped, must be scanned',
    );
  });

  test('an offending shape is flagged, and only its own arguments count', () {
    const offender = '''
await showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (_) => Sheet(child: Inner(useSafeArea: true)),
);''';
    final call = _sheetCalls(offender).single;
    expect(call.line, 1);
    expect(_isScrollControlled(call.args), isTrue);
    expect(
      _paysTopInset(call.args),
      isFalse,
      reason: "a nested widget's useSafeArea is not the sheet's",
    );

    const fixed =
        'showModalBottomSheet(context: c, isScrollControlled: true, '
        'useSafeArea: true, builder: b)';
    final fixedArgs = _sheetCalls(fixed).single.args;
    expect(_isScrollControlled(fixedArgs), isTrue);
    expect(_paysTopInset(fixedArgs), isTrue);

    const explicitOff =
        'showModalBottomSheet(context: c, isScrollControlled: tall, '
        'useSafeArea: false, builder: b)';
    final offArgs = _sheetCalls(explicitOff).single.args;
    expect(_isScrollControlled(offArgs), isTrue);
    expect(_paysTopInset(offArgs), isFalse);

    const nested =
        'showModalBottomSheet<List<String>>(context: c, '
        'isScrollControlled: true, builder: b)';
    final nestedArgs = _sheetCalls(nested).single.args;
    expect(
      _isScrollControlled(nestedArgs),
      isTrue,
      reason: 'a nested type argument does not hide the call',
    );
    expect(_paysTopInset(nestedArgs), isFalse);

    for (final capped in const [
      'showModalBottomSheet(context: c, builder: b)',
      'showModalBottomSheet<int>(context: c, isScrollControlled: false, '
          'builder: b)',
    ]) {
      expect(
        _isScrollControlled(_sheetCalls(capped).single.args),
        isFalse,
        reason: capped,
      );
    }
  });
}

/// Drop `//` comment tails so the scan reads code, not prose. Per line, never
/// dropping a line, so the reported line numbers still point at the source.
String _stripComments(String source) => source
    .split('\n')
    .map((line) {
      final i = line.indexOf('//');
      return i == -1 ? line : line.substring(0, i);
    })
    .join('\n');

class _Call {
  const _Call(this.args, this.line);
  final String args;
  final int line;
}

/// Every `showModalBottomSheet` call's own argument text, in source order.
List<_Call> _sheetCalls(String source) {
  final calls = <_Call>[];
  final pattern = RegExp(
    // A type argument may nest one level (`<List<String>>`): the
    // multi-pick sheet hid from the scan behind one.
    r'(?<![A-Za-z0-9_.])showModalBottomSheet\s*(<(?:[^<>(]|<[^<>(]*>)*>)?\s*\(',
  );
  for (final match in pattern.allMatches(source)) {
    var depth = 1;
    var i = match.end;
    while (i < source.length && depth > 0) {
      final c = source[i];
      if (c == '(') {
        depth++;
      } else if (c == ')') {
        depth--;
      }
      i++;
    }
    calls.add(
      _Call(
        source.substring(match.end, i - 1),
        '\n'.allMatches(source.substring(0, match.start)).length + 1,
      ),
    );
  }
  return calls;
}

/// Any `isScrollControlled:` but a literal `false`.
bool _isScrollControlled(String args) {
  final value = _topLevelArgValue(args, 'isScrollControlled');
  return value != null && value != 'false';
}

bool _paysTopInset(String args) =>
    _topLevelArgValue(args, 'useSafeArea') == 'true';

/// The value text of the `name:` argument at [args]' own level, or null when
/// it does not pass one. Nested calls are skipped, so the builder's widgets
/// never stand in for the sheet's own arguments.
String? _topLevelArgValue(String args, String name) {
  final pattern = RegExp('(?<![A-Za-z0-9_])$name:');
  var depth = 0;
  for (var i = 0; i < args.length; i++) {
    final c = args[i];
    if (c == '(' || c == '[' || c == '{') {
      depth++;
    } else if (c == ')' || c == ']' || c == '}') {
      depth--;
    } else if (depth == 0) {
      final match = pattern.matchAsPrefix(args, i);
      if (match == null) continue;
      var inner = 0;
      for (var j = match.end; j < args.length; j++) {
        final v = args[j];
        if (v == '(' || v == '[' || v == '{') {
          inner++;
        } else if (v == ')' || v == ']' || v == '}') {
          inner--;
        } else if (v == ',' && inner == 0) {
          return args.substring(match.end, j).trim();
        }
      }
      return args.substring(match.end).trim();
    }
  }
  return null;
}

Iterable<File> _dartFiles(String root) => Directory(root)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'));
