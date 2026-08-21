import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/notifications/push_events.dart';

void main() {
  group('eventsForGroups', () {
    test('all groups cover all events, in kPushEvents order', () {
      expect(eventsForGroups({...PushEventGroup.values}), kPushEvents);
    });

    test('order is stable regardless of selection order', () {
      expect(
        eventsForGroups({PushEventGroup.planChanges, PushEventGroup.deploys}),
        [
          'Site Plan Change',
          'Bench Deploy Status Update',
          'Bench Status Update',
        ],
      );
    });

    test('empty selection maps to no events', () {
      expect(eventsForGroups(const {}), isEmpty);
    });

    test('every group maps to known events', () {
      for (final group in PushEventGroup.values) {
        expect(kPushEventGroups[group], isNotEmpty);
        for (final event in kPushEventGroups[group]!) {
          expect(kPushEvents, contains(event));
        }
      }
    });
  });

  group('resolvePushEvents', () {
    test('empty means never customized: everything', () {
      expect(resolvePushEvents(const []), kPushEvents);
    });

    test('a stored subset resolves to itself', () {
      expect(
        resolvePushEvents(const ['Site Plan Change', 'Site Status Update']),
        ['Site Status Update', 'Site Plan Change'],
      );
    });

    test('unknown or stale names are dropped', () {
      expect(resolvePushEvents(const ['Site Status Update', 'Removed Event']), [
        'Site Status Update',
      ]);
    });
  });
}
