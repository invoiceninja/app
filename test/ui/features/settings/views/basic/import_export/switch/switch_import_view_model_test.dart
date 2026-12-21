import 'dart:async';
import 'dart:convert';

import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/app/version.dart';
import 'package:admin/data/services/import_api.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/switch_import/switch_import.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_import_view_model.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_upload_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../../../../../domain/switch_import/_switch_fixtures.dart'
    show freshbooksClients, freshbooksInvoices, waveAccounting, waveCustomers;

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

void main() {
  group('the server gate', () {
    test('off while the release is unknown, whatever the server says', () {
      expect(ServerFeatures.importStatusAndSkipReminders, isNull);
      expect(switchTracksImports('99.0.0'), isFalse);
      expect(switchTracksImports(null, since: '5.14.9'), isFalse);
    });

    test('on from the release that carries it', () {
      expect(switchTracksImports('5.14.9', since: '5.14.9'), isTrue);
      expect(switchTracksImports('5.15.0', since: '5.14.9'), isTrue);
      expect(switchTracksImports('5.14.8', since: '5.14.9'), isFalse);
    });

    test('a view model told the server can\'t is never told otherwise', () {
      final vm = SwitchImportViewModel(
        source: SwitchSource.wave,
        runImport:
            ({required importType, required files, skipReminders}) async =>
                (message: '', hash: 'h'),
        count: (_) async => null,
        isOnline: () async => true,
        readStatus: (_) async => null,
      );
      addTearDown(vm.dispose);
      expect(vm.offersSkipReminders, isFalse);
    });
  });

  group('the import request is React\'s', () {
    Future<http.Request?> importWith(
      SwitchSource source,
      List<UploadSource> files, {
      bool tracks = false,
      List<String>? statuses,
      void Function(SwitchImportViewModel vm)? check,
    }) async {
      http.Request? captured;
      final reads = <String>[];
      final client = ApiClient(
        credentials: ValueNotifier<ApiCredentials?>(
          const ApiCredentials(baseUrl: 'https://test', token: 't'),
        ),
        passwordCache: PasswordCache(),
        onUnauthorized: () async {},
        httpClient: MockClient((req) async {
          if (req.method == 'GET') {
            reads.add(req.url.path);
            final next = statuses!.isEmpty ? 'completed' : statuses.removeAt(0);
            return http.Response(
              jsonEncode({
                'status': next,
                if (next == 'completed') ...{
                  'entity_count': {'clients': 3, 'invoices': 2},
                  'error_count': {'client': 1},
                  'errors': {
                    'client': [
                      {
                        'client': {'name': 'X-Men'},
                        'error': 'Client already exists',
                      },
                    ],
                  },
                },
              }),
              200,
            );
          }
          captured = req;
          return http.Response(
            '{"message":"Import started","hash":"abc123"}',
            200,
          );
        }),
      );
      final api = ImportApi(client);
      final vm = SwitchImportViewModel(
        source: source,
        runImport: api.startThirdPartyImport,
        count: (_) async => null,
        isOnline: () async => true,
        tracksImports: tracks,
        readStatus: api.importStatus,
        statusEvery: const Duration(milliseconds: 5),
      );
      addTearDown(vm.dispose);
      await vm.addSources(files);
      expect(vm.canContinue, isTrue);
      await vm.toCheck();
      expect(vm.offersSkipReminders, tracks);
      check?.call(vm);
      expect(await vm.runImport(), isNull);
      expect(vm.step, SwitchStep.result);
      if (tracks) {
        for (var i = 0; i < 100 && !(vm.status?.isFinal ?? false); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(reads.first, '/api/v1/import/abc123');
        expect(vm.followsStatus, isTrue);
      } else {
        expect(reads, isEmpty);
        expect(vm.followsStatus, isFalse);
      }
      return captured;
    }

    test('FreshBooks: import_type=freshbooks, files[client] and '
        'files[invoice], byte for byte', () async {
      final req = await importWith(SwitchSource.freshbooks, [
        // Added in the "wrong" order: the slot comes from the header row.
        file('invoices.csv', freshbooksInvoices),
        file('clients.csv', freshbooksClients),
      ]);
      expect(req!.method, 'POST');
      expect(req.url.path, '/api/v1/import');
      expect(part(req.bodyBytes, 'import_type').value, 'freshbooks');
      final client = part(req.bodyBytes, 'files[client]');
      expect(client.value, freshbooksClients);
      expect(client.filename, 'clients.csv');
      final invoice = part(req.bodyBytes, 'files[invoice]');
      expect(invoice.value, freshbooksInvoices);
      expect(invoice.filename, 'invoices.csv');
      // No hash: with one, the server reads its cache, not the files, and
      // requires a column map (`ImportRequest`).
      expect(part(req.bodyBytes, 'hash').value, isNull);
      // A server without the capability is never sent the option.
      expect(part(req.bodyBytes, 'skip_reminders').value, isNull);
    });

    test('a server that has it: skip_reminders on by default, and Result '
        'follows GET /import/{hash} to its counts and errors', () async {
      late SwitchImportViewModel seen;
      final req = await importWith(
        SwitchSource.freshbooks,
        [
          file('clients.csv', freshbooksClients),
          file('invoices.csv', freshbooksInvoices),
        ],
        tracks: true,
        statuses: ['queued', 'running'],
        check: (vm) => seen = vm,
      );
      expect(part(req!.bodyBytes, 'skip_reminders').value, '1');
      expect(seen.remindersSkipped, isTrue);
      final status = seen.status!;
      expect(status.state, ImportState.completed);
      expect(status.created, {'clients': 3, 'invoices': 2});
      expect(status.errorCounts, {'client': 1});
      expect(status.errors['client'], ['Client already exists']);
    });

    test('turned off, skip_reminders is sent as 0', () async {
      final req = await importWith(
        SwitchSource.wave,
        [
          file('customers.csv', waveCustomers),
          file('accounting.csv', waveAccounting),
        ],
        tracks: true,
        statuses: [],
        check: (vm) => vm.skipReminders = false,
      );
      expect(part(req!.bodyBytes, 'skip_reminders').value, '0');
    });

    test('Wave: import_type=waveaccounting, the accounting file as '
        'files[invoice]', () async {
      final req = await importWith(SwitchSource.wave, [
        file('customers.csv', waveCustomers),
        file('accounting.csv', waveAccounting),
      ]);
      expect(part(req!.bodyBytes, 'import_type').value, 'waveaccounting');
      expect(part(req.bodyBytes, 'files[client]').value, waveCustomers);
      expect(part(req.bodyBytes, 'files[invoice]').value, waveAccounting);
    });
  });

  group('files', () {
    SwitchImportViewModel vm0(SwitchSource source) {
      final vm = SwitchImportViewModel(
        source: source,
        runImport:
            ({required importType, required files, skipReminders}) async =>
                (message: '', hash: null),
        count: (_) async => null,
        isOnline: () async => true,
      );
      addTearDown(vm.dispose);
      return vm;
    }

    test(
      'another product\'s file is named, and switching source keeps it',
      () async {
        final vm = vm0(SwitchSource.wave);
        await vm.addSources([
          file('clients.csv', freshbooksClients),
          file('invoices.csv', freshbooksInvoices),
        ]);
        expect(
          vm.files.map(vm.statusOf),
          everyElement(SwitchFileStatus.wrongSource),
        );
        expect(vm.canContinue, isFalse);
        vm.source = SwitchSource.freshbooks;
        expect(vm.files.map(vm.statusOf), everyElement(SwitchFileStatus.ready));
        expect(vm.canContinue, isTrue);
      },
    );

    test(
      'a second file of one kind is left out; a missing one is asked for',
      () async {
        final vm = vm0(SwitchSource.freshbooks);
        await vm.addSources([
          file('a.csv', freshbooksClients),
          file('b.csv', freshbooksClients),
          file('notes.pdf', 'x'),
        ]);
        expect(vm.files.map(vm.statusOf), [
          SwitchFileStatus.ready,
          SwitchFileStatus.duplicate,
          SwitchFileStatus.problem,
        ]);
        expect(vm.missingKinds, [SwitchFileKind.freshbooksInvoices]);
        expect(vm.canContinue, isFalse);
      },
    );
  });

  group('import failures', () {
    Future<SwitchImportViewModel> atCheck({
      required SwitchImportRunner run,
      bool online = true,
    }) async {
      final vm = SwitchImportViewModel(
        source: SwitchSource.freshbooks,
        runImport: run,
        count: (_) async => null,
        isOnline: () async => online,
      );
      addTearDown(vm.dispose);
      await vm.addSources([
        file('c.csv', freshbooksClients),
        file('i.csv', freshbooksInvoices),
      ]);
      await vm.toCheck();
      return vm;
    }

    test('offline: nothing is sent', () async {
      var sent = 0;
      final vm = await atCheck(
        online: false,
        run: ({required importType, required files, skipReminders}) async {
          sent++;
          return (message: '', hash: null);
        },
      );
      expect(await vm.runImport(), isA<SwitchOffline>());
      expect(sent, 0);
      expect(vm.step, SwitchStep.check);
    });

    // Anything that may have reached the importer locks the flow: a second
    // runImport sends nothing.
    for (final (name, error) in <(String, Object)>[
      ('a dropped connection', const NetworkException('reset')),
      ('a 503', const ServerException(503, 'Service Unavailable')),
      ('a 504 from a proxy', const ServerException(504, 'Gateway Timeout')),
      ('a 2xx whose body will not parse', const FormatException('<html>')),
      ('a timeout', TimeoutException('slow')),
      ('a redirect', const ServerRedirectException(302)),
    ]) {
      test('$name: may have started, so no second Import goes out', () async {
        var posts = 0;
        final vm = await atCheck(
          run: ({required importType, required files, skipReminders}) {
            posts++;
            throw error;
          },
        );
        final failure = await vm.runImport();
        expect(failure, isA<SwitchOutcomeUnknown>());
        expect(
          (failure! as SwitchOutcomeUnknown).dropped,
          error is NetworkException,
        );
        expect(vm.locked, isTrue);
        expect(vm.canImport, isFalse);
        expect(await vm.runImport(), isNull);
        vm.backToUpload();
        await vm.toCheck();
        expect(await vm.runImport(), isNull);
        expect(posts, 1);
      });
    }

    test('a 4xx with the server\'s words is a refusal, and another try may '
        'go', () async {
      var posts = 0;
      final vm = await atCheck(
        run: ({required importType, required files, skipReminders}) {
          posts++;
          throw const ValidationException('The given data was invalid.', {
            'files.client': ['The files.client must be a file of type: csv.'],
          });
        },
      );
      expect(await vm.runImport(), isA<SwitchRefused>());
      expect(vm.locked, isFalse);
      expect(vm.canImport, isTrue);
      await vm.runImport();
      expect(posts, 2);
    });
  });

  group('what arrived, read back', () {
    /// A server whose totals [server] the test moves; [promisedPaid] is the
    /// FreshBooks invoices file's paid invoice.
    ({SwitchImportViewModel vm, Map<SwitchCountEntity, int?> server}) harness({
      Map<SwitchCountEntity, int?>? start,
      List<String>? log,
      bool tracks = false,
      SwitchStatusReader? readStatus,
    }) {
      final server = <SwitchCountEntity, int?>{
        SwitchCountEntity.clients: 2,
        SwitchCountEntity.invoices: 0,
        SwitchCountEntity.payments: 0,
        ...?start,
      };
      final vm = SwitchImportViewModel(
        source: SwitchSource.freshbooks,
        runImport:
            ({required importType, required files, skipReminders}) async {
              log?.add('POST');
              return (message: '', hash: tracks ? 'h' : null);
            },
        count: (e) async {
          // Answered a moment later, as a request is: the log says when the
          // total came back, not when it was asked for.
          await Future<void>.delayed(const Duration(milliseconds: 1));
          log?.add('count ${e.name}');
          return server[e];
        },
        isOnline: () async => true,
        tracksImports: tracks,
        readStatus: readStatus,
        pollEvery: const Duration(milliseconds: 5),
        statusEvery: const Duration(milliseconds: 5),
        maxPolls: 200,
      );
      addTearDown(vm.dispose);
      return (vm: vm, server: server);
    }

    Future<void> toImport(SwitchImportViewModel vm) async {
      await vm.addSources([
        file('c.csv', freshbooksClients),
        file('i.csv', freshbooksInvoices),
      ]);
      await vm.toCheck();
      await vm.runImport();
    }

    Future<void> reads(int n) =>
        Future<void>.delayed(Duration(milliseconds: 5 * n + 3));

    test('every total is read before the files go, with no wait', () async {
      final log = <String>[];
      final h = harness(log: log);
      // Straight from Check to Import: nothing read the totals at Check.
      await toImport(h.vm);
      final post = log.indexOf('POST');
      expect(
        log.sublist(0, post),
        unorderedEquals(['count clients', 'count invoices', 'count payments']),
      );
    });

    test('keeps reading while a kind the files promise has not risen, '
        'however still the others hold', () async {
      final h = harness();
      await toImport(h.vm);
      h.server[SwitchCountEntity.clients] = 5;
      await reads(12);
      expect(h.vm.arrived, {SwitchCountEntity.clients: 3});
      // Twelve equal reads, but invoices and payments are promised.
      expect(h.vm.landed, isFalse);
      expect(h.vm.readBackOver, isFalse);
      h.server[SwitchCountEntity.invoices] = 2;
      h.server[SwitchCountEntity.payments] = 1;
      for (var i = 0; i < 100 && !h.vm.landed; i++) {
        await reads(1);
      }
      expect(h.vm.landed, isTrue);
      expect(h.vm.arrived, {
        SwitchCountEntity.clients: 3,
        SwitchCountEntity.invoices: 2,
        SwitchCountEntity.payments: 1,
      });
    });

    test('a kind whose total could not be read before claims no count, and '
        'the others are still read', () async {
      final h = harness(start: {SwitchCountEntity.payments: null});
      await toImport(h.vm);
      expect(h.vm.counts(SwitchCountEntity.payments), isFalse);
      h.server
        ..[SwitchCountEntity.clients] = 5
        ..[SwitchCountEntity.invoices] = 2
        ..[SwitchCountEntity.payments] = 9;
      for (var i = 0; i < 100 && !h.vm.landed; i++) {
        await reads(1);
      }
      expect(h.vm.landed, isTrue);
      expect(h.vm.arrived.containsKey(SwitchCountEntity.payments), isFalse);
    });

    test('no total at all: nothing is polled, and Result says so', () async {
      final h = harness(
        start: {
          SwitchCountEntity.clients: null,
          SwitchCountEntity.invoices: null,
          SwitchCountEntity.payments: null,
        },
      );
      await toImport(h.vm);
      expect(h.vm.readBackOver, isTrue);
      expect(h.vm.arrived, isEmpty);
    });

    test(
      'the server\'s report gone (404): the totals are read instead',
      () async {
        final h = harness(tracks: true, readStatus: (_) async => null);
        await toImport(h.vm);
        await reads(1);
        expect(h.vm.statusGone, isTrue);
        h.server[SwitchCountEntity.clients] = 4;
        await reads(3);
        expect(h.vm.arrived, {SwitchCountEntity.clients: 2});
      },
    );

    test('a report that keeps failing is given up after a few tries, for the '
        'totals', () async {
      var asked = 0;
      final h = harness(
        tracks: true,
        readStatus: (_) async {
          asked++;
          throw const PermissionDeniedException();
        },
      );
      await toImport(h.vm);
      await reads(10);
      expect(asked, 3);
      expect(h.vm.statusGone, isTrue);
      h.server[SwitchCountEntity.clients] = 3;
      await reads(3);
      expect(h.vm.arrived, {SwitchCountEntity.clients: 1});
    });
  });
}
