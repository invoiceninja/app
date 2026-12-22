import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// An ordinary record's delete asks for no password: the server wants one only
/// for a user's and a document's (`password_protected` in `routes/api.php`,
/// `DocumentController`), and an API token's is asked for by choice. Every
/// other repository once asked anyway, so deleting a draft invoice took the
/// user's password (invoiceninja/app#260).
void main() {
  test('only users, API tokens and documents are deleted with a password', () {
    final gated = <String>{};
    for (final f in Directory('lib/data/repositories').listSync()) {
      if (f is! File || !f.path.endsWith('_repository.dart')) continue;
      final code = f
          .readAsLinesSync()
          .map((l) => l.split('//').first)
          .join('\n');
      final inSet = RegExp(r'requiresPasswordFor:\s*const\s*\{([^}]*)\}')
          .allMatches(code)
          .any(
            (m) =>
                m[1]!.contains('MutationKind.delete,') ||
                m[1]!.trim().endsWith('MutationKind.delete'),
          );
      final inOverride =
          RegExp(r'bool requiresPasswordFor\([^)]*\)\s*=>([^;]*);')
              .allMatches(code)
              .any((m) => RegExp(r'MutationKind\.delete\b').hasMatch(m[1]!));
      if (inSet || inOverride) gated.add(f.uri.pathSegments.last);
    }
    expect(gated, {
      'user_repository.dart',
      'token_repository.dart',
      'document_repository.dart',
    });
  });
}
