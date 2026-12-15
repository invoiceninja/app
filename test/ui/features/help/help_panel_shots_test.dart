import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/docs_links.dart';
import 'package:admin/app/help_panel_controller.dart';
import 'package:admin/ui/features/help/help_panel.dart';
import 'package:admin/ui/features/help/open_help.dart';

import '_help_harness.dart';

/// Renders the help panel as the approved mockup lays it out — docked beside
/// a desktop window's content, and a phone's bottom sheet — in light, dark
/// and Arabic (right to left), with the real fonts.
///
/// Off by default (it writes PNGs). To look:
///
/// ```sh
/// HELP_SHOTS_DIR=/tmp/help-panel flutter test test/ui/features/help/help_panel_shots_test.dart
/// ```
///
/// Each run also checks the layout: nothing overflows at either width.
void main() {
  final out = Platform.environment['HELP_SHOTS_DIR'];

  setUpAll(loadHelpTestFonts);
  setUp(() => debugSetGuideBaseUrl(kHelpTestBase));
  tearDown(() => debugSetGuideBaseUrl(null));

  Future<void> shoot(
    WidgetTester tester, {
    required String name,
    required Size size,
    required Widget Function(HelpPanelController c) build,
    Brightness brightness = Brightness.light,
    bool arabic = false,
  }) async {
    tester.view.physicalSize = Size(size.width * 2, size.height * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final controller = FakeGuide().controller()..open('tasks');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      helpTestApp(
        RepaintBoundary(key: const ValueKey('shot'), child: build(controller)),
        brightness: brightness,
        arabic: arabic,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    if (out == null) return;
    await expectLater(
      find.byKey(const ValueKey('shot')),
      matchesGoldenFile('_shots/$name.png'),
    );
  }

  for (final (variant, brightness, arabic) in [
    ('light', Brightness.light, false),
    ('dark', Brightness.dark, false),
    ('arabic', Brightness.light, true),
  ]) {
    testWidgets(
      'desktop, $variant',
      (tester) => shoot(
        tester,
        name: 'desktop-$variant',
        size: const Size(1180, 760),
        brightness: brightness,
        arabic: arabic,
        build: (c) => _DesktopWindow(controller: c),
      ),
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }
  for (final (variant, brightness) in [
    ('light', Brightness.light),
    ('dark', Brightness.dark),
  ]) {
    testWidgets(
      'phone, $variant',
      (tester) => shoot(
        tester,
        name: 'phone-$variant',
        size: const Size(390, 844),
        brightness: brightness,
        build: (c) => _PhoneScreen(controller: c),
      ),
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  tearDownAll(() {
    // Copy the renders out of the test tree, then remove them.
    if (out == null) return;
    final shots = Directory('test/ui/features/help/_shots');
    if (!shots.existsSync()) return;
    Directory(out).createSync(recursive: true);
    for (final f in shots.listSync().whereType<File>()) {
      f.copySync('$out/${f.uri.pathSegments.last}');
    }
    shots.deleteSync(recursive: true);
    final failures = Directory('test/ui/features/help/failures');
    if (failures.existsSync()) failures.deleteSync(recursive: true);
  });
}

/// A stand-in for the app around the panel: the rail, the Tasks list and its
/// header with the **?**, as the mockup draws them. Only the panel is real.
class _DesktopWindow extends StatelessWidget {
  const _DesktopWindow({required this.controller});

  final HelpPanelController controller;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return Material(
      color: t.bg,
      child: Row(
        children: [
          Container(
            width: 190,
            color: t.rail,
            padding: const EdgeInsetsDirectional.fromSTEB(10, 14, 10, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (label, on) in [
                  ('Oakridge Electrical', false),
                  ('Dashboard', false),
                  ('Clients', false),
                  ('Invoices', false),
                  ('Payments', false),
                  ('Tasks', true),
                  ('Expenses', false),
                  ('Reports', false),
                ])
                  Container(
                    margin: const EdgeInsetsDirectional.only(bottom: 2),
                    padding: const EdgeInsetsDirectional.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: on ? t.railInk.withValues(alpha: 0.12) : null,
                      borderRadius: BorderRadius.circular(InRadii.r1),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(color: t.railInk, fontSize: 13),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(child: _TasksPage(compact: false)),
          SizedBox(
            width: 400,
            child: HelpPanelHost(controller: controller, overContent: false),
          ),
        ],
      ),
    );
  }
}

class _PhoneScreen extends StatelessWidget {
  const _PhoneScreen({required this.controller});

  final HelpPanelController controller;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return Material(
      color: t.bg,
      child: Stack(
        children: [
          const Positioned.fill(
            child: SafeArea(child: _TasksPage(compact: true)),
          ),
          const Positioned.fill(child: ColoredBox(color: Colors.black38)),
          Align(
            alignment: Alignment.bottomCenter,
            child: FractionallySizedBox(
              heightFactor: 0.78,
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(22),
                ),
                child: HelpPanel(
                  controller: controller,
                  sheet: true,
                  onClose: controller.close,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TasksPage extends StatelessWidget {
  const _TasksPage({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final rows = const [
      ('Kitchen lighting install', 'Maple Street Bakery', '1:24:13'),
      ('Panel upgrade', 'Riverside Dental', '0:45:00'),
      ('EV charger install', 'Greenleaf Lofts', '3:10:00'),
      ('Outdoor lighting repair', 'Harbor Marina', '2:05:00'),
    ];
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(20, 16, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                'Tasks',
                style: TextStyle(
                  color: t.ink,
                  fontSize: compact ? 26 : 19,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              const HelpButton(),
              if (!compact) ...[
                const SizedBox(width: 8),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(64, 34),
                  ),
                  onPressed: () {},
                  child: const Text('+ New task'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          for (final (task, client, time) in rows)
            Container(
              margin: const EdgeInsetsDirectional.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: t.surface,
                border: Border.all(color: t.border),
                borderRadius: BorderRadius.circular(InRadii.r2),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          task,
                          style: TextStyle(
                            color: t.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(client, style: TextStyle(color: t.ink3)),
                      ],
                    ),
                  ),
                  Text(
                    time,
                    style: TextStyle(
                      color: t.ink2,
                      fontFamily: kMonoFontFamily,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
