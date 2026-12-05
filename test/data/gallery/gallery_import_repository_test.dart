import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/repositories/gallery_import_repository.dart';
import 'package:admin/data/services/api_exception.dart';

void main() {
  group('ServerGalleryImportRepository', () {
    Future<(bool?, int)> probe(
      Object? Function() answer, {
      int times = 1,
    }) async {
      var calls = 0;
      final repo = ServerGalleryImportRepository.withGet((path, query) async {
        calls++;
        expect(path, '/api/v1/gallery/items');
        final a = answer();
        if (a is Exception) throw a;
        return a;
      });
      bool? last;
      for (var i = 0; i < times; i++) {
        last = await repo.probe();
      }
      return (last, calls);
    }

    test('an answer means the server has the endpoints, and is kept', () async {
      expect(await probe(() => {'items': <Object>[]}, times: 2), (true, 1));
    });

    test('a server without them 404s: unsupported, and kept', () async {
      expect(
        await probe(() => const NotFoundException('Not found'), times: 2),
        (false, 1),
      );
    });

    test('a refusal to a non-admin still proves the endpoint exists', () async {
      expect(await probe(() => const PermissionDeniedException()), (true, 1));
      expect(await probe(() => const ServerException(403, 'Forbidden')), (
        true,
        1,
      ));
    });

    test(
      'offline or a 5xx is no answer: null, asked again next time',
      () async {
        expect(await probe(() => const NetworkException('offline'), times: 2), (
          null,
          2,
        ));
        expect(
          await probe(
            () => const ServerException(502, 'Bad gateway'),
            times: 2,
          ),
          (null, 2),
        );
      },
    );

    test('a plan refusal proves the endpoint exists', () async {
      expect(await probe(() => const PlanRequiredException()), (true, 1));
    });

    test('a 4xx that checks the request proves the endpoint; a redirect or '
        'an HTML page is no endpoint', () async {
      expect(await probe(() => const ValidationException('ids required', {})), (
        true,
        1,
      ));
      expect(await probe(() => const ServerException(400, 'Bad')), (true, 1));
      expect(await probe(() => const ServerException(302, 'Found')), (
        false,
        1,
      ));
      expect(await probe(() => const FormatException('<html>')), (false, 1));
    });

    test('until the app talks to the endpoints, every server gets the '
        'by-hand steps — even one that has them', () async {
      var asked = false;
      final repo = ServerGalleryImportRepository.withGet((_, _) async {
        asked = true;
        return {'items': <Object>[]};
      });
      expect(ServerGalleryImportRepository.talksToGalleryEndpoints, isFalse);
      expect(await repo.isSupported(), isFalse);
      expect(asked, isFalse, reason: 'nothing is sent to the server');
    });

    test('the rest waits for the endpoints', () async {
      final repo = ServerGalleryImportRepository.withGet((_, _) async => null);
      expect(() => repo.undo('x'), throwsA(isA<GalleryImportException>()));
    });
  });
}
