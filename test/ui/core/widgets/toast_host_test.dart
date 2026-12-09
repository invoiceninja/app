import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/ui/core/widgets/key_cap.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/core/widgets/toast_host.dart';

/// Theme carrying the `InTheme` extension the card reads, without
/// `buildInTheme` (which kicks off a GoogleFonts HttpClient + pending timer).
final _theme = ThemeData.light().copyWith(
  extensions: <ThemeExtension<dynamic>>[InTheme.light],
);

Future<void> _pumpHost(
  WidgetTester tester,
  ToastController c, {
  Size size = const Size(1200, 800),
  Widget? below,
  TextDirection? textDirection,
  bool accessibleNavigation = false,
}) async {
  // Mount via MaterialApp.builder — a Stack SIBLING of the app child, exactly
  // like main.dart. That places the host ABOVE the root Navigator's Overlay,
  // which is the production reality: anything in the card that needs an
  // Overlay ancestor (e.g. an IconButton `tooltip:`) breaks here but would
  // pass if mounted under `home:`.
  await tester.pumpWidget(
    MaterialApp(
      theme: _theme,
      builder: (context, child) {
        Widget host = MediaQuery(
          data: MediaQueryData(
            size: size,
            accessibleNavigation: accessibleNavigation,
          ),
          child: Stack(
            children: [
              if (child != null) child,
              if (below != null) Positioned.fill(child: below),
              Positioned.fill(child: ToastHost(controller: c)),
            ],
          ),
        );
        if (textDirection != null) {
          host = Directionality(textDirection: textDirection, child: host);
        }
        return host;
      },
      home: const SizedBox.shrink(),
    ),
  );
}

void main() {
  // A screen reader reaches a toast's button only after walking to it, and
  // an archive's Undo is its only guard (docs/toast-messages.md).
  // `testWidgets` turns semantics on by default, which alone holds Undo
  // toasts; these two turn it off to see each signal on its own.
  testWidgets('accessible navigation holds actionable toasts', (tester) async {
    final c = ToastController();
    await _pumpHost(tester, c, accessibleNavigation: true);
    expect(c.holdActionable, isTrue);

    await _pumpHost(tester, c);
    expect(c.holdActionable, isFalse);
    c.dispose();
  }, semanticsEnabled: false);

  // Linux has semantics on for everybody, and on Windows any program that asks
  // turns it on for good: every Undo toast stayed until it was closed
  // (invoiceninja/app#239).
  testWidgets(
    'on a desktop, semantics alone does not hold Undo toasts',
    (tester) async {
      final c = ToastController();
      final handle = tester.ensureSemantics();
      await _pumpHost(tester, c);
      expect(c.holdActionable, isFalse);
      c.show(
        variant: NotifyVariant.success,
        message: 'Archived',
        action: NotifyAction('Undo', () {}, undo: true),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 9));
      await tester.pumpAndSettle();
      expect(c.toasts, isEmpty);
      handle.dispose();
      c.dispose();
    },
    semanticsEnabled: false,
    variant: const TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );

  // On a phone any accessibility service (a password manager's autofill, an
  // automation app) turns semantics on; only TalkBack / VoiceOver set
  // `accessibleNavigation`. Holding on the first made every Undo toast
  // permanent over the FAB.
  testWidgets('on a phone, semantics alone does not hold Undo toasts', (
    tester,
  ) async {
    final c = ToastController();
    final handle = tester.ensureSemantics();
    await _pumpHost(tester, c, size: const Size(400, 800));
    expect(c.holdActionable, isFalse);
    c.show(
      variant: NotifyVariant.success,
      message: 'Archived',
      action: NotifyAction('Undo', () {}, undo: true),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(c.toasts, isEmpty, reason: 'timed out as usual');
    handle.dispose();
    c.dispose();
  }, semanticsEnabled: false);

  testWidgets('a held Undo toast on a phone closes from a button and from '
      "a screen reader's dismiss", (tester) async {
    final c = ToastController();
    final handle = tester.ensureSemantics();
    await _pumpHost(
      tester,
      c,
      size: const Size(400, 800),
      accessibleNavigation: true,
    );
    expect(c.holdActionable, isTrue);
    c.show(
      variant: NotifyVariant.success,
      message: 'Archived',
      action: NotifyAction('Undo', () {}, undo: true),
    );
    await tester.pumpAndSettle();
    final close = find.byIcon(Icons.close);
    expect(close, findsOneWidget);
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(c.toasts, isEmpty);

    c.show(
      variant: NotifyVariant.success,
      message: 'Archived again',
      action: NotifyAction('Undo', () {}, undo: true),
    );
    await tester.pumpAndSettle();
    SemanticsNode? node = tester.getSemantics(find.text('Archived again'));
    while (node != null &&
        !node.getSemanticsData().hasAction(SemanticsAction.dismiss)) {
      node = node.parent;
    }
    expect(node, isNotNull, reason: 'a dismiss action on the toast');
    node!.owner!.performAction(node.id, SemanticsAction.dismiss);
    await tester.pumpAndSettle();
    expect(c.toasts, isEmpty);
    handle.dispose();
    c.dispose();
  }, semanticsEnabled: false);

  // docs/keyboard.md § ⌘Z runs the newest toast's Undo outside a text field.
  testWidgets('the newest Undo shows its chord as keycaps on desktop', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final c = ToastController();
    await _pumpHost(tester, c);
    c.show(
      variant: NotifyVariant.success,
      message: 'Archived',
      action: NotifyAction('Undo', () {}, undo: true),
    );
    c.show(
      variant: NotifyVariant.error,
      message: 'Could not save',
      action: NotifyAction('View', () {}),
    );
    await tester.pumpAndSettle();
    expect(find.byType(KeyCap), findsNWidgets(2));
    expect(find.text('⌘'), findsOneWidget);
    expect(find.text('Z'), findsOneWidget);
    c.clearAll();
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
    c.dispose();
  });

  // docs/touch-targets.md: the target is gated on the platform, never the
  // viewport — a tablet is wide and still a finger.
  testWidgets('the close button is a finger\'s target on a wide tablet, '
      'and compact on desktop', (tester) async {
    final c = ToastController();
    await _pumpHost(tester, c);
    c.show(variant: NotifyVariant.error, message: 'Boom');
    await tester.pumpAndSettle();
    final tablet = tester.getSize(find.byType(IconButton));
    expect(tablet.width, greaterThanOrEqualTo(44));
    expect(tablet.height, greaterThanOrEqualTo(44));
    c.clearAll();
    await tester.pumpAndSettle();

    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await _pumpHost(tester, c);
    c.show(variant: NotifyVariant.error, message: 'Boom');
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(IconButton)).width, lessThan(44));
    c.clearAll();
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
    c.dispose();
  });

  group('ToastHost — desktop (wide)', () {
    testWidgets('stacks multiple toasts with a close button', (tester) async {
      final c = ToastController();
      await _pumpHost(tester, c);

      c.show(variant: NotifyVariant.success, message: 'First');
      c.show(variant: NotifyVariant.info, message: 'Second');
      await tester.pumpAndSettle();

      expect(find.text('First'), findsOneWidget);
      expect(find.text('Second'), findsOneWidget);
      // Each card carries a close affordance on desktop.
      expect(find.byIcon(Icons.close), findsNWidgets(2));

      c.clearAll();
      await tester.pumpAndSettle();
    });

    testWidgets('close button dismisses its toast', (tester) async {
      final c = ToastController();
      await _pumpHost(tester, c);

      c.show(variant: NotifyVariant.error, message: 'Boom');
      await tester.pumpAndSettle();
      expect(find.text('Boom'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.text('Boom'), findsNothing);
      expect(c.toasts, isEmpty);
    });

    testWidgets('close button survives mouse hover with no Overlay ancestor '
        '(regression: IconButton tooltip above the root Navigator)', (
      tester,
    ) async {
      final c = ToastController();
      await _pumpHost(tester, c);

      c.show(variant: NotifyVariant.success, message: 'Saved');
      await tester.pumpAndSettle();

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(find.byIcon(Icons.close)));
      await tester.pumpAndSettle();

      // Pre-fix this threw "No Overlay widget found" from the close
      // button's Tooltip (debug: at card build; release: on hover).
      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.close), findsOneWidget);

      c.clearAll();
      await tester.pumpAndSettle();
    });

    testWidgets('action button fires its callback and dismisses', (
      tester,
    ) async {
      var pressed = 0;
      final c = ToastController();
      await _pumpHost(tester, c);

      c.show(
        variant: NotifyVariant.error,
        message: 'Failed',
        action: NotifyAction('Retry', () => pressed++),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('RETRY'));
      await tester.pumpAndSettle();
      expect(pressed, 1);
      expect(find.text('Failed'), findsNothing);
    });

    testWidgets('hovering pauses the auto-dismiss timer', (tester) async {
      final c = ToastController();
      await _pumpHost(tester, c);

      c.show(variant: NotifyVariant.success, message: 'Saved'); // 3s
      await tester.pumpAndSettle();

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(find.text('Saved')));
      await tester.pump();

      // Past the 3s window, but the hover holds it open.
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('Saved'), findsOneWidget);

      // Move away → timer re-arms → it dismisses.
      await gesture.moveTo(const Offset(5, 5));
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('Saved'), findsNothing);
    });
  });

  /// invoiceninja/app#30 — "floating status messages ... occasionally are
  /// empty but vertically long". The card gives the message 2 lines and the
  /// detail 3, and a blank line still occupies a full line box, so blank or
  /// newline-laden strings painted an empty card up to ~2.4× the normal height.
  group('ToastHost — blank content never paints a stretched card', () {
    // One `IntrinsicHeight` per card, and it wraps the whole card body.
    Size cardSize(WidgetTester tester) =>
        tester.getSize(find.byType(IntrinsicHeight).first);

    testWidgets('a toast with nothing to say paints no card', (tester) async {
      final c = ToastController();
      await _pumpHost(tester, c);

      c.show(variant: NotifyVariant.success, message: '');
      c.show(variant: NotifyVariant.error, message: '  \n\n ', detail: '\n');
      await tester.pumpAndSettle();

      expect(find.byType(IntrinsicHeight), findsNothing);
      expect(find.byIcon(Icons.close), findsNothing, reason: 'no card chrome');
      c.clearAll();
      await tester.pumpAndSettle();
    });

    testWidgets('a blank detail leaves the card at its no-detail height', (
      tester,
    ) async {
      final c = ToastController();
      await _pumpHost(tester, c);

      c.show(
        variant: NotifyVariant.error,
        message: 'Could not save',
        detail: '\n\n\n\n',
      );
      await tester.pumpAndSettle();
      final blankDetail = cardSize(tester);

      c.clearAll();
      await tester.pumpAndSettle();
      c.show(variant: NotifyVariant.error, message: 'Could not save');
      await tester.pumpAndSettle();
      final noDetail = cardSize(tester);

      expect(blankDetail.height, noDetail.height);

      // Sanity-check the measurement: real detail lines *do* grow the card, so
      // the equality above is meaningful rather than measuring a fixed box.
      c.clearAll();
      await tester.pumpAndSettle();
      c.show(
        variant: NotifyVariant.error,
        message: 'Could not save',
        detail: 'one\ntwo\nthree',
      );
      await tester.pumpAndSettle();
      expect(cardSize(tester).height, greaterThan(noDetail.height));

      c.clearAll();
      await tester.pumpAndSettle();
    });
  });

  group('ToastHost — mobile (narrow)', () {
    testWidgets('shows a single toast with no close button', (tester) async {
      final c = ToastController();
      await _pumpHost(tester, c, size: const Size(400, 800));

      c.show(variant: NotifyVariant.info, message: 'Hello');
      await tester.pumpAndSettle();

      expect(find.text('Hello'), findsOneWidget);
      expect(find.byIcon(Icons.close), findsNothing);
      expect(find.byType(Dismissible), findsOneWidget);

      c.clearAll();
      await tester.pumpAndSettle();
    });

    testWidgets('swipe dismisses the toast', (tester) async {
      final c = ToastController();
      await _pumpHost(tester, c, size: const Size(400, 800));

      c.show(variant: NotifyVariant.info, message: 'Swipe me');
      await tester.pumpAndSettle();

      await tester.fling(find.text('Swipe me'), const Offset(500, 0), 1000);
      await tester.pumpAndSettle();
      expect(find.text('Swipe me'), findsNothing);
      expect(c.toasts, isEmpty);
    });

    testWidgets('queued toasts that auto-dismiss unseen do not linger', (
      tester,
    ) async {
      // Regression: on mobile only the newest toast is painted; older queued
      // toasts must not leak in the host's `_rendered` (or resurface as a
      // zero-size ghost) when their timers fire while off-screen.
      final c = ToastController();
      await _pumpHost(tester, c, size: const Size(400, 800));

      c.show(variant: NotifyVariant.info, message: 'A');
      c.show(variant: NotifyVariant.info, message: 'B');
      c.show(variant: NotifyVariant.info, message: 'C');
      await tester.pumpAndSettle();
      expect(find.text('C'), findsOneWidget, reason: 'newest is shown');

      // Fire every toast's 3s auto-dismiss timer.
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      expect(c.toasts, isEmpty);
      expect(find.byType(Dismissible), findsNothing, reason: 'no ghost entry');
      expect(find.text('A'), findsNothing);
      expect(find.text('B'), findsNothing);
      expect(find.text('C'), findsNothing);
    });
  });

  group('ToastHost — layering', () {
    testWidgets('renders above a full-screen barrier (hit-testable on top)', (
      tester,
    ) async {
      final c = ToastController();
      // `below` simulates a modal dialog's scrim painted under the toast host.
      await _pumpHost(
        tester,
        c,
        below: const ModalBarrier(dismissible: false, color: Colors.black54),
      );

      c.show(variant: NotifyVariant.error, message: 'On top');
      await tester.pumpAndSettle();
      expect(find.text('On top'), findsOneWidget);

      // If the barrier intercepted the tap, the close would never fire.
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.text('On top'), findsNothing);
    });
  });

  group('a wide window (invoiceninja/app#239)', () {
    Rect card(WidgetTester tester, String message) => tester.getRect(
      find
          .ancestor(
            of: find.text(message),
            matching: find.byType(IntrinsicWidth),
          )
          .first,
    );

    void undoable(ToastController c, String name, [List<String>? undone]) =>
        c.show(
          variant: NotifyVariant.success,
          message: 'Archived invoice',
          action: NotifyAction('Undo', () => undone?.add(name), undo: true),
        );

    testWidgets('toasts come up in the bottom corner, as wide as they need', (
      tester,
    ) async {
      final c = ToastController();
      await _pumpHost(tester, c);
      c.success('Saved');
      c.error('Could not save ' * 12);
      await tester.pumpAndSettle();
      final host = tester.getSize(find.byType(ToastHost));
      final first = card(tester, 'Saved');
      expect(first.bottomRight, Offset(host.width - 16, host.height - 16));
      expect(first.width, kToastMinWidth);
      // The newer one above it, in by the same edge.
      final second = card(tester, ('Could not save ' * 12).trim());
      expect(second.right, first.right);
      expect(second.bottom, lessThanOrEqualTo(first.top - 8));
      expect(second.width, kToastMaxWidth);
      c.clearAll();
      await tester.pumpAndSettle();
      c.dispose();
    });

    testWidgets('clear of what is pinned to the bottom, and in the corner', (
      tester,
    ) async {
      final c = ToastController();
      await _pumpHost(tester, c);
      c.success('Saved');
      await tester.pumpAndSettle();
      final at = card(tester, 'Saved');
      c.setBottomInset('totals', 60);
      c.setCornerInset('pill', const Offset(0, 100));
      c.setCornerInset('panel', const Offset(400, 0));
      await tester.pumpAndSettle();
      expect(card(tester, 'Saved'), at.shift(const Offset(-400, -160)));
      c.setBottomInset('totals', null);
      c.setCornerInset('pill', null);
      c.setCornerInset('panel', null);
      await tester.pumpAndSettle();
      expect(card(tester, 'Saved'), at);
      c.clearAll();
      await tester.pumpAndSettle();
      c.dispose();
    });

    testWidgets('never more than a few of them', (tester) async {
      final c = ToastController();
      await _pumpHost(tester, c);
      for (var i = 0; i < 8; i++) {
        c.info('Notice $i');
      }
      await tester.pumpAndSettle();
      expect(find.textContaining('Notice'), findsNWidgets(kToastMaxCards));
      expect(find.text('Notice 7'), findsOneWidget);

      await _pumpHost(tester, c, size: const Size(900, 400));
      await tester.pumpAndSettle();
      expect(find.textContaining('Notice'), findsOneWidget);
      c.clearAll();
      await tester.pumpAndSettle();
      c.dispose();
    });

    testWidgets('several Undos are one card, taken back one at a time', (
      tester,
    ) async {
      final c = ToastController();
      final undone = <String>[];
      await _pumpHost(tester, c);
      undoable(c, 'A', undone);
      undoable(c, 'B', undone);
      undoable(c, 'C', undone);
      await tester.pumpAndSettle();
      expect(find.text('Archived invoice'), findsOneWidget);
      expect(find.text('×3'), findsOneWidget);

      await tester.tap(find.text('UNDO'));
      await tester.tap(find.text('UNDO'));
      await tester.pump();
      expect(undone, ['C'], reason: 'a double-click takes back one');
      expect(find.text('×2'), findsOneWidget);
      expect(find.text('Archived invoice'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.text('Archived invoice'), findsNothing);
      expect(c.toasts, isEmpty);
      c.dispose();
    });

    testWidgets('a card keeps its count as it goes', (tester) async {
      final c = ToastController();
      await _pumpHost(tester, c);
      undoable(c, 'A');
      undoable(c, 'B');
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 8));
      await tester.pump(const Duration(milliseconds: 30));
      expect(find.text('×2'), findsOneWidget, reason: 'on its way out');
      await tester.pumpAndSettle();
      expect(find.text('Archived invoice'), findsNothing);
      c.dispose();
    });

    testWidgets('one that comes up under a pointer at rest still goes', (
      tester,
    ) async {
      final c = ToastController();
      await _pumpHost(tester, c);
      c.success('Saved');
      await tester.pumpAndSettle();
      final at = tester.getCenter(find.text('Saved'));
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: at);
      addTearDown(mouse.removePointer);
      await tester.pump();
      c.success('Saved');
      await tester.pumpAndSettle();
      expect(find.text('Saved'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('Saved'), findsNothing);
      c.dispose();
    });

    testWidgets('closing one under the pointer lets the rest go', (
      tester,
    ) async {
      final c = ToastController();
      await _pumpHost(tester, c);
      c.success('One');
      c.success('Two');
      await tester.pumpAndSettle();
      final close = find.descendant(
        of: find.ancestor(
          of: find.text('Two'),
          matching: find.byType(IntrinsicWidth),
        ),
        matching: find.byIcon(Icons.close),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(close));
      await tester.pump(const Duration(seconds: 10));
      expect(find.text('One'), findsOneWidget, reason: 'held');
      await tester.tap(close, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('One'), findsNothing);
      c.dispose();
    });

    testWidgets('a screen reader is told how to undo', (tester) async {
      final said = <String>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
        SystemChannels.accessibility,
        (message) async {
          final map = message as Map?;
          if (map?['type'] == 'announce') {
            said.add((map!['data'] as Map)['message'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler(SystemChannels.accessibility, null),
      );
      final c = ToastController();
      await _pumpHost(tester, c);
      undoable(c, 'A');
      await tester.pumpAndSettle();
      undoable(c, 'B');
      await tester.pumpAndSettle();
      c.runNewestUndo();
      await tester.pumpAndSettle();
      expect(said, List.filled(2, 'Archived invoice. Undo, Control Z'));
      c.clearAll();
      await tester.pumpAndSettle();
      c.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });

  group('ToastHost — right-to-left', () {
    /// The wide stack's [kToastMaxWidth] column — the box `PositionedDirectional` pins.
    Finder stack() => find.descendant(
      of: find.byType(ToastHost),
      matching: find.byWidgetPredicate(
        (w) => w is ConstrainedBox && w.constraints.maxWidth == kToastMaxWidth,
      ),
    );

    testWidgets('a wide toast sits in the bottom-LEFT (bottom-end) corner', (
      tester,
    ) async {
      // Before the conversion the host was `Positioned(right: 16)`, which pins
      // the stack to the right under every reading direction — on top of
      // the RTL content's leading edge and away from where the eye starts.
      final c = ToastController();
      await _pumpHost(tester, c, textDirection: TextDirection.rtl);

      c.show(variant: NotifyVariant.info, message: 'Saved');
      await tester.pumpAndSettle();

      final surface = tester.getSize(find.byType(ToastHost));
      final rect = tester.getRect(stack());
      expect(rect.left, 16, reason: 'end: 16 is the LEFT edge in RTL');
      expect(rect.center.dx, lessThan(surface.width / 2));
      expect(rect.bottom, surface.height - 16);

      c.clearAll();
      await tester.pumpAndSettle();
    });

    testWidgets('a wide toast slides in from the end (left) edge', (
      tester,
    ) async {
      // `SlideTransition` mirrors its horizontal offset only when handed a
      // `textDirection`; without it the card would enter from the right — the
      // far side of the screen — and travel across the content to its corner.
      final c = ToastController();
      await _pumpHost(tester, c, textDirection: TextDirection.rtl);

      c.show(variant: NotifyVariant.info, message: 'Saved');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      final midSlide = tester.getTopLeft(find.text('Saved')).dx;

      await tester.pumpAndSettle();
      final docked = tester.getTopLeft(find.text('Saved')).dx;
      expect(
        midSlide,
        lessThan(docked),
        reason: 'mid-entry the card is still offset past the end (left) edge',
      );

      c.clearAll();
      await tester.pumpAndSettle();
    });
  });
}
