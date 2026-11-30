import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:admin/utils/pause_while_offstage.dart';

/// A [StreamBuilder] whose subscription is paused while its subtree is
/// offstage — a hidden navigation branch, a list covered by a full-page
/// record, an inactive detail tab.
///
/// "Offstage" is [TickerMode]: go_router mutes every branch but the visible
/// one, a `Navigator` mutes the routes under an opaque one, and the
/// master-detail list and the detail tabs mute what they hide. So a Drift
/// watch under this widget stops re-querying on every write while nobody can
/// see it, and on return runs once, only if something changed
/// ([pauseWhileOffstage]). The last snapshot stays on screen meanwhile — no
/// blank, no spinner.
///
/// Same parameters and snapshot semantics as [StreamBuilder]; swap one for
/// the other wherever the stream is a Drift watch that renders inside a list
/// row, a list's chrome or a dashboard panel. docs/offstage-watches.md.
class OnStageStreamBuilder<T> extends StatefulWidget {
  const OnStageStreamBuilder({
    super.key,
    required this.stream,
    required this.builder,
    this.initialData,
  });

  final Stream<T>? stream;
  final AsyncWidgetBuilder<T> builder;
  final T? initialData;

  @override
  State<OnStageStreamBuilder<T>> createState() =>
      _OnStageStreamBuilderState<T>();
}

class _OnStageStreamBuilderState<T> extends State<OnStageStreamBuilder<T>> {
  final ValueNotifier<bool> _onStage = ValueNotifier(true);
  ValueListenable<TickerModeData>? _tickerMode;
  Stream<T>? _source;
  Stream<T>? _gated;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindTickerMode();
  }

  /// A move to a new [TickerMode] ancestor (a `GlobalKey` reparent) calls
  /// this, not [didChangeDependencies] — the notifier is read without a
  /// dependency, so a branch flip doesn't rebuild every label in a list.
  @override
  void activate() {
    super.activate();
    _bindTickerMode();
  }

  void _bindTickerMode() {
    final next = TickerMode.getValuesNotifier(context);
    if (identical(next, _tickerMode)) return;
    _tickerMode?.removeListener(_onTickerMode);
    _tickerMode = next..addListener(_onTickerMode);
    _onTickerMode();
  }

  void _onTickerMode() {
    _onStage.value = _tickerMode?.value.enabled ?? true;
  }

  Stream<T>? _gatedFor(Stream<T>? source) {
    if (!identical(source, _source)) {
      _source = source;
      _gated = source == null ? null : pauseWhileOffstage(source, _onStage);
    }
    return _gated;
  }

  @override
  void dispose() {
    _tickerMode?.removeListener(_onTickerMode);
    _onStage.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<T>(
    stream: _gatedFor(widget.stream),
    initialData: widget.initialData,
    builder: widget.builder,
  );
}
