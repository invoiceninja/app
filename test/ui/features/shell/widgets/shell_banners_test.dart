import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/services/connectivity_watcher.dart';
import 'package:admin/ui/core/widgets/offline_banner.dart';
import 'package:admin/ui/features/shell/widgets/shell_banners.dart';

import '../../../../_localization_helper.dart';

/// The top safe inset is paid once: by the offline strip while it shows,
/// by the screen's app bar while it does not. On a phone the strip paid it
/// and the app bar paid it again, a blank band the height of the status bar
/// under the strip (the user guide's offline shots, 2026-12-18).
void main() {
  const statusBar = 47.0;

  Future<StreamController<bool>> pump(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(top: statusBar, bottom: 34);
    addTearDown(tester.view.reset);
    final online = StreamController<bool>.broadcast();
    addTearDown(online.close);
    await tester.pumpWidget(
      Provider<Services>.value(
        value: _Services(_Connectivity(online.stream)),
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: ShellBanners(
            banners: const [OfflineBanner()],
            child: Scaffold(
              appBar: AppBar(title: const Text('Clients')),
              body: const _Probe(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return online;
  }

  Rect appBar(WidgetTester tester) => tester.getRect(find.byType(AppBar));

  testWidgets('online, the app bar pays the status bar', (tester) async {
    final online = await pump(tester);
    online.add(true);
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.wifi_off), findsNothing);
    expect(appBar(tester).top, 0);
    expect(appBar(tester).height, kToolbarHeight + statusBar);
  });

  testWidgets('offline, the strip pays it and the app bar sits right under '
      'the strip, with no band', (tester) async {
    final online = await pump(tester);
    online.add(false);
    await tester.pump();
    await tester.pump();
    final strip = tester.getRect(find.byType(OfflineBanner));
    expect(find.byIcon(Icons.wifi_off), findsOneWidget);
    expect(strip.top, 0);
    // The strip's content sits below the status bar.
    expect(
      tester.getRect(find.byIcon(Icons.wifi_off)).top,
      greaterThan(statusBar),
    );
    expect(appBar(tester).top, strip.bottom);
    expect(appBar(tester).height, kToolbarHeight);
    // The bottom inset is left alone.
    final body = tester.element(find.byType(_Probe));
    expect(MediaQuery.paddingOf(body).bottom, 34);
  });

  testWidgets('the screen is kept, not rebuilt from scratch, as the strip '
      'comes and goes', (tester) async {
    final online = await pump(tester);
    online.add(false);
    await tester.pump();
    await tester.pump();
    online.add(true);
    await tester.pump();
    await tester.pump();
    online.add(false);
    await tester.pump();
    await tester.pump();
    expect(appBar(tester).height, kToolbarHeight);
    expect(_Probe.created, 1);
  });

  test('both shell layouts put their strips in ShellBanners', () {
    final source = File(
      'lib/ui/features/shell/scaffold_with_nav.dart',
    ).readAsStringSync();
    final banners = RegExp(
      r'ShellBanners\(\s*banners: \[[^\]]*OfflineBanner\(',
    ).allMatches(source);
    expect(banners, hasLength(2));
    expect(RegExp(r'OfflineBanner\(').allMatches(source), hasLength(2));
  });

  setUp(() => _Probe.created = 0);
}

class _Probe extends StatefulWidget {
  const _Probe();

  static int created = 0;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void initState() {
    super.initState();
    _Probe.created++;
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

class _Connectivity implements ConnectivityWatcher {
  _Connectivity(this.isOnlineStream);

  @override
  final Stream<bool> isOnlineStream;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('touched ${invocation.memberName}');
}

class _Services implements Services {
  _Services(this.connectivity);

  @override
  final ConnectivityWatcher connectivity;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('touched ${invocation.memberName}');
}
