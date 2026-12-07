@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:admin/utils/photo_location.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

const _gps = 0x8825;
const _ascii = 2, _short = 3, _long = 4, _rational = 5, _undefined = 7;

Uint8List _bytes(Iterable<int> parts) => Uint8List.fromList(parts.toList());

Uint8List? _clean(Uint8List b) {
  final before = Uint8List.fromList(b);
  final result = withoutPhotoLocation(b).bytes;
  expect(b, before, reason: 'the original must not change');
  return result;
}

int _find(Uint8List b, List<int> what, [int from = 0]) {
  outer:
  for (var i = from; i + what.length <= b.length; i++) {
    for (var j = 0; j < what.length; j++) {
      if (b[i + j] != what[j]) continue outer;
    }
    return i;
  }
  return -1;
}

bool _holds(Uint8List b, String text) => _find(b, latin1.encode(text)) >= 0;

// ── Building Exif ─────────────────────────────────────────────────────────

/// One tag; [value] is already in the byte order of its block, or an address
/// [patch] fills in.
class _Tag {
  _Tag(this.tag, this.type, this.count, this.value);
  final int tag, type, count;
  final List<int> value;
}

class _Order {
  const _Order(this.endian);
  final Endian endian;
  List<int> u16(int v) =>
      (ByteData(2)..setUint16(0, v, endian)).buffer.asUint8List();
  List<int> u32(int v) =>
      (ByteData(4)..setUint32(0, v, endian)).buffer.asUint8List();
  _Tag text(int tag, String s) =>
      _Tag(tag, _ascii, s.length + 1, [...s.codeUnits, 0]);
  _Tag short(int tag, int v) => _Tag(tag, _short, 1, u16(v));
  _Tag address(int tag, int v) => _Tag(tag, _long, 1, u32(v));
  _Tag rationals(int tag, List<int> v) =>
      _Tag(tag, _rational, v.length ~/ 2, [for (final n in v) ...u32(n)]);
  _Tag raw(int tag, List<int> v, [int type = _undefined]) =>
      _Tag(tag, type, v.length, v);

  /// A tag table at [at]: itself, then its longer values.
  List<int> table(int at, List<_Tag> tags, {int next = 0}) {
    var valueAt = at + 2 + tags.length * 12 + 4;
    final table = [...u16(tags.length)];
    final values = <int>[];
    for (final t in tags) {
      table.addAll([...u16(t.tag), ...u16(t.type), ...u32(t.count)]);
      if (t.value.length <= 4) {
        table.addAll([...t.value, ...List.filled(4 - t.value.length, 0)]);
      } else {
        table.addAll(u32(valueAt));
        final padded = [...t.value, if (t.value.length.isOdd) 0];
        values.addAll(padded);
        valueAt += padded.length;
      }
    }
    return [...table, ...u32(next), ...values];
  }

  List<int> get header => [
    ...(endian == Endian.little ? 'II' : 'MM').codeUnits,
    ...u16(42),
    ...u32(8),
  ];

  List<_Tag> get gps => [
    _Tag(0, 1, 4, [2, 3, 0, 0]),
    text(1, 'N'),
    rationals(2, [48, 1, 51, 1, 30132, 1000]),
    text(3, 'E'),
    rationals(4, [2, 1, 17, 1, 401316, 10000]),
    text(29, '2026:12:07'),
  ];
}

final _thumbnail = _bytes([
  ...img.encodeJpg(img.Image(width: 8, height: 8), quality: 50),
]);

/// What a phone writes: a first table with the GPS among its entries, the
/// camera's own (with a maker note), the GPS, and a thumbnail's.
Uint8List _exifBlock(
  _Order o, {
  List<_Tag> Function(_Tag gps, _Tag exif)? first,
  Uint8List? thumbnail,
  List<_Tag> extra = const [],
}) {
  final thumb = thumbnail ?? _thumbnail;
  List<int> build(int exifAt, int gpsAt, int nextAt, int thumbAt) {
    final exif = o.address(0x8769, exifAt);
    final gps = o.address(_gps, gpsAt);
    final ifd0 = o.table(
      8,
      first?.call(gps, exif) ??
          [
            o.text(0x010F, 'Apple'),
            o.text(0x0110, 'iPhone 17 Pro'),
            o.short(0x0112, 6),
            ...extra,
            exif,
            gps,
            o.short(0xA300, 3),
          ],
      next: nextAt,
    );
    final at1 = 8 + ifd0.length;
    final exifTable = o.table(at1, [
      o.rationals(0x829A, [1, 100]),
      o.text(0x9003, '2026:12:07 12:00:00'),
      o.raw(0x927C, [...'Apple iOS'.codeUnits, 0, 0, 1, 0x88, 0x25, 1, 2, 3]),
    ]);
    final at2 = at1 + exifTable.length;
    final gpsTable = o.table(at2, o.gps);
    final at3 = at2 + gpsTable.length;
    final ifd1 = o.table(at3, [
      o.short(0x0103, 6),
      o.address(0x0201, thumbAt),
      o.address(0x0202, thumb.length),
    ]);
    if (exifAt == 0) return build(at1, at2, at3, at3 + ifd1.length);
    return [...o.header, ...ifd0, ...exifTable, ...gpsTable, ...ifd1, ...thumb];
  }

  return _bytes(build(0, 0, 0, 0));
}

// ── Reading Exif, on its own terms ────────────────────────────────────────

/// Every tag of a block by `table.tag`, its value's bytes in hex.
Map<String, String> _tags(Uint8List t) {
  final endian = t[0] == 0x49 ? Endian.little : Endian.big;
  final d = ByteData.sublistView(t);
  final out = <String, String>{};
  int read(String name, int at) {
    final n = d.getUint16(at, endian);
    for (var i = 0; i < n; i++) {
      final e = at + 2 + i * 12;
      final tag = d.getUint16(e, endian);
      final type = d.getUint16(e + 2, endian);
      final count = d.getUint32(e + 4, endian);
      final size = const [0, 1, 1, 2, 4, 8, 1, 1, 2, 4, 8, 4, 8, 4][type];
      final length = size * count;
      final from = length <= 4 ? e + 8 : d.getUint32(e + 8, endian);
      out['$name.${tag.toRadixString(16)}'] =
          '$type ${t.sublist(from, from + length)}';
      if (tag == 0x8769) read('exif', d.getUint32(e + 8, endian));
      if (tag == _gps) read('gps', d.getUint32(e + 8, endian));
    }
    return d.getUint32(at + 2 + n * 12, endian);
  }

  var next = read('0', d.getUint32(4, endian));
  for (var i = 1; next != 0; i++) {
    next = read('$i', next);
  }
  return out;
}

Map<String, String> _withoutGps(Map<String, String> tags) => {
  for (final MapEntry(:key, :value) in tags.entries)
    if (!key.startsWith('gps.') && !key.endsWith('.8825')) key: value,
};

/// Where each Exif block of [b] starts.
List<int> _blocks(Uint8List b) => [
  for (var i = 0; i + 8 < b.length; i++)
    if ((b[i] == 0x49 && b[i + 1] == 0x49 && b[i + 2] == 42 && b[i + 3] == 0) ||
        (b[i] == 0x4D && b[i + 1] == 0x4D && b[i + 2] == 0 && b[i + 3] == 42))
      i,
];

/// The GPS directory's values long enough to be recognised in a file.
List<Uint8List> _gpsValues(Uint8List t) => [
  for (final MapEntry(:key, :value) in _tags(t).entries)
    if (key.startsWith('gps.'))
      _bytes([
        for (final n in jsonDecode(value.substring(value.indexOf('['))) as List)
          n as int,
      ]),
].where((v) => v.length > 8).toList();

void _expectOnlyGpsGone(Uint8List before, Uint8List? after) {
  expect(after, isNotNull);
  final was = _tags(before);
  expect(was.keys.where((k) => k.startsWith('gps.')), isNotEmpty);
  expect(_tags(after!), _withoutGps(was));
  for (final v in _gpsValues(before)) {
    expect(_find(after, v), -1, reason: 'coordinates left in the file');
  }
}

// ── Building containers ───────────────────────────────────────────────────

List<int> _segment(int marker, List<int> body) => [
  0xFF,
  marker,
  (body.length + 2) >> 8,
  (body.length + 2) & 255,
  ...body,
];

final _plain = img.encodeJpg(
  img.Image(width: 24, height: 16)..clear(img.ColorRgb8(20, 140, 90)),
);

/// A real picture with [segments] after its first marker.
Uint8List _jpeg(List<List<int>> segments) =>
    _bytes([0xFF, 0xD8, for (final s in segments) ...s, ..._plain.sublist(2)]);

List<int> _exifSegment(Uint8List block) =>
    _segment(0xE1, [...'Exif\x00\x00'.codeUnits, ...block]);

List<int> _xmpSegment(String xmp) => _segment(0xE1, [
  ...'http://ns.adobe.com/xap/1.0/\x00'.codeUnits,
  ...utf8.encode(xmp),
]);

String _xmp(String inside, [String attributes = '']) =>
    '<?xpacket begin="" id="W5M0"?><x:xmpmeta xmlns:x="adobe:ns:meta/">'
    '<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">'
    '<rdf:Description rdf:about="" $attributes>$inside</rdf:Description>'
    '</rdf:RDF></x:xmpmeta>\n   <?xpacket end="w"?>';

/// [xmp] after cleaning, or null when it was left alone.
String? _cleanXmp(String xmp) {
  final before = _jpeg([_xmpSegment(xmp)]);
  final after = _clean(before);
  if (after == null) return null;
  expect(after.length, before.length);
  final at = _find(before, utf8.encode(xmp));
  return utf8.decode(after.sublist(at, at + utf8.encode(xmp).length));
}

String _squeeze(String s) => s.replaceAll(RegExp(r'\s+'), ' ');

List<int> _u32(int v) => const _Order(Endian.big).u32(v);

List<int> _pngChunk(String type, List<int> data, {int? crc}) {
  final typed = [...type.codeUnits, ...data];
  return [..._u32(data.length), ...typed, ..._u32(crc ?? _crc32(typed))];
}

int _crc32(List<int> bytes) {
  var crc = 0xFFFFFFFF;
  for (final byte in bytes) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = crc.isOdd ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
    }
  }
  return crc ^ 0xFFFFFFFF;
}

Uint8List _pngWith(List<List<int>> chunks) {
  final png = img.encodePng(img.Image(width: 12, height: 9));
  // After the signature (8) and the header chunk (25).
  return _bytes([
    ...png.sublist(0, 33),
    for (final c in chunks) ...c,
    ...png.sublist(33),
  ]);
}

/// Every chunk by type, having checked its sum.
List<({String type, Uint8List data})> _pngChunks(Uint8List b) {
  final out = <({String type, Uint8List data})>[];
  final d = ByteData.sublistView(b);
  var at = 8;
  while (at < b.length) {
    final end = at + 8 + d.getUint32(at);
    expect(d.getUint32(end), _crc32(b.sublist(at + 4, end)));
    out.add((
      type: latin1.decode(b.sublist(at + 4, at + 8)),
      data: b.sublist(at + 8, end),
    ));
    at = end + 4;
  }
  return out;
}

List<int> _box(String type, List<int> body) => [
  ..._u32(body.length + 8),
  ...latin1.encode(type),
  ...body,
];

List<int> _movie({List<int> udta = const [], List<int> meta = const []}) => [
  ..._box('ftyp', [...'mp42'.codeUnits, ..._u32(0), ...'mp42'.codeUnits]),
  ..._box('mdat', List.filled(64, 0xAB)),
  ..._box('moov', [
    ..._box('mvhd', List.filled(100, 1)),
    ..._box('udta', [...udta, ..._box('©nam', 'Title'.codeUnits)]),
    ...meta,
  ]),
];

/// A HEIC whose Exif item is stored by [method] (0 in the file, 1 inside
/// `meta`), cut in [pieces].
Uint8List _heic(Uint8List exif, {int method = 0, int pieces = 1}) {
  final item = [..._u32(6), ...'Exif\x00\x00'.codeUnits, ...exif];
  final cut = item.length ~/ pieces;
  List<int> file(int itemAt) {
    final extents = [
      for (var i = 0; i < pieces; i++)
        (
          itemAt + i * cut + (method == 0 ? i * 4 : 0),
          i == pieces - 1 ? item.length - i * cut : cut,
        ),
    ];
    final infe = _box('infe', [2, 0, 0, 0, 0, 7, 0, 0, ...'Exif'.codeUnits, 0]);
    final iloc = [
      1, 0, 0, 0, 0x44, 0x00, 0, 1, //
      0, 7, 0, method, 0, 0, 0, pieces,
      for (final (offset, length) in extents) ...[
        ..._u32(offset),
        ..._u32(length),
      ],
    ];
    return [
      ..._box('ftyp', [...'heic'.codeUnits, ..._u32(0), ...'mif1'.codeUnits]),
      ..._box('meta', [
        0, 0, 0, 0, //
        ..._box('hdlr', List.filled(24, 0)),
        ..._box('iinf', [0, 0, 0, 0, 0, 1, ...infe]),
        ..._box('iloc', iloc),
        if (method == 1) ..._box('idat', item),
      ]),
      // Pieces in the file have a gap between them.
      if (method == 0)
        ..._box('mdat', [
          for (var i = 0; i < pieces; i++) ...[
            ...item.sublist(
              i * cut,
              i == pieces - 1 ? item.length : (i + 1) * cut,
            ),
            9, 9, 9, 9, //
          ],
        ]),
    ];
  }

  final draft = _bytes(file(0));
  final mdat = _find(draft, 'mdat'.codeUnits) + 4;
  return _bytes(file(method == 1 ? 0 : mdat));
}

Uint8List _webp(List<int> exif) => Uint8List(20 + exif.length)
  ..setAll(0, 'RIFF'.codeUnits)
  ..setAll(4, _little.u32(12 + exif.length))
  ..setAll(8, 'WEBPEXIF'.codeUnits)
  ..setAll(16, _little.u32(exif.length))
  ..setAll(20, exif);

/// A HEIC `meta` of [count] items, each said to be Exif, with [extents] each.
Uint8List _crowdedHeic(int count, int extents) {
  final infe = [
    for (var i = 0; i < count; i++)
      ..._box('infe', [2, 0, 0, 0, i >> 8, i & 255, 0, 0, ...'Exif'.codeUnits]),
  ];
  return _bytes([
    ..._box('ftyp', [...'heic'.codeUnits, ..._u32(0), ...'mif1'.codeUnits]),
    ..._box('meta', [
      0, 0, 0, 0, //
      ..._box('iinf', [0, 0, 0, 0, count >> 8, count & 255, ...infe]),
      ..._box('iloc', [
        0, 0, 0, 0, 0x44, 0, count >> 8, count & 255, //
        for (var i = 0; i < count; i++) ...[
          i >> 8, i & 255, 0, 0, extents >> 8, extents & 255, //
          for (var n = 0; n < extents; n++) ...[0, 0, 0, 8, 0, 0, 0, 9],
        ],
      ]),
    ]),
  ]);
}

Uint8List _fixture(String name) =>
    File('test/fixtures/photo_location/$name').readAsBytesSync();

const _fixtures = [
  'phone.jpg',
  'phone.heic',
  'phone.png',
  'phone.webp',
  'phone.avif',
];

const _little = _Order(Endian.little);
const _big = _Order(Endian.big);

void main() {
  group('real files', () {
    for (final name in _fixtures) {
      test('$name loses its location and nothing else', () {
        final before = _fixture(name);
        final after = _clean(before);
        expect(after, isNotNull);
        expect(after!.length, before.length);
        // Read before and after with the same block starts: nothing moved.
        var found = 0;
        for (final at in _blocks(before)) {
          final block = Uint8List.sublistView(before, at);
          final Map<String, String> tags;
          try {
            tags = _tags(block);
          } catch (_) {
            continue; // not Exif, only four bytes that look like it
          }
          if (!tags.keys.any((k) => k.startsWith('gps.'))) continue;
          found++;
          _expectOnlyGpsGone(block, Uint8List.sublistView(after, at));
        }
        expect(found, 1);
        expect(_holds(after, 'GPSL'), isFalse);

        // What changed is inside the Exif block or is XMP turned to spaces.
        final exifAt = _blocks(before).first;
        for (var i = 0; i < before.length; i++) {
          if (before[i] == after[i]) continue;
          expect(
            i >= exifAt || after[i] == 0x20 || name == 'phone.png',
            isTrue,
            reason: 'byte $i',
          );
        }
        if (name == 'phone.png') _pngChunks(after);
        expect(_clean(after), isNull, reason: 'a second time finds nothing');
      });

      if (name.endsWith('heic') || name.endsWith('avif')) continue;
      test('$name is the same picture', () {
        final before = _fixture(name);
        final was = img.decodeImage(before)!;
        final now = img.decodeImage(_clean(before)!)!;
        expect((now.width, now.height), (was.width, was.height));
        expect(now.toUint8List(), was.toUint8List());
        expect(now.iccProfile?.data, was.iccProfile?.data);
      });
    }

    for (final name in ['phone.heic', 'phone.avif']) {
      test('$name keeps every byte outside its metadata items', () {
        final before = _fixture(name);
        final after = _clean(before)!;
        final exif = _blocks(before).firstWhere((at) {
          try {
            return _tags(
              Uint8List.sublistView(before, at),
            ).containsKey('0.8825');
          } catch (_) {
            return false;
          }
        });
        final xmp = _find(before, '<x:xmpmeta'.codeUnits);
        final xmpEnd = _find(before, '</x:xmpmeta>'.codeUnits);
        for (var i = 0; i < before.length; i++) {
          if (before[i] == after[i]) continue;
          expect(
            (i >= exif && i < exif + 700) || (i > xmp && i < xmpEnd),
            isTrue,
            reason: 'byte $i',
          );
        }
      });
    }
  });

  group('Exif', () {
    for (final o in const [_little, _big]) {
      test('${o.endian == Endian.little ? 'little' : 'big'} endian', () {
        final block = _exifBlock(o);
        final before = _jpeg([_exifSegment(block)]);
        final after = _clean(before)!;
        expect(after.length, before.length);
        final at = _find(before, block);
        _expectOnlyGpsGone(block, after.sublist(at, at + block.length));
        // All outside the block is as it was, and the picture decodes alike.
        expect(after.sublist(0, at), before.sublist(0, at));
        expect(
          after.sublist(at + block.length),
          before.sublist(at + block.length),
        );
        expect(
          img.decodeJpg(after)!.toUint8List(),
          img.decodeJpg(before)!.toUint8List(),
        );
        // A reader that isn't ours sees the orientation and no GPS.
        final seen = img.decodeJpgExif(after)!;
        expect(seen.imageIfd.orientation, 6);
        expect(seen.imageIfd.sub.containsKey('gps'), isFalse);
      });
    }

    test('wherever the entry is in its table', () {
      for (final (i, first) in [
        (_Tag gps, _Tag exif) => [gps, exif, _little.short(0xA300, 3)],
        (_Tag gps, _Tag exif) => [_little.text(0x010F, 'Apple'), exif, gps],
        (_Tag gps, _Tag exif) => [exif, gps, gps],
      ].indexed) {
        final block = _exifBlock(_little, first: first);
        final after = _clean(_jpeg([_exifSegment(block)]))!;
        final at = _find(after, 'II*'.codeUnits);
        _expectOnlyGpsGone(block, after.sublist(at, at + block.length));
        expect(i, lessThan(3));
      }
    });

    test('a table holding only the GPS becomes padding, not empty', () {
      final block = _exifBlock(_little, first: (gps, exif) => [gps]);
      final after = _clean(_jpeg([_exifSegment(block)]))!;
      final at = _find(after, 'II*'.codeUnits);
      final tags = _tags(after.sublist(at, at + block.length));
      expect(tags.keys.where((k) => k.startsWith('0.')), ['0.ea1c']);
      expect(tags.keys, contains('1.201'), reason: 'the thumbnail is found');
    });

    test('the thumbnail is cleaned too', () {
      final inner = _exifBlock(_big);
      final thumbnail = _bytes([
        ..._thumbnail.sublist(0, 2),
        ..._exifSegment(inner),
        ..._thumbnail.sublist(2),
      ]);
      final block = _exifBlock(_little, thumbnail: thumbnail);
      final after = _clean(_jpeg([_exifSegment(block)]))!;
      final at = _find(after, 'MM\x00*'.codeUnits);
      _expectOnlyGpsGone(inner, after.sublist(at, at + inner.length));
    });

    test('a pointer at something else is dropped and the target kept', () {
      // Into the middle of the maker note: no GPS table there.
      final good = _exifBlock(_little);
      final note = _find(good, 'Apple iOS'.codeUnits);
      final block = _exifBlock(
        _little,
        first: (gps, exif) => [
          _little.text(0x010F, 'Apple'),
          _little.short(0x0112, 6),
          exif,
          _little.address(_gps, note - 12),
        ],
      );
      final after = _clean(_jpeg([_exifSegment(block)]))!;
      final at = _find(after, 'II*'.codeUnits);
      final cleaned = after.sublist(at, at + block.length);
      final tags = _tags(cleaned);
      expect(tags.containsKey('0.8825'), isFalse);
      expect(_holds(cleaned, 'Apple iOS'), isTrue);
      expect(_tags(cleaned)['exif.927c'], _tags(good)['exif.927c']);
    });

    test('a value shared with another tag is kept for it', () {
      // The description (0x010E) is stored on top of the GPS latitude.
      final plain = _exifBlock(
        _little,
        extra: [_Tag(0x010E, _ascii, 24, _little.u32(0))],
      );
      final latitude = _find(
        plain,
        _little.rationals(2, [48, 1, 51, 1, 30132, 1000]).value,
      );
      final entry = _find(plain, [0x0E, 0x01, 2, 0, 24, 0, 0, 0]);
      plain.setAll(entry + 8, _little.u32(latitude));
      final was = _tags(plain)['0.10e'];
      final after = _clean(_jpeg([_exifSegment(plain)]))!;
      final at = _find(after, 'II*'.codeUnits);
      final tags = _tags(after.sublist(at, at + plain.length));
      expect(tags['0.10e'], was);
      expect(tags.containsKey('0.8825'), isFalse);
    });

    test('a camera table that cannot be read leaves the block alone', () {
      // Some readers would still list part of it, out of whatever follows.
      // Into the thumbnail's bytes, which make no table.
      final good = _exifBlock(_little);
      Uint8List photo(int tag) {
        final block = _exifBlock(
          _little,
          first: (gps, exif) => [
            _little.short(0x0112, 6),
            _little.address(tag, 0),
            gps,
          ],
        );
        final target = _find(block, [0xFF, 0xD8, 0xFF]);
        return _jpeg([
          _exifSegment(block..setAll(8 + 2 + 12 + 8, _little.u32(target))),
        ]);
      }

      final result = withoutPhotoLocation(photo(0x8769));
      expect(result.bytes, isNull);
      expect(result.unreadable, 1);
      // The one few cameras write, and fewer get right, doesn't.
      final other = withoutPhotoLocation(photo(0xA005));
      expect(other.unreadable, 1);
      for (final v in _gpsValues(good)) {
        expect(_find(other.bytes!, v), -1);
      }
    });

    test('a thumbnail address that leads nowhere does not stop it', () {
      final block = _exifBlock(_little);
      block.setAll(8 + 2 + 6 * 12, _little.u32(0x01020304));
      final result = withoutPhotoLocation(_jpeg([_exifSegment(block)]));
      expect(result.unreadable, 1);
      for (final v in _gpsValues(_exifBlock(_little))) {
        expect(_find(result.bytes!, v), -1);
      }
    });

    test('Exif that is not Exif is counted', () {
      final block = _exifBlock(_little)..[2] = 43;
      final result = withoutPhotoLocation(_jpeg([_exifSegment(block)]));
      expect(result.bytes, isNull);
      expect(result.unreadable, 1);
    });

    test('tables that overlap are left as they are', () {
      final block = _exifBlock(
        _little,
        extra: [_Tag(0x010E, _ascii, 24, _little.u32(0))],
      );
      final entry = _find(block, [0x0E, 0x01, 2, 0, 24, 0, 0, 0]);
      block.setAll(entry + 8, _little.u32(10)); // inside the first table
      final result = withoutPhotoLocation(_jpeg([_exifSegment(block)]));
      expect(result.bytes, isNull);
      expect(result.unreadable, 1);
    });

    test('a long value said to start inside its own entry', () {
      final block = _exifBlock(
        _little,
        extra: [_Tag(0x0132, _ascii, 40, _little.u32(0))],
      );
      final entry = _find(block, [0x32, 0x01, 2, 0, 40, 0, 0, 0]);
      block.setAll(entry + 8, _little.u32(entry + 8));
      final result = withoutPhotoLocation(_jpeg([_exifSegment(block)]));
      expect(result.bytes, isNull);
      expect(result.unreadable, 1);
    });

    test('pixel offsets left over from another file do not stop it', () {
      final block = _exifBlock(
        _little,
        first: (gps, exif) => [
          _little.address(0x0111, 8),
          _little.address(0x0117, 9000000),
          exif,
          gps,
        ],
      );
      final after = _clean(_jpeg([_exifSegment(block)]))!;
      final at = _find(after, 'II*'.codeUnits);
      _expectOnlyGpsGone(block, after.sublist(at, at + block.length));
    });

    test('nothing in the header is ever written', () {
      // A GPS value, eight bytes long, said to be stored where the header is.
      final block = _exifBlock(_little);
      final latitude = _find(block, [2, 0, 5, 0, 3, 0, 0, 0]);
      block
        ..setAll(latitude + 4, _little.u32(1))
        ..setAll(latitude + 8, _little.u32(0));
      final after = _clean(_jpeg([_exifSegment(block)]))!;
      final at = _find(_jpeg([_exifSegment(block)]), block);
      expect(after.sublist(at, at + 8), block.sublist(0, 8));
      expect(
        _tags(after.sublist(at, at + block.length)),
        _withoutGps(_tags(block)),
      );
    });

    test('a value that starts in the header protects what it reaches', () {
      final block = _exifBlock(
        _little,
        extra: [_Tag(0x010E, _ascii, 400, _little.u32(4))],
      );
      final was = _tags(block)['0.10e'];
      final result = withoutPhotoLocation(_jpeg([_exifSegment(block)]));
      final out = result.bytes;
      if (out != null) {
        final at = _find(out, 'II*'.codeUnits);
        expect(_tags(out.sublist(at, at + block.length))['0.10e'], was);
      }
    });

    test('a thumbnail table with no next address is not followed past', () {
      // What follows the thumbnail's table is data (72 / 1), not an address.
      // Read as one, it makes a table that covers the GPS.
      final block = _exifBlock(_little);
      final t = _tags(block);
      expect(t, contains('1.201'));
      final ifd1 = ByteData.sublistView(
        block,
      ).getUint32(8 + 2 + 6 * 12, Endian.little);
      final nextAt = ifd1 + 2 + 3 * 12;
      final gpsTable = _find(block, [6, 0, 0, 0, 1, 0, 4, 0]);
      expect(gpsTable, greaterThan(0));
      block.setAll(nextAt, _little.u32(gpsTable));
      final after = _clean(_jpeg([_exifSegment(block)]))!;
      for (final v in _gpsValues(_exifBlock(_little))) {
        expect(_find(after, v), -1);
      }
    });

    test('a table that runs past its block is counted', () {
      final block = _exifBlock(_little);
      block.setAll(8, [0xFF, 0x7F]);
      final result = withoutPhotoLocation(_jpeg([_exifSegment(block)]));
      expect(result.bytes, isNull);
      expect(result.unreadable, 1);
    });

    test('a photo with no location is sent untouched', () {
      final block = _exifBlock(
        _little,
        first: (gps, exif) => [_little.short(0x0112, 6), exif],
      );
      expect(_clean(_jpeg([_exifSegment(block), _xmpSegment(_xmp(''))])), null);
      expect(_clean(_bytes(_plain)), isNull);
    });
  });

  group('XMP', () {
    test('attributes', () {
      final after = _cleanXmp(
        _xmp(
          '<dc:title>48,51.502N</dc:title>',
          'xmp:Rating="5" exif:GPSLatitude="48,51.502N"\n'
              "exif:GPSLongitude = '2,17>.669E' tiff:Make=\"Apple\"",
        ),
      )!;
      expect(
        _squeeze(after),
        _squeeze(
          _xmp(
            '<dc:title>48,51.502N</dc:title>',
            'xmp:Rating="5"   tiff:Make="Apple"',
          ),
        ),
      );
    });

    test('elements: plain, nested, empty, and their neighbours stay', () {
      final after = _cleanXmp(
        _xmp(
          '<tiff:Make>Apple</tiff:Make>'
          '<exif:GPSLatitude>48,51.502N</exif:GPSLatitude>'
          '<exif:GPSLongitude rdf:parseType="Resource"><rdf:value>2,17.669E'
          '</rdf:value><exif:GPSLongitude>x</exif:GPSLongitude><a:b/>'
          '</exif:GPSLongitude>'
          '<exif:GPSAltitude/>'
          '<xmp:Rating>5</xmp:Rating>',
        ),
      )!;
      expect(
        _squeeze(after),
        _squeeze(
          _xmp('<tiff:Make>Apple</tiff:Make> <xmp:Rating>5</xmp:Rating>'),
        ),
      );
    });

    test('a drone\'s, and the geo vocabulary', () {
      final after = _cleanXmp(
        _xmp(
          '<geo:lat>48.85</geo:lat><geo:long>2.29</geo:long>',
          'drone-dji:GpsLatitude="48.858370" drone-dji:GpsLongtitude="2.294" '
              'drone-dji:FlightYawDegree="12.3"',
        ),
      )!;
      expect(after, isNot(contains('48.85')));
      expect(after, isNot(contains('2.29')));
      expect(after, contains('drone-dji:FlightYawDegree="12.3"'));
    });

    test('a namespace, a comment and plain words are not a location', () {
      expect(
        _cleanXmp(
          _xmp(
            '<!-- <exif:GPSLatitude>1</exif:GPSLatitude> -->'
                '<dc:title>GPS="off"</dc:title>',
            'xmlns:gps="http://example.com/gps"',
          ),
        ),
        isNull,
      );
    });

    test('broken XML keeps what is not understood', () {
      expect(_cleanXmp('<a><exif:GPSLatitude>48,51.502N'), isNull);
      expect(_cleanXmp('<a exif:GPSLatitude="48,51'), isNull);
      expect(_cleanXmp('<a exif:GPSLatitude=48>'), isNull);
      // An element closed by another's name.
      expect(
        _cleanXmp('<a><exif:GPSLatitude>48</exif:GPSLati><b>5</b></c></a>'),
        isNull,
      );
      // What came before the break goes.
      expect(
        _cleanXmp('<a exif:GPSLatitude="48"/><b c="')!.trim(),
        isNot(contains('GPS')),
      );
    });

    test('extended XMP, a name split across two segments', () {
      final text = utf8.encode(
        _xmp('<exif:GPSLatitude>48,51.502N</exif:GPSLatitude>', 'a:b="c"'),
      );
      final cut = _find(_bytes(text), 'GPSLat'.codeUnits) + 3;
      List<int> part(int from, int to) => _segment(0xE1, [
        ...'http://ns.adobe.com/xmp/extension/\x00'.codeUnits,
        ...('A' * 32).codeUnits,
        ..._u32(text.length),
        ..._u32(from),
        ...text.sublist(from, to),
      ]);
      // Out of order, as the format allows.
      final before = _jpeg([
        _xmpSegment(_xmp('', 'xmpNote:HasExtendedXMP="${'A' * 32}"')),
        part(cut, text.length),
        part(0, cut),
      ]);
      final after = _clean(before)!;
      expect(after.length, before.length);
      expect(_holds(after, '48,51'), isFalse);
      expect(_holds(after, 'Latitude'), isFalse);
      expect(_holds(after, 'a:b="c"'), isTrue);
      expect(img.decodeJpg(after), isNotNull);
    });
  });

  group('what follows the picture in a JPEG', () {
    test('a second picture', () {
      final block = _exifBlock(_big);
      final before = _bytes([
        ..._jpeg([_exifSegment(_exifBlock(_little))]),
        0, 0, 0, //
        ..._jpeg([_exifSegment(block)]),
      ]);
      final after = _clean(before)!;
      final at = _find(before, block);
      _expectOnlyGpsGone(block, after.sublist(at, at + block.length));
      expect(after.length, before.length);
    });

    test('a Motion Photo\'s video', () {
      final before = _bytes([
        ..._plain,
        ..._movie(
          udta: [
            ..._box('©xyz', [
              0,
              18,
              0x15,
              0xC7,
              ...'+48.8583+002.29/'.codeUnits,
            ]),
            ..._box('loci', [0, 0, 0, 0, ...'Paris 48.8583'.codeUnits]),
          ],
          meta: _box('meta', [
            0, 0, 0, 0, //
            ..._box('hdlr', List.filled(24, 0)),
            ..._box('keys', [
              0, 0, 0, 0, 0, 0, 0, 2, //
              ..._box('mdta', 'com.apple.quicktime.make'.codeUnits),
              ..._box('mdta', 'com.apple.quicktime.location.ISO6709'.codeUnits),
            ]),
            ..._box('ilst', [
              ..._box('\x00\x00\x00\x01', _box('data', 'Apple'.codeUnits)),
              ..._box('\x00\x00\x00\x02', _box('data', '+48.8583'.codeUnits)),
            ]),
          ]),
        ),
        ...'SEFHtrailer'.codeUnits,
      ]);
      final after = _clean(before)!;
      expect(after.length, before.length);
      expect(_holds(before, '48.8583'), isTrue);
      expect(_holds(after, '48.8583'), isFalse);
      expect(_holds(after, 'Title'), isTrue);
      expect(_holds(after, 'Apple'), isTrue);
      expect(_holds(after, 'SEFHtrailer'), isTrue);
    });
  });

  test('a coordinate box with no size of its own takes no neighbour', () {
    final movie = _bytes(_movie(udta: _box('©xyz', '+48.8583'.codeUnits)));
    final at = _find(movie, latin1.encode('©xyz')) - 4;
    movie.setAll(at, [0, 0, 0, 0]);
    final before = _bytes([..._plain, ...movie]);
    expect(_clean(before), isNull);
  });

  group('PNG', () {
    test('its Exif chunk, with the sum put right', () {
      final block = _exifBlock(_big);
      final before = _pngWith([_pngChunk('eXIf', block)]);
      final after = _clean(before)!;
      final chunks = _pngChunks(after);
      expect(chunks.map((c) => c.type), _pngChunks(before).map((c) => c.type));
      _expectOnlyGpsGone(
        block,
        chunks.firstWhere((c) => c.type == 'eXIf').data,
      );
      expect(img.decodePng(after), isNotNull);
    });

    test('XMP', () {
      final xmp = utf8.encode(_xmp('', 'a:b="c" exif:GPSLatitude="48,51.5N"'));
      final before = _pngWith([
        _pngChunk('iTXt', [
          ...'XML:com.adobe.xmp\x00\x00\x00en\x00x\x00'.codeUnits,
          ...xmp,
        ]),
      ]);
      final after = _clean(before)!;
      expect(after.length, before.length);
      final data = _pngChunks(after).firstWhere((c) => c.type == 'iTXt').data;
      expect(
        _squeeze(utf8.decode(data.sublist(data.length - xmp.length))),
        _squeeze(_xmp('', 'a:b="c" ')),
      );
      expect(img.decodePng(after), isNotNull);
    });

    test('packed XMP is left alone, and counted', () {
      final xmp = utf8.encode(_xmp('', 'exif:GPSLatitude="48,51.5N"'));
      final result = withoutPhotoLocation(
        _pngWith([
          _pngChunk('iTXt', [
            ...'XML:com.adobe.xmp\x00\x01\x00\x00\x00'.codeUnits,
            ...zlib.encode(xmp),
          ]),
        ]),
      );
      expect(result.bytes, isNull);
      expect(result.unreadable, 1);
    });

    test('a chunk whose sum was wrong keeps it', () {
      final before = _pngWith([
        _pngChunk('eXIf', _exifBlock(_big), crc: 0x12345678),
      ]);
      final after = _clean(before)!;
      final at = _find(after, 'eXIf'.codeUnits);
      expect(_find(after, [0x12, 0x34, 0x56, 0x78]), greaterThan(at));
      for (final v in _gpsValues(_exifBlock(_big))) {
        expect(_find(after, v), -1);
      }
    });
  });

  group('HEIC', () {
    for (final (method, pieces) in [(0, 1), (0, 3), (1, 1), (1, 2)]) {
      test('Exif stored by method $method in $pieces', () {
        final block = _exifBlock(_big);
        final before = _heic(block, method: method, pieces: pieces);
        final after = _clean(before)!;
        expect(after.length, before.length);
        if (pieces == 1 || method == 1) {
          final at = _find(before, block);
          _expectOnlyGpsGone(block, after.sublist(at, at + block.length));
        } else {
          for (final v in _gpsValues(block)) {
            expect(_find(after, v), -1);
          }
          // The gaps between the pieces.
          expect('\t\t\t\t'.allMatches(latin1.decode(after)), hasLength(3));
        }
      });
    }

    test('a Samsung Motion Photo\'s video', () {
      final before = _bytes([
        ..._heic(_exifBlock(_big)),
        ..._box(
          'mpvd',
          _movie(udta: _box('©xyz', [0, 8, 0, 0, ...'+48.8583'.codeUnits])),
        ),
      ]);
      expect(_holds(_clean(before)!, '48.8583'), isFalse);
    });
  });

  group('never harms a file', () {
    final samples = <String, Uint8List>{
      for (final name in _fixtures) name: _fixture(name),
      'built.jpg': _bytes([
        ..._jpeg([
          _exifSegment(_exifBlock(_little)),
          _xmpSegment(_xmp('<exif:GPSLatitude>1</exif:GPSLatitude>')),
        ]),
        ..._jpeg([_exifSegment(_exifBlock(_big))]),
        ..._movie(udta: _box('©xyz', '+48.8583'.codeUnits)),
      ]),
      'built.heic': _heic(_exifBlock(_big), method: 1, pieces: 2),
    };

    test('cut off anywhere', () {
      for (final MapEntry(:key, :value) in samples.entries) {
        for (var length = 0; length < value.length; length += 3) {
          final cut = value.sublist(0, length);
          final after = withoutPhotoLocation(cut).bytes;
          if (after == null || key.endsWith('png')) continue;
          expect(after.length, cut.length, reason: '$key at $length');
        }
      }
    });

    test('random bytes changed', () {
      final random = Random(7);
      const odd = [0, 1, 2, 12, 0x7F, 0x80, 0xFE, 0xFF];
      for (final MapEntry(:key, :value) in samples.entries) {
        for (var round = 0; round < 1500; round++) {
          final b = Uint8List.fromList(value);
          for (var n = 1 + random.nextInt(8); n > 0; n--) {
            // Mostly the start, where the structure is.
            final reach = random.nextBool() ? b.length : min(1200, b.length);
            b[random.nextInt(reach)] = random.nextBool()
                ? odd[random.nextInt(odd.length)]
                : random.nextInt(256);
          }
          final watch = Stopwatch()..start();
          final after = withoutPhotoLocation(b).bytes;
          expect(watch.elapsedMilliseconds, lessThan(2000), reason: key);
          if (after == null || key.endsWith('png')) continue;
          expect(after.length, b.length, reason: key);
        }
      }
    });

    test('tables that loop, and sizes that lie', () {
      final o = _little;
      Uint8List tiff(List<int> rest) => _webp([...o.header, ...rest]);
      final hostile = <Uint8List>[
        // The next table is this one.
        tiff(o.table(8, [o.short(0x0112, 6)], next: 8)),
        // Sub-tables that are this one, four thousand times.
        tiff(
          o.table(8, [
            _Tag(0x014A, _long, 4096, [
              for (var i = 0; i < 4096; i++) ...o.u32(8),
            ]),
          ]),
        ),
        // 65,535 entries that aren't there.
        tiff([0xFF, 0xFF, 1, 2, 3]),
        // The GPS table is the first table.
        tiff(o.table(8, [o.address(_gps, 8)])),
        // A value four billion long.
        tiff(o.table(8, [_Tag(0x010E, _rational, 0xFFFFFFFF, o.u32(8))])),
        // Eight megabytes of tables, each reading the same eight megabytes.
        tiff([
          for (var i = 0; i < 400000; i++) ...[
            ...o.u16(0x014A),
            ...o.u16(_long),
            ...o.u32(1000000),
            ...o.u32(8),
          ],
        ]),
        // A PNG chunk and a WebP chunk that run past the end.
        _pngWith([
          [0xFF, 0xFF, 0xFF, 0xFF, ...'eXIf'.codeUnits],
        ]),
        _bytes([
          ...'RIFF\xFF\xFF\xFF\xFFWEBPEXIF\xFF\xFF\xFF\xFFII*'.codeUnits,
        ]),
      ];
      for (final (i, b) in hostile.indexed) {
        final watch = Stopwatch()..start();
        final after = withoutPhotoLocation(b).bytes;
        expect(watch.elapsedMilliseconds, lessThan(3000), reason: '$i');
        if (after != null) expect(after.length, b.length, reason: '$i');
      }
    });
  });

  test('a file made of millions of addresses costs little memory', () {
    final o = _little;
    // As large as a document may be: the pixel strips' places and lengths,
    // twelve million of each, sharing the same bytes.
    const size = 23 * 1024 * 1024;
    final table = [
      ...o.u16(2),
      for (final tag in [0x0111, 0x0117]) ...[
        ...o.u16(tag),
        ...o.u16(_short),
        ...o.u32(size ~/ 2),
        ...o.u32(8),
      ],
      ...o.u32(0),
    ];
    final tiff = Uint8List(8 + size + table.length)
      ..setAll(0, 'II*\x00'.codeUnits)
      ..setAll(4, o.u32(8 + size))
      ..fillRange(8, 8 + size, 0x20)
      ..setAll(8 + size, table);
    final webp = _webp(tiff);
    final crowded = _crowdedHeic(40, 60000);
    // The whole test process is measured, so only a large growth counts.
    final before = ProcessInfo.maxRss;
    for (final b in [tiff, webp, crowded]) {
      expect(withoutPhotoLocation(b).bytes, isNull);
    }
    expect((ProcessInfo.maxRss - before) >> 20, lessThan(120));
  });

  test('files that are not photos', () {
    for (final b in [
      _bytes([]),
      _bytes([0xFF]),
      _bytes('%PDF-1.7 exif:GPSLatitude="48"'.codeUnits),
      _bytes('PK\x03\x04 exif:GPSLatitude="48"'.codeUnits),
      _bytes('GIF89a exif:GPSLatitude="48"'.codeUnits),
      _exifBlock(_little), // a TIFF, which no record takes
      _bytes('name,number\nAcme,1'.codeUnits),
      _bytes(_movie(udta: _box('©xyz', '+48.8583'.codeUnits))),
    ]) {
      expect(mayHoldPhotoLocation(b), isFalse);
      expect(_clean(b), isNull);
    }
    for (final name in _fixtures) {
      expect(
        mayHoldPhotoLocation(_fixture(name).sublist(0, kPhotoHeadBytes)),
        isTrue,
        reason: name,
      );
    }
  });
}
