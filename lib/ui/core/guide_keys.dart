/// Stable keys (`ValueKey<String>`) on the controls the user guide's
/// screenshots ring, which "Show me" will point at too. A leaf, so any widget
/// can carry one without importing the screenshot hooks; a key does nothing
/// by itself, in any build.
///
/// **Never rename one**: the guide finds the control by this string
/// (`rectOf`, `openMenu`, `scrollTo` in `guide_shot_hooks.dart`).
abstract final class GuideKeys {
  /// Every screen's **?** (`HelpButton`).
  static const helpButton = 'help_button';

  /// The running-timer bar (phone) and pill (desktop).
  static const timerBar = 'guide.timer_bar';

  /// A list's "New …" button.
  static const newRecord = 'guide.new_record';

  /// The sidebar's User Guide.
  static const sidebarUserGuide = 'guide.sidebar.user_guide';

  /// A record's actions: the bar on a record screen, whose menu (`⋮` or
  /// More) `openMenu` opens.
  static const recordActions = 'guide.record_actions';

  /// A list's bulk actions while rows are selected, whose menu `openMenu`
  /// opens.
  static const bulkActions = 'guide.bulk_actions';

  /// The company switcher (the sidebar's, or the phone drawer's footer row).
  static const companyMenu = 'guide.company_menu';

  /// The search field of the command palette (Search).
  static const searchField = 'guide.search_field';

  /// Every key above.
  static const all = [
    helpButton,
    timerBar,
    newRecord,
    sidebarUserGuide,
    recordActions,
    bulkActions,
    companyMenu,
    searchField,
  ];
}
