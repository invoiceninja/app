import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/user.dart';
import 'package:admin/ui/features/settings/view_models/user_details_view_model.dart';

/// User Details → Language is the language the app shows the user, ahead of
/// the company's (`AppLocaleResolver`), and clearing it goes back to the
/// company's. The clear has to reach the server: an empty `language_id` was
/// dropped from the PUT, so the server kept the old language and the next
/// fetch brought it back.
void main() {
  test('a cleared language is sent, so the server clears it too', () {
    final body = userDetailsSaveBody(const User(id: 'u1'));
    expect(body.containsKey('language_id'), isTrue);
    expect(body['language_id'], '');
  });

  test('a chosen language is sent as it is', () {
    final body = userDetailsSaveBody(const User(id: 'u1', languageId: '3'));
    expect(body['language_id'], '3');
  });

  test('a new password rides along only when one was typed', () {
    expect(
      userDetailsSaveBody(const User(id: 'u1')).containsKey('password'),
      isFalse,
    );
    expect(
      userDetailsSaveBody(const User(id: 'u1'), password: 'pw')['password'],
      'pw',
    );
  });
}
