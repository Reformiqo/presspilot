import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/theme/app_theme.dart';
import 'package:presspilot/features/onboarding/presentation/community_slide.dart';

Widget _host(PageController controller, {bool disableAnimations = false}) {
  return MaterialApp(
    theme: AppTheme.light(),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(disableAnimations: disableAnimations),
        child: Scaffold(
          body: CommunitySlideView(controller: controller, index: 0),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('renders the three give-back promises with the heart hero', (
    tester,
  ) async {
    final controller = PageController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_host(controller));
    // Let the staggered entrances and a full heartbeat cycle play out.
    // (Never pumpAndSettle here — the hero loops forever by design.)
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 1800));

    expect(
      find.text('Made with love for the Frappe community'),
      findsOneWidget,
    );
    expect(find.text('100% free — our way of giving back'), findsOneWidget);
    expect(
      find.text('Works with Frappe Cloud & self-hosted Press'),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Unmount to dispose the looping controllers deterministically.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('collapses to a static layout under Reduce Motion', (
    tester,
  ) async {
    final controller = PageController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(_host(controller, disableAnimations: true));
    // With every loop and entrance gated off this must settle immediately.
    await tester.pumpAndSettle();

    expect(
      find.text('Made with love for the Frappe community'),
      findsOneWidget,
    );
    expect(find.text('100% free — our way of giving back'), findsOneWidget);
    expect(
      find.text('Works with Frappe Cloud & self-hosted Press'),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
  });
}
