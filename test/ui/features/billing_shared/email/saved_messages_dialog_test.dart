import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/repositories/saved_views_repository.dart';
import 'package:admin/domain/saved_email_message.dart';
import 'package:admin/ui/features/billing_shared/email/saved_messages_dialog.dart';

import '../../../../_localization_helper.dart';

class _FakeStore implements SavedViewsRepository {
  _FakeStore([List<SavedEmailMessage> messages = const []])
    : messages = [...messages];

  final List<SavedEmailMessage> messages;
  final _changes = StreamController<List<SavedEmailMessage>>.broadcast();

  @override
  Stream<List<SavedEmailMessage>> watchEmailMessages(String companyId) async* {
    yield [...messages];
    yield* _changes.stream;
  }

  @override
  Future<void> saveEmailMessage({
    required String companyId,
    required String name,
    required String subject,
    required String body,
    String? replaceId,
  }) async {
    messages.removeWhere((m) => m.id == replaceId);
    messages.add(
      SavedEmailMessage(
        id: replaceId ?? 'new',
        name: name,
        subject: subject,
        body: body,
      ),
    );
    _changes.add([...messages]);
  }

  @override
  Future<void> delete(String viewId) async {
    messages.removeWhere((m) => m.id == viewId);
    _changes.add([...messages]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  SavedEmailMessage? picked;

  Future<void> open(
    WidgetTester tester,
    _FakeStore settings, {
    String subject = '',
    String body = '',
  }) async {
    picked = null;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => picked = await showSavedMessagesDialog(
              context,
              store: settings,
              companyId: 'co',
              subject: subject,
              body: body,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> saveAs(WidgetTester tester, String name) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Save this message'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), name);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  const thanks = [
    SavedEmailMessage(
      id: 'm1',
      name: 'Thanks',
      subject: 'Thank you',
      body: '<p>Ta</p>',
    ),
  ];

  testWidgets('a message is saved under a name', (tester) async {
    final settings = _FakeStore();
    await open(tester, settings, subject: 'Hi', body: '<p>Hello</p>');
    await saveAs(tester, 'Greeting');
    expect(find.text('Greeting'), findsOneWidget);
    final saved = settings.messages.single;
    expect(saved.name, 'Greeting');
    expect(saved.subject, 'Hi');
    expect(saved.body, '<p>Hello</p>');
  });

  testWidgets('the same name again asks, then changes that one', (
    tester,
  ) async {
    final settings = _FakeStore(thanks);
    await open(tester, settings, body: '<p>New</p>');
    await saveAs(tester, 'thanks');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(settings.messages.single.body, '<p>Ta</p>');

    await saveAs(tester, 'thanks');
    await tester.tap(find.widgetWithText(FilledButton, 'Replace'));
    await tester.pumpAndSettle();
    expect(settings.messages.single.id, 'm1');
    expect(settings.messages.single.body, '<p>New</p>');
  });

  testWidgets('picking one hands it back', (tester) async {
    await open(tester, _FakeStore(thanks));
    // Nothing of the user's own to save.
    expect(find.text('Save this message'), findsNothing);
    await tester.tap(find.text('Thanks'));
    await tester.pumpAndSettle();
    expect(picked?.id, 'm1');
    expect(picked?.body, '<p>Ta</p>');
  });

  testWidgets('one is deleted only once confirmed', (tester) async {
    final settings = _FakeStore(thanks);
    await open(tester, settings);
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(settings.messages, isNotEmpty);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(settings.messages, isEmpty);
    expect(find.textContaining('save it here to use again'), findsOneWidget);
  });
}
