import 'package:admin/app/menu_bar/ninja/ninja_cast.dart';
import 'package:admin/app/menu_bar/ninja/ninja_icon_renderer.dart';
import 'package:admin/app/menu_bar/ninja/ninja_moves.dart';
import 'package:admin/app/menu_bar/ninja/ninja_playback.dart';
import 'package:admin/app/menu_bar/ninja/ninja_pose.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// The pose engine without drawing (the Swift's numbers are checked in
/// ninja_parity_test.dart), and the renderer's own contract.
void main() {
  group('NinjaPose', () {
    test('mirrored swaps the eyes, turns the sideways parts round', () {
      const pose = NinjaPose(
        left: 0.2,
        right: -1,
        look: 0.5,
        tilt: 3,
        turn: 0.25,
        side: 1.5,
        propX: 4,
        propTurn: 0.1,
        formX: -2,
        formTurn: 0.3,
        lift: 2,
      );
      final mirrored = pose.mirrored;
      expect(mirrored.left, -1);
      expect(mirrored.right, 0.2);
      expect(mirrored.look, -0.5);
      expect(mirrored.tilt, -3);
      expect(mirrored.turn, -0.25);
      expect(mirrored.side, -1.5);
      expect(mirrored.propX, -4);
      expect(mirrored.propTurn, -0.1);
      expect(mirrored.formX, 2);
      expect(mirrored.formTurn, -0.3);
      expect(mirrored.facing, -1);
      expect(mirrored.lift, 2);
      expect(mirrored.mirrored, pose);
    });

    test('the resting poses are the Swift\'s', () {
      expect(NinjaPose.awake.flap, 1);
      expect(NinjaPose.asleep, const NinjaPose(flap: 0, rise: 0));
      expect(
        NinjaPose.wary,
        const NinjaPose(flap: 1.2, look: 1, left: 0.4, right: 0.4),
      );
    });
  });

  group('NinjaEase', () {
    test('every ease starts at 0 and ends at 1', () {
      for (final ease in NinjaEase.values) {
        expect(ease(0), closeTo(0, 1e-12), reason: ease.name);
        expect(ease(1), closeTo(1, 1e-12), reason: ease.name);
      }
      expect(NinjaEase.rise(0.5), 0.75);
      expect(NinjaEase.fall(0.5), 0.25);
      expect(NinjaEase.glide(0.5), 0.5);
      // Past it, and back.
      expect(NinjaEase.spring(0.4), greaterThan(1));
    });
  });

  group('NinjaMove', () {
    test('ends exactly at its pose, from anywhere', () {
      const from = NinjaPose(tilt: 7, turn: 0.4, propSize: 1);
      for (final move in NinjaCast.everyMove.values) {
        expect(move.poseAt(move.duration, from), move.to);
        expect(move.poseAt(move.duration + 5, from), move.to);
      }
    });

    test('a move with no keys takes what is left home quickly', () {
      final home = NinjaMove(to: NinjaPose.awake);
      expect(home.duration, NinjaMove.quick);
      const from = NinjaPose(tilt: 4, flap: 0);
      expect(home.poseAt(0, from), from);
      expect(home.poseAt(0.1, from).tilt, closeTo(2, 1e-12));
      expect(home.poseAt(0.1, from).flap, closeTo(0.5, 1e-12));
    });

    test('a part the move starts late on goes home first', () {
      // notice has no tilt keys: whatever tilt was left goes in 0.2 s.
      final pose = NinjaMoves.notice.poseAt(0.2, const NinjaPose(tilt: 5));
      expect(pose.tilt, closeTo(0, 1e-12));
    });

    test('a prop or form appears once an earlier one has had time to go', () {
      final glee = NinjaMoves.glee;
      const from = NinjaPose(prop: NinjaProp.zed);
      expect(glee.poseAt(0.19, from).prop, NinjaProp.zed);
      expect(glee.poseAt(0.2, from).prop, NinjaProp.sparks);
      final star = NinjaMoves.star;
      expect(
        star.poseAt(0.1, const NinjaPose(form: NinjaForm.log)).form,
        NinjaForm.log,
      );
      expect(
        star.poseAt(0.3, const NinjaPose(form: NinjaForm.log)).form,
        NinjaForm.star,
      );
    });

    test('caught in a turn, it goes the short way round', () {
      // Two and a half turns in is half a turn from home.
      final pose = NinjaMove(
        to: NinjaPose.awake,
      ).poseAt(0, const NinjaPose(turn: 2.4));
      expect(pose.turn, closeTo(0.4, 1e-12));
    });

    test('hello ends where the icon rests', () {
      expect(NinjaMoves.hello(NinjaPose.wary).to, NinjaPose.wary);
      expect(
        NinjaMoves.hello(NinjaPose.asleep).poseAt(3, NinjaPose.awake),
        NinjaPose.asleep,
      );
    });
  });

  group('NinjaPlayback', () {
    test('plays a move from wherever the last had got to', () {
      final playback = NinjaPlayback();
      expect(playback.poseAt(0), NinjaPose.asleep);
      playback.play(NinjaMoves.wake, 10);
      final mid = playback.poseAt(10.5);
      expect(mid, NinjaMoves.wake.poseAt(0.5, NinjaPose.asleep));
      expect(playback.isDone(10.5), isFalse);
      playback.play(NinjaMoves.wink, 10.5);
      expect(playback.poseAt(10.625), NinjaMoves.wink.poseAt(0.125, mid));
      expect(playback.isDone(10.5 + NinjaMoves.wink.duration), isTrue);
      expect(playback.poseAt(20), NinjaPose.awake);
      playback.jumpTo(NinjaPose.wary);
      expect(playback.poseAt(21), NinjaPose.wary);
      expect(playback.isDone(21), isTrue);
    });
  });

  group('NinjaSizeVariants', () {
    test('a size with its own move plays it; the others play the Mac\'s', () {
      final small = NinjaMove(to: NinjaPose.awake);
      final variants = NinjaSizeVariants({
        16: {'wake': small},
      });
      expect(variants.moveFor('wake', NinjaMoves.wake, 16), same(small));
      expect(
        variants.moveFor('wake', NinjaMoves.wake, 37),
        same(NinjaMoves.wake),
      );
      expect(
        variants.moveFor('spin', NinjaMoves.spin, 16),
        same(NinjaMoves.spin),
      );
      expect(
        const NinjaSizeVariants().moveFor('wake', NinjaMoves.wake, 16),
        same(NinjaMoves.wake),
      );
    });
  });

  group('NinjaIconRenderer', () {
    test('draws at the size asked, keeping the 34 x 22 proportions', () async {
      for (final (size, height) in [(37, 24), (56, 36), (68, 44)]) {
        final frame = await NinjaIconRenderer.render(
          NinjaPose.awake,
          size,
          NinjaBar.dark,
        );
        expect((frame.width, frame.height), (size, height));
        expect(frame.rgba, hasLength(size * height * 4));
      }
    });

    test(
      'in the colour asked, cut out on a dark bar, lined on a light',
      () async {
        final dark = await NinjaIconRenderer.render(
          NinjaPose.awake,
          56,
          NinjaBar.dark,
          color: const Color(0xFF336699),
        );
        final light = await NinjaIconRenderer.render(
          NinjaPose.awake,
          56,
          NinjaBar.light,
        );
        int covered(NinjaFrame f) {
          var n = 0;
          for (var i = 3; i < f.rgba.length; i += 4) {
            if (f.rgba[i] == 255) n++;
          }
          return n;
        }

        expect(covered(dark), greaterThan(400));
        expect(covered(light), greaterThan(200));
        // Straight alpha: a solid pixel carries the colour itself.
        final solid = [
          for (var i = 0; i < dark.rgba.length; i += 4)
            if (dark.rgba[i + 3] == 255) dark.rgba.sublist(i, i + 3),
        ];
        expect(solid.first, [0x33, 0x66, 0x99]);
        // The middle of an eye: a hole on a dark bar, ink on a light one.
        // The left eye is at x 244.2, y 287 of the 666-unit logo.
        final x = (17 + (244.2 - 335) * 28 / 470) * 56 / 34;
        final y = (11 + (287 - 329.5) * 28 / 470) * 56 / 34;
        final at = (y.round() * 56 + x.round()) * 4 + 3;
        expect(dark.rgba[at], 0);
        expect(light.rgba[at], 255);
      },
    );

    test('every move draws every frame without throwing', () async {
      for (final move in NinjaCast.everyMove.values) {
        for (var t = 0.0; t < move.duration; t += 0.25) {
          final pose = move.poseAt(t, NinjaPose.asleep);
          for (final bar in NinjaBar.values) {
            NinjaIconRenderer.image(pose, 20, bar).dispose();
            NinjaIconRenderer.image(pose.mirrored, 20, bar).dispose();
          }
        }
      }
    });
  });
}
