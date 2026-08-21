import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/di/providers.dart';
import 'package:presspilot/core/errors/failure.dart';
import 'package:presspilot/features/auth/application/auth_flow_controller.dart';
import 'package:presspilot/features/auth/application/auth_flow_state.dart';
import 'package:presspilot/features/auth/domain/auth_models.dart';

import 'fakes.dart';

void main() {
  late FakeAuthRepository repository;
  late FakeServerValidator validator;
  late InMemoryCredentialStore store;
  late ProviderContainer container;

  setUp(() {
    repository = FakeAuthRepository(serverUrl: 'https://cloud.frappe.io');
    validator = FakeServerValidator(result: 'https://cloud.frappe.io');
    store = InMemoryCredentialStore();
    container = ProviderContainer(
      overrides: [
        serverValidatorProvider.overrideWithValue(validator),
        authRepositoryFactoryProvider.overrideWithValue((_) => repository),
        credentialStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
  });

  AuthFlowController notifier() =>
      container.read(authFlowControllerProvider.notifier);

  AuthFlowState state() => container.read(authFlowControllerProvider);

  Future<void> reachLogin() async {
    await notifier().submitServer('frappecloud.com');
    expect(state(), isA<ServerReady>());
  }

  group('server step', () {
    test('starts idle', () {
      expect(state(), isA<AuthIdle>());
    });

    test('valid server → ServerReady with effective URL', () async {
      await notifier().submitServer('frappecloud.com');
      final current = state();
      expect(current, isA<ServerReady>());
      expect((current as ServerReady).serverUrl, 'https://cloud.frappe.io');
    });

    test('invalid server → ServerInvalid with failure', () async {
      validator.failure = const NetworkFailure();
      await notifier().submitServer('bad.example');
      expect(state(), isA<ServerInvalid>());
    });

    test(
      'primeServer skips the ping and enables direct API-key entry',
      () async {
        notifier().primeServer('https://cloud.frappe.io');
        expect(state(), isA<ServerReady>());
        expect(validator.calls, isEmpty);

        await notifier().submitApiKey(apiKey: 'abc', apiSecret: 'def');
        expect(state(), isA<Authenticated>());
      },
    );
  });

  group('password login without 2FA', () {
    test(
      'happy path single team → Authenticated + profile persisted',
      () async {
        await reachLogin();
        await notifier().submitCredentials(
          email: 'jane@example.com',
          password: 'hunter2',
        );
        expect(state(), isA<Authenticated>());
        expect(repository.log, [
          'is2faEnabled',
          'login',
          'exchangeToken',
          'fetchAccount',
        ]);
        final profile = store.stored;
        expect(profile, isNotNull);
        expect(profile?.apiKey, 'key123');
        expect(profile?.apiSecret, 'secret456');
        expect(profile?.team, 'team-1');
        expect(profile?.userEmail, 'jane@example.com');
        expect(profile?.cookieSessionId, isNull);
      },
    );

    test('wrong password → LoginFailed with fallback guidance', () async {
      await reachLogin();
      repository.loginFailure = const AuthFailure(
        message: 'Invalid login credentials',
        kind: AuthFailureKind.invalidCredentials,
      );
      await notifier().submitCredentials(
        email: 'jane@example.com',
        password: 'wrong',
      );
      final current = state();
      expect(current, isA<LoginFailed>());
      final failure = (current as LoginFailed).failure;
      expect(failure.message, contains('Email or password is incorrect'));
      expect(failure.message, contains('API key'));
      expect(store.stored, isNull);
    });

    test('token exchange failure → ExchangeFailed', () async {
      await reachLogin();
      repository.exchangeFailure = const ServerFailure();
      await notifier().submitCredentials(
        email: 'jane@example.com',
        password: 'hunter2',
      );
      expect(state(), isA<ExchangeFailed>());
      expect(store.stored, isNull);
    });

    test('TokenExchangeFailure keeps its type so the screen can offer the '
        'API-key fallback', () async {
      await reachLogin();
      repository.exchangeFailure = const TokenExchangeFailure(
        message: 'Signed in, but this server would not issue an API token.',
      );
      await notifier().submitCredentials(
        email: 'jane@example.com',
        password: 'hunter2',
      );
      final current = state();
      expect(current, isA<ExchangeFailed>());
      expect((current as ExchangeFailed).failure, isA<TokenExchangeFailure>());
      expect(store.stored, isNull);
    });

    test(
      'missing exchange endpoint → cookie-session fallback profile',
      () async {
        await reachLogin();
        repository
          ..exchangeReturnsNull = true
          ..storedSessionId = 'sid-42';
        await notifier().submitCredentials(
          email: 'jane@example.com',
          password: 'hunter2',
        );
        expect(state(), isA<Authenticated>());
        final profile = store.stored;
        expect(profile?.apiKey, isEmpty);
        expect(profile?.cookieSessionId, 'sid-42');
        expect(profile?.usesCookieSession, isTrue);
      },
    );

    test(
      'missing exchange endpoint with no session either → ExchangeFailed',
      () async {
        await reachLogin();
        repository
          ..exchangeReturnsNull = true
          ..storedSessionId = null;
        await notifier().submitCredentials(
          email: 'jane@example.com',
          password: 'hunter2',
        );
        expect(state(), isA<ExchangeFailed>());
        expect(store.stored, isNull);
      },
    );
  });

  group('2FA path', () {
    setUp(() {
      repository.twoFactorEnabled = true;
    });

    test('login pauses at TwoFactorRequired without calling login', () async {
      await reachLogin();
      await notifier().submitCredentials(
        email: 'jane@example.com',
        password: 'hunter2',
      );
      expect(state(), isA<TwoFactorRequired>());
      expect(repository.log, ['is2faEnabled']);
    });

    test(
      'valid code → verify then login back-to-back → Authenticated',
      () async {
        await reachLogin();
        await notifier().submitCredentials(
          email: 'jane@example.com',
          password: 'hunter2',
        );
        await notifier().submitOtp('123456');
        expect(state(), isA<Authenticated>());
        expect(repository.log, [
          'is2faEnabled',
          'verify2fa',
          'login',
          'exchangeToken',
          'fetchAccount',
        ]);
        expect(repository.lastOtpCode, '123456');
        expect(repository.lastLoginPassword, 'hunter2');
      },
    );

    test('rejected code → CodeRejected, retry allowed', () async {
      await reachLogin();
      await notifier().submitCredentials(
        email: 'jane@example.com',
        password: 'hunter2',
      );
      repository.verifyFailure = const AuthFailure(
        message: 'Invalid 2FA code',
        kind: AuthFailureKind.invalidTwoFactorCode,
      );
      await notifier().submitOtp('000000');
      expect(state(), isA<CodeRejected>());

      repository.verifyFailure = null;
      await notifier().submitOtp('123456');
      expect(state(), isA<Authenticated>());
    });

    test(
      'login failure after verify → LoginFailed and password dropped',
      () async {
        await reachLogin();
        await notifier().submitCredentials(
          email: 'jane@example.com',
          password: 'hunter2',
        );
        repository.loginFailure = const AuthFailure(
          message: 'Invalid login credentials',
          kind: AuthFailureKind.invalidCredentials,
        );
        await notifier().submitOtp('123456');
        expect(state(), isA<LoginFailed>());

        // A further OTP attempt must not silently reuse a dropped password.
        repository.loginFailure = null;
        await notifier().submitOtp('123456');
        expect(state(), isA<LoginFailed>());
      },
    );
  });

  group('team selection', () {
    setUp(() {
      repository.account = const AccountInfo(
        userEmail: 'jane@example.com',
        defaultTeam: 'team-1',
        teams: [
          TeamInfo(name: 'team-1', title: 'Acme'),
          TeamInfo(name: 'team-2', title: 'Globex'),
        ],
      );
    });

    test('multiple teams → SelectingTeam → chosen team persisted', () async {
      await reachLogin();
      await notifier().submitCredentials(
        email: 'jane@example.com',
        password: 'hunter2',
      );
      expect(state(), isA<SelectingTeam>());
      expect(store.stored, isNull);

      await notifier().selectTeam('team-2');
      expect(state(), isA<Authenticated>());
      expect(store.stored?.team, 'team-2');
    });

    test('password path reports signedInViaApiKey false', () async {
      await reachLogin();
      await notifier().submitCredentials(
        email: 'jane@example.com',
        password: 'hunter2',
      );
      expect(state(), isA<SelectingTeam>());
      expect(notifier().signedInViaApiKey, isFalse);
    });

    test('API-key path reports signedInViaApiKey true', () async {
      await reachLogin();
      await notifier().submitApiKey(apiKey: 'abc', apiSecret: 'def');
      expect(state(), isA<SelectingTeam>());
      expect(notifier().signedInViaApiKey, isTrue);
    });
  });

  group('API key sign-in', () {
    test('valid key → Authenticated with token profile', () async {
      await reachLogin();
      await notifier().submitApiKey(apiKey: 'abc', apiSecret: 'def');
      expect(state(), isA<Authenticated>());
      // The entered credentials are what gets stored, not exchange output.
      expect(store.stored?.apiKey, 'abc');
      expect(store.stored?.apiSecret, 'def');
      expect(store.stored?.userEmail, 'jane@example.com');
      expect(store.stored?.cookieSessionId, isNull);
    });

    test('rejected key → LoginFailed', () async {
      await reachLogin();
      repository.apiKeyFailure = const AuthFailure(
        message: 'That API key and secret were not accepted.',
        kind: AuthFailureKind.invalidCredentials,
      );
      await notifier().submitApiKey(apiKey: 'abc', apiSecret: 'nope');
      expect(state(), isA<LoginFailed>());
      expect(store.stored, isNull);
    });
  });

  group('back navigation', () {
    test('backToLogin from 2FA drops the pending password', () async {
      repository.twoFactorEnabled = true;
      await reachLogin();
      await notifier().submitCredentials(
        email: 'jane@example.com',
        password: 'hunter2',
      );
      notifier().backToLogin();
      expect(state(), isA<ServerReady>());
      await notifier().submitOtp('123456');
      expect(state(), isA<LoginFailed>());
    });

    test('backToLogin returns to ServerReady', () async {
      await reachLogin();
      repository.apiKeyFailure = const AuthFailure(
        message: 'That API key and secret were not accepted.',
        kind: AuthFailureKind.invalidCredentials,
      );
      await notifier().submitApiKey(apiKey: 'abc', apiSecret: 'nope');
      notifier().backToLogin();
      expect(state(), isA<ServerReady>());
    });

    test('backToServer resets to idle', () async {
      await reachLogin();
      notifier().backToServer();
      expect(state(), isA<AuthIdle>());
    });
  });

  /// Frappe Cloud's `get_current_team()` dead-ends for a user who owns a
  /// disabled team, so `account.get` 404s even though they are an active
  /// member elsewhere. The browser never sees it because the server hands the
  /// dashboard `window.default_team` and it stamps `X-Press-Team` from the
  /// first request onward — these cover doing the same.
  group('team resolution', () {
    setUp(() {
      repository
        ..accountFailure = const TeamResolutionFailure()
        ..recoversWithTeam = '72bfa20c8e';
    });

    test('the happy path sends no team header — the account call is what '
        'discovers it', () async {
      await reachLogin();
      repository.accountFailure = null;
      await notifier().submitCredentials(
        email: 'jane@example.com',
        password: 'pw',
      );
      expect(state(), isA<Authenticated>());
      expect(repository.teamHeaders, [null]);
      expect(repository.log, isNot(contains('fetchTeamBootstrap')));
    });

    test('recovers silently from the dashboard default team', () async {
      await reachLogin();
      repository.defaultTeam = '72bfa20c8e';
      await notifier().submitCredentials(
        email: 'mrinal@example.com',
        password: 'pw',
      );
      expect(state(), isA<Authenticated>());
      expect(repository.teamHeaders, [null, '72bfa20c8e']);
      expect(store.stored?.team, '72bfa20c8e');
    });

    test('asks the user when the dashboard carries no default', () async {
      await reachLogin();
      repository.defaultTeam = null;
      await notifier().submitCredentials(
        email: 'mrinal@example.com',
        password: 'pw',
      );
      expect(state(), isA<TeamRequired>());
      // Not ExchangeFailed: the credentials were fine, so the user must land
      // on the team screen rather than back at the password field.
      expect(store.stored, isNull);
    });

    test('offers the scraped memberships to pick from', () async {
      await reachLogin();
      repository
        ..defaultTeam = null
        ..validTeams = const [
          TeamInfo(name: '72bfa20c8e', title: 'kushal@reformiqo.com'),
          TeamInfo(name: 'a1b2c3d4e5', title: 'other@example.com'),
        ];
      await notifier().submitCredentials(
        email: 'mrinal@example.com',
        password: 'pw',
      );
      final current = state();
      expect(current, isA<TeamRequired>());
      expect((current as TeamRequired).teams.map((team) => team.name), [
        '72bfa20c8e',
        'a1b2c3d4e5',
      ]);
      await notifier().submitTeam('72bfa20c8e');
      expect(state(), isA<Authenticated>());
      expect(store.stored?.team, '72bfa20c8e');
    });

    test('a rejected pick keeps the membership list on screen', () async {
      await reachLogin();
      repository
        ..defaultTeam = null
        ..validTeams = const [
          TeamInfo(name: '72bfa20c8e', title: 'kushal@reformiqo.com'),
        ];
      await notifier().submitCredentials(
        email: 'mrinal@example.com',
        password: 'pw',
      );
      await notifier().submitTeam('not-a-team');
      final current = state();
      expect(current, isA<TeamRequired>());
      expect((current as TeamRequired).teams, hasLength(1));
    });

    test('a hand-typed team completes the sign-in', () async {
      await reachLogin();
      await notifier().submitCredentials(
        email: 'mrinal@example.com',
        password: 'pw',
      );
      expect(state(), isA<TeamRequired>());
      await notifier().submitTeam('  72bfa20c8e  ');
      expect(state(), isA<Authenticated>());
      expect(store.stored?.team, '72bfa20c8e');
    });

    test('a wrong team keeps the user on the team screen to retry', () async {
      await reachLogin();
      await notifier().submitCredentials(
        email: 'mrinal@example.com',
        password: 'pw',
      );
      await notifier().submitTeam('not-a-team');
      expect(state(), isA<TeamRequired>());
      await notifier().submitTeam('72bfa20c8e');
      expect(state(), isA<Authenticated>());
    });

    test(
      'the API-key path recovers too, without retyping the secret',
      () async {
        await reachLogin();
        repository
          ..apiKeyFailure = const TeamResolutionFailure()
          ..defaultTeam = null;
        await notifier().submitApiKey(apiKey: 'key123', apiSecret: 'secret456');
        expect(state(), isA<TeamRequired>());
        await notifier().submitTeam('72bfa20c8e');
        expect(state(), isA<Authenticated>());
        expect(store.stored?.apiKey, 'key123');
        expect(store.stored?.apiSecret, 'secret456');
      },
    );

    test('a multi-team account still gets the picker after recovery', () async {
      await reachLogin();
      repository
        ..defaultTeam = '72bfa20c8e'
        ..account = const AccountInfo(
          userEmail: 'mrinal@example.com',
          defaultTeam: '72bfa20c8e',
          teams: [
            TeamInfo(name: '72bfa20c8e', title: 'Reformiqo'),
            TeamInfo(name: 'other-team', title: 'Other'),
          ],
        );
      await notifier().submitCredentials(
        email: 'mrinal@example.com',
        password: 'pw',
      );
      expect(state(), isA<SelectingTeam>());
    });
  });
}
