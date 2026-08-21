import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/analytics/analytics_service.dart';
import 'package:presspilot/core/di/providers.dart';
import 'package:presspilot/core/errors/failure.dart';
import 'package:presspilot/core/network/frappe_api.dart';
import 'package:presspilot/core/settings/app_settings.dart';
import 'package:presspilot/core/storage/connection_profile.dart';
import 'package:presspilot/core/theme/app_theme.dart';
import 'package:presspilot/features/auth/domain/auth_models.dart';
import 'package:presspilot/features/partner/application/partner_consent_controller.dart';
import 'package:presspilot/features/partner/application/partner_providers.dart';
import 'package:presspilot/features/partner/data/partner_repository.dart';
import 'package:presspilot/features/partner/domain/partner_extra_models.dart';
import 'package:presspilot/features/partner/presentation/partner_consent_sheet.dart';
import 'package:presspilot/features/settings/application/account_providers.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart' show Override;

import '../../core/analytics/recording_analytics.dart';
import '../auth/fakes.dart';
import '../notifications/notification_optin_test.dart'
    show InMemorySettingsStore, useTallSurface;

class _RecordingPartnerRepository extends PartnerRepository {
  _RecordingPartnerRepository() : super(FrappeApi(Dio()));

  int addPartnerCalls = 0;
  String? lastCode;
  String? note;
  Failure? error;

  @override
  Future<String?> addPartnerCode(String referralCode) async {
    addPartnerCalls++;
    lastCode = referralCode;
    final failure = error;
    if (failure != null) {
      throw failure;
    }
    return note;
  }
}

const _profile = ConnectionProfile(
  serverUrl: 'https://cloud.frappe.io',
  apiKey: 'key',
  apiSecret: 'secret',
  team: 'team-1',
  userEmail: 'jane@example.com',
);

const _accountKey = 'https://cloud.frappe.io|jane@example.com';

const _freshAccount = AccountInfo(
  userEmail: 'jane@example.com',
  defaultTeam: 'team-1',
  teams: [],
);

const _partneredAccount = AccountInfo(
  userEmail: 'jane@example.com',
  defaultTeam: 'team-1',
  teams: [],
  partnerEmail: 'partners@reformiqo.com',
);

void main() {
  group('shouldShowPartnerPrompt', () {
    const queued = AppSettings(partnerPromptPendingAccounts: [_accountKey]);

    test('shows for a queued signup account', () {
      expect(
        shouldShowPartnerPrompt(
          stored: queued,
          profile: _profile,
          alreadyPartnered: false,
        ),
        isTrue,
      );
    });

    test('fails open while the account read is unresolved', () {
      expect(
        shouldShowPartnerPrompt(
          stored: queued,
          profile: _profile,
          alreadyPartnered: null,
        ),
        isTrue,
      );
    });

    test('hides without a profile', () {
      expect(
        shouldShowPartnerPrompt(
          stored: queued,
          profile: null,
          alreadyPartnered: false,
        ),
        isFalse,
      );
    });

    test('hides when the account was never queued (plain sign-in)', () {
      expect(
        shouldShowPartnerPrompt(
          stored: const AppSettings(),
          profile: _profile,
          alreadyPartnered: false,
        ),
        isFalse,
      );
    });

    test('hides when the team already has a partner', () {
      expect(
        shouldShowPartnerPrompt(
          stored: queued,
          profile: _profile,
          alreadyPartnered: true,
        ),
        isFalse,
      );
    });

    test('queue key ignores the team', () {
      expect(partnerPromptAccountKey(_profile), _accountKey);
      expect(
        partnerPromptAccountKey(_profile.copyWith(team: 'team-2')),
        _accountKey,
      );
    });
  });

  group('PartnerConsentSheet', () {
    Widget sheetHarness({
      required void Function(PartnerConsentChoice?) onResult,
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
                      onResult(await showPartnerConsentSheet(context)),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('pitches Reformiqo and resolves accepted', (tester) async {
      PartnerConsentChoice? result;
      useTallSurface(tester);
      await tester.pumpWidget(sheetHarness(onResult: (r) => result = r));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Built with a Frappe partner'), findsOneWidget);
      expect(find.textContaining('Reformiqo Business Services'), findsWidgets);
      expect(find.textContaining('Costs you nothing'), findsOneWidget);
      expect(find.text('No thanks'), findsOneWidget);

      await tester.tap(find.text('Link Reformiqo as my partner'));
      await tester.pumpAndSettle();
      expect(result, PartnerConsentChoice.accepted);
    });

    testWidgets('resolves declined on No thanks', (tester) async {
      PartnerConsentChoice? result;
      useTallSurface(tester);
      await tester.pumpWidget(sheetHarness(onResult: (r) => result = r));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('No thanks'));
      await tester.pumpAndSettle();
      expect(result, PartnerConsentChoice.declined);
    });

    testWidgets('resolves null on barrier dismiss', (tester) async {
      PartnerConsentChoice? result = PartnerConsentChoice.declined;
      useTallSurface(tester);
      await tester.pumpWidget(sheetHarness(onResult: (r) => result = r));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(result, isNull);
    });
  });

  group('PartnerConsentController', () {
    late InMemoryCredentialStore credentialStore;
    late InMemorySettingsStore settingsStore;
    late RecordingAnalytics analytics;
    late _RecordingPartnerRepository repository;
    late BuildContext hostContext;

    setUp(() {
      credentialStore = InMemoryCredentialStore()..stored = _profile;
      settingsStore = InMemorySettingsStore()
        ..stored = const AppSettings(
          partnerPromptPendingAccounts: [_accountKey],
        );
      analytics = RecordingAnalytics();
      repository = _RecordingPartnerRepository();
    });

    List<Override> overrides({AccountInfo account = _freshAccount}) => [
      credentialStoreProvider.overrideWithValue(credentialStore),
      settingsStoreProvider.overrideWithValue(settingsStore),
      analyticsProvider.overrideWithValue(analytics),
      partnerRepositoryProvider.overrideWithValue(repository),
      accountInfoProvider.overrideWith((ref) async => account),
    ];

    Widget harness({AccountInfo account = _freshAccount}) => ProviderScope(
      overrides: overrides(account: account),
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
    Future<bool> startPrompt() {
      final container = ProviderScope.containerOf(hostContext);
      return container
          .read(partnerConsentControllerProvider.notifier)
          .maybePrompt(() => hostContext);
    }

    testWidgets('accept links Reformiqo, dequeues, logs and thanks', (
      tester,
    ) async {
      useTallSurface(tester);
      await tester.pumpWidget(harness());
      final future = startPrompt();
      await tester.pumpAndSettle();

      expect(find.text('Built with a Frappe partner'), findsOneWidget);
      await tester.tap(find.text('Link Reformiqo as my partner'));
      await tester.pumpAndSettle();
      expect(await future, isTrue);
      await tester.pumpAndSettle();

      expect(repository.addPartnerCalls, 1);
      expect(repository.lastCode, kReformiqoPartnerCode);
      expect(
        settingsStore.stored?.partnerPromptPendingAccounts,
        isNot(contains(_accountKey)),
      );
      expect(
        analytics.lastNamed('partner_prompt')?.params['choice'],
        'accepted',
      );
      expect(
        analytics.lastNamed('partner_prompt')?.params['source'],
        'postSignup',
      );
      expect(analytics.lastNamed('partner_link')?.params['success'], 1);
      expect(
        find.text('Thank you! Reformiqo will confirm the link shortly.'),
        findsOneWidget,
      );
    });

    testWidgets('duplicate request reads as already requested', (tester) async {
      repository.note = 'Request already sent';
      useTallSurface(tester);
      await tester.pumpWidget(harness());
      final future = startPrompt();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Link Reformiqo as my partner'));
      await tester.pumpAndSettle();
      await future;
      await tester.pumpAndSettle();

      expect(
        find.text('Already requested — Reformiqo confirms the link soon.'),
        findsOneWidget,
      );
      expect(analytics.lastNamed('partner_link')?.params['success'], 1);
    });

    testWidgets('a failed request logs failure and points at Settings', (
      tester,
    ) async {
      repository.error = const NetworkFailure();
      useTallSurface(tester);
      await tester.pumpWidget(harness());
      final future = startPrompt();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Link Reformiqo as my partner'));
      await tester.pumpAndSettle();
      await future;
      await tester.pumpAndSettle();

      expect(repository.addPartnerCalls, 1);
      expect(analytics.lastNamed('partner_link')?.params['success'], 0);
      expect(
        find.textContaining('Could not send the partner request'),
        findsOneWidget,
      );
      // The queue entry is still cleared — one pitch, never a nag.
      expect(
        settingsStore.stored?.partnerPromptPendingAccounts,
        isNot(contains(_accountKey)),
      );
    });

    testWidgets('decline dequeues without calling the server', (tester) async {
      useTallSurface(tester);
      await tester.pumpWidget(harness());
      final future = startPrompt();
      await tester.pumpAndSettle();

      await tester.tap(find.text('No thanks'));
      await tester.pumpAndSettle();
      expect(await future, isTrue);

      expect(repository.addPartnerCalls, 0);
      expect(
        settingsStore.stored?.partnerPromptPendingAccounts,
        isNot(contains(_accountKey)),
      );
      expect(
        analytics.lastNamed('partner_prompt')?.params['choice'],
        'declined',
      );
    });

    testWidgets('never prompts the same account twice', (tester) async {
      useTallSurface(tester);
      await tester.pumpWidget(harness());
      final first = startPrompt();
      await tester.pumpAndSettle();
      await tester.tap(find.text('No thanks'));
      await tester.pumpAndSettle();
      await first;

      final second = startPrompt();
      await tester.pumpAndSettle();
      expect(await second, isFalse);
      expect(find.text('Built with a Frappe partner'), findsNothing);
    });

    testWidgets('skips accounts that never signed up in-app', (tester) async {
      settingsStore.stored = const AppSettings();
      useTallSurface(tester);
      await tester.pumpWidget(harness());
      final future = startPrompt();
      await tester.pumpAndSettle();

      expect(await future, isFalse);
      expect(find.text('Built with a Frappe partner'), findsNothing);
    });

    testWidgets('an already-partnered team is dequeued silently', (
      tester,
    ) async {
      useTallSurface(tester);
      await tester.pumpWidget(harness(account: _partneredAccount));
      // Hold a listener while resolving the account read (the provider is
      // autoDispose — a bare read is dropped before maybePrompt looks at
      // it; in the real app the drawer keeps it alive). Awaiting .future
      // directly would hang the fake-async zone, so pump instead.
      final subscription = ProviderScope.containerOf(
        hostContext,
      ).listen(accountInfoProvider, (_, _) {});
      addTearDown(subscription.close);
      await tester.pump();
      // No sheet appears on this path, so nothing schedules frames —
      // pumpAndSettle alone would strand the controller's await chain in
      // the fake-async microtask queue. Pump it to completion by hand.
      final future = startPrompt();
      var done = false;
      unawaited(future.whenComplete(() => done = true));
      for (var i = 0; i < 50 && !done; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(done, isTrue, reason: 'maybePrompt never completed');

      expect(await future, isFalse);
      expect(find.text('Built with a Frappe partner'), findsNothing);
      expect(repository.addPartnerCalls, 0);
      expect(
        settingsStore.stored?.partnerPromptPendingAccounts,
        isNot(contains(_accountKey)),
      );
    });

    testWidgets('promptFromSettings shows the sheet and links on accept', (
      tester,
    ) async {
      settingsStore.stored = const AppSettings();
      useTallSurface(tester);
      await tester.pumpWidget(harness());
      final container = ProviderScope.containerOf(hostContext);
      final future = container
          .read(partnerConsentControllerProvider.notifier)
          .promptFromSettings(() => hostContext);
      await tester.pumpAndSettle();

      expect(find.text('Built with a Frappe partner'), findsOneWidget);
      await tester.tap(find.text('Link Reformiqo as my partner'));
      await tester.pumpAndSettle();
      await future;
      await tester.pumpAndSettle();

      expect(repository.addPartnerCalls, 1);
      expect(
        analytics.lastNamed('partner_prompt')?.params['source'],
        'settings',
      );
    });
  });

  group('PartnerApprovalRequestRow parsing (API_MAP §26)', () {
    test('parses Frappe 0/1 checks and the enriched customer email', () {
      final row = PartnerApprovalRequestRow.fromJson({
        'name': 'PAR-0001',
        'requested_by': 'team-acme',
        'customer_email': 'ops@acme.com',
        'status': 'Pending',
        'approved_by_frappe': 1,
        'approved_by_partner': 0,
        'creation': '2026-07-31 10:00:00.000000',
      });
      expect(row.customerEmail, 'ops@acme.com');
      expect(row.approvedByFrappe, isTrue);
      expect(row.approvedByPartner, isFalse);
      expect(row.awaitingPartner, isTrue);
      expect(row.awaitingFrappe, isFalse);
    });

    test('partner-approved but Frappe-pending reads as awaiting Frappe', () {
      final row = PartnerApprovalRequestRow.fromJson({
        'name': 'PAR-0002',
        'status': 'Pending',
        'approved_by_frappe': 0,
        'approved_by_partner': 1,
      });
      expect(row.awaitingPartner, isFalse);
      expect(row.awaitingFrappe, isTrue);
      // Missing enrichment falls back to an empty string, not a crash.
      expect(row.customerEmail, '');
    });

    test('approved rows show neither pending state', () {
      final row = PartnerApprovalRequestRow.fromJson({
        'name': 'PAR-0003',
        'status': 'Approved',
        'approved_by_frappe': 1,
        'approved_by_partner': 1,
      });
      expect(row.awaitingPartner, isFalse);
      expect(row.awaitingFrappe, isFalse);
    });
  });
}
