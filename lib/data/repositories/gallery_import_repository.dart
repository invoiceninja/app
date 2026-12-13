import 'dart:async';

import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_exception.dart';

/// Adding gallery items through the user's Invoice Ninja server
/// (invoiceninja/invoiceninja#13552): `POST /api/v1/gallery/import {id}`, an
/// item ID or a set ID. The server fetches the item from invoiceninja.org
/// itself, checks it and creates ordinary designs; it keeps nothing, so there
/// is no undo, level, "Use it for" or preview. The app never writes a gallery
/// item into a design on its own (docs/template-gallery.md).
abstract interface class GalleryImportRepository {
  /// Adds [id] (an item ID, or a set ID `s-…`). Never throws: every answer,
  /// and every failure, is a [GalleryImportOutcome].
  Future<GalleryImportOutcome> add(String id);
}

/// The route, for tests and the docs.
const String kGalleryImportPath = '/api/v1/gallery/import';

/// One entry of the import's `data`: an item added (with the design it
/// became) or skipped (with the server's reason).
class GalleryImportItemResult {
  const GalleryImportItemResult({
    required this.id,
    required this.added,
    this.kind = '',
    this.designId = '',
    this.name = '',
    this.code = '',
    this.message = '',
  });

  /// Null for an entry that isn't one: an answer we can't read.
  static GalleryImportItemResult? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final status = json['status'];
    if (id is! String || status is! String) return null;
    String s(String key) => json[key] is String ? json[key] as String : '';
    final added = status == 'added';
    if (added && s('design_id').isEmpty) return null;
    return GalleryImportItemResult(
      id: id,
      added: added,
      kind: s('kind'),
      designId: s('design_id'),
      name: s('name'),
      code: s('code'),
      message: s('message'),
    );
  }

  /// The gallery item's ID.
  final String id;
  final bool added;

  /// `design` or `template`, for an added one.
  final String kind;

  /// The new design's hashed id, for an added one.
  final String designId;

  /// The new design's name, for an added one — the server makes it unique,
  /// so a second copy of "Sidebar" is "Sidebar 2".
  final String name;

  /// Why it was skipped: `not_found`, `withdrawn`, `not_a_design`,
  /// `requires_newer_version`.
  final String code;

  /// The server's English sentence for [code].
  final String message;

  @override
  String toString() =>
      'GalleryImportItemResult($id, ${added ? 'added $designId' : code})';
}

/// Why Add falls back to the by-hand steps.
enum GalleryByHandReason {
  /// The server has no import route (an older Invoice Ninja).
  notSupported,

  /// The server couldn't get the item from invoiceninja.org, or what it got
  /// wasn't a design it could save (`gallery_unreachable`, 502). Nothing
  /// was saved.
  unreachable,

  /// Adding from the gallery is turned off on this server (`disabled`, 503).
  disabled,

  /// Any other refusal that leaves the by-hand steps open: a 502 / 503 from
  /// something in front of the server, a 401 / 403.
  unavailable,
}

/// Why nothing happened and asking again is safe.
enum GalleryNotSentReason {
  /// The request never left the device.
  offline,

  /// 429: too many adds in a minute.
  busy,

  /// The server refused the request itself (a 4xx with no gallery code).
  failed,
}

sealed class GalleryImportOutcome {
  const GalleryImportOutcome();
}

/// 200: at least one item was added. [results] lists the skipped ones, then
/// the added ones.
final class GalleryImportAdded extends GalleryImportOutcome {
  const GalleryImportAdded(this.results);

  final List<GalleryImportItemResult> results;

  List<GalleryImportItemResult> get added => [
    for (final r in results)
      if (r.added) r,
  ];

  List<GalleryImportItemResult> get skipped => [
    for (final r in results)
      if (!r.added) r,
  ];
}

/// Nothing was added, for a reason about the item: 404 `not_found`, 410
/// `withdrawn`, 422 `requires_newer_version` / `not_a_design`. [results] has
/// each item's reason when the server sent them (it does for an item it
/// found).
final class GalleryImportRefused extends GalleryImportOutcome {
  const GalleryImportRefused({
    required this.code,
    required this.message,
    this.results = const [],
  });

  final String code;
  final String message;
  final List<GalleryImportItemResult> results;
}

/// Nothing was added, and the by-hand steps still work.
final class GalleryImportByHand extends GalleryImportOutcome {
  const GalleryImportByHand(this.reason, {this.message = ''});

  final GalleryByHandReason reason;

  /// The server's own sentence, when it sent one.
  final String message;
}

/// The request may have reached the server and its answer was lost (a
/// timeout, a 500, an unreadable 200). The import is not repeat-safe — a
/// second one adds a second copy — so this is never retried on its own.
final class GalleryImportNoAnswer extends GalleryImportOutcome {
  const GalleryImportNoAnswer();
}

/// Nothing happened, and asking again is safe.
final class GalleryImportNotSent extends GalleryImportOutcome {
  const GalleryImportNotSent(this.reason);

  final GalleryNotSentReason reason;
}

/// One answer from the server: its status and its body as JSON (null when
/// empty or not JSON).
typedef GalleryImportResponse = ({int statusCode, Object? json});

/// Sends the import's body. Throws what `ApiClient.postJsonRaw` throws.
typedef GalleryImportPost =
    Future<GalleryImportResponse> Function(
      Map<String, Object?> body,
      Duration timeout,
    );

/// The user's server. Whether it can add from the gallery is learned from the
/// import itself: an older server answers 404 with no `code`.
class ServerGalleryImportRepository implements GalleryImportRepository {
  ServerGalleryImportRepository(ApiClient api)
    : _post = ((body, timeout) async {
        final r = await api.postJsonRaw(
          kGalleryImportPath,
          body: body,
          timeout: timeout,
        );
        return (statusCode: r.statusCode, json: r.json);
      });

  /// For tests: [post] stands in for `ApiClient.postJsonRaw`.
  ServerGalleryImportRepository.withPost(this._post);

  final GalleryImportPost _post;

  /// Whether this app adds through the server at all. A kill switch: false
  /// gives every server the by-hand steps without asking.
  static const bool talksToGalleryEndpoints = true;

  /// The server asks invoiceninja.org up to twice (a set, then its items),
  /// each with a 5 s connect and 10 s answer budget.
  static const Duration timeout = Duration(seconds: 45);

  bool _unsupported = false;

  /// True once this server answered as one without the route: every later
  /// Add goes straight to the by-hand steps.
  bool get knownUnsupported => !talksToGalleryEndpoints || _unsupported;

  @override
  Future<GalleryImportOutcome> add(String id) async {
    if (knownUnsupported) {
      return const GalleryImportByHand(GalleryByHandReason.notSupported);
    }
    final GalleryImportResponse response;
    try {
      response = await _post({'id': id}, timeout);
    } on PermissionDeniedException {
      // Not an admin, or a plan without the API feature.
      return const GalleryImportByHand(GalleryByHandReason.unavailable);
    } on RequestNotSentException {
      return const GalleryImportNotSent(GalleryNotSentReason.offline);
    } on NetworkException {
      // Sent, and no answer came back: it may have been added.
      return const GalleryImportNoAnswer();
    } on ClientTooOldException catch (e) {
      final status = e.statusCode ?? 0;
      return status >= 200 && status < 300
          ? const GalleryImportNoAnswer()
          : const GalleryImportNotSent(GalleryNotSentReason.failed);
    } on ServerException catch (e) {
      // `postJsonRaw` throws one for a redirect (an older server's web
      // client).
      if (e.statusCode >= 300 && e.statusCode < 400) {
        _unsupported = true;
        return const GalleryImportByHand(GalleryByHandReason.notSupported);
      }
      return const GalleryImportNotSent(GalleryNotSentReason.failed);
    } on ApiException {
      // Demo mode, a session that just ended: nothing was sent.
      return const GalleryImportNotSent(GalleryNotSentReason.failed);
    }
    return _read(response);
  }

  GalleryImportOutcome _read(GalleryImportResponse response) {
    final status = response.statusCode;
    final body = response.json;
    final map = body is Map ? body : null;
    final code = map?['code'] is String ? map!['code'] as String : '';
    final message = map?['message'] is String ? map!['message'] as String : '';
    List<GalleryImportItemResult>? results() {
      final data = map?['data'];
      if (data is! List) return null;
      final out = <GalleryImportItemResult>[];
      for (final entry in data) {
        final r = GalleryImportItemResult.fromJson(entry);
        if (r == null) return null;
        out.add(r);
      }
      return out;
    }

    if (status >= 200 && status < 300) {
      final read = results();
      // A 2xx we can't read was still a 2xx: something may have been added.
      if (read == null || !read.any((r) => r.added)) {
        return const GalleryImportNoAnswer();
      }
      return GalleryImportAdded(read);
    }
    if (status == 404 || status == 405) {
      if (status == 404 && code.isNotEmpty) {
        return GalleryImportRefused(
          code: code,
          message: message,
          results: results() ?? const [],
        );
      }
      // "Route does not exist": a server without the import.
      _unsupported = true;
      return const GalleryImportByHand(GalleryByHandReason.notSupported);
    }
    if ((status == 410 || status == 422) && code.isNotEmpty) {
      return GalleryImportRefused(
        code: code,
        message: message,
        results: results() ?? const [],
      );
    }
    if (status == 429) {
      return const GalleryImportNotSent(GalleryNotSentReason.busy);
    }
    if (status == 502 || status == 503) {
      final reason = switch (code) {
        'gallery_unreachable' => GalleryByHandReason.unreachable,
        'disabled' => GalleryByHandReason.disabled,
        _ => GalleryByHandReason.unavailable,
      };
      return GalleryImportByHand(reason, message: message);
    }
    if (status == 401 || status == 403) {
      return GalleryImportByHand(
        GalleryByHandReason.unavailable,
        message: message,
      );
    }
    if (status >= 400 && status < 500) {
      return const GalleryImportNotSent(GalleryNotSentReason.failed);
    }
    // A 500 or 504: the server may have saved before it failed.
    return const GalleryImportNoAnswer();
  }
}
