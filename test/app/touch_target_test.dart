import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/ui/core/list/entity_list_constants.dart';

/// docs/touch-targets.md § 48 on Android, 44 elsewhere.
void main() {
  T on<T>(TargetPlatform platform, T Function() read) {
    debugDefaultTargetPlatformOverride = platform;
    try {
      return read();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  test('48 on Android, 44 on every other platform', () {
    for (final platform in TargetPlatform.values) {
      expect(
        on(platform, () => InSizes.touchTarget),
        platform == TargetPlatform.android ? 48 : 44,
        reason: platform.name,
      );
    }
  });

  test('the sidebar, a field and a wide header keep 44', () {
    expect(InSizes.headerTarget, 44);
    expect(InSizes.headerTarget, lessThanOrEqualTo(InSizes.headerRow));
    expect(InSizes.sidebarTouchTarget, 44);
    expect(InSizes.fieldTarget, 44);
  });

  test('a list row\'s buttons and the slot that holds them grow together', () {
    expect(on(TargetPlatform.android, actionButtonSize), 48);
    expect(on(TargetPlatform.android, colWMoreMenu), 48 + 8 + 48);
    expect(on(TargetPlatform.iOS, actionButtonSize), 44);
    expect(on(TargetPlatform.iOS, colWMoreMenu), 44 + 8 + 44);
    expect(on(TargetPlatform.macOS, actionButtonSize), 32);
    expect(on(TargetPlatform.macOS, colWMoreMenu), 80);
  });
}
