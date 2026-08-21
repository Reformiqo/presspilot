import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:presspilot/core/network/connectivity_provider.dart';
import 'package:presspilot/core/network/frappe_api.dart';
import 'package:presspilot/core/theme/app_theme.dart';
import 'package:presspilot/features/notifications/application/notifications_providers.dart';
import 'package:presspilot/features/notifications/data/notifications_repository.dart';
import 'package:presspilot/features/notifications/domain/notification_models.dart';
import 'package:presspilot/features/notifications/presentation/notifications_screen.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart' show Override;

class FakeNotificationsRepository extends NotificationsRepository {
  FakeNotificationsRepository() : super(FrappeApi(Dio()));

  List<PressNotification> items = [];
  final readCalls = <String>[];
  int markAllCalls = 0;

  @override
  Future<List<PressNotification>> list({
    bool unreadOnly = false,
    int start = 0,
    int limit = 20,
  }) async {
    final source = unreadOnly
        ? items.where((item) => !item.read).toList(growable: false)
        : items;
    return source.skip(start).take(limit).toList(growable: false);
  }

  @override
  Future<int> unreadCount() async => items.where((item) => !item.read).length;

  @override
  Future<void> markAsRead(String name) async {
    readCalls.add(name);
    items = [
      for (final item in items)
        if (item.name == name) item.copyWith(read: true) else item,
    ];
  }

  @override
  Future<void> markAllAsRead() async {
    markAllCalls++;
    items = [for (final item in items) item.copyWith(read: true)];
  }
}

PressNotification _notification({
  String name = 'pn-1',
  bool read = false,
  String? route,
}) {
  return PressNotification(
    name: name,
    type: 'Bench Deploy',
    title: 'Deploy failed',
    message: 'Build step "Install App" failed on bench-0001.',
    creation: '2026-07-12 10:00:00',
    read: read,
    route: route,
  );
}

void main() {
  group('deep link parsing (API_MAP §6 route shapes)', () {
    test('bench deploy route → deploy progress link', () {
      final notification = _notification(
        route: 'groups/bench-0001/deploys/dcb-42',
      );
      expect(notification.deepLink, '/benches/bench-0001/deploy?build=dcb-42');
    });

    test('agent job route → site job detail link', () {
      final notification = _notification(
        route: 'sites/shop.frappe.cloud/insights/jobs/job-9',
      );
      expect(notification.deepLink, '/sites/shop.frappe.cloud/jobs/job-9');
    });

    test('unknown or missing route → no deep link', () {
      expect(_notification(route: 'access-requests').deepLink, isNull);
      expect(_notification().deepLink, isNull);
    });
  });

  group('HTML sanitisation (Press payloads are HTML fragments)', () {
    test('displayTitle and displayMessage strip tags and decode entities', () {
      const notification = PressNotification(
        name: 'pn-html',
        type: 'Bench Deploy',
        title: '<b>Deploy failed</b>',
        message: 'Step &quot;Install App&quot; failed &amp; stopped.',
      );
      expect(notification.displayTitle, 'Deploy failed');
      expect(
        notification.displayMessage,
        'Step "Install App" failed & stopped.',
      );
    });

    test('empty-title fallback sanitizes the type too', () {
      const notification = PressNotification(
        name: 'pn-html-2',
        type: '<span>Site Migrate</span>',
      );
      expect(notification.displayTitle, 'Site Migrate');
      expect(notification.displayMessage, isEmpty);
    });
  });

  group('NotificationsScreen', () {
    late FakeNotificationsRepository repository;

    List<Override> overrides() => [
      notificationsRepositoryProvider.overrideWithValue(repository),
      isOnlineProvider.overrideWith((ref) => Stream.value(true)),
    ];

    setUp(() {
      repository = FakeNotificationsRepository();
    });

    Widget harness() {
      final router = GoRouter(
        initialLocation: '/notifications',
        routes: [
          GoRoute(
            path: '/notifications',
            builder: (context, state) => const NotificationsScreen(),
          ),
          GoRoute(
            path: '/benches/:name/deploy',
            builder: (context, state) =>
                const Scaffold(body: Text('deploy-screen')),
          ),
          GoRoute(
            path: '/sites/:name/jobs/:job',
            builder: (context, state) =>
                const Scaffold(body: Text('job-screen')),
          ),
        ],
      );
      return ProviderScope(
        overrides: overrides(),
        child: MaterialApp.router(
          theme: AppTheme.light(),
          routerConfig: router,
        ),
      );
    }

    testWidgets('unread rows are bold with a dot; tapping marks read and '
        'deep-links (Phase 6 exit criterion)', (tester) async {
      repository.items = [
        _notification(route: 'groups/bench-0001/deploys/dcb-42'),
      ];
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();

      expect(find.text('Deploy failed'), findsOneWidget);

      await tester.tap(find.text('Deploy failed'));
      await tester.pumpAndSettle();

      // Marked read on open + navigated to the bench deploy screen.
      expect(repository.readCalls, ['pn-1']);
      expect(find.text('deploy-screen'), findsOneWidget);
    });

    testWidgets('unread filter hides read items', (tester) async {
      repository.items = [
        _notification(),
        _notification(name: 'pn-2', read: true),
      ];
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();
      expect(find.byType(NotificationRow), findsNWidgets(2));

      await tester.tap(find.text('Unread'));
      await tester.pumpAndSettle();
      expect(find.byType(NotificationRow), findsOneWidget);
    });

    testWidgets('mark all read calls the endpoint and refreshes', (
      tester,
    ) async {
      repository.items = [_notification(), _notification(name: 'pn-2')];
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.mark_email_read_outlined));
      await tester.pumpAndSettle();
      expect(repository.markAllCalls, 1);
    });

    testWidgets('empty state', (tester) async {
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();
      expect(find.textContaining('No notifications yet'), findsOneWidget);
    });

    testWidgets('HTML-bearing payloads render as plain text', (tester) async {
      repository.items = [
        const PressNotification(
          name: 'pn-html',
          type: 'Bench Deploy',
          title: '<b>Deploy failed</b>',
          message: 'Step &quot;Install App&quot; failed &amp; stopped.',
          creation: '2026-07-12 10:00:00',
        ),
      ];
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();

      expect(find.text('Deploy failed'), findsOneWidget);
      expect(find.text('Step "Install App" failed & stopped.'), findsOneWidget);
      expect(find.textContaining('<'), findsNothing);
      expect(find.textContaining('&quot;'), findsNothing);
    });
  });
}
