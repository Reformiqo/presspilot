import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/notifications/background_notifications_worker.dart';
import 'package:presspilot/features/notifications/domain/notification_models.dart';

PressNotification _notification(String name, String creation) =>
    PressNotification(name: name, title: name, creation: creation);

void main() {
  group('newSince', () {
    test('first run (no marker) notifies nothing', () {
      final items = [
        _notification('a', '2026-07-16 10:00:00.000000'),
        _notification('b', '2026-07-16 09:00:00.000000'),
      ];
      expect(newSince(null, items), isEmpty);
    });

    test('returns only items newer than the marker, oldest first', () {
      // API order: newest first, like the backend returns.
      final items = [
        _notification('c', '2026-07-16 12:00:00.000000'),
        _notification('b', '2026-07-16 11:00:00.000000'),
        _notification('a', '2026-07-16 10:00:00.000000'),
      ];
      final fresh = newSince('2026-07-16 10:30:00.000000', items);
      expect(fresh.map((n) => n.name), ['b', 'c']);
    });

    test('marker equal to newest yields nothing', () {
      final items = [_notification('a', '2026-07-16 10:00:00.000000')];
      expect(newSince('2026-07-16 10:00:00.000000', items), isEmpty);
    });
  });
}
