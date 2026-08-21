import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/notifications/alert_engine.dart';

void main() {
  group('diffFleet', () {
    test('first run (null previous) never alerts', () {
      expect(diffFleet(null, {'a.frappe.cloud': 'Broken'}), isEmpty);
    });

    test('no change → no alerts', () {
      final fleet = {'a.frappe.cloud': 'Active', 'b.frappe.cloud': 'Broken'};
      expect(diffFleet(fleet, Map.of(fleet)), isEmpty);
    });

    test('Active → Broken alerts, not a recovery', () {
      final alerts = diffFleet(
        {'a.frappe.cloud': 'Active'},
        {'a.frappe.cloud': 'Broken'},
      );
      expect(alerts, hasLength(1));
      expect(alerts.single.site, 'a.frappe.cloud');
      expect(alerts.single.isRecovery, isFalse);
      expect(alerts.single.title, 'Site broken');
    });

    test('Broken → Active raises recovery', () {
      final alerts = diffFleet(
        {'a.frappe.cloud': 'Broken'},
        {'a.frappe.cloud': 'Active'},
      );
      expect(alerts.single.isRecovery, isTrue);
    });

    test('transient transitions (deploy churn) are silent', () {
      final alerts = diffFleet(
        {'a.frappe.cloud': 'Active', 'b.frappe.cloud': 'Updating'},
        {'a.frappe.cloud': 'Updating', 'b.frappe.cloud': 'Active'},
      );
      expect(alerts, isEmpty);
    });

    test('new and disappeared sites are silent', () {
      final alerts = diffFleet(
        {'gone.frappe.cloud': 'Active'},
        {'new.frappe.cloud': 'Active'},
      );
      expect(alerts, isEmpty);
    });

    test('Active → Suspended and Active → Inactive alert', () {
      final alerts = diffFleet(
        {'a.io': 'Active', 'b.io': 'Active'},
        {'a.io': 'Suspended', 'b.io': 'Inactive'},
      );
      expect(alerts.map((a) => a.title), [
        'Site suspended',
        'Site inactive',
      ]);
    });
  });

  group('sentinelUpdate', () {
    test('first failure counts but does not alert', () {
      final v = sentinelUpdate(previousFailures: 0, reachable: false);
      expect(v.failureCount, 1);
      expect(v.alertUnreachable, isFalse);
      expect(v.alertRecovered, isFalse);
    });

    test('second consecutive failure alerts exactly once', () {
      final second = sentinelUpdate(previousFailures: 1, reachable: false);
      expect(second.failureCount, 2);
      expect(second.alertUnreachable, isTrue);

      final third = sentinelUpdate(previousFailures: 2, reachable: false);
      expect(third.failureCount, 3);
      expect(third.alertUnreachable, isFalse, reason: 'no repeat paging');
    });

    test('recovery alerts only after the threshold was crossed', () {
      final afterPaging = sentinelUpdate(previousFailures: 3, reachable: true);
      expect(afterPaging.failureCount, 0);
      expect(afterPaging.alertRecovered, isTrue);

      final blip = sentinelUpdate(previousFailures: 1, reachable: true);
      expect(blip.alertRecovered, isFalse, reason: 'one blip never paged');
    });
  });
}
