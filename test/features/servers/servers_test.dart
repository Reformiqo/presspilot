import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/features/servers/domain/server_models.dart';

void main() {
  group('ServerRow parsing (press.api.server.all shape, API_MAP §11.1)', () {
    test('parses a realistic row', () {
      final server = ServerRow.fromJson({
        'name': 'f12-mumbai.frappe.cloud',
        'title': 'Prod app server',
        'status': 'Active',
        'creation': '2026-01-01 00:00:00',
        'cluster': 'Mumbai',
        'region_info': {'title': 'Mumbai', 'image': '/img/in.png'},
        'plan': {'plan_title': 'USD 100/mo', 'price_usd': 100},
      });
      expect(server.displayName, 'Prod app server');
      expect(server.regionTitle, 'Mumbai');
      expect(server.planTitle, 'USD 100/mo');
      expect(server.isDatabaseServer, isFalse);
    });

    test('tolerates nulls and flags database servers', () {
      final server = ServerRow.fromJson({
        'name': 'm12-mumbai.frappe.cloud',
        'plan': null,
        'region_info': null,
      });
      expect(server.displayName, 'm12-mumbai.frappe.cloud');
      expect(server.planTitle, isEmpty);
      expect(server.isDatabaseServer, isTrue);
    });
  });

  group('ServerUsage parsing (API_MAP §11.4)', () {
    test('parses numbers and strings', () {
      final usage = ServerUsage.fromJson({
        'disk': 42.5,
        'memory': '2048',
        'free_memory': 1073741824,
        'vcpu': 0.35,
      });
      expect(usage.disk, 42.5);
      expect(usage.memory, 2048);
      expect(usage.vcpu, closeTo(0.35, 0.001));
    });

    test('empty payload is all zeros', () {
      final usage = ServerUsage.fromJson(const {});
      expect(usage.disk, 0);
      expect(usage.vcpu, 0);
    });
  });

  group('ServerAnalytics parsing (API_MAP §11.5)', () {
    test('parses datasets with null-safe values', () {
      final analytics = ServerAnalytics.fromJson({
        'datasets': [
          {
            'name': 'idle',
            'values': [1, 2.5, null, 4],
          },
          {
            'name': 'user',
            'values': [0.1, 0.2, 0.3, 0.4],
          },
        ],
        'labels': ['2026-07-15 10:00', '2026-07-15 11:00'],
      });
      expect(analytics.datasets, hasLength(2));
      expect(analytics.datasets.first.values, [1, 2.5, 0, 4]);
      expect(analytics.labels, hasLength(2));
    });
  });

  group('PlayDetail parsing (API_MAP §11.6)', () {
    test('parses steps with output', () {
      final play = PlayDetail.fromJson({
        'name': 'PLAY-0001',
        'play': 'Reboot Server',
        'status': 'Success',
        'creation': '2026-07-15 09:00:00',
        'duration': '0:00:42',
        'steps': [
          {
            'task': 'Reboot',
            'status': 'Success',
            'duration': '0:00:40',
            'output': 'rebooted',
          },
        ],
      });
      expect(play.steps.single.task, 'Reboot');
      expect(play.steps.single.output, 'rebooted');
    });
  });
}
