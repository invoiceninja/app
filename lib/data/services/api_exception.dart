import 'package:admin/data/services/tls/certificate_facts.dart';
import 'package:admin/data/services/tls/certificate_problems.dart';

/// Typed errors thrown by [ApiClient].
///
/// The sync engine pattern-matches on these to decide whether to retry, mark
/// dead, or surface a UI prompt. Adding a new error case means updating both
/// `ApiClient._raiseFromResponse` and the corresponding sync-engine branch.
sealed class ApiException implements Exception {
  const ApiException(this.message);
  final String message;
  @override
  String toString() => '$runtimeType: $message';
}

class UnauthorizedException extends ApiException {
  const UnauthorizedException([super.message = 'Unauthorized'])
    : isStaleCredential = false,
      sessionEnding = null;

  /// A 401 returned for a credential set that has since been replaced — a
  /// background request racing a company-switch / logout. The live session is
  /// still valid; `ApiClient._postFlight` deliberately swallows it rather than
  /// logging the user out, so callers treat it as an expected no-op, not a
  /// failure worth a WARNING in the diagnostics log. [sessionEnding] is a true
  /// future when there is no live session at all (it ended before this
  /// answer arrived).
  const UnauthorizedException.staleCredential({this.sessionEnding})
    : isStaleCredential = true,
      super('Unauthorized');

  /// The rejection `ApiClient` handed to its single-flight logout:
  /// [sessionEnding] says, once the company-switch veto has answered, whether
  /// the session is ending (true) or the veto kept it (false).
  const UnauthorizedException.rejected(Future<bool> this.sessionEnding)
    : isStaleCredential = false,
      super('Unauthorized');

  /// True when this 401 was discarded as stale-credential (see the named
  /// constructor); false for a genuine "session expired" 401.
  final bool isStaleCredential;

  /// Whether the session is ending over this rejection, when `ApiClient`
  /// knows; null when it does not (a stale credential under a live session,
  /// or no session to begin with).
  final Future<bool>? sessionEnding;
}

/// Server demands re-auth with the user's password (e.g. on delete / purge).
class PasswordRequiredException extends ApiException {
  const PasswordRequiredException([super.message = 'Password required']);
}

/// Server refused the request because the account's plan tier doesn't cover
/// the endpoint (e.g. Reports on a free plan). Raised by
/// [ApiClient._raiseFromResponse] when the server emits one of:
///   * HTTP 402 Payment Required
///   * HTTP 401/403 with `error_type: "plan_required"` in the JSON body
///
/// The sync engine marks dead — retrying won't upgrade the account. UIs
/// catch this to render an "Upgrade your plan" prompt instead of the
/// generic "Unauthorized" toast.
class PlanRequiredException extends ApiException {
  const PlanRequiredException([super.message = 'Plan upgrade required']);
}

/// 422 — validation failure. [fieldErrors] is `{ fieldName: [msg, ...] }`.
class ValidationException extends ApiException {
  const ValidationException(super.message, this.fieldErrors, {this.body});
  final Map<String, List<String>> fieldErrors;

  /// The decoded 422 envelope, for the few endpoints whose 422 is a *result*
  /// rather than a field-error map — `einvoice/validateEntity` answers a
  /// failed check with `{passes: false, invoice: [...], client: [...]}` and no
  /// `errors` key at all, so [fieldErrors] alone loses every message.
  final Map<String, dynamic>? body;
}

class ConflictException extends ApiException {
  const ConflictException([super.message = 'Conflict', this.body]);

  /// The decoded 409 envelope, for endpoints that explain a conflict in it —
  /// the in-person payment routes send `{error_code, ...}`
  /// (docs/in-person-payments.md).
  final Map<String, dynamic>? body;
}

/// The entity doesn't exist server-side. Subtype of [ConflictException]
/// so the create/update drain path (which catches `ConflictException`) keeps
/// treating it as a conflict ("the row was deleted under us — recreate /
/// discard"). The delete/purge/archive drain paths catch this *specific* type
/// and treat it as idempotent success: a destructive mutation whose target is
/// already gone has achieved its goal, so parking it as a conflict (and
/// offering "recreate") would be wrong.
///
/// **Not keyed on HTTP 404.** Invoice Ninja renders `ModelNotFoundException`
/// as **400** (`app/Exceptions/Handler.php`: `{"message":"No query results
/// for model [App\\Models\\Quote] &lt;id&gt;"}`) and reserves 404 for routing
/// mistakes (`"Route does not exist"` / `"Method not supported for this
/// route"`). See `ApiClient._raiseFromResponse` for the body sniff.
class NotFoundException extends ConflictException {
  const NotFoundException([super.message = 'Not found']);
}

/// The server refused to edit a **soft-deleted** record:
/// `{"message":"Record is deleted and cannot be edited. Restore the record to
/// enable editing"}` with HTTP 400, from `ChecksEntityStatus::disallowUpdate()`.
///
/// Distinct from [NotFoundException]: the row still exists, it's just in the
/// deleted state, and the server tells us exactly how to proceed — restore it.
/// Retrying the identical request fails forever, so the sync engine marks the
/// row dead and the failure surface offers **Restore** instead of a futile
/// Retry.
///
/// Note this guard fires on `is_deleted` only, never on `deleted_at`, so an
/// **archived** record is freely editable (verified against a live server —
/// `PUT` on an archived quote returns 200 and stays archived).
class RecordDeletedException extends ServerException {
  const RecordDeletedException(String message) : super(400, message);
}

/// The server refused **this request**, not this session: the signed-in user
/// may not do this to this record. HTTP 401 with
/// `{"message":"This action is unauthorized."}` — Laravel's
/// `AuthorizationException`, which Invoice Ninja's `Handler` renders as 401.
///
/// **Not [UnauthorizedException], and the difference is the whole point.** On
/// this server a dead token is a **403** (`TokenAuth`: `"Invalid token"`);
/// a 401 with this message comes from a policy or a form request's
/// `authorize()`, under a token that is perfectly good. Treating it as a dead
/// session signed users out for asking about a record they could not see —
/// most visibly on a company switch, where a screen still mounted from the
/// company just left asks for one of *its* records under the new company's
/// token. That is a record in another company, the policy says no, and the
/// app answered by ending the session.
///
/// A [ServerException] so the sync engine's existing "permanent 4xx" handling
/// applies to a refused write unchanged: the row dies into the Outbox with the
/// server's own words.
class PermissionDeniedException extends ServerException {
  const PermissionDeniedException([
    String message = 'This action is unauthorized.',
  ]) : super(401, message);
}

/// The message that identifies [PermissionDeniedException] on the wire,
/// lower-cased. Laravel's hardcoded default for `AuthorizationException` — not
/// `ctrans`, so locale-stable. Matched **exactly**: any other 401 keeps
/// meaning what it always did.
const String kPermissionDeniedMessage = 'this action is unauthorized.';

/// The 403 message for a token the server no longer knows, lower-cased:
/// `TokenAuth` says "Invalid token", the hosted `SetDb` / `SetDbByCompanyKey`
/// "Invalid Token" — hardcoded English, not `ctrans`. Matched **exactly**, so
/// "User inactive", the unpaid-plan 403 and the password 403s are unchanged.
/// `ApiClient._postFlight` ends the session on it like a 401 (docs/sync.md).
const String kInvalidTokenMessage = 'invalid token';

/// Body fragment that identifies [RecordDeletedException] on the wire. Server
/// side it's a hardcoded English literal in `ChecksEntityStatus::disallowUpdate()`
/// (not `ctrans`), so it's locale-stable. Single source of truth for both the
/// live mapping in `ApiClient._raiseFromResponse` and
/// [isRecordDeletedRejection], which re-derives the classification from a
/// persisted outbox row.
const String kRecordDeletedMessageFragment = 'is deleted and cannot be edited';

/// Body fragment that identifies [NotFoundException] on the wire — Laravel's
/// `ModelNotFoundException`, which Invoice Ninja renders as HTTP 400.
const String kEntityMissingMessageFragment = 'no query results for model';

/// Whether a **persisted** failure (an outbox row's `last_status_code` +
/// `last_error`) is the record-deleted rejection. The exception object is long
/// gone by the time the Outbox screen or a reopened edit form renders, so both
/// re-classify from the stored pair. Keep in step with
/// `ApiClient._raiseFromResponse`.
bool isRecordDeletedRejection(int? statusCode, String? message) {
  if (statusCode != 400 || message == null) return false;
  return message.toLowerCase().contains(kRecordDeletedMessageFragment);
}

class ClientTooOldException extends ApiException {
  const ClientTooOldException({
    required this.minRequiredVersion,
    required this.currentVersion,
    this.statusCode,
  }) : super('Client too old');
  final String minRequiredVersion;
  final String currentVersion;

  /// The status of the response that carried the header. The header is
  /// checked before the status is, so this is all that is left of it — a 500
  /// here is still a write whose outcome is unknown.
  final int? statusCode;
}

class RateLimitedException extends ApiException {
  const RateLimitedException({
    this.retryAfter,
    String message = 'Rate limited',
    this.body,
  }) : super(message);
  final Duration? retryAfter;

  /// The response body, when it was JSON: a 429 can be an answer with its
  /// own `error_code` (a receipt's limit), not only a throttle.
  final Map<String, dynamic>? body;
}

class ServerException extends ApiException {
  const ServerException(
    this.statusCode, [
    String message = 'Server error',
    this.body,
  ]) : super(message);
  final int statusCode;

  /// The decoded body, kept only for a 403 — the in-person payment routes
  /// explain a refusal in it (`{error_code, ...}`).
  final Map<String, dynamic>? body;
}

/// A sign-in request (`AuthService`) was answered with a redirect, which is
/// never followed: a password must not travel on to an address the user did
/// not type, and `dart:io` would follow only a 303, as a GET, which the
/// server then refuses ("Method not supported for this route").
///
/// Seen when an `http://` address reaches a server that sends everything to
/// its `https://` one, or a server moved. [suggestedBaseUrl] is the server
/// address the redirect points at, when its target is the same route under
/// another base (`baseUrlFromRedirect`); the login screen offers it.
class ServerRedirectException extends ServerException {
  const ServerRedirectException(
    int statusCode, {
    this.request,
    this.location,
    this.suggestedBaseUrl,
  }) : super(statusCode, 'The server redirected the request');

  /// The URL that was redirected, which a relative [location] resolves
  /// against. Null only in tests.
  final Uri? request;

  /// The response's `Location` header, as sent.
  final String? location;

  /// The base URL the same request would have reached, or null when the
  /// redirect went somewhere else (a home page, a login page).
  final String? suggestedBaseUrl;
}

/// The server answered a sign-in request with something that is not an
/// Invoice Ninja JSON response (a web page, an empty body): the URL is most
/// likely not an Invoice Ninja server. [statusCode] is the HTTP status.
class UnexpectedResponseException extends ServerException {
  const UnexpectedResponseException(int statusCode)
    : super(statusCode, 'The server did not answer as Invoice Ninja does');
}

class NetworkException extends ApiException {
  const NetworkException(super.message);
}

/// A [NetworkException] where the request provably never reached the server —
/// the connection (DNS, TCP, TLS) failed before a byte of the request was
/// written, or the device was known to be offline when it was attempted.
///
/// The plain [NetworkException] means the OPPOSITE of what it looks like: the
/// outcome is unknown. A timeout or a dropped connection after the request
/// went out may well have been applied by the server, and since the server
/// ignores `Idempotency-Key`, re-sending such a request can do it twice. Only
/// this subtype is safe to retry blindly. A subtype, so every existing
/// `on NetworkException` "you're offline" path keeps working unchanged.
class RequestNotSentException extends NetworkException {
  const RequestNotSentException(super.message);
}

/// Cloudflare answered in the server's place with its "Verify you are human"
/// challenge page (`cf-mitigated: challenge`) — a self-hosted server behind a
/// Cloudflare zone that challenges visitors (invoiceninja/invoiceninja#13484,
/// docs/cloudflare-challenge.md).
///
/// A [RequestNotSentException] on purpose: Cloudflare serves the challenge
/// without forwarding the request to the server, so nothing was applied and a
/// queued change is re-parked, never marked failed or "may have gone through".
/// Raised by `CloudflareClearanceClient` before anything parses the HTML body
/// as JSON, and before any 401 / sign-out path can see it.
class CloudflareChallengeException extends RequestNotSentException {
  CloudflareChallengeException({
    required this.url,
    required this.statusCode,
    this.rayId,
  }) : super('${url.host} is asking to verify you are human');

  /// The challenged request's address.
  final Uri url;

  /// 403, 429 or 503 — what Cloudflare sent the challenge with; 0 when the
  /// request was not sent at all because the origin is still waiting on a
  /// check (`CloudflareClearanceStore.mayProbe`).
  final int statusCode;

  /// Cloudflare's `cf-ray` for the challenge, for the server's administrator.
  final String? rayId;
}

/// The device refused the server's TLS certificate, so the handshake failed
/// and nothing was sent. Carries what the certificate said about itself, so
/// the login screen and the shell banner can explain it — and, for a
/// self-hosted server, offer to trust that exact certificate
/// (`CertificateTrustStore`, docs/trusting-a-self-hosted-certificate.md).
///
/// [host] / [port] are where the certificate was presented, which after a
/// redirect is not necessarily where the request was sent.
class UntrustedCertificateException extends RequestNotSentException {
  UntrustedCertificateException({
    required this.host,
    required this.port,
    required this.certificate,
    required this.problems,
    this.osReason,
  }) : super("Couldn't verify the security certificate of $host");

  final String host;
  final int port;
  final CertificateFacts certificate;

  /// Most telling first; never empty.
  final List<CertificateProblem> problems;

  /// The verifier's own words, when the platform gives any.
  final String? osReason;
}

/// Demo builds short-circuit non-GET requests; this is the error the UI
/// surfaces to explain the no-op.
class DemoModeException extends ApiException {
  const DemoModeException() : super('Demo mode — changes are not saved.');
}

/// Thrown by `ApiClient.uploadMultipartChunked` when the caller's
/// `isCancelled` callback returns true between chunks. Treat as a silent
/// stop — the UI initiated it, no toast needed.
class UploadCancelledException extends ApiException {
  const UploadCancelledException() : super('Upload cancelled');
}

/// Whether [error] is a *transient* failure worth offering the user a "Retry":
/// network blips, rate limits, and 5xx server errors typically recover on a
/// second attempt. Validation (422), conflict/404 (409), auth (401),
/// password (412), plan (402), demo, and upload-cancelled do **not** — re-
/// sending the same request just fails again, so callers must never surface a
/// Retry for them. A non-[ApiException] throwable (timeout, unexpected I/O) is
/// treated as transient: a retry is harmless and often succeeds.
bool isTransientError(Object error) {
  if (error is NetworkException || error is RateLimitedException) return true;
  if (error is ServerException) return error.statusCode >= 500;
  if (error is! ApiException) return true;
  return false;
}

/// Whether [error] is the server saying it has no such route — an endpoint
/// newer than the server. Invoice Ninja answers a missing route with 404
/// (`"Route does not exist"`), and 400 / 405 on some stacks. A permission
/// denial is not one, though some arrive as a 401 subclass of
/// [ServerException].
bool isMissingRouteError(Object error) {
  if (error is NotFoundException) return true;
  if (error is PermissionDeniedException) return false;
  return error is ServerException &&
      (error.statusCode == 404 ||
          error.statusCode == 405 ||
          error.statusCode == 400);
}
