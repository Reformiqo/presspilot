import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:presspilot/core/di/providers.dart';
import 'package:presspilot/core/errors/failure.dart';
import 'package:presspilot/core/router/routes.dart';
import 'package:presspilot/core/theme/app_theme.dart';
import 'package:presspilot/features/auth/application/auth_flow_controller.dart';
import 'package:presspilot/features/auth/application/auth_flow_state.dart';
import 'package:presspilot/features/auth/application/signup_flow_controller.dart';
import 'package:presspilot/features/auth/domain/auth_models.dart';
import 'package:presspilot/features/auth/presentation/api_key_screen.dart';
import 'package:presspilot/features/auth/presentation/login_screen.dart';
import 'package:presspilot/features/auth/presentation/signup_details_screen.dart';
import 'package:presspilot/features/auth/presentation/signup_email_screen.dart';
import 'package:presspilot/features/auth/presentation/team_picker_screen.dart';
import 'package:presspilot/features/auth/presentation/two_factor_screen.dart';
import 'package:presspilot/features/lead/application/lead_providers.dart';
import 'package:presspilot/features/lead/domain/lead_profile.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart' show Override;

import 'fakes.dart';

class _LeadWithEmail extends LeadController {
  @override
  Future<LeadProfile?> build() async =>
      const LeadProfile(name: 'Jane Doe', email: 'jane@lead.example');
}

class _SkippedLead extends LeadController {
  @override
  Future<LeadProfile?> build() async =>
      const LeadProfile(name: '', email: '', skipped: true);
}

Widget _harness({
  required List<Override> overrides,
  String initialLocation = Routes.login,
}) {
  final router = GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: Routes.serverUrl,
        builder: (context, state) => const Scaffold(body: Text('server-step')),
      ),
      GoRoute(
        path: Routes.login,
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: Routes.twoFactor,
        builder: (context, state) => const TwoFactorScreen(),
      ),
      GoRoute(
        path: Routes.apiKeyLogin,
        builder: (context, state) => const ApiKeyScreen(),
      ),
      GoRoute(
        path: Routes.teamPicker,
        builder: (context, state) => const TeamPickerScreen(),
      ),
      GoRoute(
        path: Routes.signupEmail,
        builder: (context, state) => const SignupEmailScreen(),
      ),
      GoRoute(
        path: Routes.signupDetails,
        builder: (context, state) => const SignupDetailsScreen(),
      ),
    ],
  );
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp.router(theme: AppTheme.light(), routerConfig: router),
  );
}

void main() {
  late FakeAuthRepository repository;
  late FakeServerValidator validator;
  late InMemoryCredentialStore store;

  List<Override> overrides() => [
    serverValidatorProvider.overrideWithValue(validator),
    authRepositoryFactoryProvider.overrideWithValue((_) => repository),
    credentialStoreProvider.overrideWithValue(store),
  ];

  setUp(() {
    repository = FakeAuthRepository(serverUrl: 'https://cloud.frappe.io');
    validator = FakeServerValidator(result: 'https://cloud.frappe.io');
    store = InMemoryCredentialStore();
  });

  /// Drives the shared flow controller to ServerReady so the credential
  /// screens have a repository to talk to — mirrors arriving from the
  /// server step.
  Future<void> prepareServer(
    WidgetTester tester, {
    Type on = LoginScreen,
  }) async {
    final context = tester.element(find.byType(on));
    final container = ProviderScope.containerOf(context);
    await container
        .read(authFlowControllerProvider.notifier)
        .submitServer('frappecloud.com');
  }

  Future<void> submitCredentials(WidgetTester tester) async {
    await tester.enterText(
      find.widgetWithText(TextField, 'Email'),
      'jane@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      'hunter2',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
  }

  Future<void> signInWithKey(WidgetTester tester) async {
    await tester.enterText(
      find.widgetWithText(TextField, 'API key'),
      'key-abc',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'API secret'),
      'secret-def',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
  }

  group('LoginScreen', () {
    testWidgets('wrong password shows inline error, keeps email, clears '
        'password', (tester) async {
      await tester.pumpWidget(_harness(overrides: overrides()));
      await prepareServer(tester);
      repository.loginFailure = const AuthFailure(
        message: 'Invalid login credentials',
        kind: AuthFailureKind.invalidCredentials,
      );

      await tester.enterText(
        find.widgetWithText(TextField, 'Email'),
        'jane@example.com',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Password'),
        'wrongpass',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Email or password is incorrect'),
        findsOneWidget,
      );
      final emailField = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Email'),
      );
      expect(emailField.controller?.text, 'jane@example.com');
      final passwordField = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Password'),
      );
      expect(passwordField.controller?.text, isEmpty);
      // No dialog, no crash (SPEC §11).
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('2FA account routes to the code screen', (tester) async {
      repository.twoFactorEnabled = true;
      await tester.pumpWidget(_harness(overrides: overrides()));
      await prepareServer(tester);

      await submitCredentials(tester);

      expect(find.byType(TwoFactorScreen), findsOneWidget);
    });

    testWidgets('shows the session-expired banner after auto sign-out', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(overrides: overrides()));
      final context = tester.element(find.byType(LoginScreen));
      ProviderScope.containerOf(
        context,
      ).read(sessionExpiredProvider.notifier).flag();
      await tester.pumpAndSettle();
      expect(find.textContaining('session is no longer valid'), findsOneWidget);
    });

    testWidgets('prefills the email from the captured lead profile', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          overrides: [
            ...overrides(),
            leadControllerProvider.overrideWith(_LeadWithEmail.new),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final emailField = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Email'),
      );
      expect(emailField.controller?.text, 'jane@lead.example');
    });

    testWidgets('leaves the email empty when the lead was skipped', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          overrides: [
            ...overrides(),
            leadControllerProvider.overrideWith(_SkippedLead.new),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final emailField = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Email'),
      );
      expect(emailField.controller?.text, isEmpty);
    });

    testWidgets('token-exchange failure offers a working API-key fallback', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(overrides: overrides()));
      await prepareServer(tester);
      repository.exchangeFailure = const TokenExchangeFailure(
        message:
            'Signed in, but this server would not issue an API token. '
            'Sign in with an API key instead.',
      );

      await submitCredentials(tester);

      expect(
        find.textContaining('would not issue an API token'),
        findsOneWidget,
      );
      await tester.tap(
        find.widgetWithText(FilledButton, 'Sign in with an API key instead'),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ApiKeyScreen), findsOneWidget);

      // The repository survived the hop, so API-key entry completes.
      await signInWithKey(tester);
      expect(store.stored?.apiKey, 'key-abc');
    });

    testWidgets('secondary link opens the API-key screen', (tester) async {
      await tester.pumpWidget(_harness(overrides: overrides()));
      await prepareServer(tester);
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(TextButton, 'Sign in with API key'));
      await tester.pumpAndSettle();

      expect(find.byType(ApiKeyScreen), findsOneWidget);
    });
  });

  group('TwoFactorScreen', () {
    Future<void> reachTwoFactor(WidgetTester tester) async {
      repository.twoFactorEnabled = true;
      await tester.pumpWidget(_harness(overrides: overrides()));
      await prepareServer(tester);
      await submitCredentials(tester);
      expect(find.byType(TwoFactorScreen), findsOneWidget);
    }

    testWidgets('auto-submits on the 6th digit', (tester) async {
      await reachTwoFactor(tester);
      await tester.enterText(find.byType(TextField), '123456');
      await tester.pumpAndSettle();
      expect(repository.lastOtpCode, '123456');
      expect(repository.log, contains('login'));
    });

    testWidgets('rejected code shows inline error and clears the field', (
      tester,
    ) async {
      await reachTwoFactor(tester);
      repository.verifyFailure = const AuthFailure(
        message: 'That code was not accepted.',
        kind: AuthFailureKind.invalidTwoFactorCode,
      );
      await tester.enterText(find.byType(TextField), '000000');
      await tester.pumpAndSettle();
      expect(find.textContaining('not accepted'), findsOneWidget);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller?.text, isEmpty);
      expect(find.byType(TwoFactorScreen), findsOneWidget);
    });
  });

  group('ApiKeyScreen', () {
    testWidgets('rejected key shows inline error, keeps key, clears '
        'secret', (tester) async {
      await tester.pumpWidget(
        _harness(overrides: overrides(), initialLocation: Routes.apiKeyLogin),
      );
      await prepareServer(tester, on: ApiKeyScreen);
      repository.apiKeyFailure = const AuthFailure(
        message: 'That API key and secret were not accepted.',
        kind: AuthFailureKind.invalidCredentials,
      );

      await signInWithKey(tester);

      expect(find.textContaining('not accepted'), findsOneWidget);
      final keyField = tester.widget<TextField>(
        find.widgetWithText(TextField, 'API key'),
      );
      expect(keyField.controller?.text, 'key-abc');
      final secretField = tester.widget<TextField>(
        find.widgetWithText(TextField, 'API secret'),
      );
      expect(secretField.controller?.text, isEmpty);
      // No dialog, no crash (SPEC §11).
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('valid key signs in and persists the profile', (tester) async {
      await tester.pumpWidget(
        _harness(overrides: overrides(), initialLocation: Routes.apiKeyLogin),
      );
      await prepareServer(tester, on: ApiKeyScreen);

      await signInWithKey(tester);

      expect(store.stored?.apiKey, 'key-abc');
      expect(store.stored?.apiSecret, 'secret-def');
    });

    testWidgets('shows the session-expired banner after auto sign-out', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(overrides: overrides(), initialLocation: Routes.apiKeyLogin),
      );
      final context = tester.element(find.byType(ApiKeyScreen));
      ProviderScope.containerOf(
        context,
      ).read(sessionExpiredProvider.notifier).flag();
      await tester.pumpAndSettle();
      expect(find.textContaining('session is no longer valid'), findsOneWidget);
    });

    testWidgets('back button returns to the login screen', (tester) async {
      await tester.pumpWidget(
        _harness(overrides: overrides(), initialLocation: Routes.apiKeyLogin),
      );
      await prepareServer(tester, on: ApiKeyScreen);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
    });
  });

  group('TeamPickerScreen', () {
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

    testWidgets('lists teams and completes on tap (password path)', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(overrides: overrides()));
      await prepareServer(tester);
      await submitCredentials(tester);

      expect(find.byType(TeamPickerScreen), findsOneWidget);
      expect(find.text('Acme'), findsOneWidget);
      expect(find.text('Globex'), findsOneWidget);

      await tester.tap(find.text('Globex'));
      // pump (not settle): once authenticated the picker shows a spinner
      // until the real app router redirects, which this harness omits.
      await tester.pump();
      await tester.pump();
      expect(store.stored?.team, 'team-2');
    });

    testWidgets('completes on tap (API-key path)', (tester) async {
      await tester.pumpWidget(
        _harness(overrides: overrides(), initialLocation: Routes.apiKeyLogin),
      );
      await prepareServer(tester, on: ApiKeyScreen);
      await signInWithKey(tester);

      expect(find.byType(TeamPickerScreen), findsOneWidget);
      await tester.tap(find.text('Globex'));
      await tester.pump();
      await tester.pump();
      expect(store.stored?.team, 'team-2');
    });

    testWidgets('back returns to the password screen for password sign-ins', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(overrides: overrides()));
      await prepareServer(tester);
      await submitCredentials(tester);
      expect(find.byType(TeamPickerScreen), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
    });

    testWidgets('back returns to the API-key screen for key sign-ins', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(overrides: overrides(), initialLocation: Routes.apiKeyLogin),
      );
      await prepareServer(tester, on: ApiKeyScreen);
      await signInWithKey(tester);
      expect(find.byType(TeamPickerScreen), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(ApiKeyScreen), findsOneWidget);
    });
  });

  group('signup prefill from the lead wizard', () {
    testWidgets('email screen prefills the captured lead email', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          overrides: [
            ...overrides(),
            leadControllerProvider.overrideWith(_LeadWithEmail.new),
          ],
          initialLocation: Routes.signupEmail,
        ),
      );
      await tester.pumpAndSettle();

      final emailField = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Email'),
      );
      expect(emailField.controller?.text, 'jane@lead.example');
    });

    testWidgets('email screen stays empty when the lead was skipped', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          overrides: [
            ...overrides(),
            leadControllerProvider.overrideWith(_SkippedLead.new),
          ],
          initialLocation: Routes.signupEmail,
        ),
      );
      await tester.pumpAndSettle();

      final emailField = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Email'),
      );
      expect(emailField.controller?.text, isEmpty);
    });

    testWidgets('details screen splits the lead name into first and last', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          overrides: [
            ...overrides(),
            leadControllerProvider.overrideWith(_LeadWithEmail.new),
          ],
          initialLocation: Routes.signupDetails,
        ),
      );
      await tester.pumpAndSettle();

      final first = tester.widget<TextField>(
        find.widgetWithText(TextField, 'First name'),
      );
      expect(first.controller?.text, 'Jane');
      final last = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Last name (optional)'),
      );
      expect(last.controller?.text, 'Doe');
    });
  });

  group('signup exchange-failure retarget', () {
    testWidgets('lands on the API-key screen with the server primed', (
      tester,
    ) async {
      repository.exchangeFailure = const TokenExchangeFailure(
        message:
            'Your account was created, but the server would not issue an '
            'API token. Finish signing in with an API key.',
      );
      await tester.pumpWidget(
        _harness(overrides: overrides(), initialLocation: Routes.signupDetails),
      );
      final context = tester.element(find.byType(SignupDetailsScreen));
      final container = ProviderScope.containerOf(context);
      final signup = container.read(signupFlowControllerProvider.notifier);
      await signup.submitEmail('jane@example.com');
      await signup.submitOtp('123456');
      await signup.submitDetails(
        firstName: 'Jane',
        password: 'hunter2',
        country: 'India',
      );
      await tester.pumpAndSettle();

      expect(find.text('Your account was created'), findsOneWidget);
      await tester.tap(
        find.widgetWithText(FilledButton, 'Sign in with an API key'),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ApiKeyScreen), findsOneWidget);
      final authState = container.read(authFlowControllerProvider);
      expect(authState, isA<ServerReady>());
      expect((authState as ServerReady).serverUrl, kDefaultServerUrl);

      // No 'Pick a server first.' dead end — key entry completes right away.
      await signInWithKey(tester);
      expect(store.stored?.apiKey, 'key-abc');
    });
  });
}
