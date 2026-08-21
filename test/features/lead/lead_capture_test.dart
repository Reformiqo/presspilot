import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:presspilot/core/router/routes.dart';
import 'package:presspilot/core/settings/app_settings.dart';
import 'package:presspilot/core/theme/app_theme.dart';
import 'package:presspilot/features/auth/presentation/welcome_screen.dart';
import 'package:presspilot/features/lead/application/lead_providers.dart';
import 'package:presspilot/features/lead/data/lead_store.dart';
import 'package:presspilot/features/lead/data/lead_submitter.dart';
import 'package:presspilot/features/lead/domain/lead_profile.dart';
import 'package:presspilot/features/lead/presentation/wizard/lead_wizard_screen.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart' show Override;

class InMemoryLeadStore extends LeadStore {
  LeadProfile? stored;

  @override
  Future<LeadProfile?> read() async => stored;

  @override
  Future<void> write(LeadProfile profile) async {
    stored = profile;
  }
}

class RecordingLeadSubmitter implements LeadSubmitter {
  RecordingLeadSubmitter({this.result = true});

  final bool result;
  final List<LeadProfile> submitted = [];

  @override
  Future<bool> submit(LeadProfile profile) async {
    submitted.add(profile);
    return result;
  }
}

/// Keeps the Settings notifier's async hydration off the secure-storage
/// plugin channel (unavailable in widget tests).
class _FakeSettingsStore extends SettingsStore {
  @override
  Future<AppSettings> read() async => const AppSettings();

  @override
  Future<void> write(AppSettings settings) async {}
}

class _SkippedLead extends LeadController {
  @override
  Future<LeadProfile?> build() async =>
      const LeadProfile(name: '', email: '', skipped: true);
}

class _FilledLead extends LeadController {
  @override
  Future<LeadProfile?> build() async => const LeadProfile(
    name: 'Jane Doe',
    email: 'jane@lead.example',
    phone: '+1 555 0100',
    company: 'Acme',
    designation: 'CTO',
    personaType: 'Frappe Partner',
    heardFrom: 'LinkedIn',
  );
}

class _FilledSignupLead extends LeadController {
  @override
  Future<LeadProfile?> build() async => const LeadProfile(
    name: 'Jane Doe',
    email: 'jane@lead.example',
    phone: '+1 555 0100',
    company: 'Acme',
    designation: 'CTO',
    personaType: 'Frappe Partner',
    heardFrom: 'LinkedIn',
    intent: LeadIntent.signup,
  );
}

/// A pre-required-answers record: attribution was skipped back when the
/// wizard allowed it, so the wizard must run again.
class _IncompleteLead extends LeadController {
  @override
  Future<LeadProfile?> build() async => const LeadProfile(
    name: 'Jane Doe',
    email: 'jane@lead.example',
    phone: '+1 555 0100',
    company: 'Acme',
    designation: 'CTO',
  );
}

Widget _harness({
  required List<Override> overrides,
  String initialLocation = Routes.profileCapture,
}) {
  final router = GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: Routes.welcome,
        builder: (context, state) => const WelcomeScreen(),
      ),
      GoRoute(
        path: Routes.profileCapture,
        // Mirrors production: the intent rides in as a query parameter.
        builder: (context, state) => LeadWizardScreen(
          intent: LeadIntent.fromWire(state.uri.queryParameters['intent']),
        ),
      ),
      GoRoute(
        path: Routes.serverUrl,
        builder: (context, state) => const Scaffold(body: Text('server-step')),
      ),
      GoRoute(
        path: Routes.signupEmail,
        builder: (context, state) => const Scaffold(body: Text('signup-step')),
      ),
    ],
  );
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp.router(theme: AppTheme.light(), routerConfig: router),
  );
}

void main() {
  late InMemoryLeadStore store;
  late RecordingLeadSubmitter submitter;

  setUp(() {
    store = InMemoryLeadStore();
    submitter = RecordingLeadSubmitter();
  });

  List<Override> overrides() => [
    leadStoreProvider.overrideWithValue(store),
    leadSubmitterProvider.overrideWithValue(submitter),
    settingsStoreProvider.overrideWithValue(_FakeSettingsStore()),
  ];

  Future<void> answerText(WidgetTester tester, String label, String value) async {
    await tester.enterText(find.widgetWithText(TextField, label), value);
    await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
    await tester.pumpAndSettle();
  }

  Future<void> pickChip(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  group('LeadWizardScreen', () {
    testWidgets('walks all seven questions and syncs the full lead', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(overrides: overrides()));
      await tester.pumpAndSettle();

      expect(find.text('What should PressPilot call you?'), findsOneWidget);
      expect(find.text('Your good name'), findsOneWidget);
      await answerText(tester, 'Full name', 'Jane Doe');

      // Name personalizes the next question.
      expect(
        find.text('Nice to meet you, Jane! Where can we reach you?'),
        findsOneWidget,
      );
      await answerText(tester, 'Email', 'jane@example.com');

      await answerText(tester, 'Phone', '+1 555 0100');
      await answerText(tester, 'Company', 'Acme');

      // Chip steps auto-advance on selection.
      expect(find.text("What's your role in the team?"), findsOneWidget);
      await pickChip(tester, 'CTO / Tech Lead');

      expect(find.text('How do you know Frappe?'), findsOneWidget);
      await pickChip(tester, 'Frappe Cloud Customer');

      expect(
        find.text('Last one — how did you find PressPilot?'),
        findsOneWidget,
      );
      await pickChip(tester, 'Google Search');

      // Finish step: save fires once from the CTA.
      expect(find.text("You're all set, Jane!"), findsOneWidget);
      expect(store.stored, isNull);
      await tester.tap(
        find.widgetWithText(FilledButton, 'Connect my server'),
      );
      await tester.pumpAndSettle();

      expect(find.text('server-step'), findsOneWidget);
      final stored = store.stored;
      expect(stored, isNotNull);
      expect(stored!.name, 'Jane Doe');
      expect(stored.email, 'jane@example.com');
      expect(stored.phone, '+1 555 0100');
      expect(stored.company, 'Acme');
      expect(stored.designation, 'CTO / Tech Lead');
      expect(stored.personaType, 'Frappe Cloud Customer');
      expect(stored.heardFrom, 'Google Search');
      expect(stored.synced, isTrue);
      expect(submitter.submitted, hasLength(1));
    });

    testWidgets('signup intent flips the finish CTA and hands over to '
        'account creation', (tester) async {
      await tester.pumpWidget(
        _harness(
          overrides: overrides(),
          initialLocation: Routes.profileCaptureFor('signup'),
        ),
      );
      await tester.pumpAndSettle();

      await answerText(tester, 'Full name', 'Jane Doe');
      await answerText(tester, 'Email', 'jane@example.com');
      await answerText(tester, 'Phone', '+1 555 0100');
      await answerText(tester, 'Company', 'Acme');
      await pickChip(tester, 'Developer');
      await pickChip(tester, 'Just exploring');
      await pickChip(tester, 'Google Search');

      expect(find.text('Connect my server'), findsNothing);
      await tester.tap(
        find.widgetWithText(FilledButton, 'Create my account'),
      );
      await tester.pumpAndSettle();

      expect(find.text('signup-step'), findsOneWidget);
      expect(store.stored?.intent, LeadIntent.signup);
      expect(submitter.submitted.single.intent, LeadIntent.signup);
    });

    testWidgets('validates name and email before advancing', (tester) async {
      await tester.pumpWidget(_harness(overrides: overrides()));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();
      expect(find.text('We need something to call you!'), findsOneWidget);

      await answerText(tester, 'Full name', 'Jane');
      await answerText(tester, 'Email', 'not-an-email');
      expect(find.text('Hmm, that email looks off'), findsOneWidget);
    });

    testWidgets('every question is required — no skip affordances anywhere', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(overrides: overrides()));
      await tester.pumpAndSettle();

      await answerText(tester, 'Full name', 'Jane Doe');
      await answerText(tester, 'Email', 'jane@example.com');

      // Phone: no skip button, and an empty submit is rejected.
      expect(find.text('Prefer to skip'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Enter your phone number'), findsOneWidget);
      await answerText(tester, 'Phone', '+1 555 0100');

      await answerText(tester, 'Company', 'Acme');
      await pickChip(tester, 'Developer');

      // Attribution chips: the quiet decline is gone.
      expect(find.text('How do you know Frappe?'), findsOneWidget);
      expect(find.text('Prefer not to say'), findsNothing);
      await pickChip(tester, 'Just exploring');

      expect(
        find.text('Last one — how did you find PressPilot?'),
        findsOneWidget,
      );
      expect(find.text('Prefer not to say'), findsNothing);
    });

    testWidgets('"Other" designation reveals a free-text answer', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(overrides: overrides()));
      await tester.pumpAndSettle();

      await answerText(tester, 'Full name', 'Jane Doe');
      await answerText(tester, 'Email', 'jane@example.com');
      await answerText(tester, 'Phone', '+1 555 0100');
      await answerText(tester, 'Company', 'Acme');

      await pickChip(tester, 'Other');
      await tester.enterText(
        find.widgetWithText(TextField, 'Tell us in your words'),
        'Product Manager',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();

      expect(find.text('How do you know Frappe?'), findsOneWidget);
      await pickChip(tester, 'Just exploring');
      await pickChip(tester, 'YouTube');
      await tester.tap(
        find.widgetWithText(FilledButton, 'Connect my server'),
      );
      await tester.pumpAndSettle();

      expect(store.stored?.designation, 'Product Manager');
    });

    testWidgets('back chevron returns to the previous question', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(overrides: overrides()));
      await tester.pumpAndSettle();

      await answerText(tester, 'Full name', 'Jane Doe');
      expect(
        find.text('Nice to meet you, Jane! Where can we reach you?'),
        findsOneWidget,
      );

      await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
      await tester.pumpAndSettle();

      expect(find.text('What should PressPilot call you?'), findsOneWidget);
      // The earlier answer is kept.
      final field = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Full name'),
      );
      expect(field.controller?.text, 'Jane Doe');
    });

    testWidgets('back chevron on the first question returns to Welcome', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(overrides: overrides()));
      await tester.pumpAndSettle();

      expect(find.text('What should PressPilot call you?'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
      await tester.pumpAndSettle();

      expect(find.byType(WelcomeScreen), findsOneWidget);
    });
  });

  group('LeadController', () {
    test('save keeps synced false when delivery fails', () async {
      submitter = RecordingLeadSubmitter(result: false);
      final container = ProviderContainer(overrides: overrides());
      addTearDown(container.dispose);

      await container
          .read(leadControllerProvider.notifier)
          .save(
            name: 'Jane',
            email: 'jane@example.com',
            phone: '+1 555 0100',
            company: 'Acme',
            designation: 'CTO',
            intent: LeadIntent.signin,
            personaType: 'Frappe Partner',
            heardFrom: 'LinkedIn',
          );

      expect(store.stored?.synced, isFalse);
      expect(store.stored?.personaType, 'Frappe Partner');
      expect(store.stored?.heardFrom, 'LinkedIn');
      expect(submitter.submitted, hasLength(1));
    });

    test('retrySyncIfPending flushes an unsynced profile at boot', () async {
      store.stored = const LeadProfile(
        name: 'Jane',
        email: 'jane@example.com',
        phone: '+1 555 0100',
        company: 'Acme',
        designation: 'CTO',
      );
      final container = ProviderContainer(overrides: overrides());
      addTearDown(container.dispose);

      await container
          .read(leadControllerProvider.notifier)
          .retrySyncIfPending();

      expect(submitter.submitted, hasLength(1));
      expect(store.stored?.synced, isTrue);
    });

    test('retrySyncIfPending never submits legacy skipped sentinels', () async {
      store.stored = const LeadProfile(name: '', email: '', skipped: true);
      final container = ProviderContainer(overrides: overrides());
      addTearDown(container.dispose);

      await container
          .read(leadControllerProvider.notifier)
          .retrySyncIfPending();

      expect(submitter.submitted, isEmpty);
    });

    group('ensureIntent', () {
      test('returns false without a usable lead', () async {
        final container = ProviderContainer(overrides: overrides());
        addTearDown(container.dispose);
        final controller = container.read(leadControllerProvider.notifier);

        expect(await controller.ensureIntent(LeadIntent.signup), isFalse);

        store.stored = const LeadProfile(name: '', email: '', skipped: true);
        container.invalidate(leadControllerProvider);
        expect(await controller.ensureIntent(LeadIntent.signup), isFalse);
        expect(submitter.submitted, isEmpty);
      });

      test('matching intent skips the wizard without a new record', () async {
        store.stored = const LeadProfile(
          name: 'Jane',
          email: 'jane@example.com',
          phone: '+1 555 0100',
          company: 'Acme',
          designation: 'CTO',
          personaType: 'Frappe Partner',
          heardFrom: 'LinkedIn',
          synced: true,
        );
        final container = ProviderContainer(overrides: overrides());
        addTearDown(container.dispose);

        final skip = await container
            .read(leadControllerProvider.notifier)
            .ensureIntent(LeadIntent.signin);

        expect(skip, isTrue);
        expect(submitter.submitted, isEmpty);
        expect(store.stored?.capturedAt, isNull);
      });

      test('changed intent re-logs the same answers under the new intent', () async {
        store.stored = const LeadProfile(
          name: 'Jane',
          email: 'jane@example.com',
          phone: '+1 555 0100',
          company: 'Acme',
          designation: 'CTO',
          personaType: 'Frappe Partner',
          heardFrom: 'LinkedIn',
          synced: true,
        );
        final container = ProviderContainer(overrides: overrides());
        addTearDown(container.dispose);

        final skip = await container
            .read(leadControllerProvider.notifier)
            .ensureIntent(LeadIntent.signup);
        // The Firestore submission is fired without blocking the caller.
        await pumpEventQueue();

        expect(skip, isTrue);
        expect(submitter.submitted.single.intent, LeadIntent.signup);
        expect(submitter.submitted.single.name, 'Jane');
        expect(submitter.submitted.single.heardFrom, 'LinkedIn');
        final stored = store.stored;
        expect(stored?.intent, LeadIntent.signup);
        expect(stored?.capturedAt, isNotNull);
        expect(stored?.synced, isTrue);
      });
    });
  });

  group('Welcome routing', () {
    testWidgets('legacy skipped lead is re-prompted for the profile', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          overrides: [
            ...overrides(),
            leadControllerProvider.overrideWith(_SkippedLead.new),
          ],
          initialLocation: Routes.welcome,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();

      expect(find.byType(LeadWizardScreen), findsOneWidget);
    });

    testWidgets('complete lead goes straight to the server step', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          overrides: [
            ...overrides(),
            leadControllerProvider.overrideWith(_FilledLead.new),
          ],
          initialLocation: Routes.welcome,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();

      expect(find.text('server-step'), findsOneWidget);
    });

    testWidgets('lead missing once-optional answers re-runs the wizard', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          overrides: [
            ...overrides(),
            leadControllerProvider.overrideWith(_IncompleteLead.new),
          ],
          initialLocation: Routes.welcome,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();

      expect(find.byType(LeadWizardScreen), findsOneWidget);
    });

    testWidgets('create account without a lead runs the wizard with signup '
        'intent', (tester) async {
      await tester.pumpWidget(
        _harness(overrides: overrides(), initialLocation: Routes.welcome),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(OutlinedButton, 'Create account'));
      await tester.pumpAndSettle();

      final wizard = tester.widget<LeadWizardScreen>(
        find.byType(LeadWizardScreen),
      );
      expect(wizard.intent, LeadIntent.signup);
    });

    testWidgets('create account with a signin lead skips the wizard and '
        're-logs the lead as signup', (tester) async {
      await tester.pumpWidget(
        _harness(
          overrides: [
            ...overrides(),
            leadControllerProvider.overrideWith(_FilledLead.new),
          ],
          initialLocation: Routes.welcome,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(OutlinedButton, 'Create account'));
      await tester.pumpAndSettle();

      expect(find.text('signup-step'), findsOneWidget);
      expect(submitter.submitted.single.intent, LeadIntent.signup);
      expect(store.stored?.intent, LeadIntent.signup);
    });

    testWidgets('sign in with a signup lead skips the wizard and re-logs '
        'the lead as signin', (tester) async {
      await tester.pumpWidget(
        _harness(
          overrides: [
            ...overrides(),
            leadControllerProvider.overrideWith(_FilledSignupLead.new),
          ],
          initialLocation: Routes.welcome,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();

      expect(find.text('server-step'), findsOneWidget);
      expect(submitter.submitted.single.intent, LeadIntent.signin);
    });
  });
}
