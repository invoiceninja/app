import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/entity_modules.dart';
import 'package:admin/domain/entity_registry.dart';
import 'package:admin/l10n/supported_locales.dart';
import 'package:admin/ui/features/shell/widgets/sidebar_menu_entries.dart';

import '../_localization_helper.dart';

/// Two rows of the same name can't be told apart: Italian called both Tasks
/// and Activity "Attività" (invoiceninja/app#256).
void main() {
  final en = {...pendingStrings(), ...enStrings()};
  final keys = {
    for (final spec in kSidebarMenuFixedSpecs) spec.labelKey,
    for (final m in [...kWiredEntityModules, ...kDisabledEntityModules])
      if (m.sidebarSection == SidebarSection.top) m.labelKey,
  };

  Map<String, Object?> read(String path) => File(path).existsSync()
      ? (jsonDecode(File(path).readAsStringSync()) as Map).cast()
      : const {};

  test('covers the whole menu', () {
    expect(keys, containsAll(['tasks', 'activity_menu_label', 'dashboard']));
  });

  for (final locale in kSupportedLocales.map(localeKey)) {
    test('$locale: no two menu rows share a name', () {
      final bundle = read('assets/i18n/$locale.json');
      final overlay = read('assets/i18n/_app_pending_$locale.json');
      String label(String key) {
        final own = bundle[key];
        if (own is String && own.trim().isNotEmpty && own != en[key]) {
          return own;
        }
        final value = overlay[key] ?? own ?? en[key];
        return value is String && value.trim().isNotEmpty ? value : en[key]!;
      }

      final byName = <String, List<String>>{};
      for (final key in keys) {
        byName.putIfAbsent(label(key).trim().toLowerCase(), () => []).add(key);
      }
      byName.removeWhere((_, keys) => keys.length < 2);
      expect(byName, isEmpty);
    });
  }
}
