import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/version.dart';
import 'package:admin/domain/companion_apps.dart';
import 'package:admin/domain/release_notes.dart';

/// The bundled release notes (docs/whats-new-dialog.md): a well-formed
/// catalog, the releases an update shows, the text the dialog prints, and
/// the store rule — an App Store build never names another platform's store.
void main() {
  // The release that carries the F-Droid bullet and the phone-app promo,
  // looked up by version so a newer release at the top doesn't move it.
  final withStoreNames = kReleaseNotes.firstWhere((r) => r.version == '5.1.16');

  group('the catalog', () {
    test('versions are unique and strictly newest first', () {
      for (var i = 1; i < kReleaseNotes.length; i++) {
        expect(
          compareSemver(kReleaseNotes[i - 1].version, kReleaseNotes[i].version),
          1,
          reason:
              '${kReleaseNotes[i - 1].version} must be newer than '
              '${kReleaseNotes[i].version}',
        );
      }
    });

    test('every bullet starts Added:, Updated: or Fixed:', () {
      for (final release in kReleaseNotes) {
        for (final item in release.items) {
          expect(
            item.kind,
            isNotNull,
            reason: '${release.version}: "${item.text}"',
          );
        }
      }
    });

    // House style: docs/release-notes.md § Release notes never use an em
    // dash. A hyphen is fine.
    test('no bullet, highlight or F-Droid changelog uses an em dash', () {
      for (final release in kReleaseNotes) {
        for (final item in release.items) {
          expect(
            '${item.text} ${item.inApp}',
            isNot(contains('—')),
            reason: release.version,
          );
        }
        for (final h in release.highlights) {
          expect(
            '${h.title} ${h.body}',
            isNot(contains('—')),
            reason: release.version,
          );
        }
      }
      final changelogs = Directory('fastlane/metadata/android/en-US/changelogs')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.txt'))
          .toList();
      expect(changelogs, isNotEmpty);
      for (final f in changelogs) {
        expect(f.readAsStringSync(), isNot(contains('—')), reason: f.path);
      }
    });

    test('no release is empty, and none leads with more than '
        '$kMaxReleaseHighlights highlights', () {
      for (final release in kReleaseNotes) {
        expect(release.items, isNotEmpty, reason: release.version);
        expect(
          release.highlights.length,
          lessThanOrEqualTo(kMaxReleaseHighlights),
          reason: release.version,
        );
      }
    });
  });

  // docs/whats-new-dialog.md § A note says which platforms it applies to.
  group('platforms', () {
    final builds = {
      ReleaseNoteSurface.ios: releaseNoteSurfaces(
        isWeb: false,
        platform: TargetPlatform.iOS,
      ),
      ReleaseNoteSurface.mac: releaseNoteSurfaces(
        isWeb: false,
        platform: TargetPlatform.macOS,
      ),
      ReleaseNoteSurface.android: releaseNoteSurfaces(
        isWeb: false,
        platform: TargetPlatform.android,
      ),
      ReleaseNoteSurface.fdroid: releaseNoteSurfaces(
        isWeb: false,
        platform: TargetPlatform.android,
        storeBuild: false,
      ),
      ReleaseNoteSurface.windows: releaseNoteSurfaces(
        isWeb: false,
        platform: TargetPlatform.windows,
      ),
      ReleaseNoteSurface.linux: releaseNoteSurfaces(
        isWeb: false,
        platform: TargetPlatform.linux,
      ),
      ReleaseNoteSurface.web: releaseNoteSurfaces(
        isWeb: true,
        platform: TargetPlatform.windows,
      ),
    };

    test('every build is exactly one platform', () {
      expect(builds.keys.toSet(), kReleaseNotePlatforms);
      builds.forEach((platform, surfaces) {
        expect(surfaces.intersection(kReleaseNotePlatforms), {platform});
      });
      for (final platform in TargetPlatform.values) {
        expect(
          releaseNoteSurfaces(
            isWeb: false,
            platform: platform,
          ).intersection(kReleaseNotePlatforms),
          hasLength(1),
          reason: platform.name,
        );
      }
    });

    test('onlyOn shows a note on those platforms alone, and hiddenOn still '
        'wins', () {
      builds.forEach((platform, surfaces) {
        bool shown(
          Set<ReleaseNoteSurface>? onlyOn, [
          Set<ReleaseNoteSurface> hiddenOn = const {},
        ]) => releaseNoteShownOn(surfaces, onlyOn: onlyOn, hiddenOn: hiddenOn);
        expect(shown(null), isTrue);
        expect(shown(kReleaseNotePlatforms), isTrue);
        expect(shown(kOnAndroid), kOnAndroid.contains(platform));
        expect(shown(kOnDesktop), kOnDesktop.contains(platform));
        expect(shown({platform}, surfaces), isFalse);
      });
    });

    test('the session\'s server alone never drops a platform\'s note', () {
      const notes = [
        ReleaseNotes(
          version: '9.0.0',
          items: [
            ReleaseNoteItem('Added: x', onlyOn: {ReleaseNoteSurface.ios}),
          ],
        ),
      ];
      for (final hosted in [true, false, null]) {
        expect(releasesForServer(notes, isHosted: hosted), hasLength(1));
      }
    });

    // The rule that keeps the filter honest: a Windows user was told about
    // Siri and the Apple Watch app in 5.1.48. Releases before 5.1.46 were
    // tagged by hand where it mattered.
    test('a note that names a platform says which platforms it is for', () {
      const phones = {ReleaseNoteSurface.ios};
      final names = {
        RegExp(
          r'\b(iPhone|iPad|iOS|Siri|Apple Watch|Dynamic Island|Live Activity|'
          r'Lock Screen|Control Center)\b',
        ): phones,
        RegExp(r'\b(Spotlight|Focus filter)\b'): {
          ReleaseNoteSurface.ios,
          ReleaseNoteSurface.mac,
        },
        RegExp(r'\b(Mac|macOS)\b'): {ReleaseNoteSurface.mac},
        RegExp(r'\bAndroid\b'): {ReleaseNoteSurface.android},
        RegExp(r'\b(Quick Settings|Wear OS)\b'): {ReleaseNoteSurface.android},
        RegExp(r'\bF-Droid\b'): {ReleaseNoteSurface.fdroid},
        RegExp(r'\bWindows\b'): {ReleaseNoteSurface.windows},
        RegExp(r'\b(Linux|Flatpak|Snap|AppImage)\b'): {
          ReleaseNoteSurface.linux,
        },
        RegExp(r'\bdesktop\b', caseSensitive: false): kOnDesktop,
        RegExp(r'\bon the web\b'): {ReleaseNoteSurface.web},
      };
      void check(String version, String text, Set<ReleaseNoteSurface>? onlyOn) {
        names.forEach((name, platforms) {
          if (!name.hasMatch(text)) return;
          expect(
            onlyOn,
            isNotNull,
            reason:
                '$version: "$text" names a platform. Set onlyOn to the '
                'platforms it applies to (kReleaseNotePlatforms if all).',
          );
          expect(
            onlyOn,
            containsAll(platforms),
            reason: '$version: "$text" is hidden on a platform it names',
          );
        });
      }

      for (final release in kReleaseNotes) {
        if (compareSemver(release.version, '5.1.46') < 0) continue;
        for (final i in release.items) {
          check(release.version, i.text, i.onlyOn);
        }
        for (final h in release.highlights) {
          check(release.version, '${h.title}. ${h.body}', h.onlyOn);
        }
      }
    });

    test('onlyOn holds platforms, and inApp keeps the bullet\'s heading', () {
      for (final release in kReleaseNotes) {
        for (final onlyOn in [
          for (final i in release.items) i.onlyOn,
          for (final h in release.highlights) h.onlyOn,
        ].nonNulls) {
          expect(onlyOn, isNotEmpty);
          expect(kReleaseNotePlatforms, containsAll(onlyOn));
        }
        for (final i in release.items) {
          if (i.inApp case final inApp?) {
            expect(ReleaseNoteItem(inApp).kind, i.kind, reason: i.text);
          }
        }
      }
    });

    test('5.1.49: each platform is shown its own features', () {
      final release = kReleaseNotes.firstWhere((r) => r.version == '5.1.49');
      Map<ReleaseNoteSurface, List<String>> titles() => {
        for (final MapEntry(key: platform, value: surfaces) in builds.entries)
          platform: [
            for (final h in release.visibleOn(surfaces).highlights) h.title,
          ],
      };
      const check = 'Time check';
      const card = 'Scan a business card';
      const spotlight = 'Find records in Spotlight';
      const tile = 'Your timer in Quick Settings';
      const move = 'Switch to Invoice Ninja';
      expect(titles(), {
        ReleaseNoteSurface.ios: [check, card, spotlight, move],
        ReleaseNoteSurface.mac: [check, spotlight, move],
        ReleaseNoteSurface.android: [check, card, tile, move],
        ReleaseNoteSurface.fdroid: [check, tile, move],
        ReleaseNoteSurface.windows: [check, move],
        ReleaseNoteSurface.linux: [check, move],
        ReleaseNoteSurface.web: [check, move],
      });
      expect(
        [
          for (final surfaces in builds.values)
            release.visibleOn(surfaces).items.length,
        ],
        [37, 35, 38, 36, 32, 31, 31],
      );
    });
  });

  group('the App Store builds (Apple guideline 2.3.10)', () {
    // Names of other mobile platforms and app marketplaces — what reviewers
    // reject in a Mac or iPhone App Store build (docs/mobile-app-promo.md).
    // Chrome too: its extension is installed from the Chrome Web Store
    // (docs/companion-apps.md).
    final forbidden = RegExp(
      r'android|google|chrome|play store|f-droid|fdroid|microsoft store|'
      r'\bsnap\b|appimage',
      caseSensitive: false,
    );

    for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
      test('${platform.name} shows nothing that names another store', () {
        final surfaces = releaseNoteSurfaces(isWeb: false, platform: platform);
        expect(surfaces, contains(ReleaseNoteSurface.appleStore));
        for (final release in kReleaseNotes) {
          final visible = release.visibleOn(surfaces);
          for (final item in visible.items) {
            // What the dialog prints: a bullet may name Android on the
            // release page and leave it out in the app (`inApp`).
            expect(
              item.displayText,
              isNot(matches(forbidden)),
              reason: item.text,
            );
          }
          for (final h in visible.highlights) {
            expect('${h.title} ${h.body}', isNot(matches(forbidden)));
          }
        }
      });
    }

    test('the web and Windows keep the F-Droid bullet', () {
      for (final surfaces in [
        releaseNoteSurfaces(isWeb: true, platform: TargetPlatform.macOS),
        releaseNoteSurfaces(isWeb: false, platform: TargetPlatform.windows),
      ]) {
        final items = withStoreNames.visibleOn(surfaces).items;
        expect(items.where((i) => i.text.contains('F-Droid')), hasLength(1));
      }
    });
  });

  test('only the builds with home-screen widgets lack withoutHomeWidgets', () {
    for (final platform in TargetPlatform.values) {
      final surfaces = releaseNoteSurfaces(isWeb: false, platform: platform);
      final hasWidgets =
          platform == TargetPlatform.iOS ||
          platform == TargetPlatform.android ||
          platform == TargetPlatform.macOS;
      expect(
        surfaces.contains(ReleaseNoteSurface.withoutHomeWidgets),
        !hasWidgets,
        reason: platform.name,
      );
    }
    expect(
      releaseNoteSurfaces(isWeb: true, platform: TargetPlatform.android),
      contains(ReleaseNoteSurface.withoutHomeWidgets),
    );
  });

  test('the phone apps are not pitched the phone app', () {
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      final visible = withStoreNames.visibleOn(
        releaseNoteSurfaces(isWeb: false, platform: platform),
      );
      expect(
        visible.highlights.where((h) => h.target is ReleaseHighlightMobileApp),
        isEmpty,
      );
      expect(
        visible.items.where((i) => i.text.contains('Get the phone app')),
        isEmpty,
      );
    }
  });

  test('the companion-app highlights: WordPress everywhere, Chrome only off '
      'the App Store and the phones', () {
    final release = kReleaseNotes.firstWhere((r) => r.version == '5.1.24');
    List<CompanionApp> apps(Set<ReleaseNoteSurface> surfaces) => [
      for (final h in release.visibleOn(surfaces).highlights)
        if (h.target case ReleaseHighlightCompanionApp(:final app)) app,
    ];
    for (final platform in TargetPlatform.values) {
      final surfaces = releaseNoteSurfaces(isWeb: false, platform: platform);
      final chrome =
          platform == TargetPlatform.windows ||
          platform == TargetPlatform.linux ||
          platform == TargetPlatform.fuchsia;
      expect(apps(surfaces), [
        CompanionApp.wordPress,
        if (chrome) CompanionApp.chromeExtension,
      ], reason: platform.name);
    }
    expect(
      apps(releaseNoteSurfaces(isWeb: true, platform: TargetPlatform.macOS)),
      [CompanionApp.wordPress, CompanionApp.chromeExtension],
    );
  });

  group('releaseNoteDisplayText', () {
    test('drops the prefix and issue links, keeps other link text, and '
        'strips backticks', () {
      expect(
        releaseNoteDisplayText(
          'Fixed: Very large amounts no longer lose cents '
          '[#176](https://github.com/invoiceninja/app/issues/176)',
        ),
        'Very large amounts no longer lose cents',
      );
      expect(
        releaseNoteDisplayText(
          'Added: See [the docs](https://example.com) and press `R`',
        ),
        'See the docs and press R',
      );
    });

    test('maps each prefix to its heading', () {
      expect(const ReleaseNoteItem('Added: x').kind, ReleaseNoteKind.added);
      expect(const ReleaseNoteItem('Updated: x').kind, ReleaseNoteKind.updated);
      expect(const ReleaseNoteItem('Fixed: x').kind, ReleaseNoteKind.fixed);
      expect(const ReleaseNoteItem('Changed: x').kind, isNull);
    });
  });

  group('releasesToShow', () {
    ReleaseNotes release(String v, {bool appleOnly = false}) => ReleaseNotes(
      version: v,
      items: [
        ReleaseNoteItem(
          'Added: $v',
          hiddenOn: appleOnly ? const {ReleaseNoteSurface.appleStore} : {},
        ),
      ],
    );
    final catalog = [
      for (final v in ['1.0.9', '1.0.8', '1.0.7', '1.0.6', '1.0.5', '1.0.4'])
        release(v),
      release('1.0.3', appleOnly: true),
      release('1.0.2'),
    ];
    List<String> show(
      String? seen,
      String current, {
      Set<ReleaseNoteSurface> surfaces = const {},
    }) => [
      for (final r in releasesToShow(
        seen: seen,
        current: current,
        surfaces: surfaces,
        catalog: catalog,
      ))
        r.version,
    ];

    test('an install that predates the record gets the newest release this '
        'build carries — not the whole history', () {
      expect(show(null, '1.0.9'), ['1.0.9']);
      // A build bumped past its notes still has the last ones.
      expect(show(null, '1.0.10'), ['1.0.9']);
    });

    test('an update shows what came after the version it was on, newest '
        'first, and no release newer than this build', () {
      expect(show('1.0.6', '1.0.8'), ['1.0.8', '1.0.7']);
      expect(show('1.0.8', '1.0.8'), isEmpty);
    });

    test('a long catch-up stops at $kMaxReleasesShown releases', () {
      expect(show('1.0.2', '1.0.9'), hasLength(kMaxReleasesShown));
      expect(show('1.0.2', '1.0.9').first, '1.0.9');
    });

    test('a release the surface empties is dropped', () {
      expect(show('1.0.2', '1.0.4', surfaces: const {}), ['1.0.4', '1.0.3']);
      expect(
        show('1.0.2', '1.0.4', surfaces: const {ReleaseNoteSurface.appleStore}),
        ['1.0.4'],
      );
    });
  });

  group('whatsNewHighlights', () {
    ReleaseHighlight h(String title, {bool major = false, String? path}) =>
        ReleaseHighlight(
          icon: Icons.star,
          title: title,
          body: title,
          target: path == null ? null : ReleaseHighlightRoute(path),
          major: major,
        );
    ReleaseNotes release(String v, List<ReleaseHighlight> highlights) =>
        ReleaseNotes(version: v, highlights: highlights, items: const []);
    List<String> titles(
      List<ReleaseNotes> releases, {
      bool Function(ReleaseHighlightTarget)? reachable,
    }) => [
      for (final x in whatsNewHighlights(
        releases,
        reachable: reachable ?? (_) => true,
      ))
        x.title,
    ];

    test('key features lead; otherwise a release keeps its own order', () {
      expect(
        titles([
          release('1.0.2', [h('a'), h('b', major: true), h('c')]),
        ]),
        ['b', 'a', 'c'],
      );
      expect(
        titles([
          release('1.0.2', [h('a'), h('b'), h('c')]),
        ]),
        ['a', 'b', 'c'],
      );
    });

    test('a catch-up leads with the key features of every release, before '
        'the newest release\'s smaller ones', () {
      final releases = [
        release('1.0.4', [h('new 1'), h('new 2'), h('new 3')]),
        release('1.0.3', [h('key 3', major: true), h('minor 3')]),
        release('1.0.2', [
          h('key 2a', major: true),
          h('key 2b', major: true),
          h('minor 2'),
        ]),
      ];
      expect(titles(releases), ['key 3', 'key 2a', 'key 2b', 'new 1', 'new 2']);
    });

    test('stops at $kMaxReleaseHighlights, and leaves out what this user '
        'cannot open', () {
      final releases = [
        release('1.0.3', [
          for (var i = 0; i < 4; i++) h('key 3.$i', major: true),
        ]),
        release('1.0.2', [
          h('key 2', major: true, path: '/hidden'),
          h('key 2b', major: true),
          h('minor 2'),
        ]),
      ];
      final shown = titles(
        releases,
        reachable: (t) => t is! ReleaseHighlightRoute || t.path != '/hidden',
      );
      expect(shown, hasLength(kMaxReleaseHighlights));
      expect(shown, isNot(contains('key 2')));
      expect(shown.last, 'key 2b');
    });

    // The case that prompted the rule, pinned to its versions so newer
    // releases at the top of the catalog don't move it.
    test('5.1.15 to 5.1.19 leads with the key features of 5.1.16 and 5.1.17, '
        'not only the small changes of 5.1.19', () {
      final releases = releasesToShow(
        seen: '5.1.15',
        current: '5.1.19',
        surfaces: const {},
      );
      expect(
        whatsNewHighlights(
          releases,
          reachable: (_) => true,
        ).map((x) => x.title),
        [
          'An Activity timeline',
          'Reports, rebuilt',
          'A Documents list',
          'Project analytics',
          'Search that ignores accents',
        ],
      );
    });
  });

  test('surfaces: the web is no App Store build, even on a Mac or iPhone', () {
    // No App Store, no phone — and no home-screen widgets.
    expect(releaseNoteSurfaces(isWeb: true, platform: TargetPlatform.iOS), {
      ReleaseNoteSurface.web,
      ReleaseNoteSurface.withoutHomeWidgets,
      ReleaseNoteSurface.withoutCardPayments,
    });
    expect(releaseNoteSurfaces(isWeb: false, platform: TargetPlatform.linux), {
      ReleaseNoteSurface.linux,
      ReleaseNoteSurface.withoutHomeWidgets,
      ReleaseNoteSurface.withoutCardPayments,
    });
    expect(
      releaseNoteSurfaces(isWeb: false, platform: TargetPlatform.android),
      {ReleaseNoteSurface.android, ReleaseNoteSurface.nativePhone},
    );
  });

  test('only the store builds of the phone apps take cards in person', () {
    for (final platform in TargetPlatform.values) {
      final phone =
          platform == TargetPlatform.android || platform == TargetPlatform.iOS;
      expect(
        releaseNoteSurfaces(
          isWeb: false,
          platform: platform,
        ).contains(ReleaseNoteSurface.withoutCardPayments),
        !phone,
        reason: platform.name,
      );
    }
    expect(
      releaseNoteSurfaces(
        isWeb: false,
        platform: TargetPlatform.android,
        storeBuild: false,
      ),
      contains(ReleaseNoteSurface.withoutCardPayments),
      reason: 'the F-Droid build has no Stripe SDK',
    );
  });

  group('releasesForServer', () {
    const releases = [
      ReleaseNotes(
        version: '9.0.1',
        highlights: [
          ReleaseHighlight(
            icon: Icons.cloud_outlined,
            title: 'Hosted only',
            body: 'b',
            hiddenOn: {ReleaseNoteSurface.selfHosted},
          ),
          ReleaseHighlight(
            icon: Icons.dns_outlined,
            title: 'Self-hosted only',
            body: 'b',
            hiddenOn: {ReleaseNoteSurface.hosted},
          ),
        ],
        items: [
          ReleaseNoteItem('Added: everyone'),
          ReleaseNoteItem(
            'Added: hosted only',
            hiddenOn: {ReleaseNoteSurface.selfHosted},
          ),
        ],
      ),
      ReleaseNotes(
        version: '9.0.0',
        items: [
          ReleaseNoteItem(
            'Fixed: self-hosted only',
            hiddenOn: {ReleaseNoteSurface.hosted},
          ),
        ],
      ),
    ];

    test('a hosted session reads the hosted notes and none of the rest', () {
      final r = releasesForServer(releases, isHosted: true);
      expect(r.map((e) => e.version), ['9.0.1']);
      expect(r.single.highlights.map((h) => h.title), ['Hosted only']);
      expect(r.single.items.map((i) => i.text), [
        'Added: everyone',
        'Added: hosted only',
      ]);
    });

    test('a self-hosted session reads the self-hosted notes', () {
      final r = releasesForServer(releases, isHosted: false);
      expect(r.map((e) => e.version), ['9.0.1', '9.0.0']);
      expect(r.first.highlights.map((h) => h.title), ['Self-hosted only']);
      expect(r.first.items.map((i) => i.text), ['Added: everyone']);
    });

    test(
      'with no session, a note limited to one server is shown to neither',
      () {
        final r = releasesForServer(releases, isHosted: null);
        expect(r.map((e) => e.version), ['9.0.1']);
        expect(r.single.highlights, isEmpty);
        expect(r.single.items.map((i) => i.text), ['Added: everyone']);
      },
    );
  });

  test('no build surface is a server surface', () {
    for (final web in [true, false]) {
      for (final platform in TargetPlatform.values) {
        expect(
          releaseNoteSurfaces(isWeb: web, platform: platform).intersection({
            ReleaseNoteSurface.hosted,
            ReleaseNoteSurface.selfHosted,
          }),
          isEmpty,
          reason: 'hosted / self-hosted come from the session, not the build',
        );
      }
    }
  });
}
