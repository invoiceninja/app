import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/help/help_answer.dart';

/// The guide's help answer (schema version 1), parsed for the panel — and
/// never failing on a type this build doesn't know.
void main() {
  test('a real answer', () {
    final json =
        jsonDecode(
              File(
                'test/fixtures/help/tasks_track_time.json',
              ).readAsStringSync(),
            )
            as Map<String, Object?>;
    final a = HelpAnswer.fromJson(json);
    expect(a.exact, isTrue);
    expect(a.page.title, 'Tasks');
    expect(a.section?.id, 'track-time');
    expect(a.feedbackPage, 'tasks#track-time');
    expect(a.blocks.first, isA<HelpHeading>());
    expect(a.blocks.whereType<HelpSteps>().single.items, hasLength(3));
    expect(a.blocks.whereType<HelpShot>().single.caption, isNotEmpty);
    expect(a.blocks.whereType<HelpOpen>().single.route, 'tasks');
    expect(a.related, hasLength(3));
    final step = a.blocks.whereType<HelpSteps>().single.items[1];
    expect(helpInlinePlainText(step), contains('Start'));
    expect(step.whereType<HelpUi>().single.key, 'start');
  });

  test('an unknown block is kept as unknown; an unknown inline is its text, '
      'else its content, else nothing', () {
    final blocks = parseHelpBlocks([
      {'type': 'video', 'url': 'x'},
      {
        'type': 'paragraph',
        'content': [
          {'type': 'sparkle', 'text': 'shiny'},
          {
            'type': 'wrapper',
            'content': [
              {'type': 'text', 'text': ' inner'},
            ],
          },
          {'type': 'nothing'},
        ],
      },
      'not a block',
    ]);
    expect(blocks, hasLength(2));
    expect((blocks.first as HelpUnknownBlock).type, 'video');
    expect(
      helpInlinePlainText((blocks.last as HelpParagraph).content),
      'shiny inner',
    );
  });

  test('a body that is not an answer is refused', () {
    expect(
      () => HelpAnswer.fromJson(const {'topic': 'x'}),
      throwsFormatException,
    );
  });
}
