import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/network/frappe_api.dart';
import 'package:presspilot/core/notifications/notification_enrollment.dart';
import 'package:presspilot/core/notifications/push_service.dart';
import 'package:presspilot/core/settings/app_settings.dart';
import 'package:presspilot/core/storage/connection_profile.dart';
import 'package:presspilot/features/webhooks/application/webhooks_providers.dart';
import 'package:presspilot/features/webhooks/data/webhooks_repository.dart';

/// `implements`, not `extends` — the real constructor grabs
/// FirebaseMessaging.instance, which doesn't exist in tests.
class _FakePushService implements PushService {
  _FakePushService(this.calls);

  final List<String> calls;
  bool permissionGranted = true;
  Error? enablePushError;
  List<String>? lastEvents;

  @override
  Future<bool> requestPermission() async {
    calls.add('requestPermission');
    return permissionGranted;
  }

  @override
  Future<String?> token() async => 'fcm-token';

  @override
  Future<void> enablePush({
    required ConnectionProfile profile,
    required WebhooksRepository repository,
    List<String> events = kPushEvents,
  }) async {
    calls.add('enablePush');
    lastEvents = events;
    final error = enablePushError;
    if (error != null) {
      throw error;
    }
  }

  @override
  Future<void> disablePush({
    required ConnectionProfile profile,
    required WebhooksRepository repository,
  }) async {
    calls.add('disablePush');
  }

  @override
  Future<void> handleTokenRefresh(String newToken) async {}
}

class InMemorySettingsStore extends SettingsStore {
  AppSettings? stored;

  @override
  Future<AppSettings> read() async => stored ?? const AppSettings();

  @override
  Future<void> write(AppSettings settings) async {
    stored = settings;
  }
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

void main() {
  late List<String> calls;
  late _FakePushService push;
  late InMemorySettingsStore store;

  setUp(() {
    calls = <String>[];
    push = _FakePushService(calls);
    store = InMemorySettingsStore();
  });

  ProviderContainer buildContainer() {
    final container = ProviderContainer(
      overrides: [
        pushServiceProvider.overrideWithValue(push),
        settingsStoreProvider.overrideWithValue(store),
        webhooksRepositoryProvider.overrideWithValue(
          WebhooksRepository(FrappeApi(Dio())),
        ),
        notificationPollRegistrarProvider.overrideWithValue(() async {
          calls.add('registerPolling');
        }),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  /// Lets the Settings notifier finish its async hydration before the test
  /// mutates it, mirroring the app (where settings hydrate at boot, long
  /// before enrollment can run).
  Future<NotificationEnrollment> enrollment(ProviderContainer container) async {
    container.read(settingsProvider);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    return container.read(notificationEnrollmentProvider.notifier);
  }

  group('enableAll', () {
    test('denied permission enables nothing', () async {
      push.permissionGranted = false;
      final sut = await enrollment(buildContainer());

      final outcome = await sut.enableAll(profile: _tokenProfile);

      expect(outcome, NotificationEnrollmentOutcome.permissionDenied);
      expect(calls, ['requestPermission']);
      expect(store.stored, isNull);
    });

    test('granted turns on poll then push, in that order', () async {
      final sut = await enrollment(buildContainer());

      final outcome = await sut.enableAll(profile: _tokenProfile);

      expect(outcome, NotificationEnrollmentOutcome.fullyEnabled);
      expect(calls, ['requestPermission', 'registerPolling', 'enablePush']);
      expect(store.stored?.notificationsEnabled, isTrue);
      expect(store.stored?.pushEnabled, isTrue);
      expect(push.lastEvents, kPushEvents);
      expect(store.stored?.pushEvents, kPushEvents);
    });

    test('a partial selection plumbs through and persists', () async {
      const subset = ['Site Status Update', 'Site Plan Change'];
      final sut = await enrollment(buildContainer());

      final outcome = await sut.enableAll(
        profile: _tokenProfile,
        events: subset,
      );

      expect(outcome, NotificationEnrollmentOutcome.fullyEnabled);
      expect(push.lastEvents, subset);
      expect(store.stored?.pushEvents, subset);
    });

    test('push failure degrades to poll-only', () async {
      push.enablePushError = StateError('relay unavailable');
      final sut = await enrollment(buildContainer());

      final outcome = await sut.enableAll(
        profile: _tokenProfile,
        events: const ['Site Status Update'],
      );

      expect(outcome, NotificationEnrollmentOutcome.pollOnly);
      expect(calls, contains('registerPolling'));
      expect(store.stored?.notificationsEnabled, isTrue);
      expect(store.stored?.pushEnabled, isFalse);
      // The selection survives the failure so a Settings retry honors it.
      expect(store.stored?.pushEvents, const ['Site Status Update']);
    });

    test('cookie-session profile never attempts push', () async {
      final sut = await enrollment(buildContainer());

      final outcome = await sut.enableAll(profile: _cookieProfile);

      expect(outcome, NotificationEnrollmentOutcome.pollOnly);
      expect(calls, isNot(contains('enablePush')));
      expect(store.stored?.notificationsEnabled, isTrue);
      expect(store.stored?.pushEnabled, isFalse);
    });
  });

  group('enablePushOnly', () {
    test('denied permission returns false and leaves the flag off', () async {
      push.permissionGranted = false;
      final sut = await enrollment(buildContainer());

      expect(await sut.enablePushOnly(profile: _tokenProfile), isFalse);
      expect(store.stored, isNull);
    });

    test('success registers the relay and sets the flag', () async {
      final sut = await enrollment(buildContainer());

      expect(await sut.enablePushOnly(profile: _tokenProfile), isTrue);
      expect(calls, ['requestPermission', 'enablePush']);
      expect(store.stored?.pushEnabled, isTrue);
      expect(store.stored?.notificationsEnabled, isFalse);
      // No stored selection → everything.
      expect(push.lastEvents, kPushEvents);
    });

    test('reuses the stored opt-in selection', () async {
      store.stored = const AppSettings(pushEvents: ['Site Status Update']);
      final sut = await enrollment(buildContainer());

      expect(await sut.enablePushOnly(profile: _tokenProfile), isTrue);
      expect(push.lastEvents, const ['Site Status Update']);
    });

    test('relay failure rethrows without setting the flag', () async {
      push.enablePushError = StateError('relay unavailable');
      final sut = await enrollment(buildContainer());

      await expectLater(
        sut.enablePushOnly(profile: _tokenProfile),
        throwsStateError,
      );
      expect(store.stored?.pushEnabled ?? false, isFalse);
    });
  });
}
