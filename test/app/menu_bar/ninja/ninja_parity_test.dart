import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:admin/app/menu_bar/ninja/ninja_cast.dart';
import 'package:admin/app/menu_bar/ninja/ninja_icon_renderer.dart';
import 'package:admin/app/menu_bar/ninja/ninja_pose.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// The Dart ninja against the Swift one (docs/menu-bar-timer.md):
/// `tools/ninja_parity/make_references.sh` runs the real
/// `NinjaMenuBarIcon.swift` and `NinjaMenuBarMoves.swift` and commits what they
/// play and draw to test/fixtures/ninja_parity. Every pose must match to six
/// places, every pick of the cast exactly, and every frame closely: Quartz and
/// Skia smooth edges differently, so frames are compared as masks.
///
/// `NINJA_PARITY_SHEETS=<dir>` writes, for each move, the Swift's frames over
/// the Dart's, to look at.
void main() {
  final dir = Directory('test/fixtures/ninja_parity');
  final parity =
      jsonDecode(File('${dir.path}/parity.json').readAsStringSync())
          as Map<String, dynamic>;
  final pixelSize = parity['pixelSize'] as int;
  final pixelHeight = parity['pixelHeight'] as int;
  final entries = (parity['moves'] as List).cast<Map<String, dynamic>>();
  final moves = NinjaCast.everyMove;
  const rests = {
    'awake': NinjaPose.awake,
    'asleep': NinjaPose.asleep,
    'wary': NinjaPose.wary,
  };

  NinjaMove moveOf(Map<String, dynamic> entry) {
    final start = entry['start'] as Map<String, dynamic>;
    return moves[start['move'] ?? entry['file']]!;
  }

  NinjaPose startOf(Map<String, dynamic> entry) {
    final start = entry['start'] as Map<String, dynamic>;
    final rest = rests[start['rest']]!;
    final after = start['after'] as String?;
    if (after == null) return rest;
    return moves[after]!.poseAt((start['at'] as num).toDouble(), rest);
  }

  void expectPose(NinjaPose pose, Map<String, dynamic> swift, String where) {
    final parts = (swift['parts'] as Map).cast<String, num>();
    expect(
      parts.keys,
      everyElement(isIn([for (final p in NinjaPart.values) p.name])),
    );
    for (final part in NinjaPart.values) {
      // The Swift wrote those that aren't 0, to six places.
      expect(
        pose[part],
        closeTo((parts[part.name] ?? 0).toDouble(), 1.5e-6),
        reason: '$where: ${part.name}',
      );
    }
    expect(pose.prop.name, swift['prop'], reason: '$where: prop');
    expect(pose.form.name, swift['form'], reason: '$where: form');
  }

  test('the references were made from the Swift as it is now', () {
    final sources = (parity['sources'] as Map).cast<String, String>();
    expect(sources.keys, {'NinjaMenuBarIcon.swift', 'NinjaMenuBarMoves.swift'});
    for (final MapEntry(key: name, value: hash) in sources.entries) {
      expect(
        sha256.convert(File('macos/Runner/$name').readAsBytesSync()).toString(),
        hash,
        reason:
            '$name has changed since tools/ninja_parity/make_references.sh '
            'last ran. Port the change to lib/app/menu_bar/ninja/, run it '
            'again on a Mac, and commit what it writes '
            '(docs/menu-bar-timer.md).',
      );
    }
  });

  test('the reference covers every move the cast can pick, and hello', () {
    final covered = {
      for (final e in entries) (e['start'] as Map)['move'] ?? e['file'],
    };
    expect(covered, containsAll(moves.keys));
    expect(moves.length, 60);
  });

  test('every move plays the Swift poses, from rest and caught part way', () {
    for (final entry in entries) {
      final file = entry['file'] as String;
      final move = moveOf(entry);
      final start = startOf(entry);
      expect(
        move.duration,
        closeTo((entry['duration'] as num).toDouble(), 1e-12),
        reason: '$file: duration',
      );
      expectPose(start, entry['startPose'] as Map<String, dynamic>, file);
      for (final swift
          in (entry['poses'] as List).cast<Map<String, dynamic>>()) {
        final t = (swift['t'] as num).toDouble();
        expectPose(move.poseAt(t, start), swift, '$file at ${t}s');
      }
    }
  });

  test('the cast picks what the Swift picks, given the same numbers', () {
    final cast = parity['cast'] as Map<String, dynamic>;
    final trace = (cast['trace'] as List).cast<List<dynamic>>();
    final ninja = NinjaCast(random: KnownRandom(cast['seed'] as int));
    for (final (i, [label as String, date as num, pick]) in trace.indexed) {
      final words = label.split(' ');
      final event = switch (words) {
        ['start', 'first'] => const NinjaStarted(first: true),
        ['start'] => const NinjaStarted(first: false),
        ['switched', final after] => NinjaSwitched(double.parse(after)),
        ['stopped', final after] => NinjaStopped(double.parse(after)),
        ['nap'] => const NinjaNap(),
        ['menu', final state, final times] => NinjaMenuOpened(
          awake: state == 'awake',
          times: int.parse(times),
        ),
        ['slept'] => const NinjaSlept(),
        _ => throw StateError(label),
      };
      final at = DateTime.fromMillisecondsSinceEpoch(
        (date * 1000).round(),
        isUtc: true,
      );
      expect(ninja.next(event, at: at).name, pick, reason: 'pick $i: $label');
    }
    expect(trace, hasLength(greaterThan(400)));
  });

  test('every frame matches the Swift drawing', () async {
    final sheets = Platform.environment['NINJA_PARITY_SHEETS'];
    final fractions = (parity['fractions'] as List).length;
    final results = <(String, double, double, double)>[];
    final failures = <String>[];
    for (final entry in [
      ...entries,
      {'file': 'rest'},
    ]) {
      final file = entry['file'] as String;
      final reference = img.decodePng(
        File('${dir.path}/$file.png').readAsBytesSync(),
      )!;
      final List<NinjaPose> poses;
      if (file == 'rest') {
        poses = const [NinjaPose.awake, NinjaPose.asleep, NinjaPose.wary];
      } else {
        final move = moveOf(entry);
        final start = startOf(entry);
        poses = [
          for (final t in (entry['frames'] as List).cast<num>())
            move.poseAt(t.toDouble(), start),
        ];
      }
      expect(reference.width, pixelSize * poses.length, reason: file);
      final rows = [
        for (final pose in poses) await _alpha(pose, pixelSize, NinjaBar.dark),
      ];
      final light = [
        for (final pose in poses) await _alpha(pose, pixelSize, NinjaBar.light),
      ];
      final mirrored = [
        for (final pose in poses)
          await _alpha(pose.mirrored, pixelSize, NinjaBar.dark),
      ];
      var (worst, nearest, diff) = (1.0, 1.0, 0.0);
      final mine = img.Image(width: reference.width, height: reference.height);
      for (final (r, row) in [rows, light, mirrored].indexed) {
        for (final (c, frame) in row.indexed) {
          final swift = Uint8List(pixelSize * pixelHeight);
          for (var y = 0; y < pixelHeight; y++) {
            for (var x = 0; x < pixelSize; x++) {
              swift[y * pixelSize + x] = reference
                  .getPixel(c * pixelSize + x, r * pixelHeight + y)
                  .r
                  .toInt();
              final a = frame[y * pixelSize + x];
              mine.setPixelRgb(c * pixelSize + x, r * pixelHeight + y, a, a, a);
            }
          }
          final (iou, near, mean) = _compare(
            swift,
            frame,
            pixelSize,
            pixelHeight,
          );
          worst = math.min(worst, iou);
          nearest = math.min(nearest, near);
          diff = math.max(diff, mean);
          // Quartz and Skia smooth edges differently, which on a line a
          // pixel thin (an envelope edge-on) can move the half-alpha mark by
          // a pixel: within one, every solid pixel must have its match.
          if (iou < 0.7 || near < 0.985 || mean > 0.12) {
            failures.add(
              '$file row $r frame $c: IoU ${iou.toStringAsFixed(3)}, '
              'within a pixel ${near.toStringAsFixed(3)}, '
              'mean diff ${mean.toStringAsFixed(3)}',
            );
          }
        }
      }
      expect(rows.length, file == 'rest' ? 3 : fractions);
      results.add((file, worst, nearest, diff));
      if (sheets != null) {
        final both = img.Image(
          width: reference.width,
          height: reference.height * 2 + 2,
        );
        img.fill(both, color: img.ColorRgb8(255, 0, 0));
        img.compositeImage(both, reference.convert(numChannels: 3));
        img.compositeImage(both, mine, dstY: reference.height + 2);
        Directory(sheets).createSync(recursive: true);
        File('$sheets/$file.png').writeAsBytesSync(
          img.encodePng(
            img.copyResize(
              both,
              width: both.width * 3,
              interpolation: img.Interpolation.nearest,
            ),
          ),
        );
      }
    }
    results.sort((a, b) => a.$2.compareTo(b.$2));
    // ignore: avoid_print
    print(
      'Worst-matching moves (their worst frame: IoU, match within a pixel, '
      'mean alpha diff):\n'
      '${results.take(10).map((r) => '  ${r.$1}: ${r.$2.toStringAsFixed(3)}, ${r.$3.toStringAsFixed(3)}, ${r.$4.toStringAsFixed(3)}').join('\n')}',
    );
    expect(failures, isEmpty);
  });
}

/// The alpha of [pose] drawn [pixelSize] wide.
Future<Uint8List> _alpha(NinjaPose pose, int pixelSize, NinjaBar bar) async {
  final frame = await NinjaIconRenderer.render(pose, pixelSize, bar);
  return Uint8List.fromList([
    for (var i = 3; i < frame.rgba.length; i += 4) frame.rgba[i],
  ]);
}

/// How alike two frames' alphas are: the overlap of where each is mostly
/// solid over where either is; the share of those solid pixels with one at
/// least a quarter solid in the other within a pixel; and the mean difference in alpha, as a fraction,
/// over where either draws at all.
(double, double, double) _compare(Uint8List a, Uint8List b, int w, int h) {
  // A pixel half covered in one can be just under half in the other, so a
  // match need only be a quarter solid.
  bool marked(Uint8List f, int x, int y) =>
      x >= 0 && y >= 0 && x < w && y < h && f[y * w + x] >= 64;
  bool near(Uint8List f, int x, int y) {
    for (var dy = -1; dy <= 1; dy++) {
      for (var dx = -1; dx <= 1; dx++) {
        if (marked(f, x + dx, y + dy)) return true;
      }
    }
    return false;
  }

  var (both, either, missed, drawn, total) = (0, 0, 0, 0, 0);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      final (p, q) = (a[i] >= 128, b[i] >= 128);
      if (p && q) both++;
      if (p || q) either++;
      if (p && !q && !near(b, x, y) || q && !p && !near(a, x, y)) missed++;
      if (a[i] > 0 || b[i] > 0) {
        drawn++;
        total += (a[i] - b[i]).abs();
      }
    }
  }
  return (
    either == 0 ? 1.0 : both / either,
    either == 0 ? 1.0 : 1 - missed / either,
    drawn == 0 ? 0.0 : total / drawn / 255,
  );
}

/// The parity tool's known numbers: the top 53 bits of an LCG, made odd, as
/// a fraction of 2^53. Swift's `Int.random(in: 0..<n)` takes the top 64 bits
/// of `n` times its generator's next number, which for these is this exactly.
class KnownRandom implements math.Random {
  KnownRandom(this._state);
  int _state;

  @override
  int nextInt(int max) {
    _state = _state * 6364136223846793005 + 1442695040888963407;
    final m = (_state >>> 11) | 1;
    return (m * max) >>> 53;
  }

  @override
  double nextDouble() => throw UnimplementedError();

  @override
  bool nextBool() => throw UnimplementedError();
}
