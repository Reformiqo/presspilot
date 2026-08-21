import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/network/frappe_api.dart';
import 'package:presspilot/features/servers/data/servers_repository.dart';
import 'package:presspilot/features/servers/domain/server_tab_models.dart';

/// Records wire calls; arg keys must match the Python signatures exactly
/// (API_MAP §16 — frappe.handler expands run_doc_method args as **kwargs).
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
  late ServersRepository repository;

  setUp(() {
    api = RecordingApi();
    repository = ServersRepository(api);
  });

  group('Server doc + list tabs (API_MAP §16)', () {
    test('serverDoc picks Database Server doctype for m* servers', () async {
      api.response = {'name': 'm1-mumbai'};
      await repository.serverDoc('m1-mumbai', isDatabase: true);

      final call = api.calls.single;
      expect(call.method, 'press.api.client.get');
      expect(call.args?['doctype'], 'Database Server');
    });

    test('snapshots filter on app_server (not server)', () async {
      await repository.snapshots('f1-mumbai');

      final args = api.calls.single.args;
      expect(args?['doctype'], 'Server Snapshot');
      expect(args?['filters'], {'app_server': 'f1-mumbai'});
    });

    test('auto-scale records exclude Scheduled rows', () async {
      await repository.autoScaleRecords('f1-mumbai');

      final args = api.calls.single.args;
      expect(args?['doctype'], 'Auto Scale Record');
      expect(args?['filters'], {
        'primary_server': 'f1-mumbai',
        'status': [
          'not in',
          ['Scheduled'],
        ],
      });
    });

    test('activity spans the app + database server', () async {
      await repository.activity('f1-mumbai', databaseServer: 'm1-mumbai');

      final args = api.calls.single.args;
      expect(args?['doctype'], 'Server Activity');
      expect(args?['filters'], {
        'document_name': [
          'in',
          ['f1-mumbai', 'm1-mumbai'],
        ],
      });
    });
  });

  group('Server doc methods (API_MAP §16.3, §16.7, §16.9)', () {
    setUp(() => api.response = null);

    test('snapshot lock/unlock/delete send snapshot_name', () async {
      await repository.lockSnapshot('f1-mumbai', 'SNAP-001');

      expect(api.calls.single.args, {
        'dt': 'Server',
        'dn': 'f1-mumbai',
        'method': 'lock_snapshot',
        'args': {'snapshot_name': 'SNAP-001'},
      });
    });

    test('create_snapshot sends consistent flag', () async {
      await repository.createSnapshot('f1-mumbai', consistent: true);

      expect(api.calls.single.args?['args'], {'consistent': true});
    });

    test('tags use add/remove_resource_tag with tag kwarg', () async {
      await repository.addTag('f1-mumbai', 'production');
      await repository.removeTag('f1-mumbai', 'production');

      expect(api.calls.first.args?['method'], 'add_resource_tag');
      expect(api.calls.first.args?['args'], {'tag': 'production'});
      expect(api.calls.last.args?['method'], 'remove_resource_tag');
    });

    test('rename is the module-level endpoint', () async {
      await repository.rename('f1-mumbai', 'Production');

      final call = api.calls.single;
      expect(call.method, 'press.api.server.rename');
      expect(call.args, {'name': 'f1-mumbai', 'title': 'Production'});
    });
  });

  group('Bench-group analytics (API_MAP §16.8)', () {
    test('maps query keys to the analytics.py function names', () async {
      api.response = {'datasets': <Object?>[], 'labels': <Object?>[]};
      await repository.groupAnalytics(
        group: 'bench-0001',
        query: 'network_in',
        timezone: 'Asia/Kolkata',
      );

      final call = api.calls.single;
      expect(call.method, 'press.api.analytics.get_incoming_network_traffic');
      expect(call.args, {
        'name': 'bench-0001',
        'timezone': 'Asia/Kolkata',
        'duration': '24h',
      });
    });

    test('rejects unknown query keys', () {
      expect(
        () => repository.groupAnalytics(
          group: 'bench-0001',
          query: 'bogus',
          timezone: 'UTC',
        ),
        throwsArgumentError,
      );
    });
  });

  group('Model parsing', () {
    test('ServerDoc gates the conditional tabs', () {
      final aws = ServerDoc.fromJson({
        'name': 'f1',
        'provider': 'AWS EC2',
        'secondary_server': 'f2',
        'is_self_hosted': 0,
      });
      expect(aws.supportsSnapshots, isTrue);
      expect(aws.supportsAutoScale, isTrue);
      expect(aws.supportsFirewall, isTrue);

      final selfHosted = ServerDoc.fromJson({
        'name': 'x',
        'provider': 'Generic',
        'is_self_hosted': 1,
      });
      expect(selfHosted.supportsSnapshots, isFalse);
      expect(selfHosted.supportsAutoScale, isFalse);
      expect(selfHosted.supportsFirewall, isFalse);
    });

    test('SnapshotRow lock flag follows free', () {
      final locked = SnapshotRow.fromJson({
        'name': 'S1',
        'free': 1,
        'total_size_gb': '120',
      });
      expect(locked.isLocked, isTrue);
      expect(locked.totalSizeGb, 120);
    });
  });
}
