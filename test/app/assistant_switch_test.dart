// Turning the assistant on saves the whole company, so it must only ever save
// the server's own copy of it, and say what the server made of it.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/app/assistant_switch.dart';
import 'package:admin/data/repositories/company_repository.dart';

import '../ui/features/shell/_shell_test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// The company as the server has it, which this device's copy is behind.
  late Map<String, Object?> server;
  late List<http.Request> puts;

  /// The server's answer to the save, where it isn't the settings saved.
  http.Response Function(http.Request put)? onPut;

  /// Whether the server can be reached to read it.
  late bool reachable;

  late ShellFixture fixture;
  CompanyRepository company() => fixture.services.company;

  http.Response ok() => http.Response(
    jsonEncode({
      'data': {'id': 'co1', 'settings': server, 'enabled_modules': 32767},
    }),
    200,
    headers: {'x-app-version': '5.14.1', 'x-minimum-client-version': '1.0.0'},
  );

  setUp(() async {
    server = {'name': 'Acme', 'invoice_footer': 'As the server has it'};
    puts = [];
    onPut = null;
    reachable = true;
    fixture = await buildFixture(
      companies: const [
        FakeCompany(
          id: 'co1',
          name: 'Acme',
          settings: {'invoice_footer': 'As it was'},
        ),
      ],
      currentCompanyId: 'co1',
      online: true,
      closeStreamsSynchronously: true,
      httpClient: MockClient((req) async {
        if (!req.url.path.endsWith('/companies/co1')) {
          return http.Response('{"data":[]}', 200);
        }
        if (req.method == 'PUT') {
          puts.add(req);
          if (onPut case final answer?) return answer(req);
          server = {
            ...(jsonDecode(req.body) as Map)['settings']
                as Map<String, dynamic>,
          };
          return ok();
        }
        return reachable ? ok() : http.Response('{}', 500);
      }),
    );
  });
  tearDown(() => fixture.dispose());

  Future<AssistantSwitchResult> save({
    bool on = true,
    bool fetchFirst = true,
  }) => saveAssistantSwitch(
    company: company(),
    sync: fixture.services.sync,
    companyId: 'co1',
    on: on,
    fetchFirst: fetchFirst,
  );

  test('saves the company as the server has it, with the switch on', () async {
    expect(await save(), AssistantSwitchResult.saved);
    final sent = jsonDecode(puts.single.body) as Map;
    expect(sent['settings'][kAssistantCompanySetting], isTrue);
    expect(sent['settings']['invoice_footer'], 'As the server has it');
  });

  test('a company it can\'t read is not saved, then or later', () async {
    reachable = false;
    await expectLater(save(), throwsA(anything));
    expect(await company().hasUnacceptedEdit('co1'), isFalse);
    expect(puts, isEmpty);

    // Nor one this device only has from signing in.
    await expectLater(save(fetchFirst: false), throwsStateError);
    expect(puts, isEmpty);
  });

  test('on there already is not saved again', () async {
    server[kAssistantCompanySetting] = true;
    expect(await save(), AssistantSwitchResult.saved);
    expect(puts, isEmpty);
  });

  test('turns it off, once the page has the company', () async {
    server[kAssistantCompanySetting] = true;
    await company().refresh('co1');
    expect(
      await save(on: false, fetchFirst: false),
      AssistantSwitchResult.saved,
    );
    expect(
      (jsonDecode(puts.single.body)
          as Map)['settings'][kAssistantCompanySetting],
      isFalse,
    );
  });

  test('a save the server did not keep is refused', () async {
    onPut = (_) => ok();
    expect(await save(), AssistantSwitchResult.refused);
  });

  test('a save it failed says so, and is tried again by the next', () async {
    onPut = (_) => http.Response('{"message":"x"}', 422);
    expect(await save(), AssistantSwitchResult.failed);

    onPut = null;
    expect(await save(), AssistantSwitchResult.saved);
    expect(server[kAssistantCompanySetting], isTrue);
  });
}
