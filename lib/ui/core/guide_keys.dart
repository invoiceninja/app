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

  /// The `⋮` of a record's actions, where the bar is compact (a phone, a
  /// narrow pane): an icon with no text to find it by. On a wide bar the menu
  /// is "More", found by its text. A record's editor carries it too, on its
  /// compact `⋮` beside Save: the editor is pushed over its record in the
  /// same pane, so only one of the two is ever drawn.
  static const recordMenu = 'guide.record_actions.menu';

  /// A list's bulk actions while rows are selected, whose menu `openMenu`
  /// opens.
  static const bulkActions = 'guide.bulk_actions';

  /// The company switcher (the sidebar's, or the phone drawer's footer row).
  static const companyMenu = 'guide.company_menu';

  /// The phone's menu button (`☰`), which opens the drawer.
  static const drawerMenu = 'guide.drawer_menu';

  /// The search field of the command palette (Search).
  static const searchField = 'guide.search_field';

  /// The Save button of a record's editor (`EntityEditScaffold`).
  static const save = 'entity_edit_save';

  /// The Save button of a settings page (`SettingsPageScaffold`).
  static const settingsSave = 'settings_save';

  /// The offline strip across the top of the shell.
  static const offlineStrip = 'guide.offline_strip';

  /// The dashboard's Needs your attention panel.
  static const needsAttention = 'guide.dashboard.needs_attention';

  /// A client record's standing card: balance, the past-due line, the usual
  /// payment time.
  static const clientStanding = 'guide.client.standing';

  /// A list's search and filter field.
  static const listSearch = 'guide.list_search';

  /// A list's status tabs (All, Draft, Sent, … ; Low stock, Out of stock).
  static const statusTabs = 'guide.status_tabs';

  /// The header of a list's column [id] (`ColumnDefinition.id`, as in
  /// `lib/domain/columns/`): `guide.column.balance`.
  static String column(String id) => '$columnPrefix$id';
  static const columnPrefix = 'guide.column.';

  /// The `⋮` of the list row showing the record [id] (its id on the server,
  /// as in the record's route): `guide.row.VolejRejNm.menu`.
  static String rowMenu(String id) => '$rowPrefix$id.menu';
  static const rowPrefix = 'guide.row.';

  /// The password field of the "confirm your password" prompt.
  static const confirmPassword = 'guide.confirm_password';

  /// Every key above but [column]'s and [rowMenu]'s.
  static const all = [
    helpButton,
    timerBar,
    newRecord,
    sidebarUserGuide,
    recordActions,
    recordMenu,
    bulkActions,
    companyMenu,
    drawerMenu,
    searchField,
    save,
    settingsSave,
    offlineStrip,
    needsAttention,
    clientStanding,
    listSearch,
    statusTabs,
    confirmPassword,
  ];
}
