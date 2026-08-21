import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/theme/app_theme.dart';
import 'package:presspilot/features/settings/presentation/about_company_screen.dart';

void main() {
  Widget harness() => MaterialApp(
    theme: AppTheme.light(),
    home: const AboutCompanyScreen(),
  );

  testWidgets('renders company story, tagline and founder tiles', (
    tester,
  ) async {
    await tester.pumpWidget(harness());

    expect(find.text('The Tiny Apps Company'), findsOneWidget);
    expect(
      find.text('Small apps, made well. One thing. Done right.'),
      findsOneWidget,
    );
    expect(find.text('Who we are'), findsOneWidget);
    expect(find.textContaining('Pocket Precision'), findsOneWidget);

    expect(find.text('Mayank Kariya'), findsOneWidget);
    expect(find.text('Founder & Partner'), findsOneWidget);
    expect(find.text('Kushal Nahata'), findsOneWidget);
    expect(find.text('Co-founder & Partner'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('The Tiny Apps Company on LinkedIn'),
      120,
    );
    expect(find.text('The Tiny Apps Company on LinkedIn'), findsOneWidget);
  });
}
