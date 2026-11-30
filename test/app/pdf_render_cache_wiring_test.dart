import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/services/connectivity_watcher.dart';
import 'package:admin/data/services/token_storage.dart';
import 'package:admin/ui/features/billing_shared/billing_doc_type.dart';
import 'package:admin/ui/features/billing_shared/pdf/pdf_render_cache.dart';

/// The PDF render cache holds the documents themselves: a session end and a
/// company switch must both empty it (docs/pdf-preview-refresh.md).
void main() {
  late AppDatabase db;
  late Services services;
  const key = PdfRenderKey(
    companyId: 'company-1',
    type: BillingDocType.invoice,
    id: 'inv-1',
  );

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    services = Services.build(
      db: db,
      tokenStorage: InMemoryTokenStorage(),
      connectivityWatcher: ConnectivityWatcher.fixed(online: false),
      httpClient: MockClient((_) async => http.Response('{"data":[]}', 200)),
    );
    services.pdfRenders.put(
      key,
      deliveryNote: false,
      revision: 1,
      bytes: Uint8List.fromList('%PDF-1.4\n%%EOF\n'.codeUnits),
    );
  });

  tearDown(() async {
    services.refreshScheduler.stop();
    await services.auth.dispose();
    await db.close();
  });

  test('a session end drops every render', () async {
    await services.auth.onBeforeLogout!();
    expect(services.pdfRenders.length, 0);
  });

  test('a company switch drops every render', () {
    services.auth.onActiveCompanyChanged!('company-2');
    expect(services.pdfRenders.length, 0);
  });
}
