import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/save_bytes.dart';
import 'package:admin/ui/core/utils/save_download.dart';
import 'package:admin/ui/core/widgets/empty_state.dart';
import 'package:admin/ui/core/widgets/error_view.dart';
import 'package:admin/ui/core/widgets/notify.dart'
    show Notify, formatNotifyError;
import 'package:admin/ui/features/billing_shared/billing_doc_file_name.dart';
import 'package:admin/ui/features/billing_shared/billing_doc_type.dart';
import 'package:admin/ui/features/billing_shared/pdf/pdf_render_cache.dart';
import 'package:admin/utils/file_names.dart';
import 'package:admin/utils/pdf_bytes_guard.dart';

/// Shared PDF preview pane for billing docs. Fetches bytes via the
/// caller-supplied [fetcher] (typically `services.invoices.api.downloadPdf`)
/// and renders via the `printing` package's [PdfPreview], under a toolbar of
/// its own (`_PdfToolbar`: the delivery-note choice, the stale notice, print,
/// share, download and full size — the package's bottom bar is off).
///
/// State machine:
///   * First load → a blank page the shape of the PDF, under an empty
///     toolbar, so nothing moves when it lands — or, when [renderCache]
///     holds a render of the document, that render at once, refreshed
///     quietly unless it is already current (docs/pdf-preview-refresh.md).
///   * A different document ([revision], the delivery-note toggle) → keep the
///     last-good PDF visible behind a translucent overlay so the user
///     doesn't see a blink; an error drops it for [ErrorView] with retry.
///   * Newer content of the same document ([contentRevision]) → a quiet
///     refresh: the last-good PDF stays usable under a thin progress bar,
///     and an error keeps it, marked stale, with a retry.
///
/// `entity` decides what extra controls render (only [BillingDocType.invoice]
/// gets the delivery-note toggle today).
/// `Printing.info`, swappable so a test can say what the platform offers —
/// the plugin has no channel under `flutter test`.
@visibleForTesting
Future<PrintingInfo> Function() billingDocPdfPrintingInfo = Printing.info;

/// The last good render of a [BillingDocPdfView], kept by the view's owner so
/// a remount of the view starts from it rather than from a spinner — the edit
/// screen's stay-in-editor Save remounts its form after every Save
/// (docs/after-saving.md). The view writes it on every good render and clears
/// it when it drops its PDF; it adopts it on mount and refreshes quietly over
/// it, as for a content change (docs/pdf-preview-refresh.md).
class BillingDocPdfMemo {
  Uint8List? bytes;
  bool deliveryNote = false;
}

class BillingDocPdfView extends StatefulWidget {
  const BillingDocPdfView({
    super.key,
    required this.entity,
    required this.entityNumber,
    required this.fetcher,
    this.initialDeliveryNote = false,
    this.deliveryNoteAvailable = true,
    this.revision,
    this.contentRevision,
    this.hasUnsyncedChanges = false,
    this.autoRefreshDebounce = const Duration(milliseconds: 600),
    this.onOpenFullSize,
    this.memo,
    this.renderCache,
    this.renderKey,
  });

  /// The session's recent renders, shared by every record screen and editor
  /// — see [PdfRenderCache]. Read and written only with a [renderKey].
  final PdfRenderCache? renderCache;

  /// Which document's live render this is, for [renderCache]. Null for a
  /// render that is not the live document's (a saved version), which is
  /// neither read from nor written to the cache.
  final PdfRenderKey? renderKey;

  /// Where the last good render outlives this view — see [BillingDocPdfMemo].
  /// Null keeps it only in this view's state.
  final BillingDocPdfMemo? memo;

  /// Adds a Maximize button to the toolbar, after print and share. The wide
  /// detail screen's pane passes it: there the PDF gets only part of the
  /// window, and the toolbar is where a user looks for a bigger one. Called
  /// with whether the view shows the delivery note, so the full-size screen
  /// opens on the same document.
  final ValueChanged<bool>? onOpenFullSize;

  /// Which document this is. A change by `==` re-fetches at once, behind the
  /// scrim, and an error drops the last-good PDF — showing it under the next
  /// document's title would be a lie. The history version seam passes the
  /// selected activity id.
  final Object? revision;

  /// The document's content. A change by `==` re-fetches after
  /// [autoRefreshDebounce] without blocking the pane, and an error keeps the
  /// last-good PDF, marked stale. Every caller showing a live document passes
  /// the freezed record (deep equality, so a re-emit of an unchanged row does
  /// not re-fetch) — the edit screens their draft, the record screens and
  /// `/pdf` routes the watched row, so a save lands in the preview without
  /// reopening the record. See docs/pdf-preview-refresh.md.
  final Object? contentRevision;

  /// The document carries a local edit the server has not seen yet. Only the
  /// delivery note reads it: that variant is the server's saved copy, so it
  /// cannot show the edit, and the view says so instead of passing it off as
  /// current.
  final bool hasUnsyncedChanges;

  /// Quiet period after a [contentRevision] change before the refetch fires.
  final Duration autoRefreshDebounce;

  /// Whether the first render requests the delivery-note variant (and the
  /// toggle starts in the on position). Only meaningful when
  /// [BillingDocType.supportsDeliveryNote] — i.e. invoices.
  final bool initialDeliveryNote;

  /// Whether the delivery-note toggle should be offered at all. The dedicated
  /// `/api/v1/invoices/{id}/delivery_note` route needs a real (saved) id, so
  /// the edit screen passes `false` while the invoice is still `tmp_<uuid>`.
  /// Detail / pdf-route call sites watch saved entities and leave the default.
  final bool deliveryNoteAvailable;

  /// Which billing-doc type this widget is rendering. Used for the file
  /// name on download + to gate the delivery-note toggle.
  final BillingDocType entity;

  /// Human-readable identifier (e.g. invoice `number`) used as the
  /// downloaded file name's stem.
  final String entityNumber;

  /// Fetches PDF bytes. Receives `(designId, deliveryNote)` — both
  /// optional. Caller maps to the right repo/api method. Throws on
  /// failure; the widget catches and renders [ErrorView].
  final Future<Uint8List> Function({
    String? designId,
    required bool deliveryNote,
  })
  fetcher;

  @override
  State<BillingDocPdfView> createState() => _BillingDocPdfViewState();
}

class _BillingDocPdfViewState extends State<BillingDocPdfView> {
  Uint8List? _bytes;

  /// Handed to [PdfPreview.build], and replaced only where [_bytes] is.
  /// `PdfPreview` re-rasters whenever this closure changes identity, and its
  /// raster skips — never retries — a request that lands while one is still
  /// running (upstream-workarounds.md #14). A closure rebuilt on every build
  /// re-rastered the old bytes on each scrim toggle, and new bytes arriving
  /// mid-raster were dropped: the same stale page this view exists to fix.
  LayoutCallback? _build;
  Object? _error;
  bool _loading = true;

  /// A quiet ([BillingDocPdfView.contentRevision]) refresh is in flight.
  bool _refreshing = false;

  /// The progress bar for [_refreshing], held back so a fast refresh draws
  /// nothing at all.
  bool _showProgress = false;

  /// The PDF on screen predates the document's latest content: the last
  /// quiet refresh failed, or a cached render of other content is up while
  /// its refresh runs.
  bool _stale = false;

  /// A cached render of this content is up, not yet confirmed by the quiet
  /// refresh behind it (older than the cache's window, or the other source).
  /// Print, Share and Download stay off as for [_stale], but there is no
  /// notice: the refresh bar already says a render is on its way, and the
  /// render most likely matches. A failed refresh turns it into [_stale].
  bool _unverified = false;
  late bool _deliveryNote = widget.memo?.bytes != null
      ? widget.memo!.deliveryNote
      : widget.initialDeliveryNote;
  String? _designId;
  int _generation = 0;
  Timer? _debounce;
  Timer? _progressDelay;

  /// What the platform's print / share can do; null until it answers (or
  /// when it cannot — a test, a platform with no plugin), which hides both.
  PrintingInfo? _printingInfo;

  @override
  void initState() {
    super.initState();
    final remembered = widget.memo?.bytes;
    if (remembered != null) {
      // The render a previous mount of this view left: on screen at once,
      // refreshed quietly behind it.
      _bytes = remembered;
      _build = (_) => remembered;
      _loading = false;
      _load(quiet: true);
    } else {
      switch (_cachedRender()) {
        case final hit?:
          // A render of this document from earlier in the session: on
          // screen at once, and fetched again only if it is not current.
          _adopt(hit);
          if (!_isCurrent(hit)) _load(quiet: true);
        case null:
          _load();
      }
    }
    billingDocPdfPrintingInfo()
        .then((info) {
          if (mounted) setState(() => _printingInfo = info);
        })
        .catchError((Object _) {});
  }

  Future<void> _print(Uint8List bytes, String fileName) async {
    try {
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: fileName);
    } catch (e) {
      if (!mounted) return;
      Notify.error(context, context.tr('error'), error: e);
    }
  }

  @override
  void didUpdateWidget(BillingDocPdfView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A different document wins over newer content in the same rebuild:
    // switching back to the live document changes both.
    if (widget.revision != oldWidget.revision) {
      _debounce?.cancel();
      _debounce = Timer(Duration.zero, () {
        if (mounted) _load();
      });
    } else if (widget.contentRevision != oldWidget.contentRevision) {
      _debounce?.cancel();
      _debounce = Timer(widget.autoRefreshDebounce, () {
        if (mounted) _load(quiet: true);
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _progressDelay?.cancel();
    super.dispose();
  }

  /// The cached render of the document and variant on screen, if any.
  ///
  /// Never an editor's draft render of other content on a record screen: a
  /// draft the user then discarded is not the record, even marked stale for a
  /// moment (docs/pdf-preview-refresh.md).
  PdfRenderHit? _cachedRender() {
    final key = widget.renderKey;
    if (key == null) return null;
    final hit = widget.renderCache?.lookup(key, deliveryNote: _deliveryNote);
    if (hit != null &&
        hit.source == PdfRenderSource.draft &&
        key.source == PdfRenderSource.record &&
        hit.revision != widget.contentRevision) {
      return null;
    }
    return hit;
  }

  /// Whether [hit] is exactly what a fetch would bring now.
  bool _isCurrent(PdfRenderHit hit) {
    final cache = widget.renderCache;
    final key = widget.renderKey;
    return cache != null &&
        key != null &&
        cache.isFresh(hit, key, widget.contentRevision);
  }

  /// Puts [hit] on screen as the last good render. No `setState`: callers
  /// call it from `initState` or inside their own.
  ///
  /// A hit that is not [_isCurrent] keeps Print, Share and Download off
  /// until the refresh behind it lands, since a render that may not match
  /// must never leave the app as this document. Only a hit known to be of
  /// other content (rendered from a different record) shows the stale
  /// notice; one of this content that is merely unconfirmed (too old, the
  /// other source) goes up [_unverified], quietly.
  void _adopt(PdfRenderHit hit) {
    final bytes = hit.bytes;
    _bytes = bytes;
    _build = (_) => bytes;
    _loading = false;
    _error = null;
    final current = _isCurrent(hit);
    _stale = !current && hit.revision != widget.contentRevision;
    _unverified = !current && !_stale;
  }

  Future<void> _load({bool quiet = false}) async {
    if (!quiet) {
      // A different document or variant whose render the session already
      // has — going back to the live document from a version, the delivery
      // note toggled again: that render, not the scrim, and a quiet refresh
      // only when it is not current.
      final hit = _cachedRender();
      if (hit != null) {
        _debounce?.cancel();
        _progressDelay?.cancel();
        ++_generation;
        setState(() {
          _adopt(hit);
          _refreshing = false;
          _showProgress = false;
        });
        if (_isCurrent(hit)) return;
        quiet = true;
      }
    }
    // A quiet refresh needs a PDF to keep on screen; from the spinner or the
    // error view it is an ordinary load. So is one that lands while a full
    // load (a version switch, the delivery-note toggle) is still pending: the
    // bytes on screen are then the *previous* document's, and keeping them
    // would put one document under another's title.
    final keep = quiet && _bytes != null && !_loading;
    _debounce?.cancel();
    _progressDelay?.cancel();
    setState(() {
      _loading = !keep;
      _refreshing = keep;
      _showProgress = false;
      _error = null;
      // A full load puts its own render up (the scrim keeps the actions off
      // meanwhile); a quiet one is what confirms the render on screen.
      if (!keep) _unverified = false;
    });
    if (keep) {
      _progressDelay = Timer(const Duration(milliseconds: 300), () {
        if (mounted && _refreshing) setState(() => _showProgress = true);
      });
    }
    final myGen = ++_generation;
    // What this fetch renders, as of now: a rebuild while it is on the wire
    // must not file the render under a newer record.
    final cacheKey = widget.renderKey;
    final revision = widget.contentRevision;
    final deliveryNote = _deliveryNote;
    try {
      final bytes = await widget.fetcher(
        designId: _designId,
        deliveryNote: deliveryNote,
      );
      if (!mounted || myGen != _generation) return;
      widget.memo
        ?..bytes = bytes
        ..deliveryNote = deliveryNote;
      if (cacheKey != null && isRenderablePdf(bytes)) {
        widget.renderCache?.put(
          cacheKey,
          deliveryNote: deliveryNote,
          revision: revision,
          bytes: bytes,
        );
      }
      setState(() {
        _bytes = bytes;
        _build = (_) => bytes;
        _loading = false;
        _refreshing = false;
        _showProgress = false;
        _stale = false;
        _unverified = false;
      });
    } catch (e) {
      if (!mounted || myGen != _generation) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        _showProgress = false;
        _unverified = false;
        if (keep) {
          // Newer content of the same document failed to render — offline,
          // most often, since `live_preview` is a POST. The PDF on screen is
          // still this document, so it stays, marked stale; the outbox's
          // echo changes the row again and refreshes it without a tap.
          _stale = true;
          return;
        }
        _error = e;
        // Drop the last-good bytes. The "keep the previous page visible"
        // behaviour above is for the *loading* window only — holding them
        // through an error renders a stale document under whatever the
        // caller's chrome now claims is on screen, with no error shown at
        // all (the error branch in `build` is gated on `_bytes == null`).
        // Version history makes that a designed-for condition rather than a
        // corner: a `Backup` row with no stored file 404s with "No backup
        // exists for this activity" yet still appears in the version picker,
        // so picking it would otherwise leave the *live* document on screen
        // under that version's title.
        _bytes = null;
        _build = null;
        _stale = false;
        widget.memo?.bytes = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    final build = _build;
    final err = _error;
    if (bytes == null && _loading && err == null) {
      return const BillingDocPdfPlaceholder();
    }
    if (bytes == null && err != null) {
      // Localized framing + exception-type-stripped detail — a raw
      // toString() filled the content pane with Dart class names and OS
      // socket errors on the day-one "open invoice offline" flow.
      return ErrorView(
        message: context.tr('failed_to_load_with_error', {
          'error': formatNotifyError(err),
        }),
        onRetry: _load,
      );
    }
    if (bytes == null || build == null) {
      return EmptyState(
        icon: Icons.picture_as_pdf_outlined,
        title: context.tr('view_pdf'),
      );
    }
    if (!isRenderablePdf(bytes)) {
      // Empty / non-PDF response — don't feed printing's rasterizer a
      // zero-page document (RangeError).
      return EmptyState(
        icon: Icons.picture_as_pdf_outlined,
        title: context.tr('view_pdf'),
      );
    }
    final showToggle =
        widget.entity.supportsDeliveryNote && widget.deliveryNoteAvailable;
    // The delivery note is the server's saved copy, so an unsynced edit is
    // missing from it however often it is re-fetched.
    final unsyncedNote =
        showToggle && _deliveryNote && widget.hasUnsyncedChanges;
    final stale = _stale || unsyncedNote;
    final typeLabel = context.tr(widget.entity.singularLabelKey);
    final previewName = billingDocFileBase(typeLabel, 'preview');
    final baseName = widget.entityNumber.isEmpty
        ? previewName
        : billingDocFileBase(typeLabel, widget.entityNumber);
    // A downloaded delivery note must not take the document's own name; the
    // server's shape for it is `Delivery_Note_Invoice_0042`.
    final rawName = showToggle && _deliveryNote
        ? billingDocFileBase(context.tr('delivery_note'), baseName)
        : baseName;
    // The server's own name when the response carried one — the stored render
    // and the delivery note do; a `live_preview` and a saved version do not
    // (a version keeps its date-and-time suffix, so two cannot collide). Not
    // for a document with no number: the server names that one
    // `Invoice_<random>`, a new name on every fetch.
    final fileName =
        (widget.entityNumber.isEmpty
            ? null
            : serverFileNameOf(bytes, extension: 'pdf')) ??
        '${sanitizeFileName(rawName, fallback: previewName)}.pdf';
    final scrim = Theme.of(context).colorScheme.scrim.withValues(alpha: 0.4);
    // Nothing goes out while the render is stale or unconfirmed — printing or
    // sharing it could send a document that no longer matches the record — or
    // while a different document is loading behind the scrim.
    final ready = !stale && !_unverified && !_loading;
    final info = _printingInfo;
    final toolbar = _PdfToolbar(
      deliveryNote: showToggle ? _deliveryNote : null,
      onDeliveryNoteChanged: (v) {
        setState(() => _deliveryNote = v);
        _load();
      },
      stale: stale,
      // Only a failed fetch is worth retrying; the delivery note of a
      // document with an unsynced edit can't show the edit at all.
      // Not while a refresh is already on its way (a cached render waiting
      // for its own).
      onRetry: _stale && !_refreshing ? () => _load(quiet: true) : null,
      // Disabled, not hidden, while not [ready]: a button that came and went
      // could change the bar's height, and so the preview's.
      ready: ready,
      onPrint: (info?.canPrint ?? false) ? () => _print(bytes, fileName) : null,
      // On Windows / Linux the platform share only opens a temp copy;
      // Download replaces it there (docs/file-downloads.md).
      onShare: !pdfShareOpensTempCopy() && (info?.canShare ?? false)
          ? () => sharePdfBytes(bytes, fileName: fileName)
          : null,
      onDownload: Env.isDesktop
          ? () => downloadPdf(context, fileName: fileName)(bytes)
          : null,
      onOpenFullSize: switch (widget.onOpenFullSize) {
        final open? => () => open(_deliveryNote),
        null => null,
      },
    );
    final preview = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // On top and always present once a PDF is: a bar that came and went
        // would resize the preview and re-raster every page, so the stale
        // notice lives inside it rather than in a slot of its own.
        toolbar,
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: PdfPreview(
                  build: build,
                  // The package's own bar (at the bottom, with zoom-less
                  // print / share) is replaced by [_PdfToolbar] above. Share
                  // stays gated anyway — the lint reads every PdfPreview.
                  useActions: false,
                  allowPrinting: false,
                  allowSharing:
                      !stale && !_unverified && !pdfShareOpensTempCopy(),
                  canChangePageFormat: false,
                  canChangeOrientation: false,
                  canDebug: false,
                  maxPageWidth: 800,
                  pdfFileName: fileName,
                ),
              ),
              if (_showProgress)
                const PositionedDirectional(
                  top: 0,
                  start: 0,
                  end: 0,
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              if (_loading)
                Positioned.fill(
                  child: ColoredBox(
                    color: scrim,
                    child: const Center(child: CircularProgressIndicator()),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    // Disable text selection over the PDF: an ancestor SelectionArea (entity
    // detail bodies) would otherwise capture the PdfPreview's drag-to-pan /
    // scroll gestures. No-op where there's no SelectionArea (edit layouts).
    return SelectionContainer.disabled(child: preview);
  }
}

/// What the pane shows before its first render: the toolbar's band, empty,
/// over the page the render will land on — so it lands in place, with
/// nothing moving and no colour changing, instead of replacing a spinner.
///
/// The backdrop and the page are `PdfPreview`'s own (`printing`'s
/// `preview/custom.dart` and `preview/page.dart`: a grey gradient, a white
/// page with a soft shadow, 8 px margins plus the scrollbar's track), so the
/// swap to the real preview changes only what is printed on the page. On the
/// page, faint blocks where a billing document's header, addresses, lines and
/// totals go: it reads as a document on its way, not an empty invoice. Paper
/// is light in either theme, so the blocks take the light palette. Static —
/// nothing to stop under reduced motion; a thin bar along the top, over the
/// page area as the refresh bar is, says it is on its way.
class BillingDocPdfPlaceholder extends StatelessWidget {
  const BillingDocPdfPlaceholder({super.key});

  /// A4: 210 × 297 mm.
  static const double pageAspectRatio = 210 / 297;

  /// `PdfPreview`'s default backdrop, which this pane does not override.
  static final Decoration backdrop = BoxDecoration(
    gradient: LinearGradient(
      colors: <Color>[Colors.grey.shade400, Colors.grey.shade200],
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
    ),
  );

  /// `PdfPreview`'s default page.
  static const Decoration page = BoxDecoration(
    color: Colors.white,
    boxShadow: <BoxShadow>[BoxShadow(offset: Offset(0, 3), blurRadius: 5)],
  );

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    // The page margin `PdfPreview` lays out (`preview/page.dart`).
    final track =
        Theme.of(
          context,
        ).scrollbarTheme.thickness?.resolve({WidgetState.hovered}) ??
        12;
    return Semantics(
      label: context.tr('loading'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: t.surface,
              border: Border(bottom: BorderSide(color: t.border)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: SizedBox(
                // The toolbar's own floor (`_PdfToolbar`).
                height: Env.isTouchPrimary ? kMinInteractiveDimension : 40,
              ),
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: backdrop,
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topCenter,
                        maxHeight: double.infinity,
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 800),
                            child: Padding(
                              padding: EdgeInsetsDirectional.fromSTEB(
                                8 + track,
                                8,
                                8 + track,
                                12,
                              ),
                              child: AspectRatio(
                                aspectRatio: pageAspectRatio,
                                child: DecoratedBox(
                                  key: const ValueKey('pdf_page_placeholder'),
                                  decoration: page,
                                  child: const _PageSkeleton(),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const PositionedDirectional(
                  top: 0,
                  start: 0,
                  end: 0,
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The blocks on [BillingDocPdfPlaceholder]'s page, laid out in fractions of
/// the page so they keep their places at any pane width.
class _PageSkeleton extends StatelessWidget {
  const _PageSkeleton();

  @override
  Widget build(BuildContext context) {
    // Paper is light in either theme.
    const ink = InTheme.light;
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        final h = c.maxHeight;
        Widget block(double width, double height) => Container(
          width: w * width,
          height: h * height,
          decoration: BoxDecoration(
            color: ink.surfaceAlt,
            borderRadius: BorderRadius.circular(2),
          ),
        );
        final gap = SizedBox(height: h * 0.012);
        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: w * 0.08,
            vertical: h * 0.06,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Logo and the company's details; the document's number.
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  block(0.22, 0.06),
                  const Spacer(),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      block(0.26, 0.02),
                      gap,
                      block(0.18, 0.012),
                      gap,
                      block(0.2, 0.012),
                    ],
                  ),
                ],
              ),
              SizedBox(height: h * 0.06),
              // The client's address.
              block(0.3, 0.014),
              gap,
              block(0.24, 0.012),
              gap,
              block(0.2, 0.012),
              SizedBox(height: h * 0.06),
              // The lines' header and a few lines.
              block(0.84, 0.022),
              for (var i = 0; i < 5; i++) ...[
                SizedBox(height: h * 0.018),
                Row(
                  children: [
                    block(i.isEven ? 0.4 : 0.32, 0.012),
                    const Spacer(),
                    block(0.12, 0.012),
                  ],
                ),
              ],
              SizedBox(height: h * 0.05),
              // The totals.
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [block(0.26, 0.012), gap, block(0.3, 0.018)],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The bar above the PDF: which document (the invoice or its delivery note),
/// whether the render is current, and what can be done with it. No zoom —
/// the preview pinches and scrolls on its own.
class _PdfToolbar extends StatelessWidget {
  const _PdfToolbar({
    required this.deliveryNote,
    required this.onDeliveryNoteChanged,
    required this.stale,
    required this.onRetry,
    required this.ready,
    required this.onPrint,
    required this.onShare,
    required this.onDownload,
    required this.onOpenFullSize,
  });

  /// Null hides the Invoice / Delivery Note choice: not an invoice, not yet
  /// saved, or a past version (a frozen render has no variant).
  final bool? deliveryNote;
  final ValueChanged<bool> onDeliveryNoteChanged;
  final bool stale;
  final VoidCallback? onRetry;

  /// False disables print, share and download: the render is stale, or
  /// another document is loading behind the scrim.
  final bool ready;

  /// Each null hides its button — the platform cannot, or the caller asked
  /// for nothing.
  final VoidCallback? onPrint;
  final VoidCallback? onShare;
  final VoidCallback? onDownload;
  final VoidCallback? onOpenFullSize;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final note = deliveryNote;
    Widget action(
      IconData icon,
      String tooltipKey,
      VoidCallback onPressed, {
      bool gated = true,
    }) => IconButton(
      icon: Icon(icon, size: 20),
      tooltip: context.tr(tooltipKey),
      onPressed: gated && !ready ? null : onPressed,
    );
    final print = onPrint;
    final share = onShare;
    final download = onDownload;
    final openFullSize = onOpenFullSize;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(bottom: BorderSide(color: t.border)),
      ),
      child: Padding(
        padding: EdgeInsetsDirectional.only(
          start: InSpacing.md(context),
          end: 4,
          top: 4,
          bottom: 4,
        ),
        child: ConstrainedBox(
          // The tallest thing that can come and go here is the stale
          // notice's Retry, whose padded tap target is 48 on touch.
          constraints: BoxConstraints(
            minHeight: Env.isTouchPrimary ? kMinInteractiveDimension : 40,
          ),
          child: Row(
            children: [
              if (note != null) ...[
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(
                      value: false,
                      label: Text(context.tr('invoice')),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text(context.tr('delivery_note')),
                    ),
                  ],
                  selected: {note},
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                  ),
                  onSelectionChanged: (v) => onDeliveryNoteChanged(v.first),
                ),
                SizedBox(width: InSpacing.md(context)),
              ],
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: stale
                      ? _StaleNotice(onRetry: onRetry)
                      : const SizedBox.shrink(),
                ),
              ),
              if (print != null)
                action(Icons.print_outlined, 'print_pdf', print),
              if (share != null)
                action(Icons.ios_share_outlined, 'share_pdf', share),
              if (download != null)
                action(Icons.download_outlined, 'download_pdf', download),
              if (openFullSize != null)
                action(
                  Icons.open_in_full,
                  'maximize',
                  openFullSize,
                  gated: false,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Says the PDF on screen predates the document's latest content, so it is
/// never passed off as current. One line inside the toolbar — never a slot of
/// its own, which would resize the preview — with the full sentence in its
/// tooltip when the bar is too narrow to show it.
class _StaleNotice extends StatelessWidget {
  const _StaleNotice({required this.onRetry});

  /// Null when retrying cannot help (the delivery note of a document with an
  /// unsynced edit).
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final retry = onRetry;
    final message = context.tr('pdf_preview_out_of_date');
    // Below ~200 px (a phone, beside the delivery-note choice) the sentence
    // could show only its first letter; the icon then carries it, in its
    // tooltip and to a screen reader, rather than a lone "T…".
    return LayoutBuilder(
      builder: (context, constraints) {
        final roomy = constraints.maxWidth >= 200;
        return Tooltip(
          message: message,
          excludeFromSemantics: roomy,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: t.warningSoft,
              borderRadius: BorderRadius.circular(InRadii.r2),
            ),
            child: Padding(
              padding: EdgeInsetsDirectional.only(
                start: InSpacing.sm,
                end: retry == null ? InSpacing.sm : 0,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Icon(
                      Icons.sync_problem_outlined,
                      size: 16,
                      color: t.warning,
                    ),
                  ),
                  if (roomy) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        message,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: t.ink),
                      ),
                    ),
                  ],
                  if (retry != null)
                    TextButton(
                      onPressed: retry,
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      child: Text(context.tr('retry')),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
