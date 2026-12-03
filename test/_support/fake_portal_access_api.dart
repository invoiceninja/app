import 'package:flutter/foundation.dart';

import 'package:admin/data/services/portal_access_api.dart';

/// A [PortalAccessApi] for widget tests that never touches the network.
///
/// [support] starts at [supported] (null: unknown). [documentUrl] /
/// [contactUrl] answer with [url] or throw [error], and record what they were
/// asked. [probe] only counts.
class FakePortalAccessApi implements PortalAccessApi {
  FakePortalAccessApi({
    bool? supported,
    this.url = 'https://portal.test/client/invitation_login/h?signature=s',
    this.error,
  }) : _support = ValueNotifier<bool?>(supported);

  final ValueNotifier<bool?> _support;
  String url;
  Object? error;

  final List<Map<String, String>> requests = [];
  int probes = 0;

  @override
  ValueListenable<bool?> get support => _support;

  set supported(bool? value) => _support.value = value;

  @override
  Future<void> probe() async => probes++;

  @override
  Future<String> documentUrl({
    required String entity,
    required String invitationKey,
  }) => _answer({'entity': entity, 'key': invitationKey});

  @override
  Future<String> contactUrl({required String contactKey}) =>
      _answer({'contact_key': contactKey});

  Future<String> _answer(Map<String, String> request) async {
    requests.add(request);
    final e = error;
    if (e != null) throw e;
    return url;
  }
}
