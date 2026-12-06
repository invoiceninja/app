/// What `get_settings` can be asked about. The model names one by its [id]
/// (the server's enum); which settings that is, is the app's own list
/// (`kAssistantSettings`).
enum AssistantSettingsTopic {
  /// When an invoice falls due, and how long a quote stands.
  paymentTerms('payment_terms'),
  invoices('invoices'),
  quotes('quotes'),
  numbering('numbering'),
  reminders('reminders'),
  onlinePayments('online_payments'),
  taxes('taxes'),
  localization('localization'),
  clientPortal('client_portal'),
  emails('emails');

  const AssistantSettingsTopic(this.id);

  final String id;

  static AssistantSettingsTopic? byId(Object? id) {
    for (final t in values) {
      if (t.id == id) return t;
    }
    return null;
  }
}
