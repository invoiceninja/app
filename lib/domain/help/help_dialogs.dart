/// Help topic ids for the dialogs and sheets, which have no route.
///
/// A dialog's id is its screen's id plus a reserved `@name` segment
/// (`invoices.view.@send_email`) — or, for a dialog that is the same wherever
/// it opens, a fixed prefix (`app.@whats_new`). The names are the ones the
/// user guide claims (`prompt-flutter.md` task 3); **a new name has to be
/// claimed by the guide first**, so add one here only once it is.
///
/// The same table is what the capture build's "open a dialog by name" hook
/// reads (`lib/ui/features/help/guide_shot_hooks.dart`), so a screenshot and
/// the help panel agree on what each dialog is called.
library;

import 'package:admin/domain/help/help_topics.dart';

/// How a dialog's id is prefixed.
enum HelpDialogPrefix {
  /// A fixed prefix ([HelpDialog.fixedPrefix]): the dialog is the same
  /// wherever it opens.
  fixed,

  /// The screen's root (`invoices` from `invoices.view`): the guide claims
  /// these per entity (`invoices.@run_template`) and by pattern
  /// (`*.@run_template`).
  root,

  /// The screen's own id, without its record tab (`invoices.view`), when it
  /// is one of [HelpDialog.screens]; otherwise [HelpDialog.fixedPrefix].
  screen,
}

/// One dialog the help panel can name.
class HelpDialog {
  const HelpDialog(
    this.name, {
    required this.prefix,
    this.fixedPrefix = kHelpTopicApp,
    this.screens = const {},
    this.roots = const {},
  });

  /// The id's `@` segment, without the `@`.
  final String name;

  final HelpDialogPrefix prefix;

  /// The prefix for [HelpDialogPrefix.fixed], and the fallback for a
  /// [HelpDialogPrefix.screen] dialog opened from a screen outside [screens].
  final String fixedPrefix;

  /// The screens a [HelpDialogPrefix.screen] dialog keeps as its prefix.
  final Set<String> screens;

  /// The roots a [HelpDialogPrefix.root] dialog opens on, for the export.
  final Set<String> roots;

  /// The id this dialog sends when it opens over [screenTopic] (the screen's
  /// id without a record tab). [detail] is a sub-topic of the dialog itself
  /// (a Health Check row's title key).
  String topicOver(String screenTopic, {String? detail}) {
    final head = switch (prefix) {
      HelpDialogPrefix.fixed => fixedPrefix,
      HelpDialogPrefix.root => screenTopic.split('.').first,
      HelpDialogPrefix.screen =>
        screens.contains(screenTopic) ? screenTopic : fixedPrefix,
    };
    return helpTopicJoin([
      ...head.split('.'),
      '@$name',
      if (detail != null && detail.isNotEmpty) helpTopicSegment(detail),
    ]);
  }

  /// Every id this dialog can send, for the export.
  Iterable<String> exportedTopics() sync* {
    switch (prefix) {
      case HelpDialogPrefix.fixed:
        yield topicOver('');
        for (final detail in details[name] ?? const <String>[]) {
          yield topicOver('', detail: detail);
        }
      case HelpDialogPrefix.root:
        for (final root in roots) {
          yield topicOver(root);
        }
      case HelpDialogPrefix.screen:
        for (final screen in screens) {
          yield topicOver(screen);
        }
    }
  }

  /// Sub-topics a dialog names, by dialog: Health Check's rows by their
  /// title keys (the first row, `system_health`, is the dialog itself).
  static const Map<String, List<String>> details = {
    'health_check': [
      'database_check',
      'php_info',
      'queue',
      'invalid_file_permissions',
      'env_not_writable',
      'php_exec_not_enabled',
      'pending_jobs',
      'open_basedir_not_enabled',
      'config_not_cached',
      'php_memory_limit_too_low',
      'queue_not_enabled',
      'snappdf_not_enabled',
      'app_url_trailing_slash',
      'exchange_rate_not_configured',
    ],
  };
}

/// The billing documents' send screens.
const Set<String> _sendEmailScreens = {
  'invoices.view',
  'invoices.edit',
  'quotes.view',
  'quotes.edit',
  'credits.view',
  'credits.edit',
  'purchase_orders.view',
  'purchase_orders.edit',
};

/// Every dialog the app names, by name. Exactly the guide's names.
abstract final class HelpDialogs {
  static const welcome = HelpDialog('welcome', prefix: HelpDialogPrefix.fixed);
  static const commandPalette = HelpDialog(
    'command_palette',
    prefix: HelpDialogPrefix.fixed,
  );

  /// The help panel itself.
  static const help = HelpDialog('help', prefix: HelpDialogPrefix.fixed);
  static const whatsNew = HelpDialog(
    'whats_new',
    prefix: HelpDialogPrefix.fixed,
  );
  static const contactUs = HelpDialog(
    'contact_us',
    prefix: HelpDialogPrefix.fixed,
  );
  static const about = HelpDialog('about', prefix: HelpDialogPrefix.fixed);
  static const commentsInbox = HelpDialog(
    'comments_inbox',
    prefix: HelpDialogPrefix.fixed,
  );
  static const quickCreate = HelpDialog(
    'quick_create',
    prefix: HelpDialogPrefix.fixed,
  );

  /// The `?` Keyboard Shortcuts dialog.
  static const keyboardShortcuts = HelpDialog(
    'keyboard_shortcuts',
    prefix: HelpDialogPrefix.fixed,
  );
  static const healthCheck = HelpDialog(
    'health_check',
    prefix: HelpDialogPrefix.fixed,
    fixedPrefix: 'about',
  );
  static const timerPanel = HelpDialog(
    'timer_panel',
    prefix: HelpDialogPrefix.fixed,
    fixedPrefix: 'tasks',
  );

  /// The records Run Template is offered on (`RunTemplateEntity`).
  static const runTemplate = HelpDialog(
    'run_template',
    prefix: HelpDialogPrefix.root,
    roots: {
      'invoices',
      'quotes',
      'credits',
      'purchase_orders',
      'projects',
      'expenses',
      'clients',
      'payments',
      'tasks',
    },
  );

  /// The records with a Comments tab.
  static const addComment = HelpDialog(
    'add_comment',
    prefix: HelpDialogPrefix.root,
    roots: {
      'clients',
      'invoices',
      'quotes',
      'credits',
      'purchase_orders',
      'recurring_invoices',
      'payments',
      'expenses',
      'recurring_expenses',
      'tasks',
      'projects',
      'vendors',
    },
  );

  /// The lists with Bulk Update (`statics.bulk_updates`).
  static const bulkUpdate = HelpDialog(
    'bulk_update',
    prefix: HelpDialogPrefix.root,
    roots: {'clients', 'tasks', 'expenses', 'recurring_invoices'},
  );
  static const increasePrices = HelpDialog(
    'increase_prices',
    prefix: HelpDialogPrefix.fixed,
    fixedPrefix: 'recurring_invoices',
  );
  static const mergeClients = HelpDialog(
    'merge',
    prefix: HelpDialogPrefix.fixed,
    fixedPrefix: 'clients',
  );
  static const mergeVendorInto = HelpDialog(
    'merge_into',
    prefix: HelpDialogPrefix.fixed,
    fixedPrefix: 'vendors',
  );
  static const sendEmail = HelpDialog(
    'send_email',
    prefix: HelpDialogPrefix.screen,
    fixedPrefix: 'invoices.view',
    screens: _sendEmailScreens,
  );
  static const mileage = HelpDialog(
    'mileage',
    prefix: HelpDialogPrefix.screen,
    fixedPrefix: 'expenses.edit',
    screens: {'expenses.new', 'expenses.edit'},
  );
  static const moveTime = HelpDialog(
    'move_time',
    prefix: HelpDialogPrefix.fixed,
    fixedPrefix: 'tasks.edit',
  );
  static const mergeTasks = HelpDialog(
    'merge_tasks',
    prefix: HelpDialogPrefix.fixed,
    fixedPrefix: 'tasks',
  );
  static const mergeEntries = HelpDialog(
    'merge_entries',
    prefix: HelpDialogPrefix.fixed,
    fixedPrefix: 'tasks.edit',
  );
  static const splitEntry = HelpDialog(
    'split_entry',
    prefix: HelpDialogPrefix.fixed,
    fixedPrefix: 'tasks.edit',
  );
  static const shiftTimes = HelpDialog(
    'shift_times',
    prefix: HelpDialogPrefix.fixed,
    fixedPrefix: 'tasks.edit',
  );
  static const weeklyTemplates = HelpDialog(
    'weekly_templates',
    prefix: HelpDialogPrefix.fixed,
    fixedPrefix: 'tasks.weekly',
  );

  /// All of them, by [HelpDialog.name].
  static const List<HelpDialog> all = [
    welcome,
    commandPalette,
    help,
    whatsNew,
    contactUs,
    about,
    commentsInbox,
    quickCreate,
    keyboardShortcuts,
    healthCheck,
    timerPanel,
    runTemplate,
    addComment,
    bulkUpdate,
    increasePrices,
    mergeClients,
    mergeVendorInto,
    sendEmail,
    mileage,
    moveTime,
    mergeTasks,
    mergeEntries,
    splitEntry,
    shiftTimes,
    weeklyTemplates,
  ];

  /// [name] (with or without its `@`), or null.
  static HelpDialog? byName(String name) {
    final bare = name.startsWith('@') ? name.substring(1) : name;
    for (final d in all) {
      if (d.name == bare) return d;
    }
    return null;
  }
}
