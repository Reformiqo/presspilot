import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/errors/failure.dart';
import 'package:presspilot/core/errors/feature_gate.dart';
import 'package:presspilot/core/network/frappe_api.dart';
import 'package:presspilot/features/provisioning/data/server_provisioning_repository.dart';
import 'package:presspilot/features/provisioning/domain/server_provisioning_models.dart';

class RecordingApi extends FrappeApi {
  RecordingApi() : super(Dio());

  final calls = <({String method, Map<String, dynamic>? args, bool idempotent})>[];
  dynamic response;

  @override
  Future<dynamic> call(
    String method, {
    Map<String, dynamic>? args,
    bool idempotent = false,
    CancelToken? cancelToken,
  }) async {
    calls.add((method: method, args: args, idempotent: idempotent));
    return response;
  }
}

void main() {
  late RecordingApi api;
  late ServerProvisioningRepository repository;

  setUp(() {
    api = RecordingApi();
    repository = ServerProvisioningRepository(api);
  });

  group('Wire contracts (API_MAP §24)', () {
    test('options is an idempotent read', () async {
      api.response = {
        'regions': <Object>[],
        'app_plans': <Object>[],
        'db_plans': <Object>[],
      };
      await repository.options();

      final call = api.calls.single;
      expect(call.method, 'press.api.server.options');
      expect(call.idempotent, isTrue);
    });

    test('new wraps the payload in a server dict', () async {
      api.response = {'server': 'f2-mumbai.frappe.cloud', 'job': 'JOB-9'};
      final result = await repository.createServer(
        cluster: 'Mumbai',
        title: 'Prod',
        appPlan: 'app-plan-8gb',
        dbPlan: 'db-plan-8gb',
      );

      final call = api.calls.single;
      expect(call.method, 'press.api.server.new');
      expect(call.idempotent, isFalse);
      expect(call.args, {
        'server': {
          'cluster': 'Mumbai',
          'title': 'Prod',
          'app_plan': 'app-plan-8gb',
          'db_plan': 'db-plan-8gb',
        },
      });
      expect(result.server, 'f2-mumbai.frappe.cloud');
      expect(result.job, 'JOB-9');
    });

    test('new_unified omits the db plan and parses the paired server', () async {
      api.response = {
        'server': 'u1-mumbai.frappe.cloud',
        'database_server': 'u1-mumbai.frappe.cloud',
        'job': 'JOB-10',
      };
      final result = await repository.createUnifiedServer(
        cluster: 'Mumbai',
        title: 'Combo',
        appPlan: 'unified-plan-16gb',
      );

      final call = api.calls.single;
      expect(call.method, 'press.api.server.new_unified');
      expect(call.args, {
        'server': {
          'cluster': 'Mumbai',
          'title': 'Combo',
          'app_plan': 'unified-plan-16gb',
        },
      });
      expect(result.databaseServer, 'u1-mumbai.frappe.cloud');
    });
  });

  group('NewServerOptions parsing', () {
    test('parses regions and plans, filtering plans by cluster', () {
      final options = NewServerOptions.fromJson({
        'regions': [
          {
            'name': 'Mumbai',
            'title': 'Mumbai',
            'beta': 0,
            'cloud_provider': 'AWS EC2',
            'has_unified_server_support': 1,
          },
        ],
        'app_plans': [
          {
            'name': 'plan-mumbai',
            'plan_title': '8 GB',
            'cluster': 'Mumbai',
            'vcpu': 2,
            'memory': 8192,
            'disk': 100,
            'price_usd': 50,
          },
          {
            'name': 'plan-frankfurt',
            'plan_title': '8 GB',
            'cluster': 'Frankfurt',
            'vcpu': 2,
            'memory': 8192,
            'disk': 100,
            'price_usd': 55,
          },
        ],
        'db_plans': <Object>[],
      });

      final region = options.regions.single;
      expect(region.hasUnifiedServerSupport, isTrue);
      final mumbaiPlans = NewServerOptions.plansForCluster(
        options.appPlans,
        'Mumbai',
      );
      expect(mumbaiPlans.map((plan) => plan.name), ['plan-mumbai']);
      expect(mumbaiPlans.single.specsLabel, '2 vCPU · 8 GB RAM · 100 GB disk');
    });

    test('tolerates a malformed payload', () {
      final options = NewServerOptions.fromJson({'regions': 'nope'});
      expect(options.regions, isEmpty);
      expect(options.appPlans, isEmpty);
    });
  });

  group('feature gate', () {
    test('recognises the servers-disabled 417 message', () {
      const failure = ValidationFailure(
        message:
            "The dedicated servers feature isn't enabled on your account "
            'yet. Please contact support to enable it.',
      );
      expect(isServersFeatureDisabled(failure), isTrue);
      // The generic gate must not swallow it (different message).
      expect(isFeatureUnavailable(failure), isFalse);
    });

    test('ignores unrelated validation failures', () {
      const failure = ValidationFailure(message: 'Title is required');
      expect(isServersFeatureDisabled(failure), isFalse);
    });
  });
}
