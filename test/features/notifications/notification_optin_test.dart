import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/analytics/analytics_service.dart';
import 'package:presspilot/core/di/providers.dart';
import 'package:presspilot/core/notifications/notification_enrollment.dart';
import 'package:presspilot/core/notifications/push_events.dart';
import 'package:presspilot/core/settings/app_settings.dart';
import 'package:presspilot/core/storage/connection_profile.dart';
import 'package:presspilot/core/theme/app_theme.dart';
import 'package:presspilot/features/notifications/application/notification_optin_controller.dart';
import 'package:presspilot/features/notifications/presentation/notification_optin_sheet.dart';
import 'package:presspilot/features/team/application/team_providers.dart';
import 'package:presspilot/features/team/domain/team_models.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart' show Override;

import '../../core/analytics/recording_analytics.dart';
import '../auth/fakes.dart';

class InMemorySettingsStore extends SettingsStore {
  AppSettings? stored;

  @override
  Future<AppSettings> read() async => stored ?? const AppSettings();

  @override
  Future<void> write(AppSettings settings) async {
    stored = settings;
  }
}

class _RecordingEnrollment extends NotificationEnrollment {
  int enableAllCalls = 0;
  List<String>? lastEvents;
  NotificationEnrollmentOutcome outcome =
      NotificationEnrollmentOutcome.fullyEnabled;

  @override
  Future<NotificationEnrollmentOutcome> enableAll({
    required ConnectionProfile profile,
    List<String> events = kPushEvents,
  }) async {
    enableAllCalls++;
    lastEvents = events;
    return outcome;
  }

  @override
  Future<bool> enablePushOnly({
    required ConnectionProfile profile,
    List<String>? events,
  }) async => true;
}

const _tokenProfile = ConnectionProfile(
  serverUrl: 'https://cloud.frappe.io',
  apiKey: 'key',
  apiSecret: 'secret',
  team: 'team-1',
  userEmail: 'jane@example.com',
);

const _cookieProfile = ConnectionProfile(
  serverUrl: 'https://cloud.frappe.io',
  apiKey: '',
  apiSecret: '',
  team: 'team-1',
  userEmail: 'jane@example.com',
  cookieSessionId: 'sid-1',
);

const _accountKey = 'https://cloud.frappe.io|jane@example.com';

/// The sheet's switch rows make it taller than the default 600px test
/// surface, pushing its buttons off-screen — give it a phone-height one.
void useTallSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  group('shouldShowNotificationPrompt', () {
    const stored = AppSettings();

    test('shows for a fresh token-auth account', () {
      expect(
        shouldShowNotificationPrompt(
          stored: stored,
          profile: _tokenProfile,
          webhookAllowed: true,
        ),
        isTrue,
      );
    });

    test('fails open while permissions are unresolved', () {
      expect(
        shouldShowNotificationPrompt(
          stored: stored,
          profile: _tokenProfile,
          webhookAllowed: null,
        ),
        isTrue,
      );
    });

    test('hides without a profile', () {
      expect(
        shouldShowNotificationPrompt(
          stored: stored,
          profile: null,
          webhookAllowed: true,
        ),
        isFalse,
      );
    });

    test('hides for cookie-session profiles', () {
      expect(
        shouldShowNotificationPrompt(
          stored: stored,
          profile: _cookieProfile,
          webhookAllowed: true,
        ),
        isFalse,
      );
    });

    test('hides when push is already on', () {
      expect(
        shouldShowNotificationPrompt(
          stored: const AppSettings(pushEnabled: true),
          profile: _tokenProfile,
          webhookAllowed: true,
        ),
        isFalse,
      );
    });

    test('hides once the account has seen the sheet', () {
      expect(
        shouldShowNotificationPrompt(
          stored: const AppSettings(
            notificationPromptSeenAccounts: [_accountKey],
          ),
          profile: _tokenProfile,
          webhookAllowed: true,
        ),
        isFalse,
      );
    });

    test('hides when webhooks are explicitly disallowed', () {
      expect(
        shouldShowNotificationPrompt(
          stored: stored,
          profile: _tokenProfile,
          webhookAllowed: false,
        ),
        isFalse,
      );
    });

    test('account key ignores the team', () {
      expect(notificationPromptAccountKey(_tokenProfile), _accountKey);
      expect(
        notificationPromptAccountKey(_tokenProfile.copyWith(team: 'team-2')),
        _accountKey,
      );
    });
  });

  group('NotificationOptInSheet', () {
    Widget sheetHarness({
      required void Function(NotificationOptInResult?) onResult,
    }) {
      return ProviderScope(
        overrides: [
          settingsStoreProvider.overrideWithValue(InMemorySettingsStore()),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () async =>
                      onResult(await showNotificationOptInSheet(context)),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('pitches the benefits and resolves accepted with all events', (
      tester,
    ) async {
      NotificationOptInResult? result;
      useTallSurface(tester);
      await tester.pumpWidget(sheetHarness(onResult: (r) => result = r));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Never miss a beat'), findsOneWidget);
      expect(find.text('A site goes down — or recovers'), findsOneWidget);
      expect(
        find.text('A deploy finishes — success or failure'),
        findsOneWidget,
      );
      expect(find.text('A plan changes on one of your sites'), findsOneWidget);
      expect(find.text('Maybe later'), findsOneWidget);
      // Every group starts selected.
      expect(
        tester
            .widgetList<SwitchListTile>(find.byType(SwitchListTile))
            .map((tile) => tile.value),
        [true, true, true],
      );

      await tester.tap(find.text('Turn on notifications'));
      await tester.pumpAndSettle();
      expect(result, isA<NotificationOptInAccepted>());
      expect((result! as NotificationOptInAccepted).events, kPushEvents);
    });

    testWidgets('deselecting a row drops its events from the result', (
      tester,
    ) async {
      NotificationOptInResult? result;
      useTallSurface(tester);
      await tester.pumpWidget(sheetHarness(onResult: (r) => result = r));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('A deploy finishes — success or failure'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Turn on notifications'));
      await tester.pumpAndSettle();

      expect((result! as NotificationOptInAccepted).events, [
        'Site Status Update',
        'Site Plan Change',
      ]);
    });

    testWidgets('deselecting everything disables the accept button', (
      tester,
    ) async {
      NotificationOptInResult? result;
      useTallSurface(tester);
      await tester.pumpWidget(sheetHarness(onResult: (r) => result = r));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('A site goes down — or recovers'));
      await tester.tap(find.text('A deploy finishes — success or failure'));
      await tester.tap(find.text('A plan changes on one of your sites'));
      await tester.pumpAndSettle();

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Turn on notifications'),
      );
      expect(button.onPressed, isNull);

      // Re-selecting one re-enables accepting.
      await tester.tap(find.text('A site goes down — or recovers'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Turn on notifications'));
      await tester.pumpAndSettle();
      expect((result! as NotificationOptInAccepted).events, [
        'Site Status Update',
      ]);
    });

    testWidgets('resolves declined on Maybe later', (tester) async {
      NotificationOptInResult? result;
      useTallSurface(tester);
      await tester.pumpWidget(sheetHarness(onResult: (r) => result = r));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Maybe later'));
      await tester.pumpAndSettle();
      expect(result, isA<NotificationOptInDeclined>());
    });

    testWidgets('resolves null on barrier dismiss', (tester) async {
      NotificationOptInResult? result = const NotificationOptInDeclined();
      useTallSurface(tester);
      await tester.pumpWidget(sheetHarness(onResult: (r) => result = r));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(result, isNull);
    });
  });

  group('NotificationOptInController', () {
    late InMemoryCredentialStore credentialStore;
    late InMemorySettingsStore settingsStore;
    late RecordingAnalytics analytics;
    late BuildContext hostContext;

    setUp(() {
      credentialStore = InMemoryCredentialStore()..stored = _tokenProfile;
      settingsStore = InMemorySettingsStore();
      analytics = RecordingAnalytics();
    });

    List<Override> overrides() => [
      credentialStoreProvider.overrideWithValue(credentialStore),
      settingsStoreProvider.overrideWithValue(settingsStore),
      analyticsProvider.overrideWithValue(analytics),
      userPermissionsProvider.overrideWith(
        (ref) async => const UserPermissions(webhook: true),
      ),
      notificationEnrollmentProvider.overrideWith(_RecordingEnrollment.new),
    ];

    Widget harness() => ProviderScope(
      overrides: overrides(),
      child: MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              hostContext = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );

    /// Kicks off maybePrompt without awaiting it (the sheet keeps it pending
    /// until a choice lands); callers pump, interact, then await it.
    Future<void> startPrompt() {
      final container = ProviderScope.containerOf(hostContext);
      return container
          .read(notificationOptInControllerProvider.notifier)
          .maybePrompt(() => hostContext);
    }

    testWidgets('accept enrolls, marks seen, logs and confirms', (
      tester,
    ) async {
      useTallSurface(tester);
      await tester.pumpWidget(harness());
      final future = startPrompt();
      await tester.pumpAndSettle();

      expect(find.text('Never miss a beat'), findsOneWidget);
      await tester.tap(find.text('Turn on notifications'));
      await tester.pumpAndSettle();
      await future;
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(hostContext);
      final enrollment =
          container.read(notificationEnrollmentProvider.notifier)
              as _RecordingEnrollment;
      expect(enrollment.enableAllCalls, 1);
      expect(enrollment.lastEvents, kPushEvents);
      expect(
        settingsStore.stored?.notificationPromptSeenAccounts,
        contains(_accountKey),
      );
      expect(
        analytics.lastNamed('notification_prompt')?.params['choice'],
        'accepted',
      );
      expect(
        analytics.lastNamed('notification_prompt')?.params['events'],
        kPushEvents.length,
      );
      expect(
        find.text(
          "Notifications on — you'll know the moment something changes.",
        ),
        findsOneWidget,
      );
    });

    testWidgets('decline marks seen without enrolling', (tester) async {
      useTallSurface(tester);
      await tester.pumpWidget(harness());
      final future = startPrompt();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Maybe later'));
      await tester.pumpAndSettle();
      await future;
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(hostContext);
      final enrollment =
          container.read(notificationEnrollmentProvider.notifier)
              as _RecordingEnrollment;
      expect(enrollment.enableAllCalls, 0);
      expect(
        settingsStore.stored?.notificationPromptSeenAccounts,
        contains(_accountKey),
      );
      expect(
        analytics.lastNamed('notification_prompt')?.params['choice'],
        'declined',
      );
      expect(
        analytics.lastNamed('notification_prompt')?.params,
        isNot(contains('events')),
      );
    });

    testWidgets('never prompts the same account twice', (tester) async {
      useTallSurface(tester);
      await tester.pumpWidget(harness());
      final first = startPrompt();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Maybe later'));
      await tester.pumpAndSettle();
      await first;

      final second = startPrompt();
      await tester.pumpAndSettle();
      await second;
      expect(find.text('Never miss a beat'), findsNothing);
    });

    testWidgets('skips when push is already enabled', (tester) async {
      settingsStore.stored = const AppSettings(pushEnabled: true);
      useTallSurface(tester);
      await tester.pumpWidget(harness());
      final future = startPrompt();
      await tester.pumpAndSettle();
      await future;

      expect(find.text('Never miss a beat'), findsNothing);
    });

    testWidgets('skips cookie-session profiles', (tester) async {
      credentialStore.stored = _cookieProfile;
      useTallSurface(tester);
      await tester.pumpWidget(harness());
      final future = startPrompt();
      await tester.pumpAndSettle();
      await future;

      expect(find.text('Never miss a beat'), findsNothing);
    });
  });
}
