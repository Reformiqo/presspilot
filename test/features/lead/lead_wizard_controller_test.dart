import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/features/lead/application/lead_providers.dart';
import 'package:presspilot/features/lead/application/lead_wizard_controller.dart';
import 'package:presspilot/features/lead/application/lead_wizard_state.dart';
import 'package:presspilot/features/lead/data/lead_store.dart';
import 'package:presspilot/features/lead/data/lead_submitter.dart';
import 'package:presspilot/features/lead/domain/lead_profile.dart';

class _InMemoryLeadStore extends LeadStore {
  LeadProfile? stored;

  @override
  Future<LeadProfile?> read() async => stored;

  @override
  Future<void> write(LeadProfile profile) async {
    stored = profile;
  }
}

class _RecordingSubmitter implements LeadSubmitter {
  final submitted = <LeadProfile>[];

  @override
  Future<bool> submit(LeadProfile profile) async {
    submitted.add(profile);
    return true;
  }
}

void main() {
  late _InMemoryLeadStore store;
  late _RecordingSubmitter submitter;
  late ProviderContainer container;

  setUp(() {
    store = _InMemoryLeadStore();
    submitter = _RecordingSubmitter();
    container = ProviderContainer(
      overrides: [
        leadStoreProvider.overrideWithValue(store),
        leadSubmitterProvider.overrideWithValue(submitter),
      ],
    );
    addTearDown(container.dispose);
  });

  LeadWizardController notifier() =>
      container.read(leadWizardControllerProvider.notifier);

  test('steps advance in order and finish is terminal', () {
    for (final expected in LeadWizardStep.values) {
      expect(container.read(leadWizardControllerProvider).step, expected);
      notifier().next();
    }
    // next() on finish stays put.
    expect(
      container.read(leadWizardControllerProvider).step,
      LeadWizardStep.finish,
    );
  });

  test('back() steps backward, keeps answers, refuses on the first step', () {
    expect(notifier().back(), isFalse);

    notifier().setName('Jane Doe');
    notifier().next();
    expect(
      container.read(leadWizardControllerProvider).step,
      LeadWizardStep.email,
    );
    expect(notifier().back(), isTrue);

    final state = container.read(leadWizardControllerProvider);
    expect(state.step, LeadWizardStep.name);
    expect(state.forward, isFalse);
    expect(state.name, 'Jane Doe');
  });

  test('firstName takes the first word of the name', () {
    notifier().setName('Jane  van Doe');
    expect(container.read(leadWizardControllerProvider).firstName, 'Jane');
  });

  test('submit saves the collected answers exactly once', () async {
    notifier()
      ..setName('Jane Doe')
      ..setEmail('jane@example.com')
      ..setPhone('+1 555 0100')
      ..setCompany('Acme')
      ..setDesignation('Developer')
      ..setPersonaType('Frappe Partner')
      ..setHeardFrom('LinkedIn');

    await notifier().submit();

    final stored = store.stored;
    expect(stored, isNotNull);
    expect(stored!.name, 'Jane Doe');
    expect(stored.email, 'jane@example.com');
    expect(stored.phone, '+1 555 0100');
    expect(stored.company, 'Acme');
    expect(stored.designation, 'Developer');
    expect(stored.personaType, 'Frappe Partner');
    expect(stored.heardFrom, 'LinkedIn');
    expect(stored.intent, LeadIntent.signin);
    expect(stored.synced, isTrue);
    expect(submitter.submitted, hasLength(1));
  });

  test('setIntent tags the saved lead with the signup journey', () async {
    notifier()
      ..setIntent(LeadIntent.signup)
      ..setName('Jane Doe')
      ..setEmail('jane@example.com')
      ..setPhone('+1 555 0100')
      ..setCompany('Acme')
      ..setDesignation('Developer');

    await notifier().submit();

    expect(store.stored?.intent, LeadIntent.signup);
    expect(submitter.submitted.single.intent, LeadIntent.signup);
  });

  test('prefill fills only provided, non-empty answers', () {
    notifier().prefill(
      name: 'Jane',
      email: 'jane@example.com',
      company: 'Acme',
      personaType: 'Frappe Partner',
      heardFrom: '',
    );
    final state = container.read(leadWizardControllerProvider);
    expect(state.name, 'Jane');
    expect(state.email, 'jane@example.com');
    expect(state.phone, isEmpty);
    expect(state.company, 'Acme');
    expect(state.designation, isEmpty);
    expect(state.personaType, 'Frappe Partner');
    expect(state.heardFrom, isNull);
  });
}
