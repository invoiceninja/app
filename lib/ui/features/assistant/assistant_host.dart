import 'dart:async';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/shortcuts/shortcut_catalog.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/quote.dart';
import 'package:admin/data/models/domain/recurring_invoice.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/services/request_scope.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/sidebar_badge_modes.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/dialogs/confirm_action_dialog.dart';
import 'package:admin/ui/core/list/deep_link_filter_intent.dart';
import 'package:admin/ui/core/utils/platform_modifier.dart';
import 'package:admin/ui/features/assistant/assistant_panel.dart';
import 'package:admin/ui/features/assistant/assistant_return.dart';
import 'package:admin/ui/features/assistant/assistant_style.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_actions.dart';
import 'package:admin/ui/features/quotes/widgets/quote_actions.dart';
import 'package:admin/ui/features/recurring_invoices/widgets/recurring_invoice_actions.dart';
import 'package:admin/ui/features/reports/state/report_handoff_controller.dart';
import 'package:admin/ui/features/reports/views/reports_gallery_screen.dart';
import 'package:admin/ui/features/settings/state/settings_reveal_controller.dart';
import 'package:admin/ui/features/shell/widgets/sidebar_nav_item.dart';
import 'package:admin/utils/formatting.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

/// How the panel sits on a wide window.
enum AssistantPanelMode {
  /// Beside the content, which narrows to make room.
  docked,

  /// Over the content's end edge, which keeps its width.
  sheet,
}

/// The panel's mode for a window [width], or null when it is not open.
AssistantPanelMode? assistantPanelMode(
  AssistantController? controller,
  double width,
) {
  if (controller == null || !controller.isOpen || controller.isOnPage) {
    return null;
  }
  return width >= Breakpoints.assistantDock
      ? AssistantPanelMode.docked
      : AssistantPanelMode.sheet;
}

/// The panel wired to the app: the active company's formats, a record chip
/// that opens the record, Close that closes it.
class AssistantPanelHost extends StatelessWidget {
  const AssistantPanelHost({
    super.key,
    required this.controller,
    required this.mode,
  });

  final AssistantController controller;
  final AssistantPanelMode mode;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;

    /// As a sheet the chat gets out of the way of [route], with a way back.
    void leaveFor(String route) {
      if (mode != AssistantPanelMode.sheet) return;
      context.read<AssistantReturn?>()?.leaving(route);
      controller.close();
    }

    final panel = AssistantCompanyFormatter(
      builder: (context, formatter) => AssistantPanel(
        controller: controller,
        formatter: formatter,
        onClose: controller.close,
        onOpenRecord: (path, id) => unawaited(
          _openRecord(
            context,
            '/$path/$id',
            beforeOpening: () {
              // Docked, the record opens beside the chat; as a sheet, the chat
              // gets out of its way and reopens where it was. Either way the
              // keyboard goes with the record: focus leaves the panel, and the
              // shell's focus keepers put it back in the pane, so its shortcuts
              // answer (docs/keyboard.md).
              FocusManager.instance.primaryFocus?.unfocus();
              leaveFor('/$path/$id');
            },
          ),
        ),
        onOpenLink: (link) => unawaited(
          openAssistantLink(
            context,
            link,
            beforeOpening: () {
              // As for a record.
              FocusManager.instance.primaryFocus?.unfocus();
              leaveFor(link.route);
            },
          ),
        ),
        onEditDraft: (doc, draft) => openAssistantDraft(
          context,
          doc,
          draft,
          beforeOpening: () => leaveFor('/${doc.path}/new'),
        ),
        onDeleteDraft: (doc, id) => deleteAssistantDraft(context, doc, id),
      ),
    );
    final framed = DecoratedBox(
      // Its colour too, which the panel's leaves out of the window's insets.
      decoration: BoxDecoration(
        color: theme.assistantPage,
        boxShadow: mode == AssistantPanelMode.sheet ? theme.shadow2 : null,
      ),
      child: DecoratedBox(
        // Over the panel, whose own surface would hide it.
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: BorderDirectional(start: BorderSide(color: theme.border)),
        ),
        // The panel reaches the window's top, bottom and end edges, so it owns
        // their insets: the status bar, the home indicator, a tablet's nav bar.
        child: Builder(
          builder: (context) {
            final rtl = Directionality.of(context) == TextDirection.rtl;
            // rtl: physical — SafeArea's sides are physical; the panel sits
            // at the end edge, the left in a right-to-left locale.
            return SafeArea(left: rtl, right: !rtl, child: panel);
          },
        ),
      ),
    );
    // The same wrappers in both modes — what changes is whether they act —
    // so crossing the dock breakpoint never rebuilds the panel (the draft,
    // the scroll position and each reply's state survive it). Over the
    // content, the sheet is the first thing back and Esc close.
    final sheet = mode == AssistantPanelMode.sheet;
    return BackButtonListener(
      onBackButtonPressed: () async {
        if (!sheet) return false;
        // A dialog or menu over the sheet takes back first.
        if (Navigator.of(context, rootNavigator: true).canPop()) return false;
        controller.close();
        return true;
      },
      // Esc closes the sheet; docked, it passes on (a key binding would
      // swallow it even doing nothing).
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (node, event) {
          if (!sheet ||
              event is! KeyDownEvent ||
              event.logicalKey != LogicalKeyboardKey.escape) {
            return KeyEventResult.ignored;
          }
          controller.close();
          return KeyEventResult.handled;
        },
        // Opening, the panel fades in as a pane's record does
        // (kPaneRouteFade); the content's width never animates.
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: InMotion.of(context)(kPaneRouteFade),
          curve: InMotion.out,
          builder: (context, t, child) => Opacity(opacity: t, child: child),
          child: framed,
        ),
      ),
    );
  }
}

/// The phone's full-screen assistant: its own route, so the system back
/// closes it.
class AssistantPhonePage extends StatelessWidget {
  const AssistantPhonePage({super.key, required this.controller});

  final AssistantController controller;

  /// [goingBack]: it is back over the place it was left from, which is
  /// changing under it, so it shows at once.
  static Future<void> open(
    BuildContext context,
    AssistantController c, {
    bool goingBack = false,
  }) {
    c
      ..open()
      ..isOnPage = true;
    Widget page(BuildContext _) => AssistantPhonePage(controller: c);
    return Navigator.of(context, rootNavigator: true)
        .push(
          goingBack
              ? _BackToPageRoute(builder: page)
              : MaterialPageRoute<void>(builder: page),
        )
        .whenComplete(() {
          c
            ..isOnPage = false
            ..close();
        });
  }

  @override
  Widget build(BuildContext context) {
    /// Closes the page to open [route], with a way back.
    void leaveFor(String route) {
      context.read<AssistantReturn?>()?.leaving(route);
      Navigator.of(context).pop();
    }

    return Scaffold(
      backgroundColor: context.inTheme.assistantPage,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: AssistantCompanyFormatter(
                builder: (context, formatter) => AssistantPanel(
                  controller: controller,
                  formatter: formatter,
                  showClose: false,
                  onBack: () => Navigator.of(context).pop(),
                  onClose: () => Navigator.of(context).pop(),
                  onOpenRecord: (path, id) => unawaited(
                    _openRecord(
                      context,
                      '/$path/$id',
                      beforeOpening: () => leaveFor('/$path/$id'),
                    ),
                  ),
                  onOpenLink: (link) => unawaited(
                    openAssistantLink(
                      context,
                      link,
                      beforeOpening: () => leaveFor(link.route),
                    ),
                  ),
                  onEditDraft: (doc, draft) => openAssistantDraft(
                    context,
                    doc,
                    draft,
                    beforeOpening: () => leaveFor('/${doc.path}/new'),
                  ),
                  onDeleteDraft: (doc, id) => deleteAssistantDraft(
                    context,
                    doc,
                    id,
                    beforeOpening: () => leaveFor('/${doc.path}/$id'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BackToPageRoute extends MaterialPageRoute<void> {
  _BackToPageRoute({required super.builder});

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => super.transitionDuration;
}

/// Goes to a record a reply named, asking first about unsaved changes it would
/// leave, so that the chat never closes for a place the user then doesn't go.
Future<void> _openRecord(
  BuildContext context,
  String route, {
  required VoidCallback beforeOpening,
}) async {
  final router = GoRouter.of(context);
  if (router.routerDelegate.currentConfiguration.uri.path != route) {
    final guard = context.read<Services>().unsavedChangesGuard;
    if (!await guard.confirmIfDirty(context)) return;
    if (!context.mounted) return;
  }
  beforeOpening();
  router.go(route);
}

/// Opens a new [doc]'s editor on [draft]: full width, but for a product, whose
/// form opens beside its list. Asks first about unsaved changes it would leave,
/// the same new form's own included, which the draft would replace; false when
/// the user keeps those, and nothing is then staged for a later form to open on.
Future<bool> openAssistantDraft(
  BuildContext context,
  AssistantDoc doc,
  Object draft, {
  VoidCallback? beforeOpening,
}) async {
  final services = context.read<Services>();
  if (!await services.unsavedChangesGuard.confirmIfDirty(context)) return false;
  if (!context.mounted) return false;
  beforeOpening?.call();
  _openDraft(context, doc, draft);
  return true;
}

void _openDraft(BuildContext context, AssistantDoc doc, Object draft) {
  final path = '/${doc.path}';
  if (doc != AssistantDoc.product) {
    goEntityCreateFullWidth(
      context,
      path,
      extra: draft,
      // The company's expense settings are in it already, under what the user
      // asked for: the form must not put them over it.
      isClone: doc == AssistantDoc.expense,
    );
    return;
  }
  context.read<Services>().stageCreateDraft(path, draft);
  context.go('$path/new');
}

/// Goes to a place in the app a reply linked, as the user would: asking first
/// about unsaved changes it would leave, then [beforeOpening] gets the chat
/// out of the way, and a settings page scrolls to the field and flashes it.
Future<void> openAssistantLink(
  BuildContext context,
  AssistantLink link, {
  VoidCallback? beforeOpening,
}) async {
  final here = GoRouter.of(context).routerDelegate.currentConfiguration.uri;
  final services = context.read<Services>();
  // The user may have gone on to a client's settings since: a page of the
  // whole company is left for the company's own, as the app's other links to
  // one do, or it would change everybody's under that client's name.
  final level = link.companyOnly ? services.settingsLevel : null;
  final leavesClient = level != null && !level.isCompany;
  // Already there (the field is further down the page): nothing is left.
  if (here.path != link.route || leavesClient) {
    final guard = services.unsavedChangesGuard;
    if (!await guard.confirmIfDirty(context)) return;
    if (!context.mounted) return;
  }
  final router = GoRouter.of(context);
  final reveal = context.read<SettingsRevealController?>();
  final handoff = context.read<ReportHandoffController?>();
  final l10n = Localization.of(context);
  beforeOpening?.call();
  if (leavesClient) level.reset();
  // In before the navigation: the page mounts because of it and finds it.
  if (link.revealKey case final key? when l10n != null) {
    reveal?.reveal(route: link.route, label: l10n.lookup(key));
  }
  router.go(
    switch (link.report) {
      null => link.route,
      // As it was asked for, not as it was last left.
      final view => _handOver(handoff, link.route, view),
    },
    extra: switch (link.list) {
      null => null,
      final view => ListFilterIntent(
        extraFilters: view.filters,
        states: view.states,
        sortField: view.sortField,
        sortAscending: view.sortField == null ? null : true,
      ),
    },
  );
}

String _handOver(
  ReportHandoffController? handoff,
  String route,
  AssistantReportView view,
) => handoff == null
    ? route
    : '$route?$kReportHandoffParam=${handoff.offer(view.report, view.state)}';

/// What tapping the assistant's entry (the sidebar row, the phone app-bar
/// icon) does: [showAssistant], or closes the panel where that is open.
/// Whatever its state: where there is no chat yet the panel welcomes the user
/// (`AssistantWelcome`).
void openAssistantEntry(
  BuildContext context,
  AssistantController controller, {
  VoidCallback? onBeforeModal,
}) {
  if (!assistantOpensAsPage(context) && controller.isOpen) {
    controller.close();
  } else {
    showAssistant(context, controller, onBeforeModal: onBeforeModal);
  }
}

/// Whether the assistant is a page of its own here rather than a panel. A phone
/// in landscape is wider than 600 but still a phone: the page, never the
/// desktop sheet over a keyboard-height screen.
bool assistantOpensAsPage(BuildContext context) =>
    !Breakpoints.isGlobalNavVisible(context) || Breakpoints.isPhone(context);

/// Opens the assistant: the panel on a wide window, its page on a phone.
void showAssistant(
  BuildContext context,
  AssistantController controller, {
  VoidCallback? onBeforeModal,
}) {
  if (!assistantOpensAsPage(context)) {
    controller.open();
    // On a keyboard, typing goes to the composer, as after Cmd/Ctrl+J — the
    // composer's autofocus can't take focus inside the shell's scope.
    if (!Env.isTouchPrimary) {
      WidgetsBinding.instance.addPostFrameCallback((_) => controller.focus());
    }
  } else if (!controller.isOnPage) {
    // The phone drawer: resolve the root first, close the drawer, then open
    // the page on the root navigator.
    final root = Navigator.of(context, rootNavigator: true).context;
    onBeforeModal?.call();
    AssistantPhonePage.open(root, controller);
  }
}

/// The assistant on a phone's dashboard app bar, beside Search: the drawer
/// row alone is easy to miss. Shows the same dot as the row.
class AssistantAppBarButton extends StatelessWidget {
  const AssistantAppBarButton({super.key}) : _quiet = false;

  /// The quiet square of the wide dashboard's bar, with the gap after it.
  const AssistantAppBarButton.quiet({super.key}) : _quiet = true;

  final bool _quiet;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AssistantController?>();
    if (controller == null || !controller.entry.showsEntry) {
      return const SizedBox.shrink();
    }
    final activity = controller.activity;
    final theme = context.inTheme;
    final isNew = activity == AssistantActivity.idle && controller.isNew;
    // The tooltip is the button's name to a screen reader: it says what
    // the dot (or the lock) means.
    final status = switch (activity) {
      AssistantActivity.waiting => context.tr('assistant_awaiting'),
      AssistantActivity.working => context.tr('assistant_working'),
      AssistantActivity.idle when controller.entry == AssistantEntry.upsell =>
        context.tr('pro'),
      AssistantActivity.idle => isNew ? context.tr('new') : null,
    };
    final size = Env.isTouchPrimary ? InSizes.touchTarget : 36.0;
    final button = IconButton(
      tooltip: [context.tr('assistant'), ?status].join(' · '),
      iconSize: _quiet ? 18 : null,
      padding: _quiet ? EdgeInsets.zero : null,
      // `compact` (the desktop theme's) takes 8 px off explicit constraints.
      visualDensity: _quiet ? VisualDensity.standard : null,
      constraints: _quiet
          ? BoxConstraints.tightFor(width: size, height: size)
          : null,
      style: _quiet
          ? IconButton.styleFrom(
              foregroundColor: theme.ink2,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(InRadii.r2),
              ),
            )
          : null,
      icon: Badge(
        isLabelVisible: isNew || activity != AssistantActivity.idle,
        smallSize: 8,
        backgroundColor: isNew || activity == AssistantActivity.waiting
            ? theme.accentInk
            : theme.ink3,
        child: Icon(
          controller.entry == AssistantEntry.upsell
              ? Icons.lock_outline
              : Icons.auto_awesome_outlined,
        ),
      ),
      onPressed: () => openAssistantEntry(context, controller),
    );
    if (!_quiet) return button;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: InSpacing.xs),
      child: button,
    );
  }
}

/// The sidebar's "AI assistant" row, pinned with Comments, Outbox and
/// Settings; shown only where the assistant is available, upsold or can be
/// turned on.
class AssistantSidebarRow extends StatelessWidget {
  const AssistantSidebarRow({
    super.key,
    required this.compact,
    required this.touch,
    this.onBeforeModal,
  });

  final bool compact;
  final bool touch;

  /// Closes the phone drawer, synchronously, before the page opens.
  final VoidCallback? onBeforeModal;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AssistantController?>();
    if (controller == null || !controller.entry.showsEntry) {
      return const SizedBox.shrink();
    }
    // Open, but the window narrowed or folded past the dock: nothing shows
    // it, so the row still carries the dot.
    final panelShows =
        controller.isOpen &&
        Breakpoints.isGlobalNavVisible(context) &&
        !Breakpoints.isPhone(context);
    // The collapsed rail draws no trailing widget, only a count's dot: the
    // conversation's state rides on that there (accent while a change
    // waits, or it is new; muted while it works).
    final activity = panelShows ? AssistantActivity.idle : controller.activity;
    final idle = activity == AssistantActivity.idle;
    return SidebarNavItem(
      count: compact && (!idle || controller.isNew) ? 1 : null,
      countTone: idle || activity == AssistantActivity.waiting
          ? SidebarBadgeTone.neutral
          : SidebarBadgeTone.muted,
      label: context.tr('assistant'),
      icon: Icons.auto_awesome_outlined,
      shortcutKeys: _shortcutKeys(context, controller),
      active: controller.isOpen,
      selection: SidebarNavSelection.neutral,
      compact: compact,
      touch: touch,
      // Closed, the row says what the conversation is doing; open, the
      // panel says it.
      trailing: switch (controller.activity) {
        AssistantActivity.waiting when !panelShows => const _Dot(waiting: true),
        AssistantActivity.working when !panelShows => const _Dot(
          waiting: false,
        ),
        _ when controller.entry == AssistantEntry.upsell => Icon(
          Icons.lock_outline,
          size: 14,
          color: context.inTheme.ink3,
          semanticLabel: context.tr('pro'),
        ),
        _ => controller.isNew ? const _NewDot() : null,
      },
      onTap: () =>
          openAssistantEntry(context, controller, onBeforeModal: onBeforeModal),
    );
  }
}

/// The chord that opens the assistant, as its row's tooltip shows it; null
/// where there is none.
List<String>? _shortcutKeys(BuildContext context, AssistantController c) =>
    Env.isTouchPrimary || !c.entry.offersShortcut
    ? null
    : context
          .read<Services>()
          .keyboardShortcuts
          .effectiveBinding(ShortcutActionIds.openAssistant)
          ?.displayGlyphs(platformModifierLabel());

/// The conversation's state on the sidebar row while the panel is closed:
/// accent while a change waits for approval, neutral while it works.
class _Dot extends StatelessWidget {
  const _Dot({required this.waiting});

  final bool waiting;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Semantics(
      label: context.tr(waiting ? 'assistant_awaiting' : 'assistant_working'),
      child: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: waiting ? theme.accentInk : theme.ink3,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

/// The "new" dot on the sidebar row, until the assistant is first opened.
class _NewDot extends StatelessWidget {
  const _NewDot();

  @override
  Widget build(BuildContext context) => Semantics(
    label: context.tr('new'),
    child: Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        color: context.inTheme.accentInk,
        shape: BoxShape.circle,
      ),
    ),
  );
}

/// What [deleteAssistantDraft] needs of one kind of document: how the server
/// has it (throws where that can't be read) and how this device does, and how to
/// bring it here (best effort) and delete it.
typedef _Drafts = ({
  Future<({String number, bool deletable})> Function() fetch,
  Future<({String number, bool deletable})?> Function() read,
  Future<void> Function() refresh,
  Future<void> Function() delete,
});

_Drafts _draftsOf(
  Services services,
  AssistantDoc doc, {
  required String companyId,
  required String id,
}) {
  final session = services.auth.session.value;
  switch (doc) {
    case AssistantDoc.invoice:
      final repo = services.invoices;
      ({String number, bool deletable}) draft(Invoice d) => (
        number: d.number,
        deletable: d.isDraft && !d.isDeleted && mayEditInvoice(session, d),
      );
      return (
        fetch: () async =>
            draft(Invoice.fromApi((await repo.api.get(id)).data)),
        read: () async {
          final d = await repo.watch(companyId: companyId, id: id).first;
          return d == null ? null : draft(d);
        },
        refresh: () => repo.refreshByIds(companyId: companyId, ids: [id]),
        delete: () => repo.delete(companyId: companyId, id: id),
      );
    case AssistantDoc.quote:
      final repo = services.quotes;
      ({String number, bool deletable}) draft(Quote d) => (
        number: d.number,
        deletable: d.isDraft && !d.isDeleted && mayEditQuote(session, d),
      );
      return (
        fetch: () async => draft(Quote.fromApi((await repo.api.get(id)).data)),
        read: () async {
          final d = await repo.watch(companyId: companyId, id: id).first;
          return d == null ? null : draft(d);
        },
        refresh: () => repo.refreshByIds(companyId: companyId, ids: [id]),
        delete: () => repo.delete(companyId: companyId, id: id),
      );
    case AssistantDoc.recurringInvoice:
      final repo = services.recurringInvoices;
      ({String number, bool deletable}) draft(RecurringInvoice d) => (
        number: d.number,
        // Not once it has made one.
        deletable:
            d.isDraft &&
            d.lastSentDate == null &&
            !d.isDeleted &&
            mayEditRecurringInvoice(session, d),
      );
      return (
        fetch: () async =>
            draft(RecurringInvoice.fromApi((await repo.api.get(id)).data)),
        read: () async {
          final d = await repo.watch(companyId: companyId, id: id).first;
          return d == null ? null : draft(d);
        },
        refresh: () => repo.refreshByIds(companyId: companyId, ids: [id]),
        delete: () => repo.delete(companyId: companyId, id: id),
      );
    // Never a draft: its receipt offers no delete, and one asked for anyway
    // opens the record.
    case AssistantDoc.payment ||
        AssistantDoc.client ||
        AssistantDoc.product ||
        AssistantDoc.vendor ||
        AssistantDoc.expense ||
        AssistantDoc.task ||
        AssistantDoc.project:
      return (
        fetch: () async => (number: '', deletable: false),
        read: () async => (number: '', deletable: false),
        refresh: () async {},
        delete: () async {},
      );
  }
}

/// Deletes a draft the assistant created, from its receipt: the same delete
/// the record's own menu runs (queued, undoable by Restore), confirmed
/// first, and only while the server still has it as an undeleted draft the user
/// may edit — otherwise, or where it can't be asked, the record opens, where its
/// own actions say what is possible. True once deleted.
Future<bool> deleteAssistantDraft(
  BuildContext context,
  AssistantDoc doc,
  String id, {
  VoidCallback? beforeOpening,
}) async {
  final services = context.read<Services>();
  final companyId = services.auth.session.value?.currentCompanyId;
  if (companyId == null) return false;
  final drafts = _draftsOf(services, doc, companyId: companyId, id: id);

  /// The draft's number while it can still be deleted; else null.
  Future<String?> deletable() async {
    try {
      return await RequestScope(companyId).run(() async {
        final draft = await drafts.fetch();
        if (!draft.deletable) return null;
        // The receipt can show before the new draft reaches this device.
        if (await drafts.read() == null) await drafts.refresh();
        // Sent or deleted here, and not yet there.
        final here = await drafts.read();
        return here != null && here.deletable ? draft.number : null;
      });
    } catch (_) {
      return null;
    }
  }

  // It is read first: a second tap waits for nothing.
  if (!_deletingDrafts.add(id)) return false;
  try {
    var number = await deletable();
    if (number != null) {
      if (!context.mounted) return false;
      final confirmed = await showConfirmActionDialog(
        context,
        title: context.tr('delete_${doc.type}'),
        subject: number.isEmpty ? null : number,
        destructive: true,
      );
      if (!confirmed || !context.mounted) return false;
      // Again: the question may have stood open a while.
      number = await deletable();
    }
    if (number != null) {
      await drafts.delete();
      return true;
    }
    // Another company's record is not there to open.
    if (!context.mounted ||
        services.auth.session.value?.currentCompanyId != companyId) {
      return false;
    }
    // The phone page closes first, or the record opens behind it.
    beforeOpening?.call();
    context.go('/${doc.path}/$id');
    return false;
  } finally {
    _deletingDrafts.remove(id);
  }
}

/// The drafts being read or asked about.
final Set<String> _deletingDrafts = {};

/// The active company's formats for the panel, following the session: the
/// formats load after the panel may already show, and a company can change
/// under an open phone page. One tree throughout — a `FutureBuilder` keyed
/// on nothing, so the panel is never rebuilt from scratch as they arrive.
class AssistantCompanyFormatter extends StatefulWidget {
  const AssistantCompanyFormatter({super.key, required this.builder});

  final Widget Function(BuildContext context, Formatter? formatter) builder;

  @override
  State<AssistantCompanyFormatter> createState() =>
      _AssistantCompanyFormatterState();
}

class _AssistantCompanyFormatterState extends State<AssistantCompanyFormatter> {
  /// One future per company — never a new one per build, which would
  /// resubscribe and rebuild the panel each time.
  String? _companyId;
  Future<Formatter?>? _future;

  Future<Formatter?> _formatterOf(Services services, String companyId) {
    if (_companyId != companyId || _future == null) {
      _companyId = companyId;
      _future = companyId.isEmpty
          ? Future.value(null)
          : services.formatterFor(companyId).then<Formatter?>((f) => f);
    }
    return _future!;
  }

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    return ValueListenableBuilder<AuthSession?>(
      valueListenable: services.auth.session,
      builder: (context, session, _) {
        final companyId = session?.currentCompanyId ?? '';
        return FutureBuilder<Formatter?>(
          future: _formatterOf(services, companyId),
          builder: (context, snap) => widget.builder(
            context,
            // This company's formats as soon as they are known — never the
            // previous company's while the new ones load.
            services.formatterIfReady(companyId) ??
                (snap.connectionState == ConnectionState.done
                    ? snap.data
                    : null),
          ),
        );
      },
    );
  }
}
