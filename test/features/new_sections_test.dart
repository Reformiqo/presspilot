import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/network/frappe_api.dart';
import 'package:presspilot/features/access_requests/data/access_requests_repository.dart';
import 'package:presspilot/features/access_requests/domain/access_request_models.dart';
import 'package:presspilot/features/log_browser/data/log_browser_repository.dart';
import 'package:presspilot/features/status/data/status_repository.dart';
import 'package:presspilot/features/status/domain/incident_models.dart';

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

  setUp(() => api = RecordingApi());

  group('Status (API_MAP §20.1)', () {
    test('get_incidents passes resolved/limit/offset', () async {
      final repository = StatusRepository(api);
      await repository.incidents(resolved: true, offset: 20);

      final call = api.calls.single;
      expect(call.method, 'press.api.incident.get_incidents');
      expect(call.args, {'resolved': true, 'limit': 20, 'offset': 20});
    });

    test('IncidentRow surfaces investigation content', () {
      final incident = IncidentRow.fromJson({
        'name': 'INC-1',
        'server': 'f1-mumbai',
        'status': 'Resolved',
        'investigation_findings': 'Disk filled up.',
      });
      expect(incident.hasInvestigation, isTrue);
    });
  });

  group('Access requests (API_MAP §20.2)', () {
    test('received/sent filter on target vs requested team', () async {
      final repository = AccessRequestsRepository(api);
      await repository.received('team-a');
      await repository.sent('team-a');

      expect(api.calls.first.args?['doctype'], 'Support Access');
      expect(api.calls.first.args?['filters'], {'target_team': 'team-a'});
      expect(api.calls.last.args?['filters'], {'requested_team': 'team-a'});
    });

    test('status transitions go through client.set_value', () async {
      api.response = {'name': 'SA-1', 'status': 'Accepted'};
      final repository = AccessRequestsRepository(api);
      await repository.setStatus('SA-1', 'Accepted');

      final call = api.calls.single;
      expect(call.method, 'press.api.client.set_value');
      expect(call.args?['fieldname'], {'status': 'Accepted'});
    });

    test('AccessRequestRow state helpers', () {
      final pending = AccessRequestRow.fromJson({
        'name': 'SA-1',
        'status': 'Pending',
        'allowed_for': '4',
      });
      expect(pending.isPending, isTrue);
      expect(pending.allowedForHours, 4);
    });
  });

  group('Log browser (API_MAP §20.4)', () {
    test('get_log sends log_type/doc_name/log_name', () async {
      api.response = [
        {'time': '12:00', 'level': 'ERROR', 'description': 'boom'},
      ];
      final repository = LogBrowserRepository(api);
      final entries = await repository.getLog(
        logType: 'site',
        docName: 'shop.frappe.cloud',
        logName: 'web.error.log',
      );

      final call = api.calls.single;
      expect(call.method, 'press.api.log_browser.get_log');
      expect(call.args, {
        'log_type': 'site',
        'doc_name': 'shop.frappe.cloud',
        'log_name': 'web.error.log',
      });
      expect(entries.single.level, 'ERROR');
    });

    test('raw-string responses degrade to one entry', () async {
      api.response = 'plain old log';
      final repository = LogBrowserRepository(api);
      final entries = await repository.getLog(
        logType: 'bench',
        docName: 'bench-0001-000001-f1',
        logName: 'bench.log',
      );
      expect(entries.single.description, 'plain old log');
    });
  });
}
