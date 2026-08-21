import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/app.dart';
import 'package:presspilot/core/di/providers.dart';
import 'package:presspilot/core/settings/app_settings.dart';
import 'package:presspilot/core/storage/connection_profile.dart';
import 'package:presspilot/core/storage/credential_store.dart';
import 'package:presspilot/features/auth/presentation/welcome_screen.dart';
import 'package:presspilot/features/onboarding/presentation/onboarding_screen.dart';

class _EmptyCredentialStore extends CredentialStore {
  @override
  Future<List<ConnectionProfile>> readProfiles() async => const [];

  @override
  Future<ConnectionProfile?> readActiveProfile() async => null;
}

void main() {
  testWidgets('signed out with onboarding seen boots to the Welcome screen', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          credentialStoreProvider.overrideWithValue(_EmptyCredentialStore()),
          onboardingSeenProvider.overrideWith((ref) => true),
        ],
        child: const PressPilotApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(WelcomeScreen), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets('signed out on first launch boots to the Onboarding intro', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          credentialStoreProvider.overrideWithValue(_EmptyCredentialStore()),
          onboardingSeenProvider.overrideWith((ref) => false),
        ],
        child: const PressPilotApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingScreen), findsOneWidget);
    expect(find.text('Welcome to PressPilot'), findsOneWidget);
  });
}
