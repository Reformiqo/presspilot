import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/features/benches/domain/bench_tab_models.dart';

void main() {
  group('BenchVersion parsing (press.api.bench.versions, API_MAP §5.2)', () {
    test('parses deployed bench with nested sites', () {
      final version = BenchVersion.fromJson({
        'name': 'bench-0001-000123',
        'status': 'Active',
        'version': 'Version 15',
        'deployed_on': '2026-07-10 12:00:00',
        'sites': [
          {
            'name': 'shop.frappe.cloud',
            'status': 'Active',
            'cluster': 'Mumbai',
            'plan': {'plan_title': 'USD 25/mo'},
          },
        ],
      });
      expect(version.sites.single.name, 'shop.frappe.cloud');
      expect(version.sites.single.planTitle, 'USD 25/mo');
    });

    test('tolerates missing sites', () {
      final version = BenchVersion.fromJson({'name': 'bench-x'});
      expect(version.sites, isEmpty);
    });
  });

  group('BenchConfigEntry parsing (bench_config, API_MAP §5.2)', () {
    test('masks are recognized as secrets', () {
      final secret = BenchConfigEntry.fromJson({
        'key': 'mail_password',
        'value': '*******',
        'type': 'Password',
      });
      expect(secret.isSecret, isTrue);

      final plain = BenchConfigEntry.fromJson({
        'key': 'max_file_size',
        'value': '10485760',
        'type': 'Number',
      });
      expect(plain.isSecret, isFalse);
    });
  });

  group('BenchDependencies parsing (dependencies, API_MAP §5.2)', () {
    test('maps titles onto active dependencies', () {
      final deps = BenchDependencies.fromJson({
        'active_dependencies': [
          {'key': 'NODE_VERSION', 'value': '18.16.0'},
        ],
        'dependency_title': {'NODE_VERSION': 'NodeJS Version'},
        'update_available': false,
      });
      expect(deps.activeDependencies.single.value, '18.16.0');
      expect(deps.titleFor(deps.activeDependencies.single), 'NodeJS Version');
    });
  });

  group('BenchJobRow parsing (bench.jobs, API_MAP §5.2)', () {
    test('parses a job row', () {
      final job = BenchJobRow.fromJson({
        'name': 'JOB-0001',
        'job_type': 'Bench Restart',
        'status': 'Success',
        'creation': '2026-07-15 08:00:00',
        'duration': '0:00:12',
      });
      expect(job.jobType, 'Bench Restart');
      expect(job.duration, '0:00:12');
    });
  });
}
