import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/plan_gate.dart';

/// The main screens `open_screen` offers a link to. The model names one by its
/// [id] (the server's enum); the route is the app's.
enum AssistantScreen {
  dashboard('/dashboard'),
  clients('/clients', entity: EntityType.client),
  products('/products', entity: EntityType.product),
  invoices('/invoices', entity: EntityType.invoice),
  recurringInvoices('/recurring_invoices', entity: EntityType.recurringInvoice),
  payments('/payments', entity: EntityType.payment),
  quotes('/quotes', entity: EntityType.quote),
  credits('/credits', entity: EntityType.credit),
  projects('/projects', entity: EntityType.project),
  tasks('/tasks', entity: EntityType.task),
  vendors('/vendors', entity: EntityType.vendor),
  purchaseOrders('/purchase_orders', entity: EntityType.purchaseOrder),
  expenses('/expenses', entity: EntityType.expense),
  recurringExpenses('/recurring_expenses', entity: EntityType.recurringExpense),
  transactions('/transactions', entity: EntityType.transaction),
  documents('/documents', entity: EntityType.document),
  reports(
    '/reports',
    permission: 'view_reports',
    feature: GatedFeature.reports,
  ),
  activity('/activity'),

  /// Changes made on this device that the server doesn't have yet.
  outbox('/sync/outbox'),
  settings('/settings');

  const AssistantScreen(
    this.route, {
    this.entity,
    this.permission,
    this.feature,
  });

  final String route;

  /// The records it lists, whose module and permissions open it.
  final EntityType? entity;

  /// A permission of its own.
  final String? permission;

  /// What the user's plan must include for it to show anything.
  final GatedFeature? feature;

  /// What the model calls it, which is also the key of what the app calls it.
  String get id => route.substring(route.lastIndexOf('/') + 1);

  static AssistantScreen? byId(Object? id) {
    for (final s in values) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// Why [company]'s user has no way to it, as the sidebar decides; null when
  /// they do.
  AssistantScreenBlock? blockFor(AuthCompany? company) {
    if (company == null) return null;
    if (entity case final type?) {
      if (!company.moduleEnabled(type)) return AssistantScreenBlock.moduleOff;
      if (!company.mayBrowse(type)) return AssistantScreenBlock.noPermission;
    }
    if (permission case final token? when !company.can(token)) {
      return AssistantScreenBlock.noPermission;
    }
    return null;
  }
}

enum AssistantScreenBlock {
  /// The company doesn't use that part of the app.
  moduleOff,

  /// The user may not see it.
  noPermission,
}
