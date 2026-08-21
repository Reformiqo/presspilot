import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/features/sites/domain/site_models.dart';

void main() {
  group('SiteSummary parsing (press.api.site.all shape, API_MAP §4.1)', () {
    test('parses a realistic row', () {
      final site = SiteSummary.fromJson({
        'name': 'shop.frappe.cloud',
        'host_name': 'shop.example.com',
        'status': 'Active',
        'title': 'Shop',
        'group': 'bench-0001',
        'cluster': 'Mumbai',
        'version': 'Version 15',
        'server_region_info': {'title': 'Mumbai', 'image': '/img/in.png'},
        'plan': {'plan_title': 'USD 25/mo', 'price_usd': 25},
        'update_available': 1,
        'trial_end_date': null,
        'creation': '2026-01-01 00:00:00',
      });
      expect(site.displayName, 'shop.example.com');
      expect(site.status, 'Active');
      expect(site.plan, 'USD 25/mo');
      expect(site.regionInfo.title, 'Mumbai');
      expect(site.updateAvailable, isTrue);
      expect(site.isTrial, isFalse);
    });

    test('tolerates missing/odd fields', () {
      final site = SiteSummary.fromJson({'name': 'x.frappe.cloud'});
      expect(site.displayName, 'x.frappe.cloud');
      expect(site.status, 'Unknown');
      expect(site.plan, isEmpty);
      expect(site.updateAvailable, isFalse);

      final trialSite = SiteSummary.fromJson({
        'name': 'y.frappe.cloud',
        'trial_end_date': '2026-08-01',
        'plan': 'Trial',
        'update_available': true,
      });
      expect(trialSite.isTrial, isTrue);
      expect(trialSite.plan, 'Trial');
      expect(trialSite.updateAvailable, isTrue);
    });
  });

  group('SiteDetails parsing (press.api.site.get shape, API_MAP §4.2)', () {
    test('parses overview payload', () {
      final site = SiteDetails.fromJson({
        'name': 'shop.frappe.cloud',
        'host_name': 'shop.example.com',
        'status': 'Active',
        'group': 'bench-0001',
        'team': 'team@example.com',
        'server': 'f1-mumbai',
        'group_public': 0,
        'frappe_version': 'Version 15',
        'latest_frappe_version': 'Version 15',
        'server_region_info': {'title': 'Mumbai'},
        'site_migration': null,
        'version_upgrade': null,
        'info': {
          'created_on': '2026-01-15 10:00:00',
          'last_deployed': '2026-07-01 09:00:00',
          'auto_updates_enabled': 1,
        },
      });
      expect(site.displayName, 'shop.example.com');
      expect(site.info.autoUpdatesEnabled, isTrue);
      expect(site.hasBlockingOperation, isFalse);
    });

    test('flags in-flight migration', () {
      final site = SiteDetails.fromJson({
        'name': 'x',
        'site_migration': {'status': 'Running'},
      });
      expect(site.hasBlockingOperation, isTrue);
    });
  });

  group('SiteUpdateInfo parsing (check_for_updates shape)', () {
    test('parses app diffs', () {
      final info = SiteUpdateInfo.fromJson({
        'update_available': true,
        'apps': [
          {
            'app': 'frappe',
            'title': 'Frappe Framework',
            'current_hash': 'abcdef1234567890',
            'next_hash': '1234567890abcdef',
            'will_branch_change': false,
            'update_available': true,
          },
        ],
      });
      expect(info.updateAvailable, isTrue);
      expect(info.apps, hasLength(1));
      expect(info.apps.first.app, 'frappe');
      expect(info.apps.first.updateAvailable, isTrue);
    });
  });

  group('SitePlanUsage parsing', () {
    test('parses usage percentages and totals', () {
      final usage = SitePlanUsage.fromJson({
        'current_plan': {'plan_title': 'USD 25', 'cpu_time_per_day': 2},
        'usage_in_percent': {'cpu': 12.5, 'database': 30, 'disk': 8},
        'total_cpu_usage_hours': 0.42,
        'total_database_usage': 210,
        'max_database_usage': 1024,
        'total_storage_usage': 80,
        'max_storage_usage': 10240,
      });
      expect(usage.totalCpuUsageHours, closeTo(0.42, 0.001));
      expect(usage.usageInPercent['database'], 30);
      expect(usage.currentPlan?['plan_title'], 'USD 25');
    });
  });
}
