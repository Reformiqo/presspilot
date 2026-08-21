import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/analytics/analytics_event.dart';
import 'package:presspilot/core/analytics/analytics_service.dart';
import 'package:presspilot/core/di/providers.dart';
import 'package:presspilot/core/errors/failure.dart';
import 'package:presspilot/features/auth/application/auth_flow_controller.dart';
import 'package:presspilot/features/auth/domain/auth_models.dart';

import '../../core/analytics/recording_analytics.dart';
import 'fakes.dart';

void main() {
  late FakeAuthRepository repository;
  late FakeServerValidator validator;
  late InMemoryCredentialStore store;
  late RecordingAnalytics analytics;
  late ProviderContainer container;

  setUp(() {
    repository = FakeAuthRepository(serverUrl: 'https://cloud.frappe.io');
    validator = FakeServerValidator(result: 'https://cloud.frappe.io');
    store = InMemoryCredentialStore();
    analytics = RecordingAnalytics();
    container = ProviderContainer(
      overrides: [
        serverValidatorProvider.overrideWithValue(validator),
        authRepositoryFactoryProvider.overrideWithValue((_) => repository),
        credentialStoreProvider.overrideWithValue(store),
        analyticsProvider.overrideWithValue(analytics),
      ],
    );
    addTearDown(container.dispose);
  });

  AuthFlowController notifier() =>
      container.read(authFlowControllerProvider.notifier);

  String? stageOf(AnalyticsEvent event) => event.params['stage'] as String?;

  List<String> stages() => analytics.events
      .where((event) => event.name == 'auth_stage')
      .map((event) => stageOf(event)!)
      .toList();

  group('sign-in funnel', () {
    test('a clean password sign-in reports every stage in order', () async {
      await notifier().submitServer('cloud.frappe.io');
      await notifier().submitCredentials(
        email: 'jane@example.com',
        password: 'hunter2',
      );

      expect(stages(), [
        'serverSubmitted',
        'credentialsSubmitted',
        'exchangingToken',
        'authenticated',
      ]);

      final outcome = analytics.lastNamed('auth_outcome');
      expect(outcome, isNotNull);
      expect(outcome!.params['method'], 'password');
      expect(outcome.params['success'], 1);
      expect(outcome.params.containsKey('reason'), isFalse);
    });

    test('a successful exchange reports secretIssued', () async {
      await notifier().submitServer('cloud.frappe.io');
      await notifier().submitCredentials(
        email: 'jane@example.com',
        password: 'hunter2',
      );

      final exchange = analytics.lastNamed('token_exchange');
      expect(exchange!.params['outcome'], 'secretIssued');
    });

    test('2FA is reported as its own stage and method', () async {
      repository.twoFactorEnabled = true;
      await notifier().submitServer('cloud.frappe.io');
      await notifier().submitCredentials(
        email: 'jane@example.com',
        password: 'hunter2',
      );
      await notifier().submitOtp('123456');

      expect(stages(), [
        'serverSubmitted',
        'credentialsSubmitted',
        'twoFactorRequired',
        'codeSubmitted',
        'exchangingToken',
        'authenticated',
      ]);
      expect(
        analytics.lastNamed('auth_outcome')!.params['method'],
        'twoFactor',
      );
    });

    test(
      'a rejected code is a retryable stage, not a terminal outcome',
      () async {
        repository
          ..twoFactorEnabled = true
          ..verifyFailure = const AuthFailure(
            message: 'nope',
            kind: AuthFailureKind.invalidTwoFactorCode,
          );
        await notifier().submitServer('cloud.frappe.io');
        await notifier().submitCredentials(
          email: 'jane@example.com',
          password: 'hunter2',
        );
        await notifier().submitOtp('000000');

        expect(stages(), contains('codeRejected'));
        expect(analytics.names, isNot(contains('auth_outcome')));
      },
    );

    test(
      'bad credentials produce one failed outcome with a coarse reason',
      () async {
        repository.loginFailure = const AuthFailure(
          message: 'Invalid login credentials',
          kind: AuthFailureKind.invalidCredentials,
        );
        await notifier().submitServer('cloud.frappe.io');
        await notifier().submitCredentials(
          email: 'jane@example.com',
          password: 'wrong',
        );

        final outcomes = analytics.events.where(
          (event) => event.name == 'auth_outcome',
        );
        expect(outcomes, hasLength(1));
        expect(outcomes.single.params['success'], 0);
        expect(outcomes.single.params['reason'], 'invalidCredentials');
      },
    );
  });

  group('token exchange', () {
    // The phase-24 regression shape: login succeeds, but the session never
    // reaches create_api_secret, so no token is issued and no cookie is
    // available either. Without this event the failure is invisible in
    // aggregate — which is exactly what happened.
    test(
      'reports noSession when neither a token nor a cookie survives',
      () async {
        repository
          ..exchangeReturnsNull = true
          ..storedSessionId = null;
        await notifier().submitServer('cloud.frappe.io');
        await notifier().submitCredentials(
          email: 'jane@example.com',
          password: 'hunter2',
        );

        final exchange = analytics.lastNamed('token_exchange')!;
        expect(exchange.params['outcome'], 'noSession');
        expect(exchange.params['sid_present'], 0);
        expect(stages(), contains('exchangeFailed'));
      },
    );

    test(
      'reports cookieFallback when the endpoint is missing but a sid exists',
      () async {
        repository
          ..exchangeReturnsNull = true
          ..storedSessionId = 'sid-cookie-1';
        await notifier().submitServer('cloud.frappe.io');
        await notifier().submitCredentials(
          email: 'jane@example.com',
          password: 'hunter2',
        );

        final exchange = analytics.lastNamed('token_exchange')!;
        expect(exchange.params['outcome'], 'cookieFallback');
        expect(exchange.params['sid_present'], 1);
        expect(stages(), contains('authenticated'));
      },
    );

    test('a 403 token-exchange failure is reported as noSession', () async {
      repository.exchangeFailure = const TokenExchangeFailure(
        message: 'would not issue an API token',
        detail: 'HTTP 403 · create_api_secret saw no session',
      );
      await notifier().submitServer('cloud.frappe.io');
      await notifier().submitCredentials(
        email: 'jane@example.com',
        password: 'hunter2',
      );

      expect(
        analytics.lastNamed('token_exchange')!.params['outcome'],
        'noSession',
      );
      expect(
        analytics.lastNamed('auth_outcome')!.params['reason'],
        'tokenExchange',
      );
    });
  });

  group('leak guard', () {
    test(
      'no event carries the email, server URL, team or a server message',
      () async {
        repository
          ..account = const AccountInfo(
            userEmail: 'jane@example.com',
            defaultTeam: 'team-secret',
            teams: [
              TeamInfo(name: 'team-secret', title: 'Acme Corp'),
              TeamInfo(name: 'team-other', title: 'Other Ltd'),
            ],
          )
          ..exchangeFailure = const ValidationFailure(
            message: 'Site acme-secret.frappe.cloud is broken',
            detail: 'HTTP 417 · SiteBrokenError',
          );
        await notifier().submitServer('cloud.frappe.io');
        await notifier().submitCredentials(
          email: 'jane@example.com',
          password: 'hunter2',
        );

        final emitted = analytics.allParamValues.join(' ');
        for (final forbidden in const [
          'jane@example.com',
          'cloud.frappe.io',
          'team-secret',
          'Acme Corp',
          'acme-secret',
          'hunter2',
          'SiteBrokenError',
        ]) {
          expect(
            emitted,
            isNot(contains(forbidden)),
            reason: '"$forbidden" reached the analytics pipeline',
          );
        }
      },
    );

    test('team count is bucketed rather than exact', () async {
      repository.account = const AccountInfo(
        userEmail: 'jane@example.com',
        defaultTeam: 'team-1',
        teams: [
          TeamInfo(name: 'team-1', title: 'One'),
          TeamInfo(name: 'team-2', title: 'Two'),
          TeamInfo(name: 'team-3', title: 'Three'),
        ],
      );
      await notifier().submitServer('cloud.frappe.io');
      await notifier().submitCredentials(
        email: 'jane@example.com',
        password: 'hunter2',
      );

      final sized = analytics.lastNamed('inventory_sized')!;
      expect(sized.params['kind'], 'team');
      expect(sized.params['bucket'], 'few');
      expect(sized.params.values, isNot(contains(3)));
    });
  });
}
