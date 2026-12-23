import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/services/home_widget_bridge.dart';
import 'package:admin/domain/home_widgets/widget_snapshot.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';

/// Search keys for the settings sidebar search. Colocated with the section so
/// adding a field updates both ends in one place (see
/// `search_catalog_consistency_test`).
const kHomeWidgetsSearchKeys = <String>['widget_settings_section'];

/// Whether [HomeWidgetsSection] renders — and so whether settings search
/// offers its keys: only where there are home-screen widgets.
bool homeWidgetsSectionShown() =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.macOS);

/// Device Settings card for the home-screen widgets
/// (docs/home-screen-widgets.md): how to add one, and — on Android, where an
/// app may ask the launcher — a button per widget that places it.
///
/// A widget is placed from the home screen, never from the app, so without
/// this nothing in the app says they exist.
class HomeWidgetsSection extends StatefulWidget {
  const HomeWidgetsSection({super.key, this.bridge});

  /// Injected by tests; the app's own channel otherwise.
  final HomeWidgetBridge? bridge;

  @override
  State<HomeWidgetsSection> createState() => _HomeWidgetsSectionState();
}

class _HomeWidgetsSectionState extends State<HomeWidgetsSection> {
  late final HomeWidgetBridge _bridge = widget.bridge ?? HomeWidgetBridge();

  Future<void> _pin(WidgetKind kind) async {
    final asked = await _bridge.pin(kind);
    if (!mounted || asked) return;
    // The launcher can't take one from an app: say how to add it by hand.
    Notify.info(context, context.tr('widget_pin_unsupported'));
  }

  @override
  Widget build(BuildContext context) {
    if (!homeWidgetsSectionShown()) return const SizedBox.shrink();
    final android = defaultTargetPlatform == TargetPlatform.android;
    return FormSection(
      title: context.tr('widget_settings_section'),
      description: context.tr('widget_settings_section_help'),
      children: [
        Text(
          context.tr(switch (defaultTargetPlatform) {
            TargetPlatform.android => 'widget_settings_help_android',
            TargetPlatform.macOS => 'widget_settings_help_macos',
            _ => 'widget_settings_help_ios',
          }),
          style: TextStyle(color: context.inTheme.ink2, height: 1.4),
        ),
        if (android)
          Wrap(
            spacing: InSpacing.xl,
            runSpacing: InSpacing.md(context),
            children: [
              for (final (kind, key, icon) in const [
                (
                  WidgetKind.snapshot,
                  'widget_add_snapshot',
                  Icons.insights_outlined,
                ),
                (
                  WidgetKind.attention,
                  'widget_add_attention',
                  Icons.priority_high_outlined,
                ),
                (WidgetKind.timer, 'widget_add_timer', Icons.timer_outlined),
              ])
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    HomeWidgetPicture(kind),
                    SizedBox(width: InSpacing.md(context)),
                    Flexible(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(64, 40),
                        ),
                        onPressed: () => unawaited(_pin(kind)),
                        icon: Icon(icon, size: 18),
                        label: Text(context.tr(key)),
                      ),
                    ),
                  ],
                ),
            ],
          ),
      ],
    );
  }
}

/// A small picture of what the button beside it adds: the widget's layout in
/// bars, with no figure or word to translate. Decoration, so a screen reader
/// skips it: the button names the widget.
class HomeWidgetPicture extends StatelessWidget {
  const HomeWidgetPicture(this.kind, {super.key});

  final WidgetKind kind;

  static const Size size = Size(76, 60);

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    Widget bar(double width, Color color, {double height = 4}) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(height / 2),
      ),
    );
    const gap = SizedBox(height: 5);
    final lines = switch (kind) {
      // The figure, and a trend under it.
      WidgetKind.snapshot => [
        bar(24, tokens.ink3),
        gap,
        bar(44, tokens.ink, height: 8),
        const SizedBox(height: 7),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final h in const [6.0, 10.0, 8.0, 14.0, 12.0, 18.0]) ...[
              Container(width: 6, height: h, color: tokens.accent),
              const SizedBox(width: 3),
            ],
          ],
        ),
      ],
      // Three records, each with its amount.
      WidgetKind.attention => [
        for (final (i, color) in [
          tokens.overdue,
          tokens.overdue,
          tokens.warning,
        ].indexed) ...[
          if (i > 0) const SizedBox(height: 8),
          Row(
            children: [
              bar(6, color, height: 6),
              const SizedBox(width: 5),
              bar(26, tokens.ink3),
              const Spacer(),
              bar(12, tokens.ink),
            ],
          ),
        ],
      ],
      // The task, its clock and Stop.
      WidgetKind.timer => [
        bar(36, tokens.ink3),
        const SizedBox(height: 8),
        Row(
          children: [
            bar(30, tokens.ink, height: 9),
            const Spacer(),
            Icon(Icons.stop_circle, size: 20, color: tokens.accent),
          ],
        ),
      ],
    };
    return ExcludeSemantics(
      child: Container(
        width: size.width,
        height: size.height,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: tokens.surfaceAlt,
          borderRadius: BorderRadius.circular(InRadii.r2),
          border: Border.all(color: tokens.border),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: lines,
        ),
      ),
    );
  }
}
