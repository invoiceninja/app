import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// CI lint: the iPhone Live Activity's views animate only through
/// `ninjaMove` / `ninjaStill` (`ios/HomeWidgets/NinjaView.swift`), so Animate
/// the Icon off and Reduce Motion always mean a clean cut
/// (docs/timer-everywhere.md § Every Live Activity view takes the still path).
///
/// A Live Activity animates every update with the system's ~0.35 s default
/// unless a view says otherwise, text blurring (spike finding 2). A part with
/// its own `.animation(...)`, a `withAnimation`, a `.transition(...)` other
/// than `.identity`, or a `.symbolEffect` would keep moving with the switch
/// off. `Transaction` isn't available in a Live Activity at all. The Simulator
/// cannot show the difference in a screenshot, so this scan is the gate.
void main() {
  const files = [
    'ios/HomeWidgets/NinjaView.swift',
    'ios/HomeWidgets/TimerActivityWidget.swift',
  ];

  for (final path in files) {
    test('$path animates only through ninjaMove / ninjaStill', () {
      final lines = File(path).readAsLinesSync();
      final problems = <String>[];
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        final code = line.split('//').first;
        final where = '$path:${i + 1}: ${line.trim()}';
        final isHelper =
            code.contains('.animation(nil, value: value)') ||
            code.contains('.animation(moving ? animation : nil, value: value)');
        if (code.contains('.animation(') && !isHelper) problems.add(where);
        if (code.contains('withAnimation') ||
            code.contains('Transaction') ||
            code.contains('.symbolEffect')) {
          problems.add(where);
        }
        if (code.contains('.transition(') &&
            !code.contains('.transition(.identity)')) {
          problems.add(where);
        }
        if (code.contains('.contentTransition(') &&
            !code.contains('.contentTransition(.identity)')) {
          problems.add(where);
        }
      }
      expect(
        problems,
        isEmpty,
        reason:
            'Animate a Live Activity part with .ninjaMove(moving, animation, '
            'value:) and keep every other view on .ninjaStill(value), so the '
            'still path stays whole.',
      );
    });
  }

  test('only the moving ninjas are handed a move', () {
    final widget = File(
      'ios/HomeWidgets/TimerActivityWidget.swift',
    ).readAsStringSync();
    // The watch's Smart Stack, CarPlay and the minimal Island draw the
    // state's picture and never move (MOTION.md § Nothing moves).
    final calls = RegExp(r'NinjaView\(([^)]*)\)').allMatches(widget);
    for (final call in calls) {
      final args = call.group(1)!;
      if (args.contains('moving:')) {
        expect(args, contains('moving: face.moving'), reason: call.group(0));
        expect(args, contains('pose: face.pose'), reason: call.group(0));
        expect(args, contains('cue: face.cue'), reason: call.group(0));
      } else {
        expect(args, contains('pose: face.picture'), reason: call.group(0));
        expect(args, isNot(contains('cue:')), reason: call.group(0));
      }
    }
  });
}
