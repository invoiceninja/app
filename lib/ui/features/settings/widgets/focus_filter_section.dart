import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/focus_filter_controller.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';

/// Search keys for the settings sidebar search (see
/// `search_catalog_consistency_test`).
const kFocusFilterSearchKeys = <String>['focus_filter'];

/// Whether [FocusFilterSection] renders: iPhone, iPad from iOS 17 and the
/// Mac from macOS 14, for an account with two or more companies (with one
/// there is nothing to pick).
bool focusFilterSectionShown(AuthSession? session) =>
    focusFilterSupported() && (session?.companies.length ?? 0) > 1;

/// Device Settings → Focus filter (docs/focus-filter.md): how to add one, and
/// what it is doing now. There is no public link into a Focus's settings, so
/// there is no button: the card says where to go.
class FocusFilterSection extends StatelessWidget {
  const FocusFilterSection({super.key, this.shown});

  /// Injected by tests; [focusFilterSectionShown] otherwise.
  final bool? shown;

  @override
  Widget build(BuildContext context) {
    // Watched, so a Focus starting or ending redraws the status line.
    final controller = context.watch<FocusFilterController?>();
    final show =
        shown ??
        (controller != null &&
            controller.supported &&
            controller.companyCount > 1);
    if (!show) return const SizedBox.shrink();
    final ink = context.inTheme.ink2;
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    return FormSection(
      key: const ValueKey('focus_filter_section'),
      title: context.tr('focus_filter'),
      description: context.tr(
        mac ? 'focus_filter_help_mac' : 'focus_filter_help_ios',
      ),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(
                top: InSpacing.xs,
                end: InSpacing.sm,
              ),
              child: Icon(Icons.filter_alt_outlined, size: 18, color: ink),
            ),
            Expanded(
              child: Text(
                _status(context, controller),
                key: const ValueKey('focus_filter_status'),
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: ink, height: 1.4),
              ),
            ),
          ],
        ),
      ],
    );
  }

  static String _status(BuildContext context, FocusFilterController? c) {
    if (c == null || !c.filter.isOn) {
      return context.tr('focus_filter_status_off');
    }
    if (c.namesUnknownCompany) return context.tr('focus_filter_status_left');
    final name = c.target?.displayName ?? c.filter.name;
    return context.tr(
      c.paused ? 'focus_filter_status_paused' : 'focus_filter_status_on',
      {'company': name},
    );
  }
}
