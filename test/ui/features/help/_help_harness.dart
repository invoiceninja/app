import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/help_panel_controller.dart';
import 'package:admin/app/legacy_material_theme.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/repositories/help_repository.dart';
import 'package:admin/data/services/help/help_guide_client.dart';
import 'package:admin/l10n/localization.dart';

const kHelpTestBase = 'https://guide.example.test';

/// The guide's answer for the Tasks timer, as the local guide serves it.
Map<String, Object?> helpAnswerFixture({bool exact = true}) {
  final json =
      jsonDecode(
            File('test/fixtures/help/tasks_track_time.json').readAsStringSync(),
          )
          as Map<String, Object?>;
  return {...json, 'exact': exact, if (!exact) 'topic': 'tasks.weekly'};
}

/// A guide that answers every topic with [answer] (404 when null), searches
/// with one hit, and records every request.
class FakeGuide {
  FakeGuide({Map<String, Object?>? answer, this.online = true})
    : answer = answer ?? helpAnswerFixture();

  Map<String, Object?>? answer;
  bool online;
  final List<http.Request> requests = [];

  late final http.Client client = MockClient((request) async {
    requests.add(request);
    if (!online) throw const SocketException('offline');
    final path = request.url.path;
    if (path.endsWith('/feedback')) return http.Response('', 204);
    if (path.endsWith('/search.json')) {
      return _json(
        jsonEncode({
          'results': [
            {
              'title': 'Tasks',
              'heading': 'Timers everywhere',
              'url': '/docs/tasks/#timers-everywhere',
              'snippet': 'Click the <mark>timer</mark> in the menu bar …',
            },
          ],
        }),
        200,
      );
    }
    if (path.endsWith('/bundle.json')) return http.Response('', 404);
    final a = answer;
    if (a == null) return http.Response('not found', 404);
    return _json(jsonEncode(a), 200, headers: {'etag': '"1"'});
  });

  HelpRepository repository({HelpOfflineSource? offline}) => HelpRepository(
    HelpGuideClient(baseUrl: () => kHelpTestBase, httpClient: client),
    offline: offline,
  );

  HelpPanelController controller({HelpOfflineSource? offline}) =>
      HelpPanelController(
        repository: repository(offline: offline),
        app: () => 'desktop',
      );
}

/// English, or Arabic over English — the app's real bundles.
class HelpTestLocalizations extends LocalizationsDelegate<Localization> {
  const HelpTestLocalizations(this.arabic);

  final bool arabic;

  static Map<String, String> _read(String name) {
    final f = File('assets/i18n/$name.json');
    if (!f.existsSync()) return const {};
    final json = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    return {
      for (final e in json.entries)
        if (e.value is String && !e.key.startsWith('_'))
          e.key: e.value as String,
    };
  }

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<Localization> load(Locale locale) {
    final en = _read('en');
    final pending = _read('_app_pending');
    if (!arabic) {
      return SynchronousFuture(
        Localization.forTesting(strings: en, pending: pending),
      );
    }
    return SynchronousFuture(
      Localization.forTesting(
        strings: _read('ar'),
        localePending: _read('_app_pending_ar'),
        fallback: en,
        pending: pending,
      ),
    );
  }

  @override
  bool shouldReload(LocalizationsDelegate<Localization> old) => false;
}

/// The app's theme for a [brightness], at its default palettes.
ThemeData helpTestTheme(Brightness brightness) => buildInTheme(
  brightness == Brightness.dark ? InTheme.darkEspresso : InTheme.lightSand,
);

/// A material app around [child] with the real theme and strings.
Widget helpTestApp(
  Widget child, {
  Brightness brightness = Brightness.light,
  bool arabic = false,
}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: helpTestTheme(brightness),
  locale: arabic ? const Locale('ar') : const Locale('en'),
  localizationsDelegates: [
    HelpTestLocalizations(arabic),
    ...GlobalMaterialLocalizations.delegates,
    ...kLegacyMaterialLocalizationsDelegates,
  ],
  supportedLocales: const [Locale('en'), Locale('ar')],
  home: Directionality(
    textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
    child: child,
  ),
);

/// The bundled fonts (and the SDK's icon font), so a render shows words and
/// glyphs rather than boxes.
Future<void> loadHelpTestFonts() async {
  final fonts = [
    (kSansFontFamily, 'assets/fonts/InterTight.ttf'),
    (kMonoFontFamily, 'assets/fonts/JetBrainsMono.ttf'),
    ('Noto Sans Arabic', 'assets/fonts/NotoSansArabic.ttf'),
  ];
  final flutter = Platform.environment['FLUTTER_ROOT'];
  if (flutter != null) {
    final icons = File(
      '$flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (icons.existsSync()) fonts.add(('MaterialIcons', icons.path));
  }
  for (final (family, path) in fonts) {
    final loader = FontLoader(family)
      ..addFont(File(path).readAsBytes().then((b) => ByteData.view(b.buffer)));
    await loader.load();
  }
}

/// A JSON body as the guide sends it: UTF-8, with its charset.
http.Response _json(String body, int status, {Map<String, String>? headers}) =>
    http.Response.bytes(
      utf8.encode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8', ...?headers},
    );
