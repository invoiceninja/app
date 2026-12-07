import 'dart:typed_data';

/// Takes the location out of a photo, leaving the picture and every other tag
/// alone (docs/photo-location.md).
///
/// Nothing is decoded or re-encoded: coordinates are overwritten where they
/// lie, so the length stays the same and every address inside the file still
/// points where it did. A block of metadata that can't be read is left as it
/// is.

/// How many of a file's first bytes [mayHoldPhotoLocation] needs.
const kPhotoHeadBytes = 64;

/// Whether a file starting with [head] is of a type that can carry a photo's
/// location and that a record takes: JPEG, PNG, WebP, HEIC / HEIF / AVIF.
bool mayHoldPhotoLocation(Uint8List head) => _formatOf(head) != null;

/// [bytes] without its location. `bytes` is null when there is nothing to take
/// out; `unreadable` counts the metadata blocks left alone because they made
/// no sense. Never changes [bytes] itself, and never throws.
({Uint8List? bytes, int unreadable}) withoutPhotoLocation(Uint8List bytes) {
  final cleaner = _Cleaner();
  final cleaned = cleaner.clean(bytes);
  assert(cleaned == null || cleaned.length == bytes.length);
  return (bytes: cleaned, unreadable: cleaner.unreadable);
}

/// What a table of Exif tags is about; `other` is the thumbnail, and the
/// interoperability table.
enum _Table { picture, camera, other }

enum _Format { jpeg, png, webp, heif }

const _heifBrands = {
  'heic', 'heix', 'heim', 'heis', 'hevc', 'hevx', 'hevm', 'hevs', //
  'mif1', 'mif2', 'msf1', 'avif', 'avis',
};

_Format? _formatOf(Uint8List b) {
  if (_has(b, 0, const [0xFF, 0xD8, 0xFF])) return _Format.jpeg;
  if (_has(b, 0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    return _Format.png;
  }
  if (_hasText(b, 0, 'RIFF') && _hasText(b, 8, 'WEBP')) return _Format.webp;
  if (_hasText(b, 4, 'ftyp')) {
    for (var at = 8; at + 4 <= b.length && at < kPhotoHeadBytes; at += 4) {
      // The four bytes after the major brand are its version.
      if (at == 12) continue;
      if (_heifBrands.contains(String.fromCharCodes(b, at, at + 4))) {
        return _Format.heif;
      }
    }
  }
  return null;
}

bool _has(Uint8List b, int at, List<int> bytes) {
  if (at < 0 || at + bytes.length > b.length) return false;
  for (var i = 0; i < bytes.length; i++) {
    if (b[at + i] != bytes[i]) return false;
  }
  return true;
}

bool _hasText(Uint8List b, int at, String text) => _has(b, at, text.codeUnits);

bool _isTiff(Uint8List b, int at) =>
    _has(b, at, const [0x49, 0x49, 0x2A, 0]) ||
    _has(b, at, const [0x4D, 0x4D, 0, 0x2A]);

/// A read past the end, or a structure that makes no sense. Thrown by explicit
/// checks: an optimised web build may drop Dart's own bounds checks.
class _Unreadable implements Exception {
  const _Unreadable();
}

int _u8(Uint8List b, int at) =>
    at >= 0 && at < b.length ? b[at] : throw const _Unreadable();

int _u16(Uint8List b, int at, [Endian endian = Endian.big]) =>
    at >= 0 && at + 2 <= b.length
    ? ByteData.sublistView(b, at, at + 2).getUint16(0, endian)
    : throw const _Unreadable();

int _u32(Uint8List b, int at, [Endian endian = Endian.big]) =>
    at >= 0 && at + 4 <= b.length
    ? ByteData.sublistView(b, at, at + 4).getUint32(0, endian)
    : throw const _Unreadable();

Uint8List _view(Uint8List b, int start, int end) =>
    start >= 0 && start <= end && end <= b.length
    ? Uint8List.sublistView(b, start, end)
    : throw const _Unreadable();

typedef _Range = ({int start, int end});

/// A box of an ISO media file: its content, after the size and type.
typedef _Box = ({int body, int end});

/// [source], copied at the first change.
class _Copy {
  _Copy(this.source);
  final Uint8List source;
  Uint8List? result;

  void put(int at, Uint8List? bytes) {
    if (bytes == null) return;
    if (at < 0 || at + bytes.length > source.length) throw const _Unreadable();
    (result ??= Uint8List.fromList(source)).setAll(at, bytes);
  }
}

class _Cleaner {
  int unreadable = 0;

  /// What is left of the work allowed on one file. A real photo needs a small
  /// part of it; a file built so that a little data is read over and over runs
  /// out and is left as it is.
  int _budget = 50 * 1000 * 1000;

  // Far past what a real photo has. Past one, the block is left as it is, so
  // that a file made to be costly costs little memory either.
  static const _maxBlock = 16 * 1024 * 1024;
  static const _maxExif = 2 * 1024 * 1024;
  static const _maxParts = 1024;

  void _spend(int steps) {
    _budget -= steps;
    if (_budget < 0) throw const _Unreadable();
  }

  /// [body]'s result, or null when it can't make sense of the bytes: one bad
  /// block never stops the next, nor the upload.
  T? _try<T>(T? Function() body) {
    try {
      return body();
    } on Object catch (_) {
      unreadable++;
      return null;
    }
  }

  Uint8List? clean(Uint8List b) => switch (_formatOf(b)) {
    _Format.jpeg => _jpeg(b, 0),
    _Format.png => _png(b),
    _Format.webp => _webp(b),
    _Format.heif => _heif(b),
    null => null,
  };

  // ── JPEG ───────────────────────────────────────────────────────────────

  static const _xmpHeader = 'http://ns.adobe.com/xap/1.0/\x00';
  static const _xmpMoreHeader = 'http://ns.adobe.com/xmp/extension/\x00';

  /// The picture, then whatever follows it: a second picture (a phone's HDR or
  /// preview image) or a Motion Photo's video, which carry a location too.
  Uint8List? _jpeg(Uint8List b, int depth) {
    final out = _Copy(b);
    _try<void>(() {
      var at = 0;
      while (at + 3 <= b.length) {
        if (b[at] == 0xFF && b[at + 1] == 0xD8 && b[at + 2] == 0xFF) {
          at = _jpegImage(b, at, out, depth);
        } else if (_startsVideo(b, at)) {
          final end = _boxes(b, at, b.length, out, 0);
          at = end > at ? end : at + 8;
        } else {
          at++;
        }
      }
    });
    return out.result;
  }

  static bool _startsVideo(Uint8List b, int at) =>
      at + 8 <= b.length &&
      b[at + 4] == 0x66 &&
      _hasText(b, at + 4, 'ftyp') &&
      _u32(b, at) >= 8 &&
      _u32(b, at) <= 512;

  /// Cleans the JPEG at [start]; returns where it ends, or where it stopped
  /// making sense, always past [start].
  int _jpegImage(Uint8List b, int start, _Copy out, int depth) {
    final more = <String, List<({int at, int end, int offset})>>{};
    var parts = 0;
    var at = start + 2;
    while (at + 1 < b.length) {
      if (b[at] != 0xFF) {
        at = _nextMarker(b, at);
        continue;
      }
      final marker = b[at + 1];
      if (marker == 0xFF) {
        at++;
        continue;
      }
      if (marker == 0xD8) break; // another picture
      if (marker == 0xD9) {
        at += 2;
        break;
      }
      if (marker <= 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
        at += 2;
        continue;
      }
      final size = at + 4 <= b.length ? _u16(b, at + 2) : 0;
      final end = at + 2 + size;
      if (size < 2 || end > b.length) {
        unreadable++; // cut off
        at += 2;
        break;
      }
      if (marker == 0xE1) {
        final body = at + 4;
        if (_hasText(b, body, 'Exif\x00')) {
          out.put(body, _try(() => _exif(_view(b, body, end), depth)));
        } else if (_hasText(b, body, _xmpHeader)) {
          final text = body + _xmpHeader.length;
          out.put(text, _try(() => _xmp(_view(b, text, end))));
        } else if (_hasText(b, body, _xmpMoreHeader)) {
          // 32 characters of id, the whole text's length, this part's place.
          final id = body + _xmpMoreHeader.length;
          if (id + 40 <= end && parts++ < _maxParts) {
            (more[String.fromCharCodes(b, id, id + 32)] ??= []).add((
              at: id + 40,
              end: end,
              offset: _u32(b, id + 36),
            ));
          }
        }
      }
      at = marker == 0xDA ? _nextMarker(b, end) : end;
    }
    for (final parts in more.values) {
      _try<void>(() {
        parts.sort((a, b) => a.offset.compareTo(b.offset));
        _pieces(
          b,
          [for (final p in parts) (start: p.at, end: p.end)],
          out,
          _xmp,
        );
      });
    }
    return at < b.length ? at : b.length;
  }

  /// The next marker that isn't part of the pixel data, or the end.
  static int _nextMarker(Uint8List b, int at) {
    final last = b.length - 1;
    while (at < last) {
      if (b[at] == 0xFF) {
        final next = b[at + 1];
        if (next != 0 && next != 0xFF && (next < 0xD0 || next > 0xD7)) {
          return at;
        }
      }
      at++;
    }
    return b.length;
  }

  /// Cleans a block stored in several [ranges] as one, and writes each piece
  /// back where it came from.
  void _pieces(
    Uint8List b,
    List<_Range> ranges,
    _Copy out,
    Uint8List? Function(Uint8List block) clean,
  ) {
    final joined = BytesBuilder(copy: false);
    for (final r in ranges) {
      _spend(r.end - r.start);
      if (joined.length + r.end - r.start > _maxBlock) {
        throw const _Unreadable();
      }
      joined.add(_view(b, r.start, r.end));
    }
    final cleaned = clean(joined.takeBytes());
    if (cleaned == null) return;
    var from = 0;
    for (final r in ranges) {
      final to = from + r.end - r.start;
      out.put(r.start, _view(cleaned, from, to));
      from = to;
    }
  }

  // ── PNG ────────────────────────────────────────────────────────────────

  Uint8List? _png(Uint8List b) {
    final out = _Copy(b);
    _try<void>(() {
      var at = 8;
      while (at + 12 <= b.length) {
        final type = at + 4;
        final data = at + 8;
        final end = data + _u32(b, at);
        if (end + 4 > b.length) break;
        at = end + 4;
        if (_hasText(b, type, 'IEND')) break;
        final body = _view(b, data, end);
        final cleaned = _hasText(b, type, 'eXIf')
            ? _try(() => _exif(body, 0))
            : _hasText(b, type, 'iTXt')
            ? _try(() => _pngXmp(body))
            : null;
        if (cleaned == null) continue;
        // A chunk whose sum was wrong, which readers refuse, stays refused.
        if (_u32(b, end) == _crc32([_view(b, type, end)])) {
          final sum = _crc32([_view(b, type, data), cleaned]);
          out.put(end, Uint8List(4)..buffer.asByteData().setUint32(0, sum));
        }
        out.put(data, cleaned);
      }
    });
    return out.result;
  }

  static const _pngXmpKey = 'XML:com.adobe.xmp\x00';

  Uint8List? _pngXmp(Uint8List d) {
    if (!_hasText(d, 0, _pngXmpKey)) return null;
    final flag = _pngXmpKey.length;
    // Packed. The format says not to, and unpacking a stranger's data is work
    // that can't be bounded everywhere.
    if (_u8(d, flag) != 0) throw const _Unreadable();
    final language = flag + 2;
    if (language >= d.length) return null;
    final languageEnd = d.indexOf(0, language);
    if (languageEnd < 0) return null;
    final translatedEnd = d.indexOf(0, languageEnd + 1);
    if (translatedEnd < 0) return null;
    final text = translatedEnd + 1;
    final out = _Copy(d)..put(text, _xmp(_view(d, text, d.length)));
    return out.result;
  }

  static int _crc32(List<Uint8List> parts) {
    var crc = 0xFFFFFFFF;
    for (final part in parts) {
      for (final byte in part) {
        crc = _crcTable[(crc ^ byte) & 0xFF] ^ (crc >>> 8);
      }
    }
    return crc ^ 0xFFFFFFFF;
  }

  static final _crcTable = [
    for (var n = 0; n < 256; n++)
      Iterable<int>.generate(
        8,
      ).fold(n, (c, _) => c.isOdd ? 0xEDB88320 ^ (c >>> 1) : c >>> 1),
  ];

  // ── WebP ───────────────────────────────────────────────────────────────

  Uint8List? _webp(Uint8List b) {
    final out = _Copy(b);
    _try<void>(() {
      var at = 12;
      while (at + 8 <= b.length) {
        final data = at + 8;
        final size = _u32(b, at + 4, Endian.little);
        final end = data + size;
        if (end > b.length) break;
        if (_hasText(b, at, 'EXIF')) {
          out.put(data, _try(() => _exif(_view(b, data, end), 0)));
        } else if (_hasText(b, at, 'XMP ')) {
          out.put(data, _try(() => _xmp(_view(b, data, end))));
        }
        at = end + (size & 1);
      }
    });
    return out.result;
  }

  // ── HEIC / HEIF / AVIF, and the MP4 of a Motion Photo ──────────────────

  Uint8List? _heif(Uint8List b) {
    final out = _Copy(b);
    _try<void>(() => _boxes(b, 0, b.length, out, 0));
    return out.result;
  }

  static const _xmpUuid = [
    0xBE, 0x7A, 0xCF, 0xCB, 0x97, 0xA9, 0x42, 0xE8, //
    0x9C, 0x71, 0x99, 0x94, 0x91, 0xE3, 0xAF, 0xAC,
  ];

  /// `©xyz`, a video's coordinates.
  static const _xyz = [0xA9, 0x78, 0x79, 0x7A];

  /// Walks the boxes of `[start, end)`; returns where they stop.
  int _boxes(
    Uint8List b,
    int start,
    int end,
    _Copy out,
    int depth, {
    bool inMovie = false,
  }) {
    var at = start;
    while (true) {
      final box = _box(b, at, end);
      if (box == null) return at;
      final type = at + 4;
      if (depth < 6) {
        if (_hasText(b, type, 'moov') ||
            (inMovie &&
                (_hasText(b, type, 'trak') || _hasText(b, type, 'udta')))) {
          _boxes(b, box.body, box.end, out, depth + 1, inMovie: true);
        } else if (_hasText(b, type, 'mpvd')) {
          _boxes(b, box.body, box.end, out, depth + 1);
        } else if (inMovie &&
            (_has(b, type, _xyz) || _hasText(b, type, 'loci'))) {
          out.put(at, _freed(b, at, box));
        } else if (_hasText(b, type, 'meta')) {
          _try<void>(
            () => inMovie
                ? _movieMeta(b, box.body, box.end, out)
                : _imageMeta(b, box.body, box.end, out),
          );
        } else if (_hasText(b, type, 'uuid') && _has(b, box.body, _xmpUuid)) {
          final text = box.body + _xmpUuid.length;
          out.put(text, _try(() => _xmp(_view(b, text, box.end))));
        }
      }
      at = box.end;
    }
  }

  static _Box? _box(Uint8List b, int at, int end, {bool anyType = false}) {
    if (at + 8 > end) return null;
    if (!anyType) {
      for (var i = at + 4; i < at + 8; i++) {
        final c = b[i];
        if (c != 0xA9 && (c < 0x20 || c > 0x7E)) return null;
      }
    }
    var size = _u32(b, at);
    var header = 8;
    if (size == 1) {
      if (at + 16 > end) return null;
      header = 16;
      size = _u32(b, at + 8) * 0x100000000 + _u32(b, at + 12);
    } else if (size == 0) {
      size = end - at;
    }
    if (size < header || size > end - at) return null;
    return (body: at + header, end: at + size);
  }

  /// The box at [at] as an empty `free` box of the same size, or null for one
  /// too big to be coordinates.
  static Uint8List? _freed(Uint8List b, int at, _Box box) {
    final size = box.end - at;
    // No size of its own: it would take all that follows.
    if (size > 64 * 1024 || _u32(b, at) == 0) return null;
    return Uint8List(size)
      ..setRange(0, box.body - at, b, at)
      ..setAll(4, 'free'.codeUnits);
  }

  /// A video's `meta`: numbered values in `ilst`, their names in `keys`.
  static void _movieMeta(Uint8List b, int start, int end, _Copy out) {
    // QuickTime's has no version bytes, MP4's has.
    var at = _hasText(b, start + 4, 'hdlr') ? start : start + 4;
    final locations = <int>{};
    _Box? values;
    while (true) {
      final box = _box(b, at, end);
      if (box == null) break;
      if (_hasText(b, at + 4, 'keys')) {
        var key = box.body + 8;
        for (var n = 1; key + 8 <= box.end && n <= _maxParts; n++) {
          final size = _u32(b, key);
          if (size < 8 || size > 1024 || key + size > box.end) break;
          final name = String.fromCharCodes(b, key + 8, key + size);
          if (name.contains('location')) locations.add(n);
          key += size;
        }
      } else if (_hasText(b, at + 4, 'ilst')) {
        values = box;
      }
      at = box.end;
    }
    if (values == null) return;
    at = values.body;
    while (true) {
      final box = _box(b, at, values.end, anyType: true);
      if (box == null) break;
      if (_has(b, at + 4, _xyz) || locations.contains(_u32(b, at + 4))) {
        out.put(at, _freed(b, at, box));
      }
      at = box.end;
    }
  }

  /// A HEIC's `meta`: `iinf` says which items are Exif and XMP, `iloc` where
  /// each one lies.
  void _imageMeta(Uint8List b, int start, int end, _Copy out) {
    _Box? info;
    _Box? places;
    _Box? inline;
    var at = start + 4;
    while (true) {
      final box = _box(b, at, end);
      if (box == null) break;
      if (_hasText(b, at + 4, 'iinf')) info = box;
      if (_hasText(b, at + 4, 'iloc')) places = box;
      if (_hasText(b, at + 4, 'idat')) inline = box;
      at = box.end;
    }
    if (info == null || places == null) return;

    final isExif = <int, bool>{}; // by item id; false is XMP
    at = info.body + (_u8(b, info.body) == 0 ? 6 : 8);
    while (true) {
      final box = _box(b, at, info.end);
      if (box == null) break;
      at = box.end;
      final version = _u8(b, box.body);
      if (version != 2 && version != 3) continue;
      if (isExif.length >= _maxParts) throw const _Unreadable();
      final wide = version == 3;
      final id = wide ? _u32(b, box.body + 4) : _u16(b, box.body + 4);
      final type = box.body + (wide ? 10 : 8);
      if (_hasText(b, type, 'Exif')) {
        isExif[id] = true;
      } else if (_hasText(b, type, 'mime') && type + 4 < box.end) {
        final nameLength = _view(b, type + 4, box.end).indexOf(0);
        if (nameLength >= 0 &&
            _hasText(b, type + 5 + nameLength, 'application/rdf+xml')) {
          isExif[id] = false;
        }
      }
    }
    if (isExif.isEmpty) return;

    // Ends with the box, so that a read past it throws.
    final p = _view(b, 0, places.end);
    at = places.body;
    final version = _u8(p, at);
    final offsetSize = _u8(p, at + 4) >> 4;
    final lengthSize = _u8(p, at + 4) & 15;
    final baseSize = _u8(p, at + 5) >> 4;
    final indexSize = version == 0 ? 0 : _u8(p, at + 5) & 15;
    if (version > 2 || lengthSize == 0) throw const _Unreadable();
    at += 6;

    int read(int size) {
      at += size;
      return switch (size) {
        0 => 0,
        2 => _u16(p, at - 2),
        4 => _u32(p, at - 4),
        8 => _u32(p, at - 8) * 0x100000000 + _u32(p, at - 4),
        _ => throw const _Unreadable(),
      };
    }

    final idSize = version < 2 ? 2 : 4;
    for (var items = read(idSize); items > 0; items--) {
      final id = read(idSize);
      final method = version == 0 ? 0 : read(2) & 15;
      final inAnotherFile = read(2) != 0;
      var from = read(baseSize);
      var limit = b.length;
      if (method == 1) {
        from += inline?.body ?? 0;
        limit = inline?.end ?? 0;
      }
      final exif = isExif.remove(id);
      final ranges = <_Range>[];
      for (var extents = read(2); extents > 0; extents--) {
        read(indexSize);
        final offset = from + read(offsetSize);
        final length = read(lengthSize);
        if (exif == null) continue;
        if (ranges.length >= _maxParts) throw const _Unreadable();
        ranges.add((start: offset, end: offset + length));
      }
      if (exif == null) continue;
      _try<void>(() {
        if (inAnotherFile ||
            method > 1 ||
            ranges.any((r) => r.end <= r.start || r.end > limit)) {
          throw const _Unreadable();
        }
        _pieces(b, ranges, out, exif ? _heifExif : _xmp);
      });
    }
  }

  /// Four bytes say how far past them the Exif starts.
  Uint8List? _heifExif(Uint8List block) {
    var at = 4 + _u32(block, 0);
    if (!_isTiff(block, at)) at = _hasText(block, 4, 'Exif\x00') ? 10 : 4;
    final out = _Copy(block)..put(at, _tiff(_view(block, at, block.length), 0));
    return out.result;
  }

  // ── Exif ────────────────────────────────────────────────────────

  Uint8List? _exif(Uint8List block, int depth) {
    final at = _hasText(block, 0, 'Exif\x00') ? 6 : 0;
    final out = _Copy(block)
      ..put(at, _tiff(_view(block, at, block.length), depth));
    return out.result;
  }

  static const _gpsTag = 0x8825;
  static const _paddingTag = 0xEA1C;

  /// Bytes per value of each TIFF type, by number.
  static const _typeSize = [0, 1, 1, 2, 4, 8, 1, 1, 2, 4, 8, 4, 8, 4];

  /// Drops the GPS entry from every tag table and blanks what it pointed at.
  /// Nothing moves but the entries that followed it in the same table.
  Uint8List? _tiff(Uint8List t, int depth) {
    if (!_isTiff(t, 0) || t.length > _maxExif) throw const _Unreadable();
    final endian = t[0] == 0x49 ? Endian.little : Endian.big;
    int u16(int at) => _u16(t, at, endian);
    int u32(int at) => _u32(t, at, endian);

    /// A value's bytes: in the entry itself when four or fewer.
    ({int start, int end, int size, bool inline})? valueOf(int entry) {
      final type = u16(entry + 2);
      if (type == 0 || type >= _typeSize.length) return null;
      final size = _typeSize[type];
      final length = size * u32(entry + 4);
      final inline = length <= 4;
      final start = inline ? entry + 8 : u32(entry + 8);
      if (start + length > t.length) return null;
      return (start: start, end: start + length, size: size, inline: inline);
    }

    List<int> numbers(int entry) {
      final v = valueOf(entry);
      if (v == null || (v.size != 2 && v.size != 4)) return const [];
      if (v.end - v.start > 4 * _maxParts) throw const _Unreadable();
      return [
        for (var at = v.start; at < v.end; at += v.size)
          v.size == 2 ? u16(at) : u32(at),
      ];
    }

    final out = _Copy(t);
    // The picture's table, whose end gives the thumbnail's. That one is the
    // last, though what follows it may look like another address.
    final waiting = <({int at, _Table kind})>[
      (at: u32(4), kind: _Table.picture),
    ];
    final seen = <int>{};
    final withGps = <({int table, int count})>[];
    // All that is in use but the GPS data: none of it may be overwritten.
    final used = <({int start, int end, int table})>[];
    void use(int start, int end, {int table = -1}) {
      // A range that isn't in the block can't be in use: an edited photo may
      // keep the pixel offsets of the file it was made from.
      if (end <= start || end > t.length) return;
      if (used.length >= 64 * _maxParts) throw const _Unreadable();
      used.add((start: start, end: end, table: table));
    }

    while (waiting.isNotEmpty) {
      final (:at, :kind) = waiting.removeLast();
      if (at == 0 || !seen.add(at)) continue;
      if (seen.length > _maxParts) throw const _Unreadable();
      final count = at >= 8 && at + 2 <= t.length ? u16(at) : 0;
      final end = at + 2 + count * 12;
      if (count == 0 || end > t.length) {
        // A wrong address for one of these is common in an edited photo. One
        // of the tables that matter puts the whole block in doubt.
        if (kind != _Table.other) throw const _Unreadable();
        unreadable++;
        use(at, at + 2);
        continue;
      }
      _spend(count * 12);
      use(at, end, table: at);
      var hasGps = false;
      final lists = <int, List<int>>{};
      for (var entry = at + 2; entry < end; entry += 12) {
        final tag = u16(entry);
        if (tag == _gpsTag) {
          hasGps = true;
          continue;
        }
        final value = valueOf(entry);
        if (value == null) continue;
        if (!value.inline) use(value.start, value.end);
        switch (tag) {
          case 0x8769 || 0xA005: // the camera's table, and its own
            for (final child in numbers(entry)) {
              waiting.add((
                at: child,
                kind: tag == 0x8769 ? _Table.camera : _Table.other,
              ));
            }
          // Where the thumbnail lies, as pixels or as a JPEG.
          case 0x0111 || 0x0117 || 0x0201 || 0x0202:
            lists[tag] = numbers(entry);
        }
      }
      for (final (from, length) in const [(0x0111, 0x0117), (0x0201, 0x0202)]) {
        final starts = lists[from] ?? const [];
        final lengths = lists[length] ?? const [];
        for (var i = 0; i < starts.length && i < lengths.length; i++) {
          use(starts[i], starts[i] + lengths[i]);
          if (from == 0x0201 && depth == 0) {
            final thumbnailEnd = starts[i] + lengths[i];
            if (thumbnailEnd > t.length) continue;
            final thumbnail = _view(t, starts[i], thumbnailEnd);
            if (_formatOf(thumbnail) != _Format.jpeg) continue;
            _spend(thumbnail.length);
            out.put(starts[i], _jpeg(thumbnail, depth + 1));
          }
        }
      }
      if (hasGps) withGps.add((table: at, count: count));
      if (kind == _Table.picture && end + 4 <= t.length) {
        waiting.add((at: u32(end), kind: _Table.other));
      }
    }

    bool isFree(int start, int end, {int table = -1}) {
      _spend(used.length);
      // The first eight bytes are the header.
      return start >= 8 &&
          !used.any(
            (u) =>
                u.start < end &&
                start < u.end &&
                (table < 0 || u.table != table),
          );
    }

    for (final (:table, :count) in withGps) {
      final end = table + 2 + count * 12;
      if (!isFree(table, end, table: table)) throw const _Unreadable();
      for (var entry = table + 2; entry < end; entry += 12) {
        if (u16(entry) != _gpsTag) continue;
        final at = u32(entry + 8);
        if (at < 8 || at + 2 > t.length) continue;
        final gpsCount = u16(at);
        final gpsEnd = at + 2 + gpsCount * 12;
        // A real one lists GPS tags (0 to 31) first. Anything else is a stale
        // address inside some other data, which stays.
        if (gpsCount == 0 || gpsEnd > t.length || u16(at + 2) > 0x1F) continue;
        if (!isFree(at, gpsEnd)) continue;
        for (var e = at + 2; e < gpsEnd; e += 12) {
          final v = valueOf(e);
          if (v == null || v.inline) continue;
          if (!isFree(v.start, v.end)) continue;
          _spend(v.end - v.start);
          out.put(v.start, Uint8List(v.end - v.start));
        }
        out.put(at, Uint8List(gpsEnd - at));
      }

      // The table again, without the entry. The space it leaves at the end
      // takes the next table's address, which follows the last entry.
      final rewritten = Uint8List(end - table);
      var kept = 0;
      for (var entry = table + 2; entry < end; entry += 12) {
        if (u16(entry) == _gpsTag) continue;
        rewritten.setAll(2 + 12 * kept++, _view(t, entry, entry + 12));
      }
      final data = ByteData.sublistView(rewritten);
      if (kept == 0) {
        // A table can't be empty: four bytes of padding.
        kept = 1;
        data
          ..setUint16(2, _paddingTag, endian)
          ..setUint16(4, 7, endian)
          ..setUint32(6, 4, endian);
      }
      data.setUint16(0, kept, endian);
      if (kept < count && end + 4 <= t.length) {
        data.setUint32(2 + 12 * kept, u32(end), endian);
      }
      out.put(table, rewritten);
    }
    return out.result;
  }

  // ── XMP ────────────────────────────────────────────────────────────────

  /// Blanks every GPS property of an XMP packet, written as an attribute
  /// (`exif:GPSLatitude="…"`) or as an element. Spaces, so it stays XML.
  Uint8List? _xmp(Uint8List x) {
    if (!_mentionsLocation(x)) return null;
    final out = _Copy(x);
    // What was found before the text stopped making sense still goes.
    _try<void>(() => _blankXmp(x, out));
    return out.result;
  }

  static void _blankXmp(Uint8List x, _Copy out) {
    void blank(int start, int end) =>
        out.put(start, Uint8List(end - start)..fillRange(0, end - start, 0x20));

    // Where the location element being skipped began, its name, and how many
    // elements are open since.
    var element = -1;
    var elementName = '';
    var open = 0;
    var at = 0;
    while (true) {
      at = x.indexOf(0x3C, at); // <
      if (at < 0) break;
      final skipTo = _hasText(x, at, '<!--')
          ? '-->'
          : _hasText(x, at, '<![CDATA[')
          ? ']]>'
          : _hasText(x, at, '<?')
          ? '?>'
          : null;
      if (skipTo != null) {
        at = _after(x, at, skipTo);
        continue;
      }
      final start = at;
      final closing = _hasText(x, at, '</');
      at += closing ? 2 : 1;
      final name = at;
      at = _nameEnd(x, at);
      final nameEnd = at;
      final isLocation = element < 0 && !closing && _isLocation(x, name, at);

      // The tag's attributes, up to its `>`.
      var selfClosing = false;
      while (true) {
        at = _skipSpace(x, at);
        if (x[at] == 0x3E) break; // >
        if (x[at] == 0x2F) {
          selfClosing = true;
          at++;
          continue;
        }
        final attribute = at;
        at = _nameEnd(x, at);
        final attributeEnd = at;
        at = _skipSpace(x, at);
        if (at == attribute || x[at] != 0x3D) throw const _Unreadable(); // =
        at = _skipSpace(x, at + 1);
        if (x[at] != 0x22 && x[at] != 0x27) throw const _Unreadable();
        at = x.indexOf(x[at], at + 1) + 1;
        if (at == 0) throw const _Unreadable();
        if (element < 0 &&
            !isLocation &&
            _isLocation(x, attribute, attributeEnd)) {
          blank(attribute, at);
        }
      }
      at++;

      if (isLocation) {
        if (selfClosing) {
          blank(start, at);
        } else {
          element = start;
          elementName = String.fromCharCodes(x, name, nameEnd);
          open = 1;
        }
      } else if (element >= 0) {
        if (closing) open--;
        if (!closing && !selfClosing) open++;
        if (open == 0) {
          if (String.fromCharCodes(x, name, nameEnd) != elementName) {
            throw const _Unreadable();
          }
          blank(element, at);
          element = -1;
        }
      }
    }
    if (element >= 0) throw const _Unreadable();
  }

  /// A cheap look, so that most packets are never parsed.
  static bool _mentionsLocation(Uint8List x) {
    for (var i = 0; i + 4 < x.length; i++) {
      if (x[i] | 0x20 != 0x67) continue; // g
      final second = x[i + 1] | 0x20;
      final third = x[i + 2] | 0x20;
      if (second == 0x70 && third == 0x73) return true; // gps
      if (second == 0x65 && third == 0x6F && x[i + 3] == 0x3A) {
        return true; // geo:
      }
    }
    return false;
  }

  static bool _isLocation(Uint8List x, int start, int end) {
    final name = String.fromCharCodes(x, start, end).toLowerCase();
    final colon = name.indexOf(':');
    final prefix = colon < 0 ? '' : name.substring(0, colon);
    final local = name.substring(colon + 1);
    if (prefix == 'xmlns') return false;
    return local.startsWith('gps') ||
        (prefix == 'geo' && const {'lat', 'long', 'alt'}.contains(local));
  }

  static bool _isSpace(int c) => c == 0x20 || (c >= 0x09 && c <= 0x0D);

  static int _skipSpace(Uint8List x, int at) {
    while (at < x.length && _isSpace(x[at])) {
      at++;
    }
    return at < x.length ? at : throw const _Unreadable();
  }

  static int _nameEnd(Uint8List x, int at) {
    while (at < x.length) {
      final c = x[at];
      if (_isSpace(c) ||
          const {0x3D, 0x3E, 0x2F, 0x22, 0x27, 0x3C}.contains(c)) {
        break;
      }
      at++;
    }
    return at;
  }

  static int _after(Uint8List x, int at, String text) {
    final units = text.codeUnits;
    while (true) {
      at = x.indexOf(units.first, at);
      if (at < 0) throw const _Unreadable();
      if (_has(x, at, units)) return at + units.length;
      at++;
    }
  }
}
