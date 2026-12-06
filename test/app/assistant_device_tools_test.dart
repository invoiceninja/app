import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/assistant_device_tools.dart';
import 'package:admin/data/services/request_scope.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_links_answer.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/ui/features/assistant/answers/assistant_answer_view.dart';
import 'package:admin/ui/features/assistant/tools/assistant_device_handlers.dart';

void main() {
  const call = AssistantDeviceCall('find_setting', {'query': 'logo'});
  const answered = AssistantDeviceAnswered(AssistantLinksAnswer([]));

  Future<AssistantDeviceOutcome> run(
    AssistantDeviceHandler? handler, {
    bool Function()? isActive,
    Duration timeout = const Duration(seconds: 1),
  }) => AssistantDeviceTools(
    companyId: 'co1',
    isActive: isActive ?? () => true,
    handlers: {'find_setting': ?handler},
    timeout: timeout,
  ).run(call, stopped: Completer<void>().future);

  Matcher refused(String message) => isA<AssistantDeviceRefused>().having(
    (r) => r.message,
    'message',
    contains(message),
  );

  test('a handler answers for its company, its requests bound to it', () async {
    String? asked;
    String? scope;
    final outcome = await run((companyId, _, {required stopped}) async {
      asked = companyId;
      scope = RequestScope.current?.companyId;
      return answered;
    });
    expect(outcome, same(answered));
    expect((asked, scope), ('co1', 'co1'));
  });

  test('after a company switch, nothing is answered: not asked, and not told '
      'what was already found', () async {
    var ran = false;
    expect(
      await run((_, _, {required stopped}) async {
        ran = true;
        return answered;
      }, isActive: () => false),
      refused('another company'),
    );
    expect(ran, isFalse);

    var active = true;
    expect(
      await run((_, _, {required stopped}) async {
        active = false;
        return answered;
      }, isActive: () => active),
      refused('another company'),
    );
  });

  test(
    'one that fails, hangs or is missing is refused, never thrown',
    () async {
      final failed = await run(
        (_, _, {required stopped}) async => throw StateError('jane@acme.com'),
      );
      expect(failed, refused('could not'));
      expect(
        (failed as AssistantDeviceRefused).message,
        isNot(contains('jane')),
      );
      expect(
        await run(
          (_, _, {required stopped}) =>
              Completer<AssistantDeviceOutcome>().future,
          timeout: const Duration(milliseconds: 10),
        ),
        refused('too long'),
      );
      expect(await run(null), refused('cannot run it'));
    },
  );

  test('every device tool has a handler, and every kind of answer a view and '
      'a list of what the model may read', () {
    final handlers = assistantDeviceHandlers(() => null);
    expect(handlers.keys.toSet(), {
      for (final t in kAssistantTools)
        if (t.isDevice) t.name,
    });
    expect(
      kAssistantAnswerSpecs.keys.toSet(),
      kAssistantAnswerFields.keys.toSet(),
    );
  });

  test('before the app has drawn anything there is nothing to read', () async {
    for (final e in assistantDeviceHandlers(() => null).entries) {
      expect(
        await e.value(
          'co1',
          AssistantDeviceCall(e.key, const {'screen': 'invoices'}),
          stopped: Completer<void>().future,
        ),
        refused('not ready'),
      );
    }
  });
}
