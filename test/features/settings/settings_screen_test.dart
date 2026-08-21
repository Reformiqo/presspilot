import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/di/providers.dart';
import 'package:presspilot/core/network/frappe_api.dart';
import 'package:presspilot/core/notifications/local_notifications_service.dart';
import 'package:presspilot/core/settings/app_settings.dart';
import 'package:presspilot/core/storage/connection_profile.dart';
import 'package:presspilot/features/auth/domain/auth_models.dart';
import 'package:presspilot/features/settings/application/account_providers.dart';
import 'package:presspilot/features/settings/data/account_repository.dart';
import 'package:presspilot/features/settings/presentation/settings_screen.dart';
import 'package:presspilot/shared/widgets/confirm_action_sheet.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart' show Override;

import '../auth/fakes.dart';

class FakeAccountRepository extends AccountRepository {
  FakeAccountRepository() : super(FrappeApi(Dio()));

  AccountInfo info = const AccountInfo(
    userEmail: 'jane@example.com',
    defaultTeam: 'team-1',
    teams: [
      TeamInfo(name: 'team-1', title: 'Acme'),
      TeamInfo(name: 'team-2', title: 'Globex'),
    ],
  );

  @override
  Future<AccountInfo> accountInfo() async => info;
}

class _DeniedNotificationsService extends LocalNotificationsService {
  @override
  Future<bool> requestPermission() async => false;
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

const _profile = ConnectionProfile(
  serverUrl: 'https://cloud.frappe.io',
  apiKey: 'key',
  apiSecret: 'secret',
  team: 'team-1',
  userEmail: 'jane@example.com',
);

void main() {
  late InMemoryCredentialStore credentialStore;
  late InMemorySettingsStore settingsStore;
  late FakeAccountRepository accountRepository;

  setUp(() {
    credentialStore = InMemoryCredentialStore()..stored = _profile;
    settingsStore = InMemorySettingsStore();
    accountRepository = FakeAccountRepository();
  });

  List<Override> overrides() => [
    credentialStoreProvider.overrideWithValue(credentialStore),
    settingsStoreProvider.overrideWithValue(settingsStore),
    accountRepositoryProvider.overrideWithValue(accountRepository),
  ];

  // The Settings screen now hosts the general preferences (theme, polling,
  // haptics) alongside the account details, team switcher and sign out.
  Widget harness() => ProviderScope(
    overrides: overrides(),
    child: const MaterialApp(home: SettingsScreen()),
  );

  group('settings', () {
    test('round-trips through the store', () async {
      const settings = AppSettings(
        themeMode: ThemeMode.dark,
        pollingEnabled: false,
        hapticsEnabled: false,
        pushEvents: ['Site Status Update'],
      );
      await settingsStore.write(settings);
      final loaded = await settingsStore.read();
      expect(loaded.themeMode, ThemeMode.dark);
      expect(loaded.pollingEnabled, isFalse);
      expect(loaded.hapticsEnabled, isFalse);
      expect(loaded.pushEvents, const ['Site Status Update']);
    });

    test('round-trips through json', () {
      const settings = AppSettings(pushEvents: ['Site Status Update']);
      final decoded = AppSettings.fromJson(settings.toJson());
      expect(decoded.pushEvents, const ['Site Status Update']);
    });

    test('json defaults are safe', () {
      final fromEmpty = AppSettings.fromJson(const {});
      expect(fromEmpty.themeMode, ThemeMode.system);
      expect(fromEmpty.pollingEnabled, isTrue);
      expect(fromEmpty.hapticsEnabled, isTrue);
      expect(fromEmpty.pushEvents, isEmpty);
    });

    testWidgets('theme toggle persists the choice', (tester) async {
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.dark_mode_outlined));
      await tester.pumpAndSettle();

      expect(settingsStore.stored?.themeMode, ThemeMode.dark);
    });

    testWidgets('polling toggle persists', (tester) async {
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Background polling'));
      await tester.pumpAndSettle();
      expect(settingsStore.stored?.pollingEnabled, isFalse);
    });

    testWidgets('notifications toggle renders off by default', (tester) async {
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();

      final tile = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Notifications'),
      );
      expect(tile.value, isFalse);
    });

    testWidgets('denied permission keeps notifications off', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...overrides(),
            localNotificationsServiceProvider.overrideWithValue(
              _DeniedNotificationsService(),
            ),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Notifications'));
      await tester.pumpAndSettle();

      expect(settingsStore.stored?.notificationsEnabled, isNot(isTrue));
      expect(
        find.textContaining('Enable notifications for PressPilot'),
        findsOneWidget,
      );
    });
  });

  group('team switching', () {
    testWidgets('picking another team updates the stored profile', (
      tester,
    ) async {
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();

      // The switcher sits below the General preferences (lazily built by the
      // ListView), so scroll it into the viewport before asserting/tapping.
      await tester.dragUntilVisible(
        find.text('Globex'),
        find.byType(ListView),
        const Offset(0, -200),
      );
      await tester.pumpAndSettle();
      expect(find.text('Switch team'), findsOneWidget);
      await tester.tap(find.text('Globex'));
      await tester.pumpAndSettle();

      expect(credentialStore.stored?.team, 'team-2');
    });

    testWidgets('single-team accounts see no switcher', (tester) async {
      accountRepository.info = const AccountInfo(
        userEmail: 'jane@example.com',
        defaultTeam: 'team-1',
        teams: [TeamInfo(name: 'team-1', title: 'Acme')],
      );
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();
      expect(find.text('Switch team'), findsNothing);
    });
  });

  group('sign out (Phase 7 exit criterion)', () {
    testWidgets('confirm → wipes secure storage', (tester) async {
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();

      await tester.dragUntilVisible(
        find.text('Sign out'),
        find.byType(ListView),
        const Offset(0, -200),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out'), warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.byType(ConfirmActionSheet), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
      // Bounded pumps: after wipe the screen shows a spinner (the real app
      // router would redirect to Welcome), so pumpAndSettle would hang.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(credentialStore.stored, isNull);
    });

    testWidgets('cancel keeps credentials', (tester) async {
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();

      await tester.dragUntilVisible(
        find.text('Sign out'),
        find.byType(ListView),
        const Offset(0, -200),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out'), warnIfMissed: false);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(credentialStore.stored, isNotNull);
    });
  });
}
