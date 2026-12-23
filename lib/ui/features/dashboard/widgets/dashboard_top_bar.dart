import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/shortcuts/key_binding.dart';
import 'package:admin/app/shortcuts/keyboard_shortcuts_controller.dart';
import 'package:admin/app/shortcuts/shortcut_catalog.dart';
import 'package:admin/ui/core/utils/platform_modifier.dart';
import 'package:admin/ui/core/widgets/shortcut_tooltip.dart';
import 'package:admin/ui/features/assistant/assistant_host.dart';
import 'package:admin/ui/features/shell/widgets/command_palette.dart';
import 'package:admin/ui/features/dashboard/view_models/dashboard_view_model.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_create_fab.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_create_strip.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_refresh_button.dart';
import 'package:admin/ui/features/dashboard/widgets/freshness.dart';
import 'package:admin/app/env.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/dashboard/widgets/manage_dashboard_cards_sheet.dart';
import 'package:admin/ui/features/help/open_help.dart';
import 'package:admin/app/docs_links.dart';

/// Wide-layout top bar, fixed above the dashboard scroll: the company's name,
/// with how fresh the data is and a small Refresh under it; the create
/// buttons; and Search + Customize, set apart at the trailing end.
///
/// **The create buttons live here, not in the page**, so they are on screen
/// however far the dashboard is scrolled — see [DashboardCreateStrip]. They
/// take the room the date range, currency and include-drafts controls used to
/// hold; those now sit in the page, above the figures they govern
/// (`DashboardPeriodBar`), because up here they read as filters on the whole
/// dashboard and most of it ignores them.
///
/// The freshness stamp rides the subtitle rather than the action cluster: it
/// re-measures itself every 30 s, and a self-changing width among the actions
/// could shift them while the user is reaching for one. Refresh rides with it,
/// at the end of the line — it renews the stamp, and among the actions it was
/// one more equal-weight button between the user and New Invoice.
///
/// **Customize is last, a quiet icon behind a rule**, not first as the design
/// mock drew it: it is a rarely-used page setting, and the bar's priority
/// layout (below) keeps a fixed trailing control on screen without splitting
/// the measured create run in two. The primary create still ends that run, so
/// it is the last thing before the rule.
///
/// Mobile uses a standard `AppBar` instead — see `DashboardScreen` for the
/// narrow path, which since app#51 is "narrow pane **or** phone".
class DashboardTopBar extends StatelessWidget {
  const DashboardTopBar({
    super.key,
    required this.vm,
    required this.companyName,
    required this.onRefresh,
    this.createOptions = const [],
    this.onCreate,
  });

  final DashboardViewModel vm;
  final String companyName;

  /// Re-pull every dashboard section. Routed through `DashboardScreen` rather
  /// than straight to `vm.refresh` so a failed pass can surface a toast.
  final VoidCallback onRefresh;

  /// What the user may create, already gated and ordered by
  /// `quickCreateEntities` — the same list the narrow layout's `+` sheet
  /// offers. Empty draws no create buttons at all.
  final List<QuickCreateOption> createOptions;
  final ValueChanged<QuickCreateOption>? onCreate;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final theme = Theme.of(context);
    final onCreate = this.onCreate;

    return Container(
      // Floored to the shared header height (the constraint covers padding and
      // the bottom rule) so this lines up with the sidebar's company row across
      // the seam. A floor, not a fixed height — a long title or a large text
      // scale must still be able to grow it.
      constraints: const BoxConstraints(minHeight: InSizes.headerBand),
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(bottom: BorderSide(color: tokens.border)),
      ),
      padding: EdgeInsets.fromLTRB(
        InSpacing.xl,
        InSpacing.md(context),
        InSpacing.xl,
        InSpacing.md(context),
      ),
      // Three things want this row, and when it is tight they are served in
      // this order: Customize (fixed — never pushed off), then the
      // company's name (up to [_kTitleMaxWidth]), then the create buttons,
      // which take what is left and drop the outlined ones that do not fit
      // (the New Invoice ▾ menu lists them). A plain flex row cannot say that — it would share the squeeze
      // between the name and the buttons in proportion — so Customize is laid
      // out first and the other two split the remainder by measurement.
      child: Row(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final gap = InSpacing.lg(context);
                final hasCreates = createOptions.isNotEmpty && onCreate != null;
                // The name gives up just enough for one `+` button: the wide
                // layout has no create FAB, so creating must survive any
                // squeeze.
                final reserved = hasCreates
                    ? gap + dashboardCreateMenuButtonExtent()
                    : 0.0;
                final room = constraints.maxWidth - reserved;
                return Row(
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: room.clamp(0.0, _kTitleMaxWidth),
                      ),
                      child: _title(context, tokens, theme),
                    ),
                    Expanded(
                      child: !hasCreates
                          ? const SizedBox.shrink()
                          : _CreateSlot(
                              gap: gap,
                              options: createOptions,
                              onCreate: onCreate,
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
          SizedBox(width: InSpacing.md(context)),
          // Sets Customize apart from the creates: it changes the page, they
          // make records. Nothing to set it apart from without them.
          if (createOptions.isNotEmpty && onCreate != null) ...[
            Container(width: 1, height: 20, color: tokens.border),
            SizedBox(width: InSpacing.md(context)),
          ],
          // The narrow bar's, in the same place: beside Search.
          const AssistantAppBarButton.quiet(),
          // The same palette as ⌘K and the narrow bar's search icon.
          const DashboardSearchButton(),
          SizedBox(width: InSpacing.xs),
          DashboardCustomizeButton(vm: vm),
          // Help for the dashboard (shown only with the new guide on).
          if (isNewGuideOn) ...[
            SizedBox(width: InSpacing.sm),
            const HelpButton(),
          ],
        ],
      ),
    );
  }

  Widget _title(BuildContext context, InTheme tokens, ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // The app's one page-title size (`theme.dart`'s app bar: 18 px
        // semibold), so the dashboard does not read as another app.
        Text(
          companyName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleLarge?.copyWith(
            fontSize: 18,
            color: tokens.ink,
            fontWeight: FontWeight.w600,
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: FreshnessTicker(
                builder: (context) => Text(
                  freshnessText(
                    context,
                    lastRefreshed: vm.lastRefreshed,
                    isRefreshing: vm.isAnyRefreshing,
                    cachedAt: vm.figuresFetchedAt,
                    failed: vm.figuresFailed,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.ink2,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 2),
            DashboardRefreshButton(
              isRefreshing: vm.isAnyRefreshing,
              onRefresh: onRefresh,
            ),
          ],
        ),
      ],
    );
  }
}

/// The widest the company name and freshness stamp may grow.
const double _kTitleMaxWidth = 240;

/// The create buttons, right-aligned in whatever the title left.
class _CreateSlot extends StatelessWidget {
  const _CreateSlot({
    required this.gap,
    required this.options,
    required this.onCreate,
  });

  final double gap;
  final List<QuickCreateOption> options;
  final ValueChanged<QuickCreateOption> onCreate;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Below this the slot cannot hold the split New Invoice ▾, and
        // collapses to one `+` that opens them all. Measured from the labels
        // at the current text size, not a constant.
        final floor = gap + dashboardCreateStripMinWidth(context, options);
        if (constraints.maxWidth < floor) {
          return Align(
            alignment: AlignmentDirectional.centerEnd,
            heightFactor: 1,
            child: DashboardCreateMenuButton(
              options: options,
              onCreate: onCreate,
            ),
          );
        }
        return Padding(
          padding: EdgeInsetsDirectional.only(start: gap),
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            // Fill the width (that is what right-aligns the strip), but
            // shrink-wrap the height: an `Align` with no factor expands to any
            // bounded extent it is handed.
            heightFactor: 1,
            child: DashboardCreateStrip(options: options, onCreate: onCreate),
          ),
        );
      },
    );
  }
}

/// Customize: a quiet tune icon at the bar's trailing end that opens the cards
/// and panels editor (`openManageDashboardCards`).
///
/// Icon-only and borderless: it is a page setting reached now and then, and a
/// labelled, outlined button beside the creates gave it the same weight as
/// making an invoice. The tooltip names it and is its screen-reader label.
/// The same square as the create buttons, so the bar's controls share one
/// centre line; on touch, the touch target.
class DashboardCustomizeButton extends StatelessWidget {
  const DashboardCustomizeButton({super.key, required this.vm});

  final DashboardViewModel vm;

  @override
  Widget build(BuildContext context) {
    final size = Env.isTouchPrimary ? InSizes.headerTarget : 36.0;
    return IconButton(
      tooltip: context.tr('customize'),
      onPressed: () => openManageDashboardCards(context, vm: vm),
      iconSize: 18,
      padding: EdgeInsets.zero,
      // `compact` (the desktop theme's) takes 8 px off explicit constraints.
      visualDensity: VisualDensity.standard,
      constraints: BoxConstraints.tightFor(width: size, height: size),
      style: IconButton.styleFrom(
        foregroundColor: context.inTheme.ink2,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(InRadii.r2),
        ),
      ),
      icon: const Icon(Icons.tune),
    );
  }
}

/// Search: opens the command palette, beside Customize at the bar's trailing
/// end. Same quiet square as [DashboardCustomizeButton]; the tooltip names the
/// user's own palette binding (⌘K by default), never a hardcoded chord.
class DashboardSearchButton extends StatelessWidget {
  const DashboardSearchButton({super.key});

  @override
  Widget build(BuildContext context) {
    final size = Env.isTouchPrimary ? InSizes.headerTarget : 36.0;
    final button = IconButton(
      onPressed: () => showCommandPalette(context),
      iconSize: 18,
      padding: EdgeInsets.zero,
      // `compact` (the desktop theme's) takes 8 px off explicit constraints.
      visualDensity: VisualDensity.standard,
      constraints: BoxConstraints.tightFor(width: size, height: size),
      style: IconButton.styleFrom(
        foregroundColor: context.inTheme.ink2,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(InRadii.r2),
        ),
      ),
      icon: const Icon(Icons.search),
    );
    final label = context.tr('search');
    Widget tooltipFor(KeyBinding? binding) => binding == null
        ? Tooltip(message: label, child: button)
        : ShortcutTooltip(
            label: label,
            keys: binding.displayGlyphs(platformModifierLabel()),
            child: button,
          );
    // Pumpable without a `Services` harness, like the rest of this bar.
    KeyboardShortcutsController? shortcuts;
    try {
      shortcuts = context.read<Services>().keyboardShortcuts;
    } catch (_) {
      shortcuts = null;
    }
    if (shortcuts == null) return tooltipFor(null);
    return ListenableBuilder(
      listenable: shortcuts,
      builder: (context, _) => tooltipFor(
        shortcuts!.effectiveBinding(ShortcutActionIds.openCommandPalette),
      ),
    );
  }
}
