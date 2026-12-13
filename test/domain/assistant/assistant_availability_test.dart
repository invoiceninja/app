import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_availability.dart';

AssistantEntry _entry(
  Map<String, Object?>? json, {
  bool isAdmin = false,
  bool isHosted = true,
  bool isDemo = false,
  bool selfHostedEnabled = false,
}) => assistantEntryFor(
  AssistantAvailability.fromJson(json),
  isAdmin: isAdmin,
  isHosted: isHosted,
  isDemo: isDemo,
  selfHostedEnabled: selfHostedEnabled,
);

Map<String, Object?> _off(String reason) => {
  'available': false,
  'reason': reason,
  'consent_version': 1,
};

const _on = {
  'available': true,
  'consent_version': 1,
  'consented_version': 1,
  'tools_hash': 'h1',
};

void main() {
  group('parsing', () {
    test('reads the full answer', () {
      final a = AssistantAvailability.fromJson(_on);
      expect(a.available, isTrue);
      expect(a.reason, isNull);
      expect(a.hasConsent, isTrue);
      expect(a.toolsHash, 'h1');
    });

    test('the tools the server offers, kept through storage and a consent', () {
      final a = AssistantAvailability.fromJson({
        ..._on,
        'tools': ['find_invoices', 'find_setting', 3],
      });
      expect(a.tools, ['find_invoices', 'find_setting']);
      expect(a.offers('find_setting'), isTrue);
      expect(a.offers('open_screen'), isFalse);
      expect(AssistantAvailability.fromStored(a.toStored()), a);
      expect(a.withConsent(2).tools, a.tools);
      // A server with another set is another answer.
      expect(a, isNot(AssistantAvailability.fromJson(_on)));
      // An older server names none.
      expect(AssistantAvailability.fromJson(_on).tools, isEmpty);
      expect(
        AssistantAvailability.fromJson({..._on, 'tools': 'find'}).tools,
        isEmpty,
      );
    });

    test('an unknown reason is kept as other', () {
      final a = AssistantAvailability.fromJson(_off('solar_flare'));
      expect(a.reason, AssistantUnavailableReason.other);
    });

    test('anything unreadable is missing, never a throw', () {
      for (final raw in <Object?>[null, 'x', 3, <Object?>[]]) {
        expect(
          AssistantAvailability.fromJson(raw),
          AssistantAvailability.missing,
        );
      }
      expect(
        AssistantAvailability.fromStored('{'),
        AssistantAvailability.missing,
      );
      expect(
        AssistantAvailability.fromStored(null),
        AssistantAvailability.missing,
      );
    });

    test('numbers may arrive as strings', () {
      final a = AssistantAvailability.fromJson({
        'available': true,
        'consent_version': '2',
        'consented_version': 2.0,
      });
      expect(a.consentVersion, 2);
      expect(a.hasConsent, isTrue);
    });

    test('round-trips through the stored column', () {
      for (final json in [_on, _off('plan')]) {
        final a = AssistantAvailability.fromJson(json);
        expect(AssistantAvailability.fromStored(a.toStored()), a);
      }
    });

    test('an older consent than the server needs is no consent', () {
      final a = AssistantAvailability.fromJson({
        ..._on,
        'consent_version': 2,
        'consented_version': 1,
      });
      expect(a.hasConsent, isFalse);
      expect(a.withConsent(2).hasConsent, isTrue);
      expect(a.withConsent(null).consentedVersion, isNull);
    });
  });

  group('the availability table', () {
    test('available and agreed opens the chat with the shortcut', () {
      final e = _entry(_on);
      expect(e, AssistantEntry.chat);
      expect(e.showsEntry, isTrue);
      expect(e.offersShortcut, isTrue);
    });

    test('available without consent asks first', () {
      final e = _entry({..._on, 'consented_version': null});
      expect(e, AssistantEntry.consent);
      expect(e.offersShortcut, isTrue);
    });

    test('a newer consent text than this build carries asks for an update', () {
      final e = _entry({
        ..._on,
        'consent_version': kAssistantConsentVersion + 1,
      });
      expect(e, AssistantEntry.updateApp);
      expect(e.offersShortcut, isFalse);
    });

    // The server's `consent_version` is the same: raise them together. Builds
    // from before the third text (version 2, chats not stored on the server)
    // are then asked to update, and a user who agreed to 2 is asked again.
    test('this build carries the third consent text', () {
      expect(kAssistantConsentVersion, 3);
      final raised = {..._on, 'consent_version': 3, 'consented_version': null};
      expect(_entry(raised), AssistantEntry.consent);
      expect(
        _entry({...raised, 'consented_version': 2}),
        AssistantEntry.consent,
      );
      expect(_entry({...raised, 'consented_version': 3}), AssistantEntry.chat);
    });

    test('plan shows the upsell without a shortcut', () {
      final e = _entry(_off('plan'));
      expect(e, AssistantEntry.upsell);
      expect(e.offersShortcut, isFalse);
      expect(e.isOffered, isFalse);
    });

    test('company off opens the opt-in for an admin only', () {
      final admin = _entry(_off('company_off'), isAdmin: true);
      expect(admin, AssistantEntry.optIn);
      expect(admin.isOffered, isTrue);
      expect(admin.offersShortcut, isFalse);
      final member = _entry(_off('company_off'));
      expect(member, AssistantEntry.hidden);
      expect(member.isOffered, isFalse);
    });

    for (final reason in [
      'not_in_beta',
      'mcp_off',
      'no_key',
      'flagged',
      'unverified',
      'solar_flare',
    ]) {
      test('$reason hides everything, even for an admin', () {
        expect(_entry(_off(reason), isAdmin: true), AssistantEntry.hidden);
      });
    }

    test('an older server with no field hides everything', () {
      expect(_entry(null, isAdmin: true), AssistantEntry.hidden);
    });

    test('demo mode hides everything', () {
      expect(_entry(_on, isDemo: true), AssistantEntry.hidden);
    });

    test('self-hosted is hidden until the debug toggle opens it', () {
      expect(_entry(_on, isHosted: false), AssistantEntry.hidden);
      expect(
        _entry(_on, isHosted: false, selfHostedEnabled: true),
        AssistantEntry.chat,
      );
      // No upsell on self-hosted: there is no plan to buy.
      expect(
        _entry(_off('plan'), isHosted: false, selfHostedEnabled: true),
        AssistantEntry.hidden,
      );
    });
  });

  test('a conversation that makes no changes pins the reads-only tools', () {
    final a = AssistantAvailability.fromJson({
      'available': true,
      'tools_hash': 'all',
      'tools_hash_read': 'reads',
    });
    expect(a.toolsHashFor(writes: false), 'reads');
    expect(a.toolsHashFor(writes: true), 'all');
    expect(AssistantAvailability.fromStored(a.toStored()), a);

    // An older server sent one set: it is used either way.
    final old = AssistantAvailability.fromJson({
      'available': true,
      'tools_hash': 'all',
    });
    expect(old.toolsHashFor(writes: false), 'all');
  });
}
