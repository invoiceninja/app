import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:admin/app/menu_bar/ninja/ninja_cast.dart';
import 'package:admin/app/menu_bar/ninja/ninja_icon_renderer.dart';
import 'package:admin/app/menu_bar/ninja/ninja_moves.dart';
import 'package:admin/app/menu_bar/ninja/ninja_pose.dart';
import 'package:admin/app/menu_bar/ninja/ninja_tray.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// The ninja at tray sizes (docs/menu-bar-timer.md): the animator's triage of
/// every move, the rules every move gets, and what the frames come to.
///
/// `NINJA_TRAY_SHEETS=<dir>` writes contact sheets of the frames as played,
/// magnified, to compare with the animator's.
void main() {
  // The animator's triage (all-moves/triage.tsv), at 16, 20, 24 and 32:
  // `=` as is, `~` simplified, `>x` falls back to x.
  const triage = <String, List<String>>{
    'wake': ['=', '=', '=', '='],
    'rattle': ['~', '~', '~', '='],
    'periscope': ['=', '=', '=', '='],
    'neck': ['~', '~', '~', '='],
    'letter': ['~', '~', '=', '='],
    'poof': ['=', '=', '=', '='],
    'barbell': ['~', '~', '=', '='],
    'rabbit': ['=', '=', '=', '='],
    'parkour': ['>wake', '>wake', '=', '='],
    'sunrise': ['~', '~', '=', '='],
    'moonlight': ['~', '~', '~', '~'],
    'fireworks': ['~', '~', '~', '='],
    'spin': ['=', '=', '=', '='],
    'somersault': ['=', '=', '=', '='],
    'posted': ['~', '~', '=', '='],
    'whoops': ['~', '~', '~', '='],
    'star': ['=', '=', '=', '='],
    'crumpled': ['=', '=', '=', '='],
    'shells': ['>spin', '>spin', '~', '='],
    'log': ['=', '=', '=', '='],
    'dizzy': ['~', '~', '~', '='],
    'wink': ['~', '~', '~', '='],
    'glee': ['~', '~', '~', '='],
    'stamped': ['~', '~', '=', '='],
    'chop': ['~', '~', '~', '='],
    'nod': ['=', '=', '=', '='],
    'slash': ['~', '~', '=', '='],
    'shades': ['~', '~', '~', '='],
    'boomerang': ['~', '~', '~', '~'],
    'airmail': ['=', '=', '=', '='],
    'crane': ['>wink', '=', '=', '='],
    'shrug': ['~', '~', '~', '='],
    'exhale': ['~', '~', '~', '='],
    'doze': ['=', '=', '=', '='],
    'yawn': ['~', '~', '=', '='],
    'faint': ['~', '~', '~', '='],
    'bubble': ['>doze', '~', '=', '='],
    'deflate': ['~', '~', '~', '~'],
    'boat': ['=', '=', '=', '='],
    'notice': ['=', '=', '=', '='],
    'salute': ['=', '=', '=', '='],
    'peer': ['=', '=', '=', '='],
    'innocent': ['=', '=', '=', '='],
    'closeUp': ['~', '~', '=', '='],
    'disguise': ['>notice', '>notice', '~', '='],
    'child': ['>notice', '=', '=', '='],
    'stare': ['=', '=', '=', '='],
    'eyeRoll': ['=', '=', '=', '='],
    'coldShoulder': ['=', '=', '=', '='],
    'peek': ['=', '=', '=', '='],
    'oneEye': ['=', '=', '=', '='],
    'startle': ['=', '=', '=', '='],
    'snore': ['~', '~', '=', '='],
    'note': ['~', '~', '=', '='],
    'undercover': ['=', '=', '=', '='],
    'notNow': ['=', '=', '=', '='],
    'suspect': ['=', '=', '=', '='],
    'doubleTake': ['=', '=', '=', '='],
    'tap': ['~', '~', '~', '='],
    'hello': ['~', '~', '~', '='],
  };
  // The event's own moves, timed by hand from the animator's exposure sheets
  // (tray.swift) at every size.
  const handTimed = {'wake', 'spin', 'wink', 'doze'};
  const columns = [16, 20, 24, 32];

  group('NinjaTraySize', () {
    test('the envelope is half the icon, its edges on whole pixels', () {
      for (final (pixels, column, sizeClass, envelope, nudge) in [
        (16, 16, NinjaTrayClass.small, 8, 0.0),
        (20, 20, NinjaTrayClass.small, 10, 0.0),
        (22, 24, NinjaTrayClass.medium, 11, -0.5),
        (24, 24, NinjaTrayClass.medium, 12, 0.0),
        (28, 32, NinjaTrayClass.large, 14, 0.0),
        (32, 32, NinjaTrayClass.large, 16, 0.0),
        (48, 32, NinjaTrayClass.large, 24, 0.0),
      ]) {
        final size = NinjaTraySize(pixels);
        expect(size.column, column, reason: '$pixels');
        expect(size.sizeClass, sizeClass, reason: '$pixels');
        expect(size.envelope, envelope, reason: '$pixels');
        expect(size.nudge, nudge, reason: '$pixels');
        // One scale: the logo's 247.7 units tall at half the icon.
        expect(size.pixelsPerUnit * 247.7, closeTo(envelope, 1e-9));
        // At the logo's own zoom, 1.344 times.
        expect(size.pixelsPerUnit / (pixels / 666), closeTo(1.344, 0.06));
      }
    });
  });

  group('NinjaSizeVariants', () {
    test('every move of the cast is in the triage', () {
      expect(NinjaCast.everyMove.keys.toSet(), triage.keys.toSet());
    });

    test('each move at each size plays as the triage has it', () {
      for (final MapEntry(key: name, value: verdicts) in triage.entries) {
        for (final (i, pixels) in columns.indexed) {
          final variant = NinjaSizeVariants.of(name, pixels);
          final verdict = verdicts[i];
          final where = '$name at $pixels';
          if (handTimed.contains(name)) {
            expect(variant.cels, isNotEmpty, reason: where);
            expect(variant.fallback, isNull, reason: where);
          } else if (verdict == '=') {
            expect(variant.asIs, isTrue, reason: where);
          } else if (verdict == '~') {
            expect(variant.change, isNotEmpty, reason: where);
            expect(variant.fallback, isNull, reason: where);
          } else {
            expect(variant.fallback, verdict.substring(1), reason: where);
          }
        }
      }
    });

    test('KDE\'s 22 follows 24, and the sizes between follow the nearer', () {
      expect(NinjaSizeVariants.of('bubble', 22).asIs, isTrue);
      expect(NinjaSizeVariants.of('shells', 22).change, isNotEmpty);
      expect(NinjaSizeVariants.of('crane', 17).fallback, 'wink');
      expect(NinjaSizeVariants.of('shells', 40).asIs, isTrue);
    });

    test('the props it names are drawn bigger', () {
      expect(NinjaSizeVariants.of('yawn', 16).tweak.propScale, 1.5);
      expect(NinjaSizeVariants.of('yawn', 20).tweak.propScale, 1.25);
      expect(NinjaSizeVariants.of('bubble', 20).tweak.propScale, 1.3);
      expect(NinjaSizeVariants.of('glee', 16).tweak.propScale, 1.35);
      expect(NinjaSizeVariants.of('sunrise', 20).tweak.propScale, 1.3);
      expect(NinjaSizeVariants.of('moonlight', 32).tweak.propScale, 1.6);
      expect(NinjaSizeVariants.of('boomerang', 16).tweak.propScale, 1.8);
      expect(NinjaSizeVariants.of('boomerang', 24).tweak.propScale, 1.5);
    });
  });

  group('NinjaTrayClip', () {
    test('a move that falls back plays the event\'s own move', () {
      const size = NinjaTraySize(16);
      for (final (name, to) in [
        ('bubble', 'doze'),
        ('crane', 'wink'),
        ('shells', 'spin'),
        ('parkour', 'wake'),
        ('disguise', 'notice'),
        ('child', 'notice'),
      ]) {
        final from = NinjaPose.awake;
        final clip = NinjaTrayClip.play(
          name,
          NinjaCast.everyMove[name]!,
          from,
          size,
        );
        final own = NinjaTrayClip.play(
          to,
          NinjaCast.everyMove[to]!,
          from,
          size,
        );
        expect(clip.name, to);
        expect(clip.frames, own.frames, reason: name);
      }
      // Not at 20.
      expect(
        NinjaTrayClip.play(
          'bubble',
          NinjaMoves.bubble,
          NinjaPose.awake,
          const NinjaTraySize(20),
        ).name,
        'bubble',
      );
    });

    test('a hand-timed move holds its drawings, twelve to the second', () {
      final clip = NinjaTrayClip.play(
        'spin',
        NinjaMoves.spin,
        NinjaPose.awake,
        const NinjaTraySize(16),
      );
      // awake 1, glance back 2, crouch 1, turn 1, its back 2, turn 1, front
      // 1, in character 2, awake 3.
      expect(clip.frames, hasLength(14));
      expect(clip.frames.last.pose, NinjaPose.awake);
      expect(clip.frames[5].pose.turn, 0.5, reason: 'its back');
      expect(clip.frames[5], clip.frames[6], reason: 'held');
      // No edge-on frame, which would flash the taskbar black.
      for (final frame in clip.frames) {
        expect(math.cos(frame.pose.turn * 2 * math.pi).abs(), greaterThan(0.3));
      }
      // 24 adds an in-between.
      expect(
        NinjaTrayClip.play(
          'spin',
          NinjaMoves.spin,
          NinjaPose.awake,
          const NinjaTraySize(24),
        ).frames,
        hasLength(14),
      );
    });

    test('a sampled move is twelve frames a second and ends at rest', () {
      final clip = NinjaTrayClip.play(
        'notice',
        NinjaMoves.notice,
        NinjaPose.awake,
        const NinjaTraySize(32),
      );
      expect(clip.frames, hasLength((NinjaMoves.notice.duration * 12).ceil()));
      expect(clip.frames.last.pose, NinjaMoves.notice.to);
      expect(clip.frames.last.drop, 0);
    });

    test('the tray\'s rules: no squash or stretch, whole pixels, no tilt '
        'below 32, no edge-on turn, no smiling eye', () {
      const small = NinjaTraySize(16);
      const large = NinjaTraySize(32);
      final crouch = NinjaTrayClip.trayPose(
        const NinjaPose(tall: 0.84, tilt: 3, left: -1, lift: 0.7, turn: 0.26),
        small,
      );
      expect(crouch.$1.tall, 1, reason: 'never squashed');
      expect(
        crouch.$2,
        crouch.$2.roundToDouble(),
        reason: 'a whole-pixel drop',
      );
      expect(crouch.$2, greaterThan(0));
      expect(crouch.$1.tilt, 0);
      expect(crouch.$1.left, 0, reason: 'a smiling eye is a shut one');
      final lift = crouch.$1.lift * small.pixelsPerPoint;
      expect(lift, closeTo(lift.roundToDouble(), 1e-9));
      expect(crouch.$1.turn, 0.3, reason: 'past the edge');

      final big = NinjaTrayClip.trayPose(
        const NinjaPose(tall: 1.1, tilt: 9, left: -1, turn: 0.26),
        large,
      );
      expect(big.$1.tall, 1, reason: 'never stretched');
      expect(big.$1.tilt, 5);
      expect(big.$1.left, -1, reason: 'drawn at 32');
      expect(big.$1.turn, 0.26);
    });

    test('a tilt that is the gag becomes a pixel of motion', () {
      const size = NinjaTraySize(16);
      final neck = NinjaTrayClip.trayPose(
        const NinjaPose(tilt: 4),
        size,
        NinjaSizeVariants.of('neck', 16).tweak,
      );
      expect(neck.$1.side * size.pixelsPerPoint, closeTo(1, 1e-9));
      final tap = NinjaTrayClip.trayPose(
        const NinjaPose(tilt: 4),
        size,
        NinjaSizeVariants.of('tap', 16).tweak,
      );
      expect(tap.$2, 1);
      final deflate = NinjaTrayClip.trayPose(
        const NinjaPose(tall: 0.2),
        const NinjaTraySize(32),
        NinjaSizeVariants.of('deflate', 32).tweak,
      );
      // 40% of the envelope's height, not 80%.
      expect(deflate.$2, (0.4 * 239.7 * 16 / 247.7).roundToDouble());
    });
  });

  group('NinjaTrayIcon', () {
    test('square, the disc solid, the envelope half its height', () async {
      for (final pixels in const [16, 20, 22, 24, 32, 48]) {
        final size = NinjaTraySize(pixels);
        for (final dark in const [true, false]) {
          final frame = await NinjaTrayIcon.render(
            NinjaTrayFrame.rest(NinjaPose.asleep, size),
            size,
            darkBar: dark,
          );
          expect((frame.width, frame.height), (pixels, pixels));
          expect(frame.rgba, hasLength(pixels * pixels * 4));
          // The middle pixel of each edge of the disc is solid, the corners
          // see-through.
          int alpha(int x, int y) => frame.rgba[(y * pixels + x) * 4 + 3];
          expect(alpha(pixels ~/ 2, 1), 255);
          expect(alpha(0, 0), 0);
          // The plain envelope: white rows inside the disc (not its grey
          // ring), exactly its height.
          final inside = pixels / 2 - size.rim - 0.5;
          final white = [
            for (var y = 0; y < pixels; y++)
              if (_row(frame, y).indexed.any(
                (p) =>
                    p.$2 >= 128 &&
                    math.sqrt(
                          math.pow(p.$1 + 0.5 - pixels / 2, 2) +
                              math.pow(y + 0.5 - pixels / 2, 2),
                        ) <
                        inside,
              ))
                y,
          ];
          expect(white.length, size.envelope, reason: '$pixels');
          expect(white.first, ((pixels - size.envelope) / 2).floor());
          expect(white.last - white.first + 1, size.envelope);
        }
      }
    });

    test('recording is a red dot in the corner by the clock, a pause two bars, '
        'cut out of the ninja', () async {
      for (final pixels in const [16, 20, 24, 32, 48]) {
        for (final dark in const [true, false]) {
          Future<List<int> Function(int x, int y)> draw(TrayMark? mark) async {
            final size = NinjaTraySize(pixels);
            final frame = await NinjaTrayIcon.render(
              NinjaTrayFrame.rest(NinjaPose.asleep, size),
              size,
              darkBar: dark,
              mark: mark,
            );
            return (int x, int y) => frame.rgba.sublist(
              (y * pixels + x) * 4,
              (y * pixels + x) * 4 + 4,
            );
          }

          final reason = '$pixels, ${dark ? 'dark' : 'light'}';
          final d = (pixels * 0.44).round();
          final middle = pixels - d ~/ 2 - 1;
          final plain = await draw(null);
          final dot = await draw(TrayMark.recording);
          expect(dot(middle, middle), [255, 59, 48, 255], reason: reason);
          expect(dot(1, pixels ~/ 2), plain(1, pixels ~/ 2), reason: reason);
          // The gap around it shows the bar through.
          expect(dot(middle, pixels - d - 1)[3], lessThan(128), reason: reason);

          final bars = await draw(TrayMark.paused);
          final row = [
            for (var x = pixels - d; x < pixels; x++) bars(x, middle)[3] > 128,
          ];
          var runs = 0;
          for (var i = 0; i < row.length; i++) {
            if (row[i] && (i == 0 || !row[i - 1])) runs++;
          }
          expect(runs, 2, reason: reason);
        }
      }
    });

    test('the rest is drawn as a move ends it', () async {
      const size = NinjaTraySize(20);
      final clip = NinjaTrayClip.play(
        'wink',
        NinjaMoves.wink,
        NinjaPose.awake,
        size,
      );
      final last = await NinjaTrayIcon.render(
        clip.frames.last,
        size,
        darkBar: true,
      );
      final rest = await NinjaTrayIcon.render(
        NinjaTrayFrame.rest(NinjaPose.awake, size),
        size,
        darkBar: true,
      );
      expect(last.rgba, rest.rgba);
    });

    test('the eyes are on whole pixels at rest', () async {
      // At 16 px a round eye smoothed across pixels reads as a smudge: each is
      // a block of solid black against the white.
      const size = NinjaTraySize(16);
      final frame = await NinjaTrayIcon.render(
        NinjaTrayFrame.rest(NinjaPose.awake, size),
        size,
        darkBar: false,
      );
      final dark = <int>{};
      for (var y = 0; y < 16; y++) {
        final row = _row(frame, y);
        for (var x = 4; x < 12; x++) {
          if (row[x] < 40 && row.any((v) => v > 200)) dark.add(x);
        }
      }
      expect(dark, isNotEmpty);
    });

    final sheets = Platform.environment['NINJA_TRAY_SHEETS'];
    test('contact sheets', () async {
      await _sheets(sheets!);
    }, skip: sheets == null ? 'NINJA_TRAY_SHEETS is not set' : false);
  });
}

/// Row [y]'s grey level, where the pixel is solid (else 0).
List<int> _row(NinjaFrame frame, int y) => [
  for (var x = 0; x < frame.width; x++)
    frame.rgba[(y * frame.width + x) * 4 + 3] == 255
        ? frame.rgba[(y * frame.width + x) * 4]
        : 0,
];

Future<void> _sheets(String dir) async {
  const moves = [
    ('wake', 'asleep'),
    ('spin', 'awake'),
    ('wink', 'awake'),
    ('doze', 'awake'),
    ('notice', 'awake'),
    ('peek', 'asleep'),
    ('suspect', 'awake'),
    ('posted', 'awake'),
    ('letter', 'asleep'),
    ('boomerang', 'awake'),
    ('moonlight', 'asleep'),
    ('glee', 'awake'),
    ('neck', 'asleep'),
    ('deflate', 'awake'),
    ('bubble', 'awake'),
    ('shells', 'awake'),
  ];
  const sizes = [16, 20, 22, 24, 32];
  const magnify = 4;
  const gap = 4;
  Directory(dir).createSync(recursive: true);
  for (final pixels in sizes) {
    final size = NinjaTraySize(pixels);
    final rows = <List<NinjaFrame>>[];
    for (final (name, from) in moves) {
      final start = from == 'asleep' ? NinjaPose.asleep : NinjaPose.awake;
      final clip = NinjaTrayClip.play(
        name,
        NinjaCast.everyMove[name]!,
        start,
        size,
      );
      rows.add([
        await NinjaTrayIcon.render(
          NinjaTrayFrame.rest(start, size),
          size,
          darkBar: true,
        ),
        for (final frame in clip.frames)
          await NinjaTrayIcon.render(frame, size, darkBar: true),
      ]);
    }
    final cell = pixels * magnify + gap;
    final width = rows.map((r) => r.length).reduce(math.max) * cell + 90;
    final sheet = img.Image(width: width, height: rows.length * cell + gap);
    img.fill(sheet, color: img.ColorRgb8(0x1F, 0x1F, 0x1F));
    for (final (r, frames) in rows.indexed) {
      img.drawString(
        sheet,
        moves[r].$1,
        font: img.arial14,
        x: 4,
        y: r * cell + cell ~/ 2 - 7,
        color: img.ColorRgb8(200, 200, 200),
      );
      for (final (c, frame) in frames.indexed) {
        final picture = img.Image.fromBytes(
          width: frame.width,
          height: frame.height,
          bytes: Uint8List.fromList(frame.rgba).buffer,
          numChannels: 4,
        );
        img.compositeImage(
          sheet,
          img.copyResize(
            picture,
            width: pixels * magnify,
            interpolation: img.Interpolation.nearest,
          ),
          dstX: 90 + c * cell,
          dstY: gap + r * cell,
        );
      }
    }
    File('$dir/tray-$pixels.png').writeAsBytesSync(img.encodePng(sheet));
  }
}
