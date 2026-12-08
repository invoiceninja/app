import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/release_notes.dart';
import 'package:admin/domain/welcome_content.dart';
import 'package:admin/ui/features/settings/settings_search_catalog.dart';

/// A highlight about one setting opens that setting. "Keep all data on this
/// device" opened Device Settings on its first tab, four away from it.
void main() {
  final highlights = [
    for (final release in kReleaseNotes)
      for (final h in release.highlights)
        if (h.target case final ReleaseHighlightRoute target)
          (title: '${release.version}: ${h.title}', target: target),
  ];

  test('the setting a highlight names is on the page it opens', () {
    final named = highlights.where((h) => h.target.setting != null);
    expect(named, isNotEmpty);
    for (final (:title, :target) in named) {
      expect(
        settingsHitFor(target.path, target.setting!),
        isNotNull,
        reason: title,
      );
    }
    expect(
      settingsHitFor('/settings/device_settings', 'keep_all_data')!.route,
      '/settings/device_settings/data',
    );
  });

  test(
    'a highlight that opens a settings page with tabs names the setting',
    () {
      // About the page, or its first tab, as a whole.
      const wholePage = {
        'Your look follows you',
        'Device Settings, redesigned',
        'Device Settings in tabs',
      };
      final tabbed = {
        for (final s in kSettingsSections)
          if ((kSettingsSearchCatalog[s.slug]?.length ?? 0) > 1) s.route,
      };
      for (final (:title, :target) in highlights) {
        if (!tabbed.contains(target.path)) continue;
        if (wholePage.any(title.endsWith)) continue;
        expect(target.setting, isNotNull, reason: title);
      }
      for (final item in [
        ...kWelcomeGetStarted,
        ...kWelcomeWhatsChanged,
        ...kWelcomeCantFind,
      ]) {
        final action = item.action;
        if (action is! WelcomeRoute || item.id == 'yours') continue;
        expect(tabbed, isNot(contains(action.path)), reason: item.id);
      }
    },
  );
}
