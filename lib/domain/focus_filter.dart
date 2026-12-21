import 'dart:convert';

import 'package:flutter/foundation.dart';

/// What the Focus filter names (docs/focus-filter.md): the company a Focus
/// such as Work picks on iPhone, iPad and Mac, as the native intent wrote it
/// to `focus.json` (`FocusFilterCore.swift`). [seq] names one activation; it
/// moves on only when the filter's company changes, so the app applies each
/// activation once.
@immutable
class FocusFilter {
  const FocusFilter({this.companyId = '', this.name = '', this.seq = 0});

  static const FocusFilter none = FocusFilter();

  /// Empty: no Focus filter is on.
  final String companyId;

  /// The company's name as the filter last wrote it, for Device Settings when
  /// the company is no longer in the session.
  final String name;
  final int seq;

  bool get isOn => companyId.isNotEmpty;

  /// The bridge's answer, `{supported, companyId, name, seq}`; [none] for
  /// anything unreadable.
  static FocusFilter fromChannel(Object? raw) {
    if (raw is! Map) return none;
    final id = raw['companyId'];
    final name = raw['name'];
    final seq = raw['seq'];
    return FocusFilter(
      companyId: id is String ? id : '',
      name: name is String ? name : '',
      seq: seq is int && seq > 0 ? seq : 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is FocusFilter &&
      other.companyId == companyId &&
      other.name == name &&
      other.seq == seq;

  @override
  int get hashCode => Object.hash(companyId, name, seq);

  @override
  String toString() => 'FocusFilter($companyId, seq $seq)';
}

/// What the app did with one activation, kept as the device preference
/// `DevicePrefKeys.focusFilterHandled`: applied (the switch done, or nothing
/// to do), paused (the user chose otherwise: Not now, Show all, Undo, or a
/// switch of their own), or offered (the banner showed it, so it is never
/// switched silently, even after a restart). Applied is written only after a
/// switch succeeds, so a restart under the same Focus never switches again,
/// and a crash mid-switch applies once more through the same guarded path.
@immutable
class FocusFilterHandled {
  const FocusFilterHandled({
    required this.seq,
    required this.companyId,
    required this.paused,
    this.offered = false,
  });

  final int seq;
  final String companyId;
  final bool paused;

  /// Offered in the banner and not yet answered: the switch still waits, and
  /// only the banner may make it.
  final bool offered;

  /// Applied or paused: nothing more to do for this activation.
  bool get settled => paused || !offered;

  /// Whether this record is about [filter]'s activation.
  bool covers(FocusFilter filter) =>
      filter.isOn && seq == filter.seq && companyId == filter.companyId;

  String encode() => jsonEncode({
    'seq': seq,
    'companyId': companyId,
    'paused': paused,
    if (offered) 'offered': true,
  });

  static FocusFilterHandled? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      final seq = json['seq'];
      final id = json['companyId'];
      if (seq is! int || id is! String || id.isEmpty) return null;
      return FocusFilterHandled(
        seq: seq,
        companyId: id,
        paused: json['paused'] == true,
        offered: json['offered'] == true,
      );
    } on FormatException {
      return null;
    }
  }
}

/// Why the Focus filter's switch waits for the user instead of happening on
/// its own, as the banner says it.
enum FocusFilterWait {
  /// The outgoing company has changes that haven't synced.
  unsynced,

  /// A form has unsaved changes, or the AI assistant is making a change.
  editing,

  /// Nothing would ask, but the Focus changed while the app was in front:
  /// the app never switches under the user's hands.
  ready,
}

/// What the app does with a Focus filter that wants a switch.
enum FocusFilterStep {
  /// Switch now, with a toast and Undo.
  switchSilently,

  /// Offer it in the banner, with this [FocusFilterWait].
  offer,
}

/// The rule (docs/focus-filter.md § A Focus filter switches company only
/// through switchCompanyGuarded): silently only when the change arrived while
/// the app was away and nothing would ask a question; else the banner, never
/// a dialog of its own.
({FocusFilterStep step, FocusFilterWait? wait}) focusFilterStep({
  required bool arrivedWhileAway,
  required bool unsynced,
  required bool editing,
}) {
  if (unsynced) {
    return (step: FocusFilterStep.offer, wait: FocusFilterWait.unsynced);
  }
  if (editing) {
    return (step: FocusFilterStep.offer, wait: FocusFilterWait.editing);
  }
  if (!arrivedWhileAway) {
    return (step: FocusFilterStep.offer, wait: FocusFilterWait.ready);
  }
  return (step: FocusFilterStep.switchSilently, wait: null);
}
