import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/network/frappe_api.dart';
import 'package:presspilot/features/benches/data/benches_repository.dart';
import 'package:presspilot/features/benches/domain/bench_extra_models.dart';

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
  late BenchesRepository repository;

  setUp(() {
    api = RecordingApi();
    repository = BenchesRepository(api);
  });

  group('Release Group doc methods (API_MAP §18)', () {
    setUp(() => api.response = null);

    test('add_region sends the region kwarg', () async {
      await repository.addRegion('bench-0001', 'Frankfurt');

      expect(api.calls.single.args, {
        'dt': 'Release Group',
        'dn': 'bench-0001',
        'method': 'add_region',
        'args': {'region': 'Frankfurt'},
      });
    });

    test('env upsert wraps the pair in environment_variables', () async {
      await repository.setEnvVar('bench-0001', 'MY_FLAG', '1');

      expect(api.calls.single.args?['method'], 'update_environment_variable');
      expect(api.calls.single.args?['args'], {
        'environment_variables': {'MY_FLAG': '1'},
      });
    });

    test('env delete sends a bare key', () async {
      await repository.deleteEnvVar('bench-0001', 'MY_FLAG');

      expect(api.calls.single.args?['method'], 'delete_environment_variable');
      expect(api.calls.single.args?['args'], {'key': 'MY_FLAG'});
    });

    test('patch actions run on the App Patch doc itself', () async {
      await repository.applyPatch('PATCH-1');
      await repository.revertPatch('PATCH-1');

      expect(api.calls.first.args?['dt'], 'App Patch');
      expect(api.calls.first.args?['method'], 'apply_patch');
      expect(api.calls.last.args?['method'], 'revert_patch');
    });
  });

  group('Change Branch endpoints (API_MAP §5.2)', () {
    test('branch_list passes name and app', () async {
      api.response = [
        {'name': 'develop'},
        {'name': 'version-15'},
      ];
      final branches = await repository.branchList('bench-0001', 'erpnext');

      final call = api.calls.single;
      expect(call.method, 'press.api.bench.branch_list');
      expect(call.args, {'name': 'bench-0001', 'app': 'erpnext'});
      expect(branches.map((branch) => branch.name), ['develop', 'version-15']);
    });

    test('change_branch sends the to_branch kwarg', () async {
      api.response = null;
      await repository.changeBranch('bench-0001', 'erpnext', 'develop');

      final call = api.calls.single;
      expect(call.method, 'press.api.bench.change_branch');
      expect(call.args, {
        'name': 'bench-0001',
        'app': 'erpnext',
        'to_branch': 'develop',
      });
    });
  });

  group('Deployed bench reads (API_MAP §18.5)', () {
    test('processes call press.api.bench.get_processes with name', () async {
      await repository.benchProcesses('bench-0001-000001-f1');

      final call = api.calls.single;
      expect(call.method, 'press.api.bench.get_processes');
      expect(call.args, {'name': 'bench-0001-000001-f1'});
    });

    test('bench logs pass group as name plus bench', () async {
      await repository.benchLogs('bench-0001', 'bench-0001-000001-f1');

      final call = api.calls.single;
      expect(call.method, 'press.api.bench.logs');
      expect(call.args, {
        'name': 'bench-0001',
        'bench': 'bench-0001-000001-f1',
      });
    });

    test('bench log content passes all three identifiers', () async {
      api.response = 'log text';
      final content = await repository.benchLogContent(
        'bench-0001',
        'bench-0001-000001-f1',
        'web.error.log',
      );

      expect(api.calls.single.args, {
        'name': 'bench-0001',
        'bench': 'bench-0001-000001-f1',
        'log': 'web.error.log',
      });
      expect(content, 'log text');
    });

    test('instance patches switch the filter to bench', () async {
      await repository.patches('bench-0001', bench: 'bench-0001-000001-f1');

      expect(api.calls.single.args?['filters'], {
        'bench': 'bench-0001-000001-f1',
      });
    });
  });

  group('Model parsing', () {
    test('AppPatchRow status helpers', () {
      final applied = AppPatchRow.fromJson({'name': 'P1', 'status': 'Applied'});
      final inProcess = AppPatchRow.fromJson({
        'name': 'P2',
        'status': 'In Process',
      });
      expect(applied.isApplied, isTrue);
      expect(inProcess.inProcess, isTrue);
    });

    test('BenchInstanceApp short hash', () {
      final app = BenchInstanceApp.fromJson({
        'app': 'frappe',
        'hash': 'abcdef1234567890',
      });
      expect(app.shortHash, 'abcdef1');
    });
  });
}
