import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/entity_links.dart' show kExpenseReviewRoute;
import 'package:admin/app/review_inbox_controller.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/list/entity_list_constants.dart';
import 'package:admin/ui/features/expenses/review/review_inbox_screen.dart'
    show ReviewInboxVisit;

/// The Expenses list header's Review button (docs/expense-review-inbox.md
/// § The inbox screen and its controller): shown only while the review
/// inbox has cards, so it never leads to an empty screen, and opens
/// `/expenses/review`. "Review 3" on a wide header; an icon with the count
/// on a narrow one.
class ReviewInboxButton extends StatelessWidget {
  const ReviewInboxButton({super.key, required this.wide});

  final bool wide;

  static const buttonKey = ValueKey('review_inbox_button');

  @override
  Widget build(BuildContext context) {
    final controller = context.read<ReviewInboxController?>();
    if (controller == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final count = controller.enabled ? controller.totalCount : 0;
        if (count <= 0) return const SizedBox.shrink();
        void open() =>
            context.go(kExpenseReviewRoute, extra: ReviewInboxVisit());
        final label = context.tr('review_button', {'count': '$count'});
        if (wide) {
          return OutlinedButton.icon(
            key: buttonKey,
            onPressed: open,
            style: OutlinedButton.styleFrom(
              minimumSize: Size(64, actionButtonSize()),
            ),
            icon: const Icon(Icons.fact_check_outlined, size: 18),
            label: Text(label),
          );
        }
        return IconButton(
          key: buttonKey,
          tooltip: context.tr('review_expenses_title'),
          onPressed: open,
          icon: Badge(
            label: Text('$count'),
            child: const Icon(Icons.fact_check_outlined),
          ),
        );
      },
    );
  }
}
