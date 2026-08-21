import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/router/app_router.dart';
import 'package:presspilot/core/router/routes.dart';

/// Covers the first-launch gate: splash → onboarding → welcome → sign-in,
/// plus the signed-in shortcut and the anti-flash loading behaviour.
void main() {
  String? redirect({
    bool authLoading = false,
    bool seenLoading = false,
    bool signedIn = false,
    bool onboardingSeen = true,
    bool warmupPending = false,
    required String location,
  }) => resolveBootRedirect(
    authLoading: authLoading,
    seenLoading: seenLoading,
    signedIn: signedIn,
    onboardingSeen: onboardingSeen,
    location: location,
    warmupPending: warmupPending,
  );

  group('while a boot future is loading', () {
    test('stays put on a pre-login route (no /splash flicker)', () {
      expect(redirect(authLoading: true, location: Routes.splash), isNull);
      expect(redirect(seenLoading: true, location: Routes.onboarding), isNull);
      expect(redirect(seenLoading: true, location: Routes.welcome), isNull);
    });

    test('parks a deep route on /splash until boot resolves', () {
      expect(
        redirect(authLoading: true, location: Routes.dashboard),
        Routes.splash,
      );
    });
  });

  group('signed out, first launch (onboarding not seen)', () {
    test('forces the intro from anywhere', () {
      expect(
        redirect(onboardingSeen: false, location: Routes.splash),
        Routes.onboarding,
      );
      expect(
        redirect(onboardingSeen: false, location: Routes.welcome),
        Routes.onboarding,
      );
    });

    test('lets the intro itself render', () {
      expect(
        redirect(onboardingSeen: false, location: Routes.onboarding),
        isNull,
      );
    });
  });

  group('signed out, onboarding already seen', () {
    test('splash and finished onboarding both fall through to welcome', () {
      expect(redirect(location: Routes.splash), Routes.welcome);
      expect(redirect(location: Routes.onboarding), Routes.welcome);
    });

    test('stays within the welcome / sign-in flow', () {
      expect(redirect(location: Routes.welcome), isNull);
      expect(redirect(location: Routes.serverUrl), isNull);
      expect(redirect(location: Routes.login), isNull);
      expect(redirect(location: Routes.twoFactor), isNull);
      expect(redirect(location: Routes.apiKeyLogin), isNull);
    });

    test('stays within the signup flow', () {
      expect(redirect(location: Routes.signupEmail), isNull);
      expect(redirect(location: Routes.signupOtp), isNull);
      expect(redirect(location: Routes.signupDetails), isNull);
    });

    test('bounces a protected route back to welcome', () {
      expect(redirect(location: Routes.dashboard), Routes.welcome);
    });
  });

  group('signed in', () {
    test('leaves pre-login routes for the dashboard', () {
      expect(
        redirect(signedIn: true, location: Routes.splash),
        Routes.dashboard,
      );
      expect(
        redirect(signedIn: true, location: Routes.welcome),
        Routes.dashboard,
      );
      expect(
        redirect(signedIn: true, location: Routes.onboarding),
        Routes.dashboard,
      );
    });

    test('stays on in-app routes', () {
      expect(redirect(signedIn: true, location: Routes.dashboard), isNull);
      expect(redirect(signedIn: true, location: Routes.sites), isNull);
    });
  });

  group('fresh sign-in warmup', () {
    test('routes a fresh sign-in through the setup screen', () {
      expect(
        redirect(signedIn: true, warmupPending: true, location: Routes.login),
        Routes.setup,
      );
      expect(
        redirect(
          signedIn: true,
          warmupPending: true,
          location: Routes.apiKeyLogin,
        ),
        Routes.setup,
      );
      expect(
        redirect(signedIn: true, warmupPending: true, location: Routes.splash),
        Routes.setup,
      );
    });

    test('routes a fresh signup through the setup screen too', () {
      expect(
        redirect(
          signedIn: true,
          warmupPending: true,
          location: Routes.signupDetails,
        ),
        Routes.setup,
      );
    });

    test('stays on the setup screen while warming', () {
      expect(
        redirect(signedIn: true, warmupPending: true, location: Routes.setup),
        isNull,
      );
    });

    test(
      'cold-boot restore (no warmup pending) skips straight to dashboard',
      () {
        expect(
          redirect(signedIn: true, location: Routes.splash),
          Routes.dashboard,
        );
      },
    );
  });
}
