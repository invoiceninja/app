import 'dart:convert';

/// The version of the consent text this build carries. The server's
/// `consent_version` above it means the text changed and this build cannot
/// show the new one, so the user is asked to update instead.
const kAssistantConsentVersion = 2;

/// Why the server says the assistant is unavailable to this user in this
/// company (`/refresh` → `data[N].assistant.reason`). When several apply,
/// the server sends the first of: mcpOff, noKey, flagged, unverified,
/// notInBeta, plan, companyOff.
enum AssistantUnavailableReason {
  plan('plan'),
  notInBeta('not_in_beta'),
  companyOff('company_off'),
  noKey('no_key'),
  mcpOff('mcp_off'),
  flagged('flagged'),
  unverified('unverified'),

  /// The web app's origin is not one the server's MCP endpoint accepts
  /// (`MCP_ALLOWED_ORIGINS`): it could look nothing up.
  webOrigin('web_origin'),

  /// A reason this build does not know.
  other('');

  const AssistantUnavailableReason(this.wire);

  final String wire;

  static AssistantUnavailableReason parse(Object? raw) =>
      AssistantUnavailableReason.values.firstWhere(
        (r) => r != other && r.wire == raw,
        orElse: () => other,
      );
}

/// What the server said about the assistant for one company user. Stored
/// verbatim as JSON on the `companies` row, rewritten by every `/refresh`.
class AssistantAvailability {
  const AssistantAvailability({
    required this.available,
    this.reason,
    this.consentVersion = 0,
    this.consentedVersion,
    this.toolsHash = '',
    this.toolsHashRead = '',
    this.tools = const [],
  });

  /// An older server, with no `assistant` field: the assistant is hidden.
  static const missing = AssistantAvailability(available: false);

  /// Reads `data[N].assistant`. Anything unreadable is [missing], never an
  /// exception: a bad value must not drop the company from the session.
  factory AssistantAvailability.fromJson(Object? raw) {
    if (raw is! Map) return missing;
    final available = raw['available'] == true;
    final reason = raw['reason'];
    return AssistantAvailability(
      available: available,
      reason: available || reason == null
          ? null
          : AssistantUnavailableReason.parse(reason),
      consentVersion: _int(raw['consent_version']) ?? 0,
      consentedVersion: _int(raw['consented_version']),
      toolsHash: raw['tools_hash'] is String ? raw['tools_hash'] as String : '',
      toolsHashRead: raw['tools_hash_read'] is String
          ? raw['tools_hash_read'] as String
          : '',
      tools: [
        if (raw['tools'] case final List<Object?> names)
          ...names.whereType<String>(),
      ],
    );
  }

  /// Reads the stored column; null or unreadable is [missing].
  factory AssistantAvailability.fromStored(String? stored) {
    if (stored == null || stored.isEmpty) return missing;
    try {
      return AssistantAvailability.fromJson(jsonDecode(stored));
    } on FormatException {
      return missing;
    }
  }

  final bool available;

  /// Null when [available], or when an unavailable answer gave none.
  final AssistantUnavailableReason? reason;

  /// The consent text version the server currently requires.
  final int consentVersion;

  /// The version this user agreed to, or null when they have not.
  final int? consentedVersion;

  /// The curated tool set the server offers; pinned for a conversation.
  final String toolsHash;

  /// Its reads-only subset, pinned by a conversation that makes no changes,
  /// so the model is never offered one the app would refuse. Empty from an
  /// older server.
  final String toolsHashRead;

  /// The names of the tools the server offers: the app suggests only what one
  /// of them can answer. Empty from an older server.
  final List<String> tools;

  /// Whether the server offers [tool].
  bool offers(String tool) => tools.contains(tool);

  /// The tool set a conversation pins: the reads-only one unless it makes
  /// changes (falling back to [toolsHash] where the server sent none).
  String toolsHashFor({required bool writes}) =>
      writes || toolsHashRead.isEmpty ? toolsHash : toolsHashRead;

  bool get hasConsent =>
      consentedVersion != null && consentedVersion! >= consentVersion;

  Map<String, Object?> toJson() => {
    'available': available,
    if (reason != null) 'reason': reason!.wire,
    'consent_version': consentVersion,
    if (consentedVersion != null) 'consented_version': consentedVersion,
    'tools_hash': toolsHash,
    if (toolsHashRead.isNotEmpty) 'tools_hash_read': toolsHashRead,
    if (tools.isNotEmpty) 'tools': tools,
  };

  String toStored() => jsonEncode(toJson());

  /// This answer after the user consented to [version] here, so the chat
  /// opens without waiting for the next `/refresh`.
  AssistantAvailability withConsent(int? version) => AssistantAvailability(
    available: available,
    reason: reason,
    consentVersion: consentVersion,
    consentedVersion: version,
    toolsHash: toolsHash,
    toolsHashRead: toolsHashRead,
    tools: tools,
  );

  @override
  bool operator ==(Object other) =>
      other is AssistantAvailability &&
      other.available == available &&
      other.reason == reason &&
      other.consentVersion == consentVersion &&
      other.consentedVersion == consentedVersion &&
      other.toolsHash == toolsHash &&
      other.toolsHashRead == toolsHashRead &&
      // Names have no comma.
      other.tools.join(',') == tools.join(',');

  @override
  int get hashCode => Object.hash(
    available,
    reason,
    consentVersion,
    consentedVersion,
    toolsHash,
    toolsHashRead,
    tools.join(','),
  );

  static int? _int(Object? v) => switch (v) {
    int() => v,
    num() => v.toInt(),
    String() => int.tryParse(v),
    _ => null,
  };
}

/// Where the assistant's entry points lead, from the one table that drives
/// the sidebar row, the phone app-bar icon, ⌘J and the `/assistant` route
/// (docs/ai-assistant.md, the availability table).
enum AssistantEntry {
  /// No row, no icon, no shortcut; `/assistant` goes to the default route.
  hidden,

  /// A row with the Pro lock, whose welcome says which plans have it and
  /// offers the upgrade; no shortcut.
  upsell,

  /// A row (admins only) whose welcome turns it on for the company; no
  /// shortcut.
  optIn,

  /// The server needs a newer consent text than this build carries.
  updateApp,

  /// Available, but this user has not agreed yet: the welcome asks first.
  consent,

  /// Available and agreed.
  chat;

  /// Whether the row or app-bar icon shows.
  bool get showsEntry => this != hidden;

  /// Whether it is this user's to use, or to turn on.
  bool get isOffered => offersShortcut || this == optIn;

  /// Whether ⌘J / Ctrl+J is offered.
  bool get offersShortcut => this == consent || this == chat;
}

/// The availability table. [selfHostedEnabled] is the Debug Panel toggle
/// that opens a self-hosted server before phase 4.
AssistantEntry assistantEntryFor(
  AssistantAvailability availability, {
  required bool isAdmin,
  required bool isHosted,
  required bool isDemo,
  bool selfHostedEnabled = false,
  int bundledConsentVersion = kAssistantConsentVersion,
}) {
  if (isDemo) return AssistantEntry.hidden;
  if (!isHosted && !selfHostedEnabled) return AssistantEntry.hidden;
  if (!availability.available) {
    return switch (availability.reason) {
      AssistantUnavailableReason.plan when isHosted => AssistantEntry.upsell,
      AssistantUnavailableReason.companyOff when isAdmin =>
        AssistantEntry.optIn,
      _ => AssistantEntry.hidden,
    };
  }
  if (availability.consentVersion > bundledConsentVersion) {
    return AssistantEntry.updateApp;
  }
  return availability.hasConsent ? AssistantEntry.chat : AssistantEntry.consent;
}
