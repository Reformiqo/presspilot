import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/network/frappe_api.dart';
import 'package:presspilot/features/sites/data/site_performance_repository.dart';
import 'package:presspilot/features/sites/data/sites_repository.dart';
import 'package:presspilot/features/sites/domain/site_config_models.dart';
import 'package:presspilot/features/sites/domain/site_history_models.dart';
import 'package:presspilot/features/sites/domain/site_log_models.dart';
import 'package:presspilot/features/sites/domain/site_performance_models.dart';

/// Records every wire call; frappe.handler expands `args` as **kwargs, so
/// these key names must match the Python signatures exactly (API_MAP §15).
class RecordingApi extends FrappeApi {
  RecordingApi() : super(Dio());

  final calls = <({String method, Map<String, dynamic>? args})>[];
  dynamic response = <Map<String, dynamic>>[];

  @override
  Future<dynamic> call(
    String method, {
    Map<String, dynamic>? args,
    bool idempotent = false,
    CancelToken? cancelToken,
  }) async {
    calls.add((method: method, args: args));
    return response;
  }
}

void main() {
  late RecordingApi api;
  late SitesRepository repository;

  setUp(() {
    api = RecordingApi();
    repository = SitesRepository(api);
  });

  group('Site config writes (API_MAP §15.1)', () {
    test('update_config wraps the pair in a config dict', () async {
      api.response = null;
      await repository.updateConfig('shop.frappe.cloud', {'max_file_size': 25});

      final call = api.calls.single;
      expect(call.method, 'press.api.client.run_doc_method');
      expect(call.args, {
        'dt': 'Site',
        'dn': 'shop.frappe.cloud',
        'method': 'update_config',
        'args': {
          'config': {'max_file_size': 25},
        },
      });
    });

    test('delete_config sends a bare key', () async {
      api.response = null;
      await repository.deleteConfig('shop.frappe.cloud', 'max_file_size');

      expect(api.calls.single.args, {
        'dt': 'Site',
        'dn': 'shop.frappe.cloud',
        'method': 'delete_config',
        'args': {'key': 'max_file_size'},
      });
    });
  });

  group('History list sources (API_MAP §15.2)', () {
    test('migrations read the Site Action doctype', () async {
      await repository.migrationsHistory('shop.frappe.cloud');

      final call = api.calls.single;
      expect(call.method, 'press.api.client.get_list');
      expect(call.args?['doctype'], 'Site Action');
      expect(call.args?['filters'], {'site': 'shop.frappe.cloud'});
    });

    test('updates history pulls the update_job link', () async {
      await repository.updatesHistory('shop.frappe.cloud');

      final call = api.calls.single;
      expect(call.args?['doctype'], 'Site Update');
      expect(call.args?['fields'], contains('update_job.end as updated_on'));
    });

    test('cancel_scheduled_update sends site_update', () async {
      api.response = null;
      await repository.cancelScheduledUpdate('shop.frappe.cloud', 'SU-001');

      expect(api.calls.single.args, {
        'dt': 'Site',
        'dn': 'shop.frappe.cloud',
        'method': 'cancel_scheduled_update',
        'args': {'site_update': 'SU-001'},
      });
    });
  });

  group('Redirect toggles (API_MAP §4.8)', () {
    test('set/unset_redirect send name + domain', () async {
      api.response = null;
      await repository.setRedirect('shop.frappe.cloud', 'www.shop.com');
      await repository.unsetRedirect('shop.frappe.cloud', 'www.shop.com');

      expect(api.calls.first.method, 'press.api.site.set_redirect');
      expect(api.calls.first.args, {
        'name': 'shop.frappe.cloud',
        'domain': 'www.shop.com',
      });
      expect(api.calls.last.method, 'press.api.site.unset_redirect');
    });
  });

  group('Performance reports (API_MAP §15.4)', () {
    late SitePerformanceRepository performance;

    setUp(() => performance = SitePerformanceRepository(api));

    test('slow queries use the analytics.py parameter names', () async {
      api.response = {'columns': <Object?>[], 'data': <Object?>[]};
      await performance.slowQueries(
        'shop.frappe.cloud',
        start: '2026-07-15 00:00:00',
        stop: '2026-07-16 00:00:00',
      );

      final call = api.calls.single;
      expect(call.method, 'press.api.analytics.mariadb_slow_queries');
      expect(call.args, {
        'site': 'shop.frappe.cloud',
        'start_datetime': '2026-07-15 00:00:00',
        'stop_datetime': '2026-07-16 00:00:00',
        'max_lines': 1000,
        'search_pattern': '.*',
        'normalize_queries': true,
        'analyze': false,
      });
    });

    test('request_logs pass site (not name) + timezone + date', () async {
      await performance.requestLogs(
        'shop.frappe.cloud',
        timezone: 'Asia/Kolkata',
        date: '2026-07-16',
      );

      final call = api.calls.single;
      expect(call.method, 'press.api.analytics.request_logs');
      expect(call.args?['site'], 'shop.frappe.cloud');
      expect(call.args?.containsKey('name'), isFalse);
    });

    test('deadlock_report uses start_datetime/stop_datetime', () async {
      await performance.deadlockReport(
        'shop.frappe.cloud',
        start: '2026-07-15 00:00:00',
        stop: '2026-07-16 00:00:00',
      );

      final args = api.calls.single.args;
      expect(args?['start_datetime'], '2026-07-15 00:00:00');
      expect(args?['stop_datetime'], '2026-07-16 00:00:00');
      expect(args?.containsKey('start'), isFalse);
    });
  });

  group('Model parsing', () {
    test('SiteConfigEntry masks secret-ish keys', () {
      final plain = SiteConfigEntry.fromJson({
        'key': 'max_file_size',
        'value': 25,
        'type': 'Number',
      });
      final secret = SiteConfigEntry.fromJson({
        'key': 'encryption_key',
        'value': 'abc',
        'type': 'String',
      });
      expect(plain.isSecret, isFalse);
      expect(plain.value, '25');
      expect(secret.isSecret, isTrue);
    });

    test('SiteUpdateRow flags scheduled rows', () {
      final row = SiteUpdateRow.fromJson({
        'name': 'SU-001',
        'status': 'Scheduled',
        'scheduled_time': '2026-07-20 02:00:00',
        'update_job': null,
      });
      expect(row.isScheduled, isTrue);
      expect(row.updateJob, isNull);
    });

    test('SiteLogFile formats sizes', () {
      expect(
        SiteLogFile.fromJson({'name': 'a', 'size': 512}).sizeLabel,
        '512 B',
      );
      expect(
        SiteLogFile.fromJson({'name': 'b', 'size': 2048}).sizeLabel,
        '2.0 KB',
      );
    });

    test('SlowQueryReport tolerates odd columns', () {
      final report = SlowQueryReport.fromJson({
        'columns': [
          {'label': 'Query', 'fieldname': 'example'},
          'bogus',
        ],
        'data': [
          {'example': 'SELECT 1', 'count': 3},
        ],
      });
      expect(report.columns, hasLength(1));
      expect(report.rows.single['count'], 3);
    });

    test('ConfigStandardKey falls back to key for display', () {
      final key = ConfigStandardKey.fromJson({'key': 'mail_server'});
      expect(key.displayTitle, 'mail_server');
    });
  });
}
