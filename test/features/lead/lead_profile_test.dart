import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/features/lead/domain/lead_profile.dart';

void main() {
  group('LeadIntent', () {
    test('fromWire maps legacy/absent/unknown values to signin', () {
      expect(LeadIntent.fromWire(null), LeadIntent.signin);
      expect(LeadIntent.fromWire(''), LeadIntent.signin);
      expect(LeadIntent.fromWire('nonsense'), LeadIntent.signin);
      expect(LeadIntent.fromWire('signin'), LeadIntent.signin);
      expect(LeadIntent.fromWire('signup'), LeadIntent.signup);
    });
  });

  group('LeadProfile', () {
    test('fromJson without an intent key defaults to signin', () {
      final profile = LeadProfile.fromJson(const {
        'name': 'Jane',
        'email': 'jane@example.com',
      });
      expect(profile.intent, LeadIntent.signin);
    });

    test('intent round-trips through JSON', () {
      const original = LeadProfile(
        name: 'Jane Doe',
        email: 'jane@example.com',
        intent: LeadIntent.signup,
      );
      final restored = LeadProfile.fromJson(original.toJson());
      expect(restored.intent, LeadIntent.signup);
    });

    test('copyWith can flip the intent and preserves it by default', () {
      const profile = LeadProfile(name: 'Jane', email: 'j@e.com');
      expect(
        profile.copyWith(intent: LeadIntent.signup).intent,
        LeadIntent.signup,
      );
      expect(profile.copyWith(synced: true).intent, LeadIntent.signin);
    });

    test('firstName/lastName split on the first whitespace run', () {
      const jane = LeadProfile(name: 'Jane van Doe', email: '');
      expect(jane.firstName, 'Jane');
      expect(jane.lastName, 'van Doe');

      const single = LeadProfile(name: 'Jane', email: '');
      expect(single.firstName, 'Jane');
      expect(single.lastName, '');

      const messy = LeadProfile(name: '  Jane   Doe ', email: '');
      expect(messy.firstName, 'Jane');
      expect(messy.lastName, 'Doe');

      const empty = LeadProfile(name: '', email: '');
      expect(empty.firstName, '');
      expect(empty.lastName, '');
    });
  });
}
