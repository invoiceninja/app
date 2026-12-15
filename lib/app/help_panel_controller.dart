import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/data/models/help/help_answer.dart';
import 'package:admin/data/repositories/help_repository.dart';

/// Where the help panel shows.
enum HelpPresentation {
  /// At the window's end edge, beside or over the content, sharing the dock
  /// with the AI assistant.
  dock,

  /// In a sheet of its own: a phone's bottom sheet, or over a dialog.
  sheet,
}

/// The help panel's state: whether it is open, the topic it shows, its
/// search, and its Yes / No.
///
/// One panel at a time at the end edge: opening help closes the AI
/// assistant, and the assistant opening closes help (`assistant_host.dart`
/// shares the dock). Kept across the dock ⇄ sheet breakpoint, so the answer,
/// the search and the history survive a resize.
class HelpPanelController extends ChangeNotifier {
  HelpPanelController({
    required this.repository,
    required String Function() app,
    AssistantController? assistant,
  }) : _app = app,
       _assistant = assistant {
    assistant?.addListener(_onAssistant);
  }

  final HelpRepository repository;
  final String Function() _app;
  final AssistantController? _assistant;

  /// `desktop` or `mobile`.
  String get app => _app();

  bool _open = false;
  HelpPresentation _presentation = HelpPresentation.dock;

  /// Topics shown, oldest first; the last is on screen.
  final List<String> _topics = [];

  HelpLookup? _lookup;
  bool _loading = false;
  int _loadGen = 0;

  String _query = '';
  List<HelpSearchHit>? _hits;
  bool _searching = false;
  bool _searchFailed = false;
  int _searchGen = 0;

  /// Yes / No given, by feedback page.
  final Map<String, bool> _feedback = {};

  bool _bundleChecked = false;

  bool get isOpen => _open;
  HelpPresentation get presentation => _presentation;

  /// Open in the end-edge dock (not a sheet).
  bool get isDocked => _open && _presentation == HelpPresentation.dock;

  /// The topic on screen, or null when closed.
  String? get topic => _topics.isEmpty ? null : _topics.last;

  /// What the guide answered for [topic]; null while it loads.
  HelpLookup? get lookup => _lookup;
  bool get loading => _loading;

  /// The words in the search box.
  String get query => _query;

  /// The search's hits, or null when no search is showing.
  List<HelpSearchHit>? get hits => _hits;
  bool get searching => _searching;

  /// The last search could not reach the guide.
  bool get searchFailed => _searchFailed;

  /// The back arrow has somewhere to go: out of a search, or to the topic
  /// before.
  bool get canGoBack => _hits != null || _searching || _topics.length > 1;

  /// The Yes / No already given for [page], or null.
  bool? feedbackFor(String page) => _feedback[page];

  /// Opens the panel on [topic]. From a screen this starts the panel's
  /// history afresh; [presentation] says where it shows.
  void open(
    String topic, {
    HelpPresentation presentation = HelpPresentation.dock,
  }) {
    _topics
      ..clear()
      ..add(topic);
    _clearSearch();
    _presentation = presentation;
    if (!_open) {
      _open = true;
      // One panel at the end edge at a time.
      _assistant?.close();
    }
    notifyListeners();
    unawaited(_load());
    if (!_bundleChecked) {
      // The offline copy, on the panel's first open (then at most daily).
      _bundleChecked = true;
      unawaited(repository.refreshBundle(app));
    }
  }

  /// Shows [topic] in the open panel, with the one before it a back away.
  void show(String topic) {
    if (!_open) return open(topic);
    if (_topics.isNotEmpty && _topics.last == topic && _hits == null) return;
    _topics.add(topic);
    _clearSearch();
    notifyListeners();
    unawaited(_load());
  }

  /// Out of a search, else to the topic before.
  void back() {
    if (_hits != null || _searching) {
      _clearSearch();
      notifyListeners();
      return;
    }
    if (_topics.length < 2) return;
    _topics.removeLast();
    notifyListeners();
    unawaited(_load());
  }

  void close() {
    if (!_open) return;
    _open = false;
    _loadGen++;
    _searchGen++;
    notifyListeners();
  }

  /// Asks the guide again (after "can't reach the guide").
  Future<void> retry() => _load();

  Future<void> _load() async {
    final topic = this.topic;
    if (topic == null) return;
    final gen = ++_loadGen;
    _loading = true;
    _lookup = null;
    notifyListeners();
    final lookup = await repository.answer(app, topic);
    if (gen != _loadGen) return;
    _lookup = lookup;
    _loading = false;
    notifyListeners();
  }

  /// Searches the guide for [words]; empty words close the search.
  Future<void> search(String words) async {
    _query = words;
    final gen = ++_searchGen;
    if (words.trim().isEmpty) {
      _clearSearch(keepQuery: true);
      notifyListeners();
      return;
    }
    _searching = true;
    _searchFailed = false;
    notifyListeners();
    final hits = await repository.search(app, words);
    if (gen != _searchGen) return;
    _searching = false;
    _searchFailed = hits == null;
    _hits = hits ?? const [];
    notifyListeners();
  }

  void _clearSearch({bool keepQuery = false}) {
    _searchGen++;
    if (!keepQuery) _query = '';
    _hits = null;
    _searching = false;
    _searchFailed = false;
  }

  /// Records a Yes / No for the section on screen, once.
  Future<void> sendFeedback({required String page, required bool helpful}) {
    if (_feedback.containsKey(page)) return Future.value();
    _feedback[page] = helpful;
    notifyListeners();
    return repository.sendFeedback(app: app, page: page, helpful: helpful);
  }

  void _onAssistant() {
    if (_open &&
        _presentation == HelpPresentation.dock &&
        (_assistant?.isOpen ?? false)) {
      close();
    }
  }

  @override
  void dispose() {
    _assistant?.removeListener(_onAssistant);
    super.dispose();
  }
}
