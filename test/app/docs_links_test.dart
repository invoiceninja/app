import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/docs_links.dart';
import 'package:admin/domain/help/help_dialogs.dart';
import 'package:admin/domain/help/help_topics.dart';
import 'package:admin/ui/features/settings/settings_search_catalog.dart';

/// Every user-guide link the app makes, byte for byte. They all come from
/// `lib/app/docs_links.dart` now; this pins that gathering them moved none.
/// The switch to the new guide (`invoiceninja.com/docs/go/<topic>`) changes
/// these on purpose, and only when Hillel says so.
void main() {
  test('the base and the page builder', () {
    expect(kDocsSiteUrl, 'https://invoiceninja.github.io');
    expect(docsPageUrl(''), 'https://invoiceninja.github.io');
    expect(
      docsPageUrl('docs/user-guide/einvoicing'),
      'https://invoiceninja.github.io/docs/user-guide/einvoicing',
    );
  });

  test('every fixed page', () {
    final pages = {
      DocsLinks.home: 'https://invoiceninja.github.io',
      DocsLinks.hostedCustomDomain:
          'https://invoiceninja.github.io/docs/hosted/hosted-custom-domain',
      DocsLinks.eInvoicing:
          'https://invoiceninja.github.io/docs/user-guide/einvoicing',
      DocsLinks.designTemplates:
          'https://invoiceninja.github.io/docs/advanced-topics/templates',
      DocsLinks.templatesAndReminders:
          'https://invoiceninja.github.io/en/advanced-settings/#templates_and_reminders',
      DocsLinks.selfHostFilePermissions:
          'https://invoiceninja.github.io/docs/self-host-installation/#file-permissions',
      DocsLinks.selfHostFinalSetupSteps:
          'https://invoiceninja.github.io/docs/self-host-installation/#final-setup-steps',
      DocsLinks.selfHostPdfConversion:
          'https://invoiceninja.github.io/docs/self-host-troubleshooting/#pdf-conversion-issues',
      DocsLinks.selfHostCurrencyConversion:
          'https://invoiceninja.github.io/docs/self-host-installation/#currency-conversion',
      // Not the guide, and not behind the switch: the github.io page 404s.
      DocsLinks.apiReference: 'https://api-docs.invoicing.co/',
    };
    pages.forEach((actual, expected) => expect(actual, expected));
    expect(pages, hasLength(10));
  });

  test('the sidebar User Guide, per route', () {
    const routes = {
      '/clients/abc': 'https://invoiceninja.github.io/en/clients',
      '/dashboard': 'https://invoiceninja.github.io/en/user-guide',
      '/settings/company_details':
          'https://invoiceninja.github.io/en/basic-settings',
      '/settings/tax_settings':
          'https://invoiceninja.github.io/en/advanced-settings',
      '/invoices': 'https://invoiceninja.github.io/en/user-guide',
    };
    routes.forEach(
      (route, url) => expect(userGuideUrl(route), url, reason: route),
    );
  });

  test('every settings section\'s Learn more', () {
    final urls = {
      for (final s in kSettingsSections)
        if (s.docsUrl != null) s.slug: s.docsUrl,
    };
    expect(urls, const {
      'company_details':
          'https://invoiceninja.github.io/docs/user-guide/basic-settings#company_details',
      'user_details':
          'https://invoiceninja.github.io/docs/user-guide/basic-settings#user_details',
      'localization':
          'https://invoiceninja.github.io/docs/user-guide/basic-settings#localization',
      'online_payments':
          'https://invoiceninja.github.io/docs/user-guide/gateways',
      'tax_settings': 'https://invoiceninja.github.io/docs/user-guide/taxes',
      'product_settings':
          'https://invoiceninja.github.io/docs/user-guide/basic-settings#product_settings',
      'task_settings':
          'https://invoiceninja.github.io/docs/user-guide/basic-settings#task_settings',
      'tags':
          'https://invoiceninja.github.io/docs/user-guide/basic-settings#tag_settings',
      'expense_settings':
          'https://invoiceninja.github.io/docs/user-guide/basic-settings#expense_settings',
      'workflow_settings':
          'https://invoiceninja.github.io/docs/user-guide/advanced-settings#workflow_settings',
      'account_management':
          'https://invoiceninja.github.io/docs/user-guide/basic-settings#account_management',
      'backup_restore':
          'https://invoiceninja.github.io/docs/advanced-topics/import-and-export#backup-function',
      'import_export':
          'https://invoiceninja.github.io/docs/advanced-topics/import-and-export#import-data',
      'device_settings':
          'https://invoiceninja.github.io/docs/user-guide/basic-settings#device_settings',
      'invoice_design':
          'https://invoiceninja.github.io/docs/user-guide/advanced-settings#invoice_design',
      'custom_fields':
          'https://invoiceninja.github.io/docs/user-guide/advanced-settings#custom_fields',
      'generated_numbers':
          'https://invoiceninja.github.io/docs/user-guide/advanced-settings#generated_numbers',
      'client_portal':
          'https://invoiceninja.github.io/docs/user-guide/client-portal',
      'e_invoice': 'https://invoiceninja.github.io/docs/user-guide/einvoicing',
      'email_settings':
          'https://invoiceninja.github.io/docs/user-guide/advanced-settings#email_settings',
      'templates_and_reminders':
          'https://invoiceninja.github.io/docs/user-guide/advanced-settings#templates_and_reminders',
      'bank_accounts': 'https://invoiceninja.github.io/docs/user-guide/banking',
      'group_settings':
          'https://invoiceninja.github.io/docs/user-guide/advanced-settings#group_settings',
      'schedules':
          'https://invoiceninja.github.io/docs/advanced-topics/schedules',
      'users':
          'https://invoiceninja.github.io/docs/user-guide/advanced-settings#user_management',
    });
  });

  group('the new guide', () {
    tearDown(() => debugSetGuideBaseUrl(null));

    test('is off by default: no base, no topic links', () {
      expect(kGuideBaseUrl, isEmpty);
      expect(isNewGuideOn, isFalse);
      expect(
        guideUrl(
          'tasks',
          const GuideLook(app: GuideApp.desktop, palette: 'sand'),
        ),
        isNull,
      );
      expect(guideHomeUrl(), isNull);
    });

    test('a topic link carries the topic, the look and src=app, and '
        'nothing else', () {
      debugSetGuideBaseUrl('http://user-portal-docs-wt.test/');
      final url = Uri.parse(
        guideUrl(
          'settings.task_settings.task_round_to_nearest',
          const GuideLook(
            app: GuideApp.mobile,
            palette: 'espresso',
            accent: '2f7dc3',
            hosted: false,
          ),
        )!,
      );
      expect(url.origin, 'http://user-portal-docs-wt.test');
      expect(url.path, '/docs/go/settings.task_settings.task_round_to_nearest');
      expect(url.queryParameters, {
        'app': 'mobile',
        'palette': 'espresso',
        'accent': '2F7DC3',
        'host': 'self',
        'src': 'app',
      });
      expect(guideHomeUrl(), 'http://user-portal-docs-wt.test/docs/');
    });

    test('every fixed link names a topic the guide accepts', () {
      for (final topic in [
        GuideTopics.login,
        GuideTopics.portalDomain,
        GuideTopics.eInvoice,
        GuideTopics.verifactu,
        GuideTopics.designTemplates,
        GuideTopics.templatesAndReminders,
        for (final key in HelpDialog.details['health_check']!)
          GuideTopics.healthCheck(key),
      ]) {
        expect(isValidHelpTopic(topic), isTrue, reason: topic);
      }
      expect(
        GuideTopics.healthCheck('queue_not_enabled'),
        HelpDialogs.healthCheck.topicOver('', detail: 'queue_not_enabled'),
      );
    });

    test('a default or malformed accent is left out', () {
      debugSetGuideBaseUrl('https://example.test');
      expect(const GuideLook(app: GuideApp.desktop, palette: 'sand').query, {
        'app': 'desktop',
        'palette': 'sand',
        'host': 'hosted',
        'src': 'app',
      });
      expect(
        const GuideLook(
          app: GuideApp.desktop,
          palette: 'sand',
          accent: '#123',
        ).query.containsKey('accent'),
        isFalse,
      );
    });
  });
}
