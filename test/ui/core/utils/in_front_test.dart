import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/ui/core/utils/in_front.dart';

void main() {
  testWidgets('a page in an inner navigator is not in front under a dialog of '
      'the outer one, nor in a tab at the back', (tester) async {
    final outer = GlobalKey<NavigatorState>();
    late BuildContext page;
    final front = ValueNotifier(true);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: outer,
        home: ValueListenableBuilder(
          valueListenable: front,
          builder: (_, on, _) => TickerMode(
            enabled: on,
            child: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (context) {
                  page = context;
                  return const SizedBox();
                },
              ),
            ),
          ),
        ),
      ),
    );
    expect(isInFront(page), isTrue);

    showDialog<void>(
      context: outer.currentContext!,
      builder: (_) => const SizedBox(),
    ).ignore();
    await tester.pumpAndSettle();
    expect(ModalRoute.of(page)!.isCurrent, isTrue);
    expect(isInFront(page), isFalse);
    outer.currentState!.pop();
    await tester.pumpAndSettle();
    expect(isInFront(page), isTrue);

    front.value = false;
    await tester.pump();
    expect(isInFront(page), isFalse);
  });
}
