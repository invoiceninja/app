@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/data/services/support_api.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/utils/photo_location.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';

/// What a photo is sent as (docs/photo-location.md). The formats themselves:
/// test/utils/photo_location_test.dart.
void main() {
  final photo = File(
    'test/fixtures/photo_location/phone.jpg',
  ).readAsBytesSync();
  final cleaned = withoutPhotoLocation(photo).bytes!;

  late Directory temp;
  setUp(() {
    temp = Directory.systemTemp.createTempSync('photo_location_');
    Logger.root.level = Level.ALL;
  });
  tearDown(() {
    temp.deleteSync(recursive: true);
    Logger.root.level = Level.INFO;
  });

  File save(String name, List<int> bytes) =>
      File('${temp.path}/$name')..writeAsBytesSync(bytes);

  Future<Uint8List> sent(UploadSource source) async {
    final part = await source.toMultipartFile('documents[]');
    expect(part.field, 'documents[]');
    expect(part.filename, source.fileName);
    final body = await part.finalize().toBytes();
    expect(part.length, body.length);
    return body;
  }

  bool holds(List<int> body, List<int> what) =>
      latin1.decode(body).contains(latin1.decode(what));

  test('a file is sent without it, and stays as it was', () async {
    final file = save('IMG_1.jpg', photo);
    final when = file.lastModifiedSync();
    expect(await sent(fileUploadSource(file.path)), cleaned);
    expect(file.readAsBytesSync(), photo);
    expect(file.lastModifiedSync(), when);
    expect(temp.listSync(), hasLength(1));
  });

  test('bytes are sent without it, and stay as they were', () async {
    final source = BytesUploadSource(Uint8List.fromList(photo), 'IMG_1.jpg');
    expect(await sent(source), cleaned);
    expect(source.bytes, photo);
  });

  test('a row queued by an earlier version is sent without it', () async {
    final file = save('IMG_1.jpg', photo);
    for (final payload in [
      {'local_path': file.path},
      {'upload_bytes_b64': base64Encode(photo), 'file_name': 'IMG_1.jpg'},
    ]) {
      expect(await sent(UploadSource.fromPayload(payload)), cleaned);
    }
  });

  test('the content decides, not the name', () async {
    final file = save('scan.pdf', photo);
    expect(await sent(fileUploadSource(file.path)), cleaned);
  });

  test('a photo large enough for its own isolate', () async {
    // Padded after the picture, as a phone's extra data is.
    final big = Uint8List(photo.length + 3 * 1024 * 1024)..setAll(0, photo);
    final bigCleaned = Uint8List(big.length)..setAll(0, cleaned);
    final file = save('IMG_1.jpg', big);
    expect(
      listEquals(await sent(fileUploadSource(file.path)), bigCleaned),
      true,
    );
    final source = BytesUploadSource(big, 'IMG_1.jpg');
    expect(listEquals(await sent(source), bigCleaned), isTrue);
    expect(holds(big, photo), isTrue);
  });

  test('in chunks', () async {
    final bodies = <http.Request>[];
    await _client(bodies).uploadMultipartChunked(
      path: '/api/v1/import_json',
      source: BytesUploadSource(photo, 'IMG_1.jpg'),
      commonFields: const {},
      commonQueryTrue: const {},
      idempotencyKey: 'k',
    );
    expect(holds(bodies.single.bodyBytes, cleaned), isTrue);
    expect(holds(bodies.single.bodyBytes, photo), isFalse);
  });

  test('a support message', () async {
    final bodies = <http.Request>[];
    await SupportApi(_client(bodies)).sendMessageWithAttachments(
      message: 'See attached',
      appVersion: '1',
      attachments: [SupportAttachment(bytes: photo, fileName: 'image-1.jpg')],
    );
    final body = bodies.single.bodyBytes;
    expect(holds(body, cleaned), isTrue);
    expect(holds(body, 'filename="image-1.jpg"'.codeUnits), isTrue);
  });

  test('other files are sent as they are, only their start read', () async {
    final pdf = Uint8List.fromList([
      ...'%PDF-1.7\n'.codeUnits,
      ...List.filled(5000, 32),
    ]);
    final source = _Counting(pdf, 'a.pdf');
    expect(await sent(source), pdf);
    expect(source.read, lessThanOrEqualTo(kPhotoHeadBytes));
    final file = save('a.pdf', pdf);
    expect(await sent(fileUploadSource(file.path)), pdf);
    expect(await sent(fileUploadSource(save('empty', []).path)), isEmpty);
  });

  test('a photo past the limit is sent as it is, unread', () async {
    final source = _Counting(photo, 'IMG_1.jpg', size: kMaxPhotoBytes + 1);
    expect(await photoBytesToSend(source), isNull);
    expect(source.read, lessThanOrEqualTo(kPhotoHeadBytes));
  });

  test('a photo that cannot be read is sent as it is', () async {
    final logged = <String>[];
    final subscription = Logger.root.onRecord.listen(
      (r) => logged.add('${r.message} ${r.error}'),
    );
    addTearDown(subscription.cancel);
    expect(await sent(_Unreadable(photo, 'secret-name.jpg')), photo);
    expect(logged, hasLength(1));
    expect(logged.single, isNot(contains('secret-name')));
    expect(logged.single, isNot(contains('48.85')));
  });

  test('a photo with no location is sent byte for byte', () async {
    final file = save('IMG_1.jpg', cleaned);
    expect(await sent(fileUploadSource(file.path)), cleaned);
  });

  test('a file that has gone says so, and is not called a photo', () async {
    final logged = <LogRecord>[];
    final subscription = Logger.root.onRecord.listen(logged.add);
    addTearDown(subscription.cancel);
    await expectLater(
      fileUploadSource('${temp.path}/gone.pdf').toMultipartFile('documents[]'),
      throwsA(isA<FileSystemException>()),
    );
    expect(logged.where((r) => r.level >= Level.WARNING), isEmpty);
    expect(logged.map((r) => r.message).join(), isNot(contains('photo')));
  });
}

ApiClient _client(List<http.Request> requests) => ApiClient(
  credentials: ValueNotifier<ApiCredentials?>(
    const ApiCredentials(baseUrl: 'https://test', token: 't'),
  ),
  passwordCache: PasswordCache(),
  onUnauthorized: () async {},
  httpClient: MockClient((request) async {
    requests.add(request);
    return http.Response('{}', 200);
  }),
);

class _Counting extends BytesUploadSource {
  _Counting(super.bytes, super.fileName, {this.size});
  final int? size;
  int read = 0;

  @override
  Future<int> length() async => size ?? bytes.length;

  @override
  Future<Uint8List> readRange(int start, int end) {
    read += end - start;
    return super.readRange(start, end);
  }
}

class _Unreadable extends BytesUploadSource {
  _Unreadable(super.bytes, super.fileName);

  @override
  Future<Uint8List> readRange(int start, int end) async =>
      throw FileSystemException('48.8583', fileName);
}
