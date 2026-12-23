import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';

/// The muted ink is text: client names, times, paid amounts, a form's help
/// lines. It read 3.3-4.4:1 in every preset, under the 4.5:1 Android and WCAG
/// ask of small text (docs/muted-text-contrast.md).
void main() {
  final presets = <String, InTheme>{
    for (final v in LightVariant.values) 'light ${v.name}': v.tokens,
    for (final v in DarkVariant.values) 'dark ${v.name}': v.tokens,
  };

  for (final MapEntry(key: name, value: t) in presets.entries) {
    group(name, () {
      final grounds = <String, Color>{
        'bg': t.bg,
        'surface': t.surface,
        // A field's fill too.
        'surfaceAlt': t.surfaceAlt,
        'draftSoft': t.draftSoft,
        // A selected row, and an amber banner.
        'accentSoft': t.accentSoft,
        'warningSoft': t.warningSoft,
        // A row under the pointer.
        'rowWash on bg': Color.alphaBlend(t.rowWash, t.bg),
        'rowWash on surface': Color.alphaBlend(t.rowWash, t.surface),
      };

      for (final MapEntry(key: ground, value: color) in grounds.entries) {
        test('ink3 on $ground clears 4.5:1', () {
          final ratio = colorContrast(t.ink3, color);
          expect(
            ratio,
            greaterThanOrEqualTo(4.5),
            reason: '$name: ${ratio.toStringAsFixed(2)}:1',
          );
        });
      }

      test('an Archived label (draft on draftSoft) clears 4.5:1', () {
        expect(colorContrast(t.draft, t.draftSoft), greaterThanOrEqualTo(4.5));
      });

      test('ink3 stays between ink2 and ink4', () {
        double onCard(Color c) => colorContrast(c, t.surface);
        expect(onCard(t.ink2), greaterThan(onCard(t.ink3) * 1.4));
        expect(onCard(t.ink3), greaterThan(onCard(t.ink4) * 1.4));
      });
    });
  }
}
