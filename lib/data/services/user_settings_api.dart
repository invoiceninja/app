import 'package:admin/data/services/api_client.dart';

/// Talks to the `/api/v1/company_users/{userId}` endpoint — the same one the
/// old admin-portal hits in `SettingsRepository.saveUserSettings`.
///
/// The body is the full UserEntity JSON (with embedded `company_user` →
/// `settings` → `table_columns`). The new app doesn't model the UserEntity
/// — instead we round-trip the raw JSON we captured at login.
class UserSettingsApi {
  UserSettingsApi(this._client);
  final ApiClient _client;

  /// PUT the user settings. Returns the server's response (the canonical
  /// `UserCompanyEntity` shape).
  Future<Map<String, dynamic>?> update({
    required String userId,
    required Map<String, dynamic> body,
    required String idempotencyKey,
  }) async {
    final raw = await _client.mutate(
      method: 'PUT',
      path: '/api/v1/company_users/$userId',
      idempotencyKey: idempotencyKey,
      body: body,
    );
    if (raw is Map<String, dynamic>) return raw;
    return null;
  }

  /// Apply [patch] to the user's own `flutter_settings` in this company: dotted
  /// paths, where null removes one. Returns the server's user, so an empty
  /// patch reads it.
  Future<Map<String, dynamic>?> patchOwn({
    required String userId,
    required Map<String, Object?> patch,
    required String idempotencyKey,
  }) async {
    final raw = await _client.mutate(
      method: 'PUT',
      path: '/api/v1/company_users/$userId/flutter_settings',
      // Left out unless asked for, and it is where they are.
      query: const {'include': 'company_user'},
      idempotencyKey: idempotencyKey,
      body: {'flutter_settings': patch},
    );
    return raw is Map<String, dynamic> ? raw : null;
  }
}
