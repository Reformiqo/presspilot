import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:presspilot/core/errors/failure.dart';
import 'package:presspilot/core/network/connectivity_provider.dart';
import 'package:presspilot/core/router/routes.dart';
import 'package:presspilot/core/theme/app_theme.dart';
import 'package:presspilot/features/sites/application/sites_providers.dart';
import 'package:presspilot/features/sites/presentation/site_detail_screen.dart';
import 'package:presspilot/features/sites/presentation/sites_list_screen.dart';
import 'package:presspilot/shared/widgets/confirm_action_sheet.dart';
import 'package:presspilot/shared/widgets/empty_state.dart';
import 'package:presspilot/shared/widgets/error_state.dart';
import 'package:presspilot/shared/widgets/skeleton_list.dart';
import 'package:presspilot/shared/widgets/status_pill.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart' show Override;

import 'fakes.dart';

Widget _harness({
  required List<Override> overrides,
  String initialLocation = Routes.sites,
}) {
  final router = GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: Routes.sites,
        builder: (context, state) => const SitesListScreen(),
        routes: [
          GoRoute(
            path: ':name',
            builder: (context, state) => SiteDetailScreen(
              siteName: Uri.decodeComponent(state.pathParameters['name'] ?? ''),
            ),
          ),
        ],
      ),
    ],
  );
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp.router(theme: AppTheme.light(), routerConfig: router),
  );
}

void main() {
  late FakeSitesRepository repository;

  List<Override> overrides({bool online = true}) => [
    sitesRepositoryProvider.overrideWithValue(repository),
    isOnlineProvider.overrideWith((ref) => Stream.value(online)),
  ];

  setUp(() {
    repository = FakeSitesRepository();
  });

  /// Unmounts the tree so autoDispose providers cancel their poll timers
  /// before the FakeAsync zone checks for pending timers.
  Future<void> teardownTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  group('Sites list states', () {
    testWidgets('shows skeletons on first load — never a bare spinner', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(overrides: overrides()));
      expect(find.byType(SkeletonList), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pumpAndSettle();
      await teardownTree(tester);
    });

    testWidgets('renders rows with status pill and plan', (tester) async {
      await tester.pumpWidget(_harness(overrides: overrides()));
      await tester.pumpAndSettle();
      expect(find.text('shop.frappe.cloud'), findsOneWidget);
      expect(find.byType(StatusPill), findsOneWidget);
      expect(find.textContaining('USD 25'), findsOneWidget);
      await teardownTree(tester);
    });

    testWidgets('empty state has icon + message', (tester) async {
      repository.sites = [];
      await tester.pumpWidget(_harness(overrides: overrides()));
      await tester.pumpAndSettle();
      expect(find.byType(EmptyState), findsOneWidget);
      expect(find.textContaining('No sites yet'), findsOneWidget);
      await teardownTree(tester);
    });

    testWidgets('error state shows failure and retry works', (tester) async {
      repository.listFailure = const ServerFailure();
      await tester.pumpWidget(_harness(overrides: overrides()));
      await tester.pumpAndSettle();
      expect(find.byType(ErrorState), findsOneWidget);

      repository.listFailure = null;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('shop.frappe.cloud'), findsOneWidget);
      await teardownTree(tester);
    });

    testWidgets('search filters client-side', (tester) async {
      repository.sites = [
        summary(name: 'alpha.frappe.cloud'),
        summary(name: 'beta.frappe.cloud'),
      ];
      await tester.pumpWidget(_harness(overrides: overrides()));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(SearchBar), 'alpha');
      await tester.pumpAndSettle();
      expect(find.text('alpha.frappe.cloud'), findsOneWidget);
      expect(find.text('beta.frappe.cloud'), findsNothing);
      await teardownTree(tester);
    });

    testWidgets('status filter chips work', (tester) async {
      repository.sites = [
        summary(name: 'up.frappe.cloud'),
        summary(name: 'down.frappe.cloud', status: 'Broken'),
      ];
      await tester.pumpWidget(_harness(overrides: overrides()));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, 'Broken'));
      await tester.pumpAndSettle();
      expect(find.text('down.frappe.cloud'), findsOneWidget);
      expect(find.text('up.frappe.cloud'), findsNothing);
      await teardownTree(tester);
    });

    testWidgets('offline shows banner and cached data', (tester) async {
      await tester.pumpWidget(_harness(overrides: overrides(online: false)));
      await tester.pumpAndSettle();
      expect(find.textContaining('Offline'), findsOneWidget);
      expect(find.text('shop.frappe.cloud'), findsOneWidget);
      await teardownTree(tester);
    });
  });

  group('Site detail + deactivate flow (SPEC §11 acceptance)', () {
    testWidgets(
      'deactivate: confirm sheet → in-flight → status pill from server truth',
      (tester) async {
        await tester.pumpWidget(
          _harness(
            overrides: overrides(),
            initialLocation: Routes.siteDetail('shop.frappe.cloud'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Active'), findsOneWidget);

        // Open actions and pick Deactivate.
        await tester.tap(find.text('Actions'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Deactivate'));
        await tester.pumpAndSettle();

        // Confirm sheet with consequences (SPEC §6.2.2).
        expect(find.byType(ConfirmActionSheet), findsOneWidget);
        expect(find.textContaining('stop serving traffic'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Deactivate'));
        await tester.pumpAndSettle();

        // Server truth reflected: repo flipped the site to Inactive.
        expect(repository.actions.single.$2.name, 'deactivate');
        expect(find.text('Inactive'), findsWidgets);
        await teardownTree(tester);
      },
    );

    testWidgets('actions disabled while offline', (tester) async {
      await tester.pumpWidget(
        _harness(
          overrides: overrides(online: false),
          initialLocation: Routes.siteDetail('shop.frappe.cloud'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Offline'), findsOneWidget);
      final fab = tester.widget<FloatingActionButton>(
        find.byType(FloatingActionButton),
      );
      expect(fab.onPressed, isNull);
      await teardownTree(tester);
    });

    testWidgets('action failure surfaces dismissible inline card', (
      tester,
    ) async {
      repository.actionFailure = const ValidationFailure(
        message: 'Site is in a broken state',
      );
      await tester.pumpWidget(
        _harness(
          overrides: overrides(),
          initialLocation: Routes.siteDetail('shop.frappe.cloud'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear cache'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Clear cache'));
      await tester.pumpAndSettle();

      expect(find.textContaining('broken state'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      expect(find.textContaining('broken state'), findsNothing);
      await teardownTree(tester);
    });
  });
}
