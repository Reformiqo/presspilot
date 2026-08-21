import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/network/frappe_api.dart';
import 'package:presspilot/features/provisioning/data/provisioning_repository.dart';
import 'package:presspilot/features/provisioning/domain/provisioning_models.dart';

class RecordingApi extends FrappeApi {
  RecordingApi() : super(Dio());

  final calls = <({String method, Map<String, dynamic>? args})>[];
  dynamic response;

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
  late ProvisioningRepository repository;

  setUp(() {
    api = RecordingApi();
    repository = ProvisioningRepository(api);
  });

  group('Wire contracts (API_MAP §17)', () {
    test('exists sends subdomain + domain', () async {
      api.response = false;
      final taken = await repository.subdomainExists('shop', 'frappe.cloud');

      final call = api.calls.single;
      expect(call.method, 'press.api.site.exists');
      expect(call.args, {'subdomain': 'shop', 'domain': 'frappe.cloud'});
      expect(taken, isFalse);
    });

    test(
      'new wraps the payload in a site dict; group omitted when public',
      () async {
        api.response = {'site': 'shop.frappe.cloud', 'job': 'JOB-1'};
        final result = await repository.createSite(
          subdomain: 'shop',
          domain: 'frappe.cloud',
          apps: ['frappe', 'erpnext'],
          version: 'Version 15',
          cluster: 'Mumbai',
          plan: 'USD 25',
        );

        final call = api.calls.single;
        expect(call.method, 'press.api.site.new');
        expect(call.args, {
          'site': {
            'name': 'shop',
            'domain': 'frappe.cloud',
            'apps': ['frappe', 'erpnext'],
            'version': 'Version 15',
            'cluster': 'Mumbai',
            'plan': 'USD 25',
          },
        });
        expect(result.site, 'shop.frappe.cloud');
        expect(result.job, 'JOB-1');
        expect(result.isGroupDeploy, isFalse);
      },
    );

    test('new result recognises the private-bench group deploy shape', () {
      final result = NewSiteResult.fromJson({'site_group_deploy': 'SGD-1'});
      expect(result.isGroupDeploy, isTrue);
    });
  });

  group('NewSiteOptions parsing', () {
    test('parses versions → group → clusters/apps and picks the default', () {
      final options = NewSiteOptions.fromJson({
        'domain': 'frappe.cloud',
        'closest_cluster': 'Mumbai',
        'versions': [
          {'name': 'Version 14', 'default': false, 'group': null},
          {
            'name': 'Version 15',
            'default': true,
            'group': {
              'name': 'bench-0001',
              'title': 'Version 15 public',
              'public': 1,
              'clusters': [
                {'name': 'Mumbai', 'title': 'Mumbai', 'beta': 0},
                {'name': 'Frankfurt', 'title': 'Frankfurt', 'beta': 0},
              ],
              'bench_app_sources': [
                {'app': 'frappe', 'app_title': 'Frappe Framework'},
                {'app': 'erpnext', 'app_title': 'ERPNext'},
              ],
            },
          },
        ],
      });

      // Version 14 has no deployable group → filtered out.
      expect(options.deployableVersions, hasLength(1));
      final version = options.defaultVersion!;
      expect(version.name, 'Version 15');
      expect(version.group!.clusters, hasLength(2));
      expect(version.group!.appSources.last.displayTitle, 'ERPNext');
    });
  });
}
