import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/repositories/gallery_import_repository.dart';
import 'package:admin/data/services/api_exception.dart';

/// The app's side of `POST /api/v1/gallery/import` (invoiceninja/invoiceninja
/// #13552). Every body below is what the merged server sends, from
/// `GalleryController::import`, `GalleryImporter` and `GalleryException`
/// (fixtures as in its `tests/Feature/Gallery/GalleryImportTest.php`).
void main() {
  /// A repository answering [answer] (a response, or an exception to throw),
  /// and the bodies it was sent.
  (ServerGalleryImportRepository, List<Map<String, Object?>>) repoAnswering(
    Object Function() answer,
  ) {
    final sent = <Map<String, Object?>>[];
    final repo = ServerGalleryImportRepository.withPost((body, timeout) async {
      sent.add(body);
      expect(timeout, ServerGalleryImportRepository.timeout);
      final a = answer();
      if (a is Exception) throw a;
      return a as GalleryImportResponse;
    });
    return (repo, sent);
  }

  GalleryImportResponse response(int status, Object? json) =>
      (statusCode: status, json: json);

  Future<GalleryImportOutcome> add(Object answer, {String id = 'ts2'}) =>
      repoAnswering(() => answer).$1.add(id);

  test('sends the ID as the whole body, to the one route', () async {
    final (repo, sent) = repoAnswering(
      () => response(200, {
        'data': [
          {
            'id': 'ts2',
            'status': 'added',
            'kind': 'template',
            'design_id': 'Wpmbk5ezJn',
            'name': 'Color statement',
          },
        ],
      }),
    );
    await repo.add('s-nordic');
    expect(sent, [
      {'id': 's-nordic'},
    ]);
    expect(kGalleryImportPath, '/api/v1/gallery/import');
  });

  group('200', () {
    test('an added template names its design', () async {
      final outcome = await add(
        response(200, {
          'data': [
            {
              'id': 'ts2',
              'status': 'added',
              'kind': 'template',
              'design_id': 'Wpmbk5ezJn',
              'name': 'Color statement 2',
            },
          ],
        }),
      );
      final added = (outcome as GalleryImportAdded).added.single;
      expect(added.id, 'ts2');
      expect(added.kind, 'template');
      expect(added.designId, 'Wpmbk5ezJn');
      expect(added.name, 'Color statement 2', reason: 'the server dedupes');
    });

    test('a set lists the skipped ones, then the added ones', () async {
      final outcome =
          await add(
                id: 's-nordic',
                response(200, {
                  'data': [
                    {
                      'id': 'em4',
                      'status': 'skipped',
                      'code': 'not_a_design',
                      'message':
                          'Calm is an email or client portal style: copy its code '
                          'from its page in the gallery.',
                    },
                    {
                      'id': 'ledger',
                      'status': 'added',
                      'kind': 'design',
                      'design_id': 'a1',
                      'name': 'Ledger',
                    },
                    {
                      'id': 'ts2',
                      'status': 'added',
                      'kind': 'template',
                      'design_id': 'a2',
                      'name': 'Color statement',
                    },
                  ],
                }),
              )
              as GalleryImportAdded;
      expect(outcome.added.map((r) => r.designId), ['a1', 'a2']);
      expect(outcome.skipped.single.code, 'not_a_design');
    });

    test('the order of the entries is not relied on', () async {
      final outcome =
          await add(
                id: 's-nordic',
                response(200, {
                  'data': [
                    {
                      'id': 'ledger',
                      'status': 'added',
                      'kind': 'design',
                      'design_id': 'a1',
                      'name': 'Ledger',
                    },
                    {
                      'id': 'old1',
                      'status': 'skipped',
                      'code': 'withdrawn',
                      'message': 'Replaced by Ledger.',
                    },
                  ],
                }),
              )
              as GalleryImportAdded;
      expect(outcome.added.single.id, 'ledger');
      expect(outcome.skipped.single.message, 'Replaced by Ledger.');
    });

    test('a 200 that cannot be read may still have added: no answer', () async {
      for (final body in <Object?>[
        null,
        'ok',
        <String, Object?>{},
        {'data': 'ts2'},
        {
          'data': [
            {'id': 'ts2', 'status': 'added'},
          ],
        },
        {
          'data': [
            {'id': 'ts2', 'status': 'skipped', 'code': 'not_found'},
          ],
        },
      ]) {
        expect(
          await add(response(200, body)),
          isA<GalleryImportNoAnswer>(),
          reason: '$body',
        );
      }
    });
  });

  group('nothing added', () {
    test('404 not_found carries its code', () async {
      final outcome = await add(
        response(404, {
          'message': 'No template in the gallery has that ID.',
          'code': 'not_found',
        }),
      );
      expect(outcome, isA<GalleryImportRefused>());
      expect((outcome as GalleryImportRefused).code, 'not_found');
    });

    test('410 withdrawn keeps the reason and the per-item data', () async {
      final outcome =
          await add(
                response(410, {
                  'message': 'Replaced by Ledger.',
                  'code': 'withdrawn',
                  'data': [
                    {
                      'id': 'old1',
                      'status': 'skipped',
                      'code': 'withdrawn',
                      'message': 'Replaced by Ledger.',
                    },
                  ],
                }),
              )
              as GalleryImportRefused;
      expect(outcome.code, 'withdrawn');
      expect(outcome.message, 'Replaced by Ledger.');
      expect(outcome.results.single.id, 'old1');
    });

    test('422 requires_newer_version and not_a_design', () async {
      for (final code in ['requires_newer_version', 'not_a_design']) {
        final outcome = await add(
          response(422, {
            'message': 'Requires Invoice Ninja 9.0 or newer.',
            'code': code,
            'data': [
              {
                'id': 'new1',
                'status': 'skipped',
                'code': code,
                'message': 'Requires Invoice Ninja 9.0 or newer.',
              },
            ],
          }),
        );
        expect((outcome as GalleryImportRefused).code, code);
      }
    });

    test(
      'a 422 with no code is a refused request: safe to try again',
      () async {
        final outcome = await add(
          response(422, {
            'message': 'The given data was invalid.',
            'errors': {
              'id': ['The id field is required.'],
            },
          }),
        );
        expect(
          (outcome as GalleryImportNotSent).reason,
          GalleryNotSentReason.failed,
        );
      },
    );
  });

  group('the by-hand steps', () {
    test('a 404 with no code is an older server, and is remembered', () async {
      var calls = 0;
      final (repo, _) = repoAnswering(() {
        calls++;
        return response(404, {'message': 'Route does not exist'});
      });
      expect(
        ((await repo.add('ts2')) as GalleryImportByHand).reason,
        GalleryByHandReason.notSupported,
      );
      expect(repo.knownUnsupported, isTrue);
      expect(
        ((await repo.add('ts2')) as GalleryImportByHand).reason,
        GalleryByHandReason.notSupported,
      );
      expect(calls, 1, reason: 'asked once per server');
    });

    test('an older server that redirects or answers HTML', () async {
      expect(
        await add(const ServerException(302, 'Unexpected redirect')),
        isA<GalleryImportByHand>(),
      );
      expect(
        ((await add(response(404, null))) as GalleryImportByHand).reason,
        GalleryByHandReason.notSupported,
      );
      expect(
        ((await add(
                  response(404, {
                    'message': 'Method not supported for this route',
                  }),
                ))
                as GalleryImportByHand)
            .reason,
        GalleryByHandReason.notSupported,
      );
    });

    test('502 gallery_unreachable', () async {
      final outcome =
          await add(
                response(502, {
                  'message':
                      "Your server couldn't get this template from invoiceninja.org. "
                      'Copy its code from its page instead.',
                  'code': 'gallery_unreachable',
                }),
              )
              as GalleryImportByHand;
      expect(outcome.reason, GalleryByHandReason.unreachable);
      expect(outcome.message, contains('invoiceninja.org'));
    });

    test('503 disabled', () async {
      final outcome =
          await add(
                response(503, {
                  'message':
                      'Adding from the gallery is turned off on this server.',
                  'code': 'disabled',
                }),
              )
              as GalleryImportByHand;
      expect(outcome.reason, GalleryByHandReason.disabled);
    });

    test('a 502 / 503 from in front of the server, and a refusal', () async {
      for (final answer in <Object>[
        response(502, null),
        response(503, {'message': 'Be right back.'}),
        response(403, {'message': 'User inactive'}),
        const PermissionDeniedException(),
      ]) {
        expect(
          ((await add(answer)) as GalleryImportByHand).reason,
          GalleryByHandReason.unavailable,
          reason: '$answer',
        );
      }
    });
  });

  group('the answer was lost', () {
    test('a timeout after sending, a 500, a 504', () async {
      for (final answer in <Object>[
        const NetworkException('Request timed out after 45s'),
        response(500, {'message': 'Server Error'}),
        response(504, null),
      ]) {
        expect(
          await add(answer),
          isA<GalleryImportNoAnswer>(),
          reason: '$answer',
        );
      }
    });

    test('never asked again on its own', () async {
      var calls = 0;
      final (repo, _) = repoAnswering(() {
        calls++;
        throw const NetworkException('timed out');
      });
      await repo.add('ts2');
      expect(calls, 1);
    });
  });

  group('nothing happened', () {
    test('not sent, rate-limited', () async {
      expect(
        ((await add(const RequestNotSentException('offline')))
                as GalleryImportNotSent)
            .reason,
        GalleryNotSentReason.offline,
      );
      expect(
        ((await add(response(429, {'message': 'Too Many Attempts.'})))
                as GalleryImportNotSent)
            .reason,
        GalleryNotSentReason.busy,
      );
    });
  });
}
