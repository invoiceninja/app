import 'package:decimal/decimal.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:admin/data/models/api/bank_account_api_model.dart';
import 'package:admin/data/models/domain/bank_feed_provider.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/money.dart';
import 'package:admin/data/models/value/parsing.dart';

export 'package:admin/data/models/domain/bank_feed_provider.dart'
    show
        BankFeedProvider,
        kBankIntegrationEnableBanking,
        kBankIntegrationNordigen,
        kBankIntegrationYodlee;

part 'bank_account.freezed.dart';

/// User-facing label key for a provider / integration-type wire value:
/// a [BankFeedProvider]'s name, `manual` for the empty case, and anything
/// else back as itself so `context.tr` renders it raw rather than nothing.
/// Render via `context.tr(labelKeyForProvider(p))`.
String labelKeyForProvider(String wireValue) {
  if (wireValue.trim().isEmpty) return 'manual';
  return BankFeedProvider.fromWire(wireValue)?.labelKey ?? wireValue;
}

/// User-facing label key for a `bank_account_type` wire value — Yodlee's
/// account `CONTAINER` (`bank`, `creditCard`, `investment`, …; the API docs
/// spell it `CREDITCARD`), Nordigen's fixed `bank`, or Enable Banking's
/// ISO 20022 cash account type (`CACC`, `SVGS`, `CARD`, `CASH`, `LOAN`,
/// `OTHR`). None of the three vocabularies collides. Case and separators are
/// ignored. An unknown value comes back as itself, so `context.tr` renders
/// it raw rather than nothing. Render via
/// `context.tr(labelKeyForAccountType(t))`.
String labelKeyForAccountType(String wireValue) {
  switch (wireValue.toLowerCase().replaceAll(RegExp('[^a-z]'), '')) {
    case 'bank':
      return 'bank_id'; // "Bank"
    case 'creditcard':
      return 'credit_card';
    case 'insurance':
      return 'industry_Insurance';
    case 'realestate':
      return 'industry_Real Estate';
    case 'investment':
      return 'bank_account_type_investment';
    case 'loan':
      return 'bank_account_type_loan';
    case 'reward':
      return 'bank_account_type_reward';
    case 'bill':
      return 'bank_account_type_bill';
    case 'otherassets':
      return 'bank_account_type_other_assets';
    case 'otherliabilities':
      return 'bank_account_type_other_liabilities';
    // Enable Banking (ISO 20022 `CashAccountType`).
    case 'cacc':
    case 'tran': // a transacting account — a current account by another name
      return 'checking';
    case 'svgs':
      return 'savings';
    case 'card':
      return 'credit_card';
    case 'cash':
      return 'bank_account_type_cash';
    case 'othr':
      return 'other';
    default:
      // Any other ISO 20022 code a bank sends (`SLRY`, `MOMA`, `ODFT`, …):
      // four capitals are never a Yodlee container or Nordigen's `bank`, and
      // "Other" reads better than the code.
      return _kIsoAccountTypeCode.hasMatch(wireValue.trim())
          ? 'other'
          : wireValue;
  }
}

final RegExp _kIsoAccountTypeCode = RegExp(r'^[A-Z]{4}$');

/// User-facing label key for a linked account's `bank_account_status`, or
/// null when there is nothing to say (a manual account, a blank status).
///
/// Enable Banking leaves the status blank from the connect until its first
/// sync, which the server runs an hour later; that hour, when the account
/// has a balance and no transactions, reads as waiting rather than as
/// nothing. Only Enable Banking's connect leaves it blank, so a blank
/// Yodlee / Nordigen status still shows no row. An unknown value comes back
/// as itself, as before.
String? labelKeyForBankStatus(BankAccount account) {
  final status = account.status.trim();
  if (status.isEmpty) {
    final waiting =
        BankFeedProvider.fromWire(account.integrationType) ==
            BankFeedProvider.enableBanking &&
        !account.disabledUpstream;
    return waiting ? 'bank_status_awaiting_first_sync' : null;
  }
  switch (status.toUpperCase()) {
    case 'READY':
    case 'ACTIVE':
      return 'active';
    case 'EXPIRED':
      return 'expired';
    case 'CLOSED':
      return 'closed';
    case 'CANCELLED':
      return 'cancelled';
    case 'REVOKED':
      return 'bank_account_status_revoked';
    case 'INVALID':
      return 'bank_account_status_invalid';
    default:
      return status;
  }
}

/// Domain `BankAccount` (wire entity: `bank_integration`). Settings-area
/// entity reached via Settings → Bank Accounts. `isDirty` is local-only —
/// `fromApi` defaults it to false and the repo overlays the Drift row's
/// value (mirrors the Expense pattern).
@freezed
abstract class BankAccount with _$BankAccount {
  const BankAccount._();

  const factory BankAccount({
    required String id,
    required String name,
    required String status,
    required String type,
    required String provider,
    required Decimal balance,
    required String currency,
    required Date? fromDate,
    required bool autoSync,
    required bool disabledUpstream,
    required String integrationType,
    required String nordigenInstitutionId,
    required bool isDeleted,
    required DateTime updatedAt,
    required DateTime createdAt,
    required DateTime? archivedAt,
    @Default(false) bool isDirty,
  }) = _BankAccount;

  factory BankAccount.fromApi(BankAccountApi a) => BankAccount(
    id: a.id,
    name: a.bankAccountName,
    status: a.bankAccountStatus,
    type: a.bankAccountType,
    provider: a.providerName,
    balance: parseMoney(a.balance),
    currency: a.currency,
    fromDate: Date.tryParse(a.fromDate),
    autoSync: a.autoSync,
    disabledUpstream: a.disabledUpstream,
    integrationType: a.integrationType,
    nordigenInstitutionId: a.nordigenInstitutionId,
    isDeleted: a.isDeleted,
    updatedAt: epochSecondsToUtc(a.updatedAt),
    createdAt: epochSecondsToUtc(a.createdAt),
    archivedAt: epochSecondsToUtcOrNull(a.archivedAt),
  );

  /// Build the PUT/POST body. `preserveTempId`: keep the tmp id in JSON for
  /// local Drift writes; outbound `POST /bank_integrations` drops it so
  /// the server assigns the real id.
  Map<String, dynamic> toApiJson({bool preserveTempId = false}) {
    final json = BankAccountApi(
      id: id,
      bankAccountName: name,
      bankAccountStatus: status,
      bankAccountType: type,
      providerName: provider,
      balance: balance.toString(),
      currency: currency,
      fromDate: fromDate?.toIso() ?? '',
      autoSync: autoSync,
      disabledUpstream: disabledUpstream,
      integrationType: integrationType,
      nordigenInstitutionId: nordigenInstitutionId,
      isDeleted: isDeleted,
      updatedAt: updatedAt.millisecondsSinceEpoch ~/ 1000,
      createdAt: createdAt.millisecondsSinceEpoch ~/ 1000,
      archivedAt: archivedAt == null
          ? 0
          : archivedAt!.millisecondsSinceEpoch ~/ 1000,
    ).toJson();
    if (!preserveTempId && id.startsWith('tmp_')) {
      json.remove('id');
    }
    return json;
  }

  /// Minimal patch for `PUT /bank_integrations/{id}` — only the user-editable
  /// fields the server's `UpdateBankIntegrationRequest` accepts. Deliberately
  /// omits the provider-managed fields (`balance`, `bank_account_status`,
  /// `bank_account_type`, `provider_name`, `currency`): the server `fill()`s
  /// every key it receives, so sending our locally-cached (possibly stale)
  /// copies of those would clobber the values the bank feed just synced.
  /// `toApiJson` stays the full snapshot for Drift storage + create; this is
  /// the update outbox payload only.
  Map<String, dynamic> toUpdateApiJson() => <String, dynamic>{
    'bank_account_name': name,
    'from_date': fromDate?.toIso() ?? '',
    'auto_sync': autoSync,
  };

  /// True when the upstream provider connection is broken. Drives the
  /// "Reconnect" affordance on the list + detail screens.
  bool get needsReconnect => disabledUpstream && integrationType.isNotEmpty;
}
