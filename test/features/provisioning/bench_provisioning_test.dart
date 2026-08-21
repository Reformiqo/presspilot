import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/network/frappe_api.dart';
import 'package:presspilot/features/provisioning/data/bench_provisioning_repository.dart';
import 'package:presspilot/features/provisioning/domain/bench_provisioning_models.dart';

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
  late BenchProvisioningRepository repository;

  setUp(() {
    api = RecordingApi();
    repository = BenchProvisioningRepository(api);
  });

  group('Wire contracts (API_MAP §25)', () {
    test('options is an idempotent read', () async {
      api.response = {'versions': <Object>[], 'clusters': <Object>[]};
      await repository.options();

      final call = api.calls.single;
      expect(call.method, 'press.api.bench.options');
      expect(call.idempotent, isTrue);
    });

    test('exists sends the title and is idempotent', () async {
      api.response = true;
      final taken = await repository.titleExists('My Bench');

      final call = api.calls.single;
      expect(call.method, 'press.api.bench.exists');
      expect(call.args, {'title': 'My Bench'});
      expect(call.idempotent, isTrue);
      expect(taken, isTrue);
    });

    test(
      'new wraps the payload in a bench dict and always sends saas_app + '
      'server keys — the server subscripts them and 500s otherwise',
      () async {
        api.response = 'bench-0042';
        final groupName = await repository.createBench(
          title: 'My Bench',
          version: 'Version 15',
          cluster: 'Mumbai',
          apps: [(name: 'frappe', source: 'SRC-frappe-15')],
        );

        final call = api.calls.single;
        expect(call.method, 'press.api.bench.new');
        expect(call.idempotent, isFalse);
        expect(call.args, {
          'bench': {
            'title': 'My Bench',
            'version': 'Version 15',
            'cluster': 'Mumbai',
            'apps': [
              {'name': 'frappe', 'source': 'SRC-frappe-15'},
            ],
            'saas_app': null,
            'server': null,
          },
        });
        expect(groupName, 'bench-0042');
      },
    );

    test('new passes a chosen server through', () async {
      api.response = 'bench-0043';
      await repository.createBench(
        title: 'Private',
        version: 'Version 15',
        cluster: 'Mumbai',
        apps: [(name: 'frappe', source: 'SRC-frappe-15')],
        server: 'f1-mumbai.frappe.cloud',
      );

      final bench = api.calls.single.args!['bench'] as Map<String, dynamic>;
      expect(bench['server'], 'f1-mumbai.frappe.cloud');
    });

    test('new result is a plain string — anything else throws', () async {
      api.response = null;
      expect(
        () => repository.createBench(
          title: 'X',
          version: 'Version 15',
          cluster: 'Mumbai',
          apps: [(name: 'frappe', source: 'SRC-frappe-15')],
        ),
        throwsFormatException,
      );
    });
  });

  group('NewBenchOptions parsing', () {
    test('parses versions → apps → sources and picks the default', () {
      final options = NewBenchOptions.fromJson({
        'versions': [
          {
            'name': 'Version 14',
            'status': 'End of Life',
            'default': false,
            'apps': <Object>[],
          },
          {
            'name': 'Version 15',
            'status': 'Stable',
            'default': true,
            'apps': [
              {
                'name': 'frappe',
                'title': 'Frappe Framework',
                'source': {
                  'name': 'SRC-frappe-15',
                  'branch': 'version-15',
                  'repository': 'frappe',
                  'repository_owner': 'frappe',
                },
                'sources': [
                  {
                    'name': 'SRC-frappe-15',
                    'branch': 'version-15',
                    'repository': 'frappe',
                    'repository_owner': 'frappe',
                  },
                  {
                    'name': 'SRC-frappe-dev',
                    'branch': 'develop',
                    'repository': 'frappe',
                    'repository_owner': 'frappe',
                  },
                ],
              },
            ],
          },
        ],
        'clusters': [
          {'name': 'Mumbai', 'title': 'Mumbai', 'beta': 0},
          {'name': 'Frankfurt', 'title': '', 'beta': 1},
        ],
      });

      expect(options.versions, hasLength(2));
      final version = options.defaultVersion!;
      expect(version.name, 'Version 15');
      final app = version.apps.single;
      expect(app.displayTitle, 'Frappe Framework');
      expect(app.source?.name, 'SRC-frappe-15');
      expect(app.sources, hasLength(2));
      expect(app.sources.last.displayLabel, 'frappe/frappe · develop');
      expect(options.clusters.last.displayTitle, 'Frankfurt');
      expect(options.clusters.last.beta, isTrue);
    });

    test('tolerates a malformed payload', () {
      final options = NewBenchOptions.fromJson({
        'versions': 'nope',
        'clusters': null,
      });
      expect(options.versions, isEmpty);
      expect(options.clusters, isEmpty);
      expect(options.defaultVersion, isNull);
    });
  });
}
