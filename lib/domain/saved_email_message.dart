import 'package:flutter/foundation.dart';

/// A subject and body kept under a name, to send again
/// (invoiceninja/invoiceninja#1938). The server has three custom email
/// templates for the whole company; these are the user's own, any number.
@immutable
class SavedEmailMessage {
  const SavedEmailMessage({
    required this.id,
    required this.name,
    required this.subject,
    required this.body,
  });

  final String id;
  final String name;

  /// With its `$variables`. Empty to send the template's own.
  final String subject;

  /// HTML, as the editor emits it, with its `$variables`. Empty to send the
  /// template's own.
  final String body;
}
