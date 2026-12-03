import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';

/// Which companies' admins have seen the one-time "Contact links now ask to
/// sign in" notice on this device (`DevicePrefKeys.portalLinksNoticeSeen`,
/// docs/viewing-the-portal-as-a-contact.md).
///
/// Per company, because the setting it points at is: an admin of two
/// companies on a server that changed is told once for each. An account
/// preference, kept for the same user's return like `tapToPayAnnounced`'s
/// announcement, forgotten for anyone else.
class PortalLinksNoticeController extends DevicePref<String> {
  PortalLinksNoticeController({required DevicePrefsStore prefs})
    : super(prefs, DevicePrefKeys.portalLinksNoticeSeen, fallback: '');

  Set<String> get _seen =>
      value.split(',').where((id) => id.isNotEmpty).toSet();

  bool isSeen(String companyId) => _seen.contains(companyId);

  Future<void> markSeen(String companyId) {
    if (companyId.isEmpty || isSeen(companyId)) return Future.value();
    return set((_seen..add(companyId)).join(','));
  }
}
