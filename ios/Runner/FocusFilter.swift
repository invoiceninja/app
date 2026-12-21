import AppIntents
import Foundation

// The Focus filter (docs/focus-filter.md): in Settings, Focus, a Focus such
// as Work picks the company Invoice Ninja shows while it is on.
//
// Compiled into the iOS and macOS Runners only, never the widget extension:
// the system runs `perform()` in the app's process (on iOS launching it in
// the background with no scene, so no Flutter engine). It only writes
// `focus.json` in the App Group (`FocusFilterCore`) and posts a Darwin
// notification; the app reads the file when it is next in front and switches
// through its own guarded company switch. No token, no store, no network.

/// A company the filter can name: every company the app's snapshot lists,
/// never "Current company" (`CompanyEntity` offers that to the widgets).
@available(iOS 17.0, macOS 14.0, *)
struct FocusCompanyEntity: AppEntity {
  var id: String
  var name: String

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Company"
  static var defaultQuery = FocusCompanyQuery()

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

@available(iOS 17.0, macOS 14.0, *)
struct FocusCompanyQuery: EntityQuery {
  private func all() -> [FocusCompanyEntity] {
    let listed = (WidgetSnapshot.load()?.companies ?? []).map { (id: $0.id, name: $0.name) }
    return FocusFilterCore.companies(listed).map { FocusCompanyEntity(id: $0.id, name: $0.name) }
  }

  func entities(for identifiers: [FocusCompanyEntity.ID]) async throws -> [FocusCompanyEntity] {
    let known = all()
    let recorded = FocusFilterCore.read(in: WidgetFiles.root)
    // A company no longer listed (signed out, left) keeps its id, and the
    // name last written for it, so the filter still reads as that company.
    return identifiers.map { id in
      known.first { $0.id == id }
        ?? FocusCompanyEntity(
          id: id,
          name: recorded.companyId == id && !recorded.name.isEmpty
            ? recorded.name : String(localized: "Company"))
    }
  }

  func suggestedEntities() async throws -> [FocusCompanyEntity] { all() }
}

@available(iOS 17.0, macOS 14.0, *)
struct InvoiceNinjaFocusFilter: SetFocusFilterIntent {
  static var title: LocalizedStringResource = "Switch Company"
  static var description: IntentDescription? = IntentDescription(
    "Invoice Ninja switches to this company and lists only it in the company switcher. If anything is unsynced or unsaved, it asks first."
  )

  @Parameter(title: "Company") var company: FocusCompanyEntity?

  static var parameterSummary: some ParameterSummary {
    Summary("Switch to \(\.$company) while this Focus is on")
  }

  var displayRepresentation: DisplayRepresentation {
    guard let company else {
      return DisplayRepresentation(title: "Invoice Ninja", subtitle: "Choose a company")
    }
    return DisplayRepresentation(title: "Invoice Ninja", subtitle: "\(company.name)")
  }

  /// Called with the chosen company when the Focus starts, and with none
  /// (the parameter's default) when it ends.
  func perform() async throws -> some IntentResult {
    FocusFilterHost.record(companyId: company?.id ?? "", name: company?.name ?? "")
    return .result()
  }
}

/// The Runner's side: the file, the notification, and the reconcile the
/// bridge runs whenever Dart reads the filter.
@available(iOS 17.0, macOS 14.0, *)
enum FocusFilterHost {
  static func record(companyId: String, name: String) {
    let (_, changed) = FocusFilterCore.record(
      companyId: companyId, name: name, in: WidgetFiles.root)
    guard changed else { return }
    // The app may be running: it reads the file at once (HomeWidgetsBridge).
    CFNotificationCenterPostNotification(
      CFNotificationCenterGetDarwinNotifyCenter(),
      CFNotificationName(FocusFilterCore.changedNotification as CFString),
      nil, nil, true)
  }

  /// What the filter names now. With [reconcile] (a launch or a return to
  /// the front, never the read the intent's own notification asks for), it
  /// first heals a `perform()` the app never got (it was force-quit, or the
  /// phone restarted): the system's own record wins, unless the intent wrote
  /// the file moments ago and that record may not have caught up.
  static func current(reconcile: Bool) async -> FocusFilterCore.State {
    let recorded = FocusFilterCore.read(in: WidgetFiles.root)
    if reconcile, !FocusFilterCore.isFresh(recorded, now: Date()),
      let intent = try? await InvoiceNinjaFocusFilter.current
    {
      _ = FocusFilterCore.record(
        companyId: intent.company?.id ?? "", name: intent.company?.name ?? "",
        in: WidgetFiles.root)
    }
    return FocusFilterCore.read(in: WidgetFiles.root)
  }
}
