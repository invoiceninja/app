import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/domain/after_emailing.dart';

/// Owns Device Settings → Forms → After Emailing an Invoice
/// (`DevicePrefKeys.afterEmailing`, device scope): print the sent invoice,
/// save its PDF to a folder, or both (docs/after-emailing.md). Off by
/// default; desktop only, but the value is harmless anywhere —
/// `AfterEmailingRunner` is what refuses to act off the desktop.
class AfterEmailingController extends DevicePref<String> {
  AfterEmailingController({required DevicePrefsStore prefs})
    : super(prefs, DevicePrefKeys.afterEmailing, fallback: '');

  /// The stored choices, decoded.
  AfterEmailingPrefs get prefs => AfterEmailingPrefs.decode(value);

  Future<void> update(AfterEmailingPrefs next) => set(next.encode());
}
