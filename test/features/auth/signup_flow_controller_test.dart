import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/di/providers.dart';
import 'package:presspilot/core/errors/failure.dart';
import 'package:presspilot/core/settings/app_settings.dart';
import 'package:presspilot/features/auth/application/auth_flow_controller.dart';
import 'package:presspilot/features/auth/application/signup_flow_controller.dart';
import 'package:presspilot/features/auth/application/signup_flow_state.dart';

import '../notifications/notification_optin_test.dart'
    show InMemorySettingsStore;
import 'fakes.dart';

void main() {
  late FakeAuthRepository repository;
  late InMemoryCredentialStore store;
  late InMemorySettingsStore settingsStore;
  late ProviderContainer container;

  setUp(() {
    repository = FakeAuthRepository(serverUrl: 'https://cloud.frappe.io');
    store = InMemoryCredentialStore();
    settingsStore = InMemorySettingsStore();
    container = ProviderContainer(
      overrides: [
        authRepositoryFactoryProvider.overrideWithValue((_) => repository),
        credentialStoreProvider.overrideWithValue(store),
        settingsStoreProvider.overrideWithValue(settingsStore),
      ],
    );
    addTearDown(container.dispose);
  });

  SignupFlowController notifier() =>
      container.read(signupFlowControllerProvider.notifier);

  SignupFlowState state() => container.read(signupFlowControllerProvider);

  Future<void> reachDetails() async {
    await notifier().submitEmail('new@example.com');
    expect(state(), isA<AwaitingOtp>());
    await notifier().submitOtp('123456');
    expect(state(), isA<CollectingDetails>());
  }

  Future<void> submitValidDetails() => notifier().submitDetails(
    firstName: 'Jane',
    lastName: 'Doe',
    password: 'correct horse battery staple',
    country: 'India',
  );

  group('email step', () {
    test('starts idle', () {
      expect(state(), isA<SignupIdle>());
    });

    test('valid email → AwaitingOtp with the account request', () async {
      await notifier().submitEmail('new@example.com');
      final current = state();
      expect(current, isA<AwaitingOtp>());
      expect((current as AwaitingOtp).email, 'new@example.com');
      expect(current.resendAvailableAt, isNotNull);
      expect(repository.lastSignupEmail, 'new@example.com');
    });

    test(
      'already-registered rejection is flagged for "sign in instead"',
      () async {
        repository.signupFailure = const ValidationFailure(
          message: 'Account new@example.com is already registered',
        );
        await notifier().submitEmail('new@example.com');
        final current = state();
        expect(current, isA<SignupEmailRejected>());
        expect((current as SignupEmailRejected).alreadyRegistered, isTrue);
      },
    );

    test('other rejections are not flagged as registered', () async {
      repository.signupFailure = const NetworkFailure();
      await notifier().submitEmail('new@example.com');
      final current = state();
      expect(current, isA<SignupEmailRejected>());
      expect((current as SignupEmailRejected).alreadyRegistered, isFalse);
    });
  });

  group('otp step', () {
    test('valid code → CollectingDetails with countries loaded', () async {
      await notifier().submitEmail('new@example.com');
      await notifier().submitOtp('123456');
      final current = state();
      expect(current, isA<CollectingDetails>());
      expect((current as CollectingDetails).requestKey, 'request-key-1');
      expect(current.settings.countries, contains('India'));
      expect(repository.lastOtp, '123456');
    });

    test('invalid code → OtpRejected, retry still possible', () async {
      await notifier().submitEmail('new@example.com');
      repository.otpFailure = const ValidationFailure(message: 'Invalid OTP');
      await notifier().submitOtp('000000');
      expect(state(), isA<OtpRejected>());

      repository.otpFailure = null;
      await notifier().submitOtp('123456');
      expect(state(), isA<CollectingDetails>());
    });

    test('resend failure keeps the flow on the OTP screen', () async {
      await notifier().submitEmail('new@example.com');
      repository.resendFailure = const ValidationFailure(
        message: 'Please wait for 30 seconds before requesting a new OTP',
      );
      await notifier().resendOtp();
      expect(state(), isA<AwaitingOtp>());
    });
  });

  group('details step', () {
    test('happy path signs the fresh account straight in', () async {
      await reachDetails();
      await submitValidDetails();

      expect(state(), isA<SignupAuthenticated>());
      expect(repository.lastSetupKey, 'request-key-1');
      expect(repository.lastSetupCountry, 'India');
      expect(
        repository.log,
        containsAllInOrder(['setupAccount', 'exchangeToken', 'fetchAccount']),
      );
      expect(store.stored?.apiKey, 'key123');
      expect(store.stored?.team, 'team-1');
      expect(container.read(warmupPendingProvider), isTrue);
      // The fresh account is queued for the one-time Reformiqo partner
      // consent sheet (PartnerConsentController shows it on first landing).
      // The key carries the account payload's email, not the typed one.
      expect(
        settingsStore.stored?.partnerPromptPendingAccounts,
        contains('https://cloud.frappe.io|jane@example.com'),
      );
    });

    test('setup rejection stays on the details screen with context', () async {
      await reachDetails();
      repository.setupFailure = const ValidationFailure(
        message: 'Password is too weak',
      );
      await submitValidDetails();

      final current = state();
      expect(current, isA<SetupRejected>());
      expect((current as SetupRejected).requestKey, 'request-key-1');
      expect(current.settings.countries, isNotEmpty);
      expect(store.stored, isNull);

      // Retrying after fixing the input works from the rejected state.
      repository.setupFailure = null;
      await submitValidDetails();
      expect(state(), isA<SignupAuthenticated>());
    });

    test(
      'missing exchange endpoint → SignupExchangeFailed, no profile',
      () async {
        await reachDetails();
        repository.exchangeReturnsNull = true;
        await submitValidDetails();

        expect(state(), isA<SignupExchangeFailed>());
        expect(store.stored, isNull);
        expect(container.read(warmupPendingProvider), isFalse);
      },
    );

    test('exchange failure → SignupExchangeFailed with the failure', () async {
      await reachDetails();
      repository.exchangeFailure = const TokenExchangeFailure(
        message: 'no session',
      );
      await submitValidDetails();

      final current = state();
      expect(current, isA<SignupExchangeFailed>());
      expect(
        (current as SignupExchangeFailed).failure,
        isA<TokenExchangeFailure>(),
      );
      expect(store.stored, isNull);
      expect(container.read(warmupPendingProvider), isFalse);
    });
  });

  test('reset returns to idle', () async {
    await notifier().submitEmail('new@example.com');
    notifier().reset();
    expect(state(), isA<SignupIdle>());
  });
}
