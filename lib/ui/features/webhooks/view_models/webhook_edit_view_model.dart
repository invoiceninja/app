import 'package:admin/data/models/domain/webhook.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/data/repositories/webhook_repository.dart';
import 'package:admin/ui/core/edit/generic_edit_view_model.dart';

/// Drives the webhook edit/create screen.
class WebhookEditViewModel extends GenericEditViewModel<Webhook> {
  WebhookEditViewModel({
    required this.repo,
    required this.companyId,
    Webhook? existing,
    super.sync,
    super.connectivity,
  }) : super(
         initialDraft: existing ?? _emptyWebhook(),
         original: existing,
         companyId: companyId,
       );

  final WebhookRepository repo;
  final String companyId;

  @override
  bool draftIsNonEmpty() =>
      draft.targetUrl.isNotEmpty || draft.eventId.isNotEmpty;

  @override
  Future<SaveResult<Webhook>> performSave() async {
    if (savesAsCreate) {
      final result = await repo.create(
        companyId: companyId,
        draft: draft,
        existingTempId: recoveryTempId,
      );
      rememberCreateTempId(result.entity.id);
      return result;
    }
    return repo.save(companyId: companyId, webhook: draft);
  }

  // ── Several events at once (invoiceninja/invoiceninja#12030) ────────

  /// Further events a new webhook is for. The server's webhook has one event,
  /// so each of these is saved as a webhook of its own.
  List<String> get moreEventIds => List.unmodifiable(_moreEventIds);
  final List<String> _moreEventIds = [];
  bool _moreCreated = false;

  void addEvent(String id) {
    if (id.isEmpty || id == draft.eventId || _moreEventIds.contains(id)) return;
    _moreEventIds.add(id);
    notifyListeners();
  }

  void removeEvent(String id) {
    if (_moreEventIds.remove(id)) notifyListeners();
  }

  /// The webhook itself first: the others follow once it is in (or queued,
  /// offline), so an address the server turns down is turned down once.
  @override
  Future<Webhook?> save({bool background = false}) async {
    final more = isCreate && !_moreCreated
        ? [
            for (final id in _moreEventIds)
              if (id != draft.eventId) draft.copyWith(eventId: id),
          ]
        : const <Webhook>[];
    final saved = await super.save(background: background);
    if (saved != null && more.isNotEmpty && !_moreCreated) {
      _moreCreated = true;
      for (final webhook in more) {
        await repo.create(companyId: companyId, draft: webhook);
      }
    }
    return saved;
  }

  void setTargetUrl(String v) => updateDraft(draft.copyWith(targetUrl: v));
  void setEventId(String v) => updateDraft(draft.copyWith(eventId: v));
  void setRestMethod(String v) => updateDraft(draft.copyWith(restMethod: v));

  void addHeader(String key, String value) {
    if (key.trim().isEmpty) return;
    updateDraft(draft.copyWith(headers: {...draft.headers, key: value}));
  }

  void removeHeader(String key) {
    final next = Map<String, String>.from(draft.headers)..remove(key);
    updateDraft(draft.copyWith(headers: next));
  }
}

Webhook _emptyWebhook() => Webhook(
  id: '',
  eventId: '',
  targetUrl: '',
  format: kWebhookDefaultFormat,
  restMethod: kWebhookDefaultRestMethod,
  isDeleted: false,
  updatedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  archivedAt: null,
);
