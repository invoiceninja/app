/// Client-side version identifiers used in API request headers and the
/// version-negotiation handshake with the server.
///
/// Bump [kClientVersion] on every release. Bump [kMinServerVersion] only when
/// we start depending on a server API change.
///
/// We share Invoice Ninja's version envelope: see
/// `admin-portal/lib/constants.dart:9`. This rebuild speaks `/api/v1` the
/// same way admin-portal does, so claiming the same version keeps us inside
/// the server's `x-minimum-client-version` floor without forcing the server
/// team to special-case us.
class AppVersion {
  AppVersion._();

  /// Sent as `X-CLIENT-VERSION` on every request.
  static const String kClientVersion = '5.1.48';

  /// The minimum Invoice Ninja server version this client can talk to.
  ///
  /// A self-hosted server below it is told once per launch, by a warning
  /// toast naming both versions (`ServerVersionNoticeHost`, gated by
  /// [serverNeedsUpgrade]) — docs/server-too-old.md.
  static const String kMinServerVersion = '5.0.0';

  /// Whether a server reporting [serverVersion] is older than
  /// [kMinServerVersion] and should be told to update. Never on hosted
  /// ([isHosted]): it runs current code, and its reported version lags (the
  /// same exemption as [ServerFeatures]). An unknown version (null / blank,
  /// nothing heard yet) is not old — a warning must rest on a version the
  /// server actually reported. A leading `v` is ignored.
  static bool serverNeedsUpgrade(
    String? serverVersion, {
    bool isHosted = false,
  }) {
    if (isHosted) return false;
    var v = (serverVersion ?? '').trim();
    if (v.startsWith('v') || v.startsWith('V')) v = v.substring(1);
    if (v.isEmpty || int.tryParse(v.split('.').first) == null) return false;
    return compareSemver(v, kMinServerVersion) < 0;
  }

  /// Combined version label shown in the About dialog, mirroring admin-portal's
  /// `AppState.appVersion`: `v<serverVersion>-<platformLetter><clientBuild>`
  /// (e.g. `v5.11.40-M0`). `clientBuild` is the last dotted segment of
  /// [kClientVersion]; pass [platformLetter] from `Env.platformLetter`.
  ///
  /// [serverVersion] is the server's `x-app-version` value
  /// (`Services.serverVersion`); when it's null/empty the label is `v-<…>`,
  /// matching the old app before the first response arrives.
  static String versionLabel({
    required String? serverVersion,
    required String platformLetter,
  }) {
    final server = (serverVersion ?? '').trim();
    final clientBuild = kClientVersion.split('.').last;
    return 'v$server-$platformLetter$clientBuild';
  }

  /// Version sent with a Contact Us message, which the server prints as the
  /// email footer's `Version:` line: `<serverVersion>+<clientBuild>` (e.g.
  /// `5.13.44+15`), the backend version leading as it did in admin-portal's
  /// footer. `clientBuild` is the last dotted segment of [kClientVersion], as
  /// in [versionLabel]. Without a server version yet it is the full
  /// [kClientVersion], so the client half still reads unambiguously.
  static String supportVersionLabel({required String? serverVersion}) {
    final server = (serverVersion ?? '').trim();
    if (server.isEmpty) return kClientVersion;
    return '$server+${kClientVersion.split('.').last}';
  }
}

/// Whether this build is still the public beta (TestFlight, Play testing, the
/// restricted Microsoft Store listing). While it is, nothing asks for a store
/// review — there is no public listing to send anyone to — and the review
/// prompt only counts (docs/review-prompt.md). `false` since the launch
/// release, the first one on every store's public listing
/// (docs/going-live.md).
const bool kAppIsBeta = false;

/// Compare two semver-ish strings (`a.b.c[-pre]`). Returns -1, 0, 1. A missing
/// or non-numeric segment counts as 0.
int compareSemver(String a, String b) {
  final aParts = a.split('-').first.split('.').map(int.tryParse).toList();
  final bParts = b.split('-').first.split('.').map(int.tryParse).toList();
  for (var i = 0; i < 3; i++) {
    final av = (i < aParts.length ? aParts[i] : null) ?? 0;
    final bv = (i < bParts.length ? bParts[i] : null) ?? 0;
    if (av != bv) return av.compareTo(bv);
  }
  return 0;
}

/// Server releases that introduced an API this client only uses when the
/// server has it — an older self-hosted install would otherwise 422 the
/// request into a dead outbox row, or silently ignore a filter and return the
/// wrong rows.
///
/// Each constant is the first **release** (`x-app-version`) carrying the
/// change, so a server built from an unreleased branch that still reports the
/// previous version keeps the feature hidden until its next release — the safe
/// direction.
///
/// **Hosted is exempt.** It runs current code (the React client ships these
/// features to it ungated), but its `x-app-version` comes from an
/// `APP_VERSION` env setting that lags: `invoicing.co` reported 5.13.32 on
/// 2026-10-01, older than any release carrying these. Gating hosted on it hid
/// quote Cancel from every hosted user.
class ServerFeatures {
  ServerFeatures._();

  /// Quote `cancel` bulk action + `Quote::STATUS_CANCELLED` (React #3393).
  /// Absent from v5-stable 5.13.43's `BulkActionQuoteRequest`.
  static const String quoteCancel = '5.13.44';

  /// The server refuses to mark sent or email a quote whose valid-until date
  /// has passed, and to save one with a past valid-until on create or when the
  /// date changes (`Quote::hasLapsedValidUntil`, `IsExpiredRule`). Shipped in
  /// the same commit as [quoteCancel]; an older server sends lapsed quotes.
  static const String quoteValidUntil = '5.13.44';

  /// The quote report's `status` filter knows `cancelled`
  /// (`BaseExport::addQuoteStatusFilter`, `87528bcf0c`); before, the value
  /// matched no arm and the filter dropped out, returning every quote.
  static const String quoteReportCancelledStatus = '5.13.44';

  /// A client's Check VAT (`POST /clients/{id}/check_vat`, then
  /// `GET /clients/{id}/vat_status`) and Check PEPPOL delivery
  /// (`POST /clients/{id}/peppol_discovery`), React #3415.
  static const String clientVerificationChecks = '5.13.45';

  /// Task `bulk_update`: the column list has been in `statics.bulk_updates`
  /// since 2025, but `TaskController::bulk` 500'd on it until 5.13.44
  /// (`87528bcf0c`), so an older server would dead-letter every row.
  static const String taskBulkUpdate = '5.13.44';

  /// Purchase order `client_status=sent` matches every sent purchase order
  /// (`8fd2c0ede3`); before, a sent one past its due date fell out.
  static const String purchaseOrderSentStatus = '5.13.44';

  /// `GET /tasks?activity_dates=start,end` — tasks with a time entry in the
  /// range, not just those that *start* in it (React #3378).
  static const String taskActivityDates = '5.13.43';

  /// Images on a support message: `attachments[]` on
  /// `POST /support/messages/send` (`SendMessageRequest`, `2a26c810a1`).
  /// An older server drops them without a word, so Contact Us offers no
  /// attachments there (docs/feedback-screenshots.md).
  static const String supportAttachments = '5.13.53';

  /// `settings.documents_public_by_default` — the company's default
  /// `is_public` for every new attachment (`621c6111ab`). An older server
  /// stores the key and ignores it, so Company Details → Documents offers no
  /// toggle there.
  static const String documentsPublicByDefault = '5.13.32';

  /// `settings.default_task_description` at client and group level
  /// (invoiceninja/invoiceninja#13524). An older server keeps the company's
  /// value (it stores a settings key it does not know) but drops a client's
  /// or a group's (`ClientGroupSettingsSaver` keeps only `CompanySettings`
  /// properties), so Task Settings offers the field there only from this
  /// release.
  ///
  /// **Not exempt on hosted**, unlike the rest: the change merged on
  /// 2026-11-30, after 5.14.1, and hosted may not run it yet. Hosted's lagging
  /// `x-app-version` keeps the override hidden there for longer than needed —
  /// the safe direction; pass `isHosted` through once hosted carries it.
  static const String defaultTaskDescriptionOverride = '5.14.2';

  /// A product's `is_optional`: picked onto a quote, the line is optional.
  /// An older server drops the key on save (it is not in `Product::$fillable`),
  /// so the product form offers the switch only from this release.
  ///
  /// **Not exempt on hosted**, like [defaultTaskDescriptionOverride]: the
  /// field was announced on 2026-12-04, after 5.14.1, and hosted may not run
  /// it yet. Confirm the release that carries it before relying on this.
  static const String productIsOptional = '5.14.2';

  /// `company.settings.show_is_optional_in_quotes` (default `false`): a
  /// company opts into the Optional checkbox on quote line items. The key is
  /// not proof on its own — the server sends the company's stored settings,
  /// not its defaults, so a company that has not saved them since the upgrade
  /// lacks it. Shipped with [productIsOptional]; confirm the release.
  static const String optionalQuoteItemsSetting = '5.14.2';

  /// File name patterns (`invoice_filename_pattern` and the rest,
  /// invoiceninja/invoiceninja#13474, merged 2026-12-05 after 5.14.1). The
  /// keys are proof where present (`fileNamePatternsSupported`), but a company
  /// that has not saved its settings since the upgrade lacks them.
  ///
  /// **Not exempt on hosted**, like [defaultTaskDescriptionOverride]: hosted
  /// shows File Names once its company settings carry the keys, or its
  /// reported version reaches this release.
  static const String fileNamePatterns = '5.14.2';

  /// `POST /charts/project_analytics/{id}` and `/charts/project_burnup/{id}`
  /// (`0f649ea6dc`). Before it, the project's Analytics tab has nothing to ask.
  static const String projectAnalytics = '5.13.27';

  /// The two chart endpoints open to anyone who can view the project, with
  /// `metadata.can_view_financials` saying how much they may see
  /// (`401fc79bb6`). On 5.13.27 both still demanded `view_dashboard`, so the
  /// tab keeps that gate there.
  static const String projectAnalyticsForEveryone = '5.13.28';

  /// `POST /import` takes `skip_reminders` (imported invoices and quotes get
  /// no `next_send_date`, once) and answers with its `hash`, and
  /// `GET /import/{hash}` reports queued / running / completed / failed with
  /// per-entity counts and errors; Wave reports an existing client as an
  /// error instead of dropping it (`invoiceninja-backend-import-switch`,
  /// `feat/import-switch-support`, not merged).
  ///
  /// TODO: set to the first release carrying that PR. Null keeps both off
  /// everywhere, hosted included: "Switch to Invoice Ninja" then shows the
  /// plain reminders note and the best-effort read-back. Never found by a 404
  /// probe: an old server's missing route and a new server's unknown hash
  /// answer the same.
  ///
  /// **Not exempt on hosted**, like [defaultTaskDescriptionOverride].
  static const String? importStatusAndSkipReminders = null;

  /// [supports] for a feature whose release may not be known yet: false while
  /// [since] is null.
  static bool supportsReleased(
    String? serverVersion,
    String? since, {
    bool isHosted = false,
  }) => since != null && supports(serverVersion, since, isHosted: isHosted);

  /// Whether the server has the feature that shipped in [since]: always on
  /// hosted ([isHosted] — see the class doc), else whether [serverVersion]
  /// (`Services.serverVersion`, the server's `x-app-version`) is at least
  /// [since]. Unknown (null / blank — no response seen yet) is **false** on
  /// self-hosted: hiding an action until the first response is cheaper than
  /// queueing one the server rejects.
  static bool supports(
    String? serverVersion,
    String since, {
    bool isHosted = false,
  }) {
    if (isHosted) return true;
    final v = (serverVersion ?? '').trim();
    if (v.isEmpty) return false;
    return compareSemver(v, since) >= 0;
  }
}
