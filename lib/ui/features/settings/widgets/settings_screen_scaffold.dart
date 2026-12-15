import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/utils/external_url.dart';
import 'package:admin/ui/features/settings/settings_search_catalog.dart';
import 'package:admin/ui/features/settings/widgets/settings_scope_banner.dart';
import 'package:admin/ui/features/settings/widgets/settings_tab_strip.dart';
import 'package:admin/ui/features/settings/widgets/settings_two_pane_scope.dart';
import 'package:admin/ui/features/shell/widgets/app_drawer.dart';
import 'package:admin/app/docs_links.dart';
import 'package:admin/ui/features/help/open_help.dart';

/// Shared chrome for every settings screen: a [Scaffold] whose AppBar leading
/// adapts to where the page sits (back arrow on a sub-page, hamburger +
/// [AppDrawer] only at a nav root — see `build`) and a consistent [AppBar] that
/// localizes its title via [titleKey]. Use [actions] and [bottom] to extend
/// the AppBar (e.g. a Save button + TabBar on Company Details).
///
/// The action cluster is end-aligned and reads `[page actions…][?]`: a draft
/// page's Save leads it (then Discard), and the "Learn more" help icon closes
/// it, so the primary is never pushed inward by chrome that every page has.
class SettingsScreenScaffold extends StatelessWidget {
  const SettingsScreenScaffold({
    super.key,
    required this.titleKey,
    required this.body,
    this.title,
    this.titleTrailing,
    this.actions,
    this.bottom,
    this.leading,
  });

  final String titleKey;

  /// Replaces the localized [titleKey] text in the AppBar — for an editor
  /// whose title *is* an editable name. [titleKey] still picks the docs link.
  final Widget? title;

  /// Drawn right after the title on a wide pane only — the "Unsaved" label
  /// of a draft page. A phone's bar has no room beside the title, and Save
  /// (enabled only when dirty) is the cue there.
  final Widget? titleTrailing;
  final Widget body;
  final List<Widget>? actions;
  final PreferredSizeWidget? bottom;

  /// Optional explicit AppBar leading. When non-null it wins on **every**
  /// width — for drill-in screens that want a back affordance even on the
  /// two-pane layout, where the default below deliberately shows none.
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    // Which leading a settings page gets is *not* a pure width question.
    //
    //  * With the section list beside us (two-pane) there is nothing to go
    //    back to — and an arrow would be actively wrong there, since
    //    `/settings` redirects straight back out to Company Details at that
    //    width (`settingsIndexRedirect`).
    //  * Everywhere else a sub-page is a dead end without one. Settings routes
    //    are genuinely nested, so `canPop` is what distinguishes a sub-page
    //    from the `/settings` index (which renders its own Scaffold and keeps
    //    the hamburger — it's a nav root). This is issue #40: the leading slot
    //    used to be taken by the hamburger at every narrow width, so the arrow
    //    could never appear, and `automaticallyImplyLeading` below was dead
    //    code because `AppBar` only consults it when `leading` is null.
    final singlePane = !SettingsTwoPaneScope.of(context);
    // `impliesAppBarDismissal`, not `Navigator.of(context).canPop()`: it is the
    // value `AppBar`'s own auto-leading reads, it is per-route rather than
    // per-navigator, and `ModalRoute.of` registers a dependency so a change
    // actually rebuilds us — `Navigator.of` is a bare ancestor lookup.
    final showBack =
        singlePane && (ModalRoute.of(context)?.impliesAppBarDismissal ?? false);
    final showHamburger = !showBack && !Breakpoints.isGlobalNavVisible(context);
    // `BackButton` — not a hand-rolled arrow — for the platform-adaptive
    // glyph, the built-in `maybePop` (which runs the page's `PopScope` discard
    // guard), and consistency with the drill-in screens that already pass one.
    final resolvedLeading =
        leading ??
        (showBack
            ? const BackButton()
            : (showHamburger ? const DrawerHamburger() : null));
    final titleWidget = title ?? Text(context.tr(titleKey));
    final trailing = titleTrailing;
    // The pane, not the window: a settings page sits beside two sidebars.
    return LayoutBuilder(
      builder: (context, constraints) {
        final showTrailing =
            trailing != null && Breakpoints.isWide(constraints);
        return _scaffold(
          context,
          title: showTrailing
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: titleWidget),
                    trailing,
                  ],
                )
              : titleWidget,
          resolvedLeading: resolvedLeading,
          showHamburger: showHamburger,
        );
      },
    );
  }

  Widget _scaffold(
    BuildContext context, {
    required Widget title,
    required Widget? resolvedLeading,
    required bool showHamburger,
  }) {
    return Scaffold(
      // Dropped along with the hamburger: an attached drawer still opens on a
      // left-edge drag (`drawerEnableOpenDragGesture` defaults to true), which
      // would fight Android's back gesture on exactly the screens that just
      // gained a back arrow. The drawer stays one tap away via the Settings
      // menu.
      drawer: showHamburger ? const AppDrawer() : null,
      appBar: AppBar(
        // Named, not defaulted: the wide settings nav's title row is this tall
        // too (`kSettingsHeaderHeight`), so their rules line up.
        toolbarHeight: kSettingsTitleBarHeight,
        title: title,
        // A custom title is a control, and sits at the start on every
        // platform rather than centred as iOS and macOS would have it.
        centerTitle: this.title == null ? null : false,
        leading: resolvedLeading,
        // Explicit rather than inferred. It was previously inert — `AppBar`
        // only consults it when `leading` is null, which the old code never
        // was on narrow — but now that the resolved leading CAN be null (the
        // two-pane case), leaving it inferred would let `AppBar` synthesize its
        // own back button from `impliesAppBarDismissal`, true on every nested
        // settings page, and paint an arrow onto the one layout we deliberately
        // leave without one.
        automaticallyImplyLeading: false,
        actions: [
          ...?actions,
          // "Learn more" (invoiceninja/ui#3391): the section's page in the
          // user guide. Last, after the page's own actions, so Save leads the
          // cluster — `[Save][Discard][?]`.
          //
          // With the new guide on, every settings page has one, for its own
          // topic (`settings.<slug>[.<tab>]`), Keyboard Shortcuts, Payment
          // Links and System Logs included.
          if (isNewGuideOn || settingsDocsUrlForTitle(titleKey) != null)
            IconButton(
              key: const ValueKey('settings_learn_more'),
              tooltip: context.tr('learn_more'),
              icon: const Icon(Icons.help_outline),
              // With the new guide on, the help panel for this page.
              onPressed: () => unawaited(
                isNewGuideOn
                    ? openHelp(context)
                    : openExternalUrl(
                        context,
                        settingsDocsUrlForTitle(titleKey)!,
                      ),
              ),
            ),
        ],
        bottom: bottom,
      ),
      // Banner sits above the body so the user always sees the scope they're
      // editing. The widget self-hides at company scope, so wide-mode (where
      // the shell renders its own banner) doesn't get a duplicate — narrow
      // mode bypasses the shell entirely and this is the only path.
      body: Column(
        children: [
          const SettingsScopeBanner(),
          Expanded(child: body),
        ],
      ),
    );
  }
}
