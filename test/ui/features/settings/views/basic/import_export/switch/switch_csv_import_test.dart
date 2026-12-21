import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/models/domain/import_preview.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/import_api.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/switch_import/switch_import.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_import_view_model.dart';

import '../../../../../../../domain/switch_import/_switch_fixtures.dart';

UploadSource file(String name, String text) =>
    BytesUploadSource(Uint8List.fromList(utf8.encode(text)), name);

/// The value of the multipart part named [name], and its filename.
({String? value, String? filename}) part(Uint8List body, String name) {
  final text = utf8.decode(body, allowMalformed: true);
  final start = text.indexOf('name="$name"');
  if (start < 0) return (value: null, filename: null);
  final headerEnd = text.indexOf('\r\n\r\n', start);
  final header = text.substring(start, headerEnd);
  final fn = RegExp(r'filename="([^"]*)"').firstMatch(header)?.group(1);
  final end = text.indexOf('\r\n--', headerEnd + 4);
  return (value: text.substring(headerEnd + 4, end), filename: fn);
}

/// A preimport answer for [entity]: [columns] and [available] fields, no
/// hints.
ImportPreview preview(
  String entity,
  List<String> columns,
  List<String> available, {
  String hash = 'h',
}) => ImportPreview(
  hash: '$hash-$entity',
  entity: entity,
  columns: columns,
  sample: const [],
  available: available,
  hints: const [],
);

List<String> header(String csv) => csv.split('\n').first.split(',');

const _fields = {
  'client': ['client.name', 'contact.email', 'contact.first_name'],
  'invoice': [
    'invoice.number',
    'client.name',
    'invoice.date',
    'item.cost',
    'payment.amount',
  ],
  'product': ['product.product_key', 'product.notes', 'product.price'],
  'expense': ['expense.amount', 'expense.date'],
};

/// Every call the flow makes, in order: `pre:<entities>`,
/// `import:<entities>`, `importer:<type>`.
typedef Calls = List<String>;

SwitchImportViewModel vmFor(
  SwitchSource source, {
  required Calls calls,
  Future<void> Function()? onImport,
  Future<({String message, String? hash})> Function()? onImporter,
  Map<String, List<String>> Function()? fields,
  DateTime Function()? now,
  Future<bool> Function()? isOnline,
  List<Map<String, Map<int, String>>>? sentMaps,
  List<String>? sentHashes,
}) {
  var preimports = 0;
  return SwitchImportViewModel(
    source: source,
    runImport: ({required importType, required files, skipReminders}) async {
      calls.add('importer:$importType');
      return onImporter == null
          ? (message: 'Import started', hash: null)
          : onImporter();
    },
    preImport: (files) async {
      preimports++;
      calls.add('pre:${[for (final f in files) f.entity].join(',')}');
      final offered = (fields ?? () => _fields)();
      return {
        for (final f in files)
          f.entity: preview(
            f.entity,
            header(utf8.decode(f.bytes)),
            offered[f.entity]!,
            hash: 'h$preimports',
          ),
      };
    },
    runCsvImport:
        ({
          required hash,
          required skipHeader,
          required columnMaps,
          skipReminders,
        }) async {
          calls.add('import:${columnMaps.keys.join(',')}');
          sentMaps?.add(columnMaps);
          sentHashes?.add(hash);
          await onImport?.call();
          return 'Import started';
        },
    now: now,
    count: (_) async => null,
    isOnline: isOnline ?? () async => true,
  );
}

void main() {
  group('the generic CSV requests are React\'s, every entity in one', () {
    test(
      'one preimport with every files[<entity>]; one import with hash, '
      'import_type=csv, skip_header and a column_map of every entity',
      () async {
        final requests = <http.Request>[];
        final client = ApiClient(
          credentials: ValueNotifier<ApiCredentials?>(
            const ApiCredentials(baseUrl: 'https://test', token: 't'),
          ),
          passwordCache: PasswordCache(),
          onUnauthorized: () async {},
          httpClient: MockClient((req) async {
            requests.add(req);
            if (req.url.path == '/api/v1/preimport') {
              final mappings = <String, dynamic>{};
              for (final entity in ['client', 'invoice', 'product']) {
                final text = part(req.bodyBytes, 'files[$entity]').value;
                if (text == null) continue;
                final columns = header(text);
                mappings[entity] = {
                  'available': _fields[entity],
                  'headers': [columns, <String>[]],
                  'hints': [for (final _ in columns) null],
                };
              }
              return http.Response(
                jsonEncode({'hash': 'one-hash', 'mappings': mappings}),
                200,
              );
            }
            return http.Response('{"message":"Import started"}', 200);
          }),
        );
        final api = ImportApi(client);
        final vm = SwitchImportViewModel(
          source: SwitchSource.xero,
          runImport: api.startThirdPartyImport,
          preImport: api.preImportAll,
          runCsvImport: api.runImportAll,
          count: (_) async => null,
          isOnline: () async => true,
        );
        addTearDown(vm.dispose);
        // Added invoices first: they are listed in the server's order.
        await vm.addSources([
          file('SalesInvoices.csv', xeroInvoices),
          file('Contacts.csv', xeroContacts),
          file('Items.csv', xeroItems),
        ]);
        await vm.toCheck();
        expect(vm.step, SwitchStep.check);
        expect(await vm.runImport(), isNull);
        expect(vm.step, SwitchStep.result);

        expect(
          [for (final r in requests) r.url.path],
          ['/api/v1/preimport', '/api/v1/import'],
        );
        // Preimport: each file byte for byte as files[<entity>], as React's
        // UploadImport.tsx appends one; import_type an entity, as React's.
        final pre = requests[0];
        expect(part(pre.bodyBytes, 'import_type').value, 'client');
        final contacts = part(pre.bodyBytes, 'files[client]');
        expect(contacts.value, xeroContacts);
        expect(contacts.filename, 'Contacts.csv');
        expect(
          part(pre.bodyBytes, 'files[invoice]').filename,
          'SalesInvoices.csv',
        );
        expect(part(pre.bodyBytes, 'files[product]').value, xeroItems);

        // Import: React's payload, every entity under the one hash.
        final body = jsonDecode(requests[1].body) as Map<String, dynamic>;
        expect(body.keys.toSet(), {
          'hash',
          'import_type',
          'skip_header',
          'column_map',
        });
        expect(body['hash'], 'one-hash');
        expect(body['import_type'], 'csv');
        expect(body['skip_header'], true);
        final map = body['column_map'] as Map<String, dynamic>;
        expect(map.keys, ['client', 'invoice', 'product']);
        expect(map['client'], {
          'mapping': {
            '0': 'client.name',
            '2': 'contact.email',
            '3': 'contact.first_name',
          },
        });
        final columns = header(xeroInvoicesHeader.trim());
        expect(map['invoice'], {
          'mapping': {
            '${columns.indexOf('ContactName')}': 'client.name',
            '${columns.indexOf('InvoiceNumber')}': 'invoice.number',
            '${columns.indexOf('InvoiceDate')}': 'invoice.date',
            '${columns.indexOf('UnitAmount')}': 'item.cost',
            '${columns.indexOf('InvoiceAmountPaid')}': 'payment.amount',
          },
        });
        expect(map['product'], {
          'mapping': {
            '0': 'product.product_key',
            '7': 'product.notes',
            '8': 'product.price',
          },
        });
        expect(vm.outcomes.single.state, SwitchPartState.started);
        expect(vm.outcomes.single.kinds, [
          SwitchFileKind.xeroContacts,
          SwitchFileKind.xeroInvoices,
          SwitchFileKind.xeroItems,
        ]);
      },
    );
  });

  group('the parts, one after another', () {
    test('a double tap on Import sends once', () async {
      final calls = <String>[];
      final gate = Completer<void>();
      final vm = vmFor(
        SwitchSource.xero,
        calls: calls,
        onImport: () => gate.future,
      );
      addTearDown(vm.dispose);
      await vm.addSources([file('Contacts.csv', xeroContacts)]);
      await vm.toCheck();
      final first = vm.runImport();
      final second = vm.runImport();
      expect(vm.busy, isTrue);
      expect(await second, isNull);
      gate.complete();
      expect(await first, isNull);
      expect(calls.where((c) => c.startsWith('import:')), ['import:client']);
    });

    test('FreshBooks: its importer first; the generic files only once it '
        'answered, in one request', () async {
      final calls = <String>[];
      final importer = Completer<({String message, String? hash})>();
      final sentHashes = <String>[];
      final vm = vmFor(
        SwitchSource.freshbooks,
        calls: calls,
        onImporter: () => importer.future,
        sentHashes: sentHashes,
      );
      addTearDown(vm.dispose);
      await vm.addSources([
        file('expenses.csv', freshbooksExpensesLike),
        file('clients.csv', freshbooksClients),
        file('items.csv', freshbooksItemsLike),
        file('invoices.csv', freshbooksInvoices),
      ]);
      // The two it can't recognise are given their kinds by the user.
      final unknown = [
        for (final f in vm.files)
          if (f.reading.problem == SwitchFileProblem.unknownCsv) f,
      ];
      expect(unknown, hasLength(2));
      expect(vm.assignableTo(unknown.first), [
        SwitchFileKind.freshbooksItems,
        SwitchFileKind.freshbooksExpenses,
      ]);
      vm.assign(unknown[0], SwitchFileKind.freshbooksExpenses);
      expect(vm.assignableTo(unknown[1]), [SwitchFileKind.freshbooksItems]);
      vm.assign(unknown[1], SwitchFileKind.freshbooksItems);
      await vm.toCheck();
      // No hint for the expenses' Amount here: Import waits for the user
      // to match it.
      expect(vm.canImport, isFalse);
      vm.setColumn(unknown[0], 4, 'expense.amount');
      expect(vm.canImport, isTrue);
      final running = vm.runImport();
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(calls, ['pre:product,expense', 'importer:freshbooks']);
      importer.complete((message: 'Import started', hash: null));
      expect(await running, isNull);
      expect(calls, [
        'pre:product,expense',
        'importer:freshbooks',
        // Uploaded again, for a whole cache time behind the importer's job.
        'pre:product,expense',
        'import:product,expense',
      ]);
      expect(sentHashes, ['h2-product']);
      expect(vm.outcomes.map((o) => o.kinds), [
        [SwitchFileKind.freshbooksClients, SwitchFileKind.freshbooksInvoices],
        [SwitchFileKind.freshbooksItems, SwitchFileKind.freshbooksExpenses],
      ]);
      expect(
        vm.countedEntities,
        containsAll([SwitchCountEntity.products, SwitchCountEntity.expenses]),
      );
      expect(
        vm.promised,
        containsAll([SwitchCountEntity.products, SwitchCountEntity.expenses]),
      );
    });

    for (final (error, state) in [
      (const NetworkException('dropped'), SwitchPartState.notSent),
      (const ServerException(503, 'Busy'), SwitchPartState.notSent),
      (const ServerException(413, 'Too large'), SwitchPartState.refused),
    ]) {
      test('the upload again after the importer failing ($error) says $state, '
          'and nothing of it goes', () async {
        final calls = <String>[];
        var fail = false;
        final vm = vmFor(
          SwitchSource.freshbooks,
          calls: calls,
          onImporter: () async {
            fail = true;
            return (message: 'Import started', hash: null);
          },
          fields: () => fail ? throw error : _fields,
        );
        addTearDown(vm.dispose);
        await vm.addSources([
          file('clients.csv', freshbooksClients),
          file('invoices.csv', freshbooksInvoices),
          file('items.csv', freshbooksItemsLike),
        ]);
        vm.assign(vm.files.last, SwitchFileKind.freshbooksItems);
        await vm.toCheck();
        expect(await vm.runImport(), isNull);
        expect(calls, ['pre:product', 'importer:freshbooks', 'pre:product']);
        expect(vm.outcomes.map((o) => o.state), [
          SwitchPartState.started,
          state,
        ]);
        expect(vm.locked, isTrue);
      });
    }

    test(
      'after a part that may have started, nothing more is sent, ever',
      () async {
        final calls = <String>[];
        final vm = vmFor(
          SwitchSource.freshbooks,
          calls: calls,
          onImport: () async => throw const ServerException(504, 'Gateway'),
        );
        addTearDown(vm.dispose);
        await vm.addSources([
          file('clients.csv', freshbooksClients),
          file('invoices.csv', freshbooksInvoices),
          file('items.csv', freshbooksItemsLike),
        ]);
        vm.assign(vm.files.last, SwitchFileKind.freshbooksItems);
        await vm.toCheck();
        expect(await vm.runImport(), isNull);
        expect(calls, [
          'pre:product',
          'importer:freshbooks',
          'pre:product',
          'import:product',
        ]);
        expect(vm.step, SwitchStep.result);
        expect(vm.locked, isTrue);
        expect(vm.outcomes.map((o) => o.state), [
          SwitchPartState.started,
          SwitchPartState.unknown,
        ]);
        // Nothing re-sends it.
        expect(vm.canImport, isFalse);
        expect(await vm.runImport(), isNull);
        expect(calls, hasLength(4));
      },
    );

    test('a first part that may have started locks Check and sends no '
        'other', () async {
      final calls = <String>[];
      final vm = vmFor(
        SwitchSource.freshbooks,
        calls: calls,
        onImporter: () async => throw const NetworkException('reset'),
      );
      addTearDown(vm.dispose);
      await vm.addSources([
        file('clients.csv', freshbooksClients),
        file('invoices.csv', freshbooksInvoices),
        file('items.csv', freshbooksItemsLike),
      ]);
      vm.assign(vm.files.last, SwitchFileKind.freshbooksItems);
      await vm.toCheck();
      final failure = await vm.runImport();
      expect(failure, isA<SwitchOutcomeUnknown>());
      expect(vm.step, SwitchStep.check);
      expect(vm.locked, isTrue);
      expect(calls, ['pre:product', 'importer:freshbooks']);
      expect(vm.outcomes.map((o) => o.state), [
        SwitchPartState.unknown,
        SwitchPartState.notSent,
      ]);
      await vm.runImport();
      expect(calls, hasLength(2));
    });

    test('a first part the server refused leaves another try open', () async {
      final calls = <String>[];
      var refuse = true;
      final vm = vmFor(
        SwitchSource.xero,
        calls: calls,
        onImport: () async {
          if (refuse) throw const ValidationException('No', {});
        },
      );
      addTearDown(vm.dispose);
      await vm.addSources([file('Contacts.csv', xeroContacts)]);
      await vm.toCheck();
      expect(await vm.runImport(), isA<SwitchRefused>());
      expect(vm.locked, isFalse);
      expect(vm.canImport, isTrue);
      refuse = false;
      expect(await vm.runImport(), isNull);
      expect(vm.step, SwitchStep.result);
    });

    test('files preimported over 5 minutes ago are uploaded again, the '
        'reviewed map kept', () async {
      final calls = <String>[];
      var clock = DateTime(2026, 12, 21, 9);
      final sentMaps = <Map<String, Map<int, String>>>[];
      final sentHashes = <String>[];
      final vm = vmFor(
        SwitchSource.xero,
        calls: calls,
        now: () => clock,
        sentMaps: sentMaps,
        sentHashes: sentHashes,
      );
      addTearDown(vm.dispose);
      await vm.addSources([file('Contacts.csv', xeroContacts)]);
      await vm.toCheck();
      final f = vm.csvFiles.single;
      vm.setColumn(f, 3, '');
      clock = clock.add(const Duration(minutes: 5));
      await vm.runImport();
      expect(calls, ['pre:client', 'pre:client', 'import:client']);
      expect(sentMaps.single['client']![3], '');
      // The new upload's hash, not the first one's.
      expect(sentHashes, ['h2-client']);
    });

    test('a preimport again whose fields leave a required one unmatched '
        'sends nothing', () async {
      final calls = <String>[];
      var clock = DateTime(2026, 12, 21, 9);
      var offered = _fields;
      final vm = vmFor(
        SwitchSource.xero,
        calls: calls,
        now: () => clock,
        fields: () => offered,
      );
      addTearDown(vm.dispose);
      await vm.addSources([file('Contacts.csv', xeroContacts)]);
      await vm.toCheck();
      expect(vm.canImport, isTrue);
      clock = clock.add(const Duration(minutes: 6));
      // The server's fields changed under it, and the columns with them.
      offered = {
        ..._fields,
        'client': const ['contact.email'],
      };
      vm.planFor(vm.csvFiles.single)!.preview = preview('client', const [
        'Other',
      ], _fields['client']!);
      expect(await vm.runImport(), isNull);
      expect(calls, ['pre:client', 'pre:client']);
      expect(vm.step, SwitchStep.check);
      expect(vm.canImport, isFalse);
      expect(vm.planFor(vm.csvFiles.single)!.unmatched, [
        ['client.name'],
      ]);
    });
  });

  group('Check', () {
    test(
      'an unmatched required field blocks Import until it is matched',
      () async {
        final calls = <String>[];
        final vm = vmFor(
          SwitchSource.xero,
          calls: calls,
          fields: () => {
            ..._fields,
            'client': const ['contact.email'],
          },
        );
        addTearDown(vm.dispose);
        await vm.addSources([file('Contacts.csv', xeroContacts)]);
        await vm.toCheck();
        final f = vm.csvFiles.single;
        expect(vm.planFor(f)!.unmatched, [
          ['client.name'],
        ]);
        expect(vm.canImport, isFalse);
        expect(await vm.runImport(), isNull);
        expect(calls.where((c) => c.startsWith('import:')), isEmpty);
        vm.setColumn(f, 0, 'client.name');
        expect(vm.canImport, isTrue);
      },
    );

    test('offline at Continue: nothing is uploaded, and Check waits', () async {
      final calls = <String>[];
      final vm = vmFor(
        SwitchSource.xero,
        calls: calls,
        isOnline: () async => false,
      );
      addTearDown(vm.dispose);
      await vm.addSources([file('Contacts.csv', xeroContacts)]);
      await vm.toCheck();
      expect(calls, isEmpty);
      expect(vm.step, SwitchStep.upload);
      expect(vm.prepareFailure!.failure, isA<SwitchOffline>());
    });

    test('a Xero page needs one file, any of the three', () async {
      final vm = vmFor(SwitchSource.xero, calls: []);
      addTearDown(vm.dispose);
      expect(vm.canContinue, isFalse);
      await vm.addSources([file('Items.csv', xeroItems)]);
      expect(vm.canContinue, isTrue);
      expect(vm.missingOptionalKinds, [
        SwitchFileKind.xeroContacts,
        SwitchFileKind.xeroInvoices,
      ]);
    });
  });
}
