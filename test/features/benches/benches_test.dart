import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/network/connectivity_provider.dart';
import 'package:presspilot/core/network/frappe_api.dart';
import 'package:presspilot/features/benches/application/benches_providers.dart';
import 'package:presspilot/features/benches/data/benches_repository.dart';
import 'package:presspilot/features/benches/domain/bench_models.dart';

class FakeBenchesRepository extends BenchesRepository {
  FakeBenchesRepository() : super(FrappeApi(Dio()));

  /// Scripted deploy_status responses, consumed in order (last repeats).
  List<DeployStatus> statusScript = [const DeployStatus()];
  var _statusIndex = 0;

  /// Scripted builds by name; `buildScript` consumed in order per fetch.
  List<DeployBuild> buildScript = [];
  var _buildIndex = 0;

  final deployCalls = <Map<String, dynamic>>[];
  String deployResult = 'rp-0001';

  @override
  Future<DeployStatus> deployStatus(String name) async {
    final status =
        statusScript[_statusIndex < statusScript.length
            ? _statusIndex
            : statusScript.length - 1];
    _statusIndex++;
    return status;
  }

  @override
  Future<DeployBuild> getBuild(String name) async {
    final build =
        buildScript[_buildIndex < buildScript.length
            ? _buildIndex
            : buildScript.length - 1];
    _buildIndex++;
    return build;
  }

  @override
  Future<String> deployAndUpdate({
    required String name,
    required List<Map<String, dynamic>> apps,
    required List<Map<String, dynamic>> sites,
    bool runWillFailCheck = true,
  }) async {
    deployCalls.add({'name': name, 'apps': apps, 'sites': sites});
    return deployResult;
  }
}

void main() {
  group('model parsing', () {
    test('DeployInformation with app diff and sites', () {
      final info = DeployInformation.fromJson({
        'update_available': true,
        'deploy_in_progress': false,
        'apps': [
          {
            'app': 'frappe',
            'title': 'Frappe Framework',
            'source': 'src-frappe',
            'current_hash': 'aaaaaaa1111111',
            'next_release': 'rel-2',
            'update_available': true,
            'releases': [
              {'name': 'rel-2', 'hash': 'bbbbbbb2222222'},
            ],
          },
        ],
        'removed_apps': <Object>[],
        'sites': [
          {'name': 'shop.frappe.cloud', 'skip_failing_patches': false},
        ],
        'last_deploy': {'name': 'dcb-1', 'status': 'Success'},
      });
      expect(info.updateAvailable, isTrue);
      expect(info.apps.single.nextHash, 'bbbbbbb2222222');
      expect(info.apps.single.fromLabel, 'aaaaaaa');
      expect(info.apps.single.toLabel, 'bbbbbbb');
      expect(info.sites, hasLength(1));
    });

    test('DeployAppDiff branch names (dashboard parity)', () {
      final withBranches = DeployAppDiff.fromJson({
        'app': 'erpnext',
        'source': 'src-erpnext',
        'next_release': 'rel-9',
        'update_available': true,
        'will_branch_change': 1,
        'current_branch': 'version-15',
        'branch': 'develop',
        'releases': [
          {'name': 'rel-9', 'hash': 'ccccccc3333333'},
        ],
      });
      expect(withBranches.branchNamesResolved, isTrue);
      expect(withBranches.displayFrom, 'version-15');
      expect(withBranches.displayTo, 'develop');
      expect(withBranches.deployable, isTrue);

      // Older self-hosted Press omits the branch fields — fall back to the
      // hash labels.
      final withoutBranches = DeployAppDiff.fromJson({
        'app': 'erpnext',
        'current_hash': 'aaaaaaa1111111',
        'next_release': 'rel-9',
        'update_available': true,
        'will_branch_change': 1,
        'releases': [
          {'name': 'rel-9', 'hash': 'ccccccc3333333'},
        ],
      });
      expect(withoutBranches.branchNamesResolved, isFalse);
      expect(withoutBranches.displayFrom, 'aaaaaaa');
      expect(withoutBranches.displayTo, 'ccccccc');

      // No resolvable release ⇒ not deployable (server rejects the entry).
      final noRelease = DeployAppDiff.fromJson({
        'app': 'erpnext',
        'update_available': true,
      });
      expect(noRelease.deployable, isFalse);
    });

    test('DeployBuild transitory states and tolerant step parsing', () {
      final running = DeployBuild.fromJson({
        'name': 'dcb-1',
        'status': 'Running',
        'build_steps': [
          {'step': 'Clone Repositories', 'stage': 'Clone', 'status': 'Success'},
          {
            'step_name': 'Build Image',
            'status': 'Running',
            'output': 'layer 3/9',
          },
        ],
      });
      expect(running.isRunning, isTrue);
      expect(running.buildSteps[0].stepName, 'Clone Repositories');
      expect(running.buildSteps[1].stepName, 'Build Image');
      expect(running.buildSteps[1].output, contains('layer'));

      final done = DeployBuild.fromJson({'name': 'dcb-1', 'status': 'Success'});
      expect(done.isRunning, isFalse);
      expect(done.succeeded, isTrue);
    });

    test('DeployBuild carries the run metadata shown in the header', () {
      // `client.get` returns default_fields (owner) alongside the doctype's
      // dashboard_fields (API_MAP §5.3) — build_duration is a Frappe
      // Duration field, i.e. seconds.
      final build = DeployBuild.fromJson({
        'name': 'dcb-1',
        'status': 'Success',
        'creation': '2026-07-21 09:22:40',
        'build_start': '2026-07-21 09:23:00',
        'build_end': '2026-07-21 09:45:14',
        'build_duration': 1334.0,
        'owner': 'mayank.kariya@reformiqo.in',
      });
      expect(build.buildStart, '2026-07-21 09:23:00');
      expect(build.buildEnd, '2026-07-21 09:45:14');
      expect(build.buildDuration, '1334.0');
      expect(build.owner, 'mayank.kariya@reformiqo.in');

      // Older Press omits them entirely.
      final bare = DeployBuild.fromJson({'name': 'dcb-2'});
      expect(bare.buildStart, isEmpty);
      expect(bare.buildEnd, isEmpty);
      expect(bare.owner, isEmpty);
    });

    test('BenchGroup list row', () {
      final group = BenchGroup.fromJson({
        'name': 'bench-0001',
        'title': 'Production',
        'version': 'Version 15',
        'status': 'Active',
        'number_of_sites': 4,
        'number_of_apps': 6,
      });
      expect(group.sitesCount, 4);
      expect(group.status, 'Active');
    });
  });

  group('DeployProgress state machine (SPEC §11 deploy acceptance)', () {
    late FakeBenchesRepository repository;
    late ProviderContainer container;

    setUp(() {
      repository = FakeBenchesRepository();
      container = ProviderContainer(
        overrides: [
          benchesRepositoryProvider.overrideWithValue(repository),
          isOnlineProvider.overrideWith((ref) => Stream.value(true)),
        ],
      );
      addTearDown(container.dispose);
    });

    test('validating → building → finished(success)', () async {
      repository
        ..statusScript = [
          const DeployStatus(isDeployInProgress: true, candidate: 'dcb-9'),
        ]
        ..buildScript = [
          DeployBuild.fromJson({
            'name': 'dcb-9',
            'status': 'Running',
            'build_steps': [
              {'step': 'Build Image', 'status': 'Running'},
            ],
          }),
          DeployBuild.fromJson({'name': 'dcb-9', 'status': 'Success'}),
        ];

      // Keep the autoDispose provider alive for the whole test.
      container.listen(deployProgressProvider('bench-0001'), (_, _) {});
      final notifier = container.read(
        deployProgressProvider('bench-0001').notifier,
      );
      // The provider fires an initial tick on build — let it settle.
      await pumpEventQueue();
      expect(
        container.read(deployProgressProvider('bench-0001')),
        isA<DeployBuilding>(),
      );

      await notifier.refreshNow();
      final state = container.read(deployProgressProvider('bench-0001'));
      expect(state, isA<DeployFinished>());
      expect((state as DeployFinished).success, isTrue);
    });

    test('rehydration: fresh provider resumes a running deploy from '
        'server state (kill & reopen scenario)', () async {
      repository
        ..statusScript = [
          const DeployStatus(isDeployInProgress: true, candidate: 'dcb-7'),
        ]
        ..buildScript = [
          DeployBuild.fromJson({'name': 'dcb-7', 'status': 'Running'}),
        ];
      // Simulates a cold open of the progress screen: no in-memory deploy
      // context, only server truth.
      container.listen(deployProgressProvider('bench-0001'), (_, _) {});
      final notifier = container.read(
        deployProgressProvider('bench-0001').notifier,
      );
      await notifier.refreshNow();
      expect(
        container.read(deployProgressProvider('bench-0001')),
        isA<DeployBuilding>(),
      );
    });

    test('failure build ends in DeployFinished(success=false)', () async {
      repository
        ..statusScript = [const DeployStatus(candidate: 'dcb-8')]
        ..buildScript = [
          DeployBuild.fromJson({
            'name': 'dcb-8',
            'status': 'Failure',
            'build_error': 'Step failed: Build Image',
          }),
        ];
      container.listen(deployProgressProvider('bench-0001'), (_, _) {});
      final notifier = container.read(
        deployProgressProvider('bench-0001').notifier,
      );
      await notifier.refreshNow();
      final state = container.read(deployProgressProvider('bench-0001'));
      expect(state, isA<DeployFinished>());
      expect((state as DeployFinished).success, isFalse);
      expect(state.build.buildError, contains('Build Image'));
    });

    test('no deploy running → DeployIdle', () async {
      repository.statusScript = [const DeployStatus()];
      container.listen(deployProgressProvider('bench-0001'), (_, _) {});
      final notifier = container.read(
        deployProgressProvider('bench-0001').notifier,
      );
      await notifier.refreshNow();
      expect(
        container.read(deployProgressProvider('bench-0001')),
        isA<DeployIdle>(),
      );
    });
  });

  group('DeployTrigger', () {
    late FakeBenchesRepository repository;
    late ProviderContainer container;

    setUp(() {
      repository = FakeBenchesRepository();
      container = ProviderContainer(
        overrides: [
          benchesRepositoryProvider.overrideWithValue(repository),
          isOnlineProvider.overrideWith((ref) => Stream.value(true)),
        ],
      );
      addTearDown(container.dispose);
    });

    test('maps deploy_information into the deploy_and_update payload '
        '(dashboard wire contract)', () async {
      final info = DeployInformation.fromJson({
        'update_available': true,
        'apps': [
          {
            'app': 'frappe',
            'source': 'src-frappe',
            'next_release': 'rel-2',
            'update_available': true,
            'releases': [
              {'name': 'rel-2', 'hash': 'bbbbbbb2222222'},
            ],
          },
          {
            'app': 'erpnext',
            'source': 'src-erpnext',
            'update_available': false,
          },
        ],
        'sites': [
          {
            'name': 'shop.frappe.cloud',
            'server': 'f1-mumbai.frappe.cloud',
            'bench': 'bench-0001-000001-f1',
          },
        ],
      });
      final candidate = await container
          .read(deployTriggerProvider('bench-0001').notifier)
          .deploy(
            info,
            selectedApps: {'frappe'},
            selectedSites: {'shop.frappe.cloud'},
          );
      expect(candidate, 'rp-0001');

      final call = repository.deployCalls.single;
      expect(call['name'], 'bench-0001');
      final apps = call['apps'] as List<Map<String, dynamic>>? ?? [];
      // Only apps with update_available are sent.
      expect(apps, hasLength(1));
      expect(apps.single['app'], 'frappe');
      expect(apps.single['release'], 'rel-2');
      expect(apps.single['hash'], 'bbbbbbb2222222');
      final sites = call['sites'] as List<Map<String, dynamic>>? ?? [];
      expect(sites.single['name'], 'shop.frappe.cloud');
      // Press's get_bench_update reads server/bench — they must pass through.
      expect(sites.single['server'], 'f1-mumbai.frappe.cloud');
      expect(sites.single['bench'], 'bench-0001-000001-f1');
      expect(sites.single['skip_backups'], isFalse);
      expect(sites.single['skip_failing_patches'], isFalse);
    });

    DeployInformation richInfo() => DeployInformation.fromJson({
      'update_available': true,
      'apps': [
        {
          'app': 'frappe',
          'source': 'src-frappe',
          'next_release': 'rel-2',
          'update_available': true,
          'releases': [
            {'name': 'rel-2', 'hash': 'bbbbbbb2222222'},
          ],
        },
        {
          'app': 'erpnext',
          'source': 'src-erpnext',
          'next_release': 'rel-3',
          'update_available': true,
          'releases': [
            {'name': 'rel-3', 'hash': 'ccccccc3333333'},
          ],
        },
      ],
      'sites': [
        {
          'name': 'shop.frappe.cloud',
          'server': 'f1-mumbai.frappe.cloud',
          'bench': 'bench-0001-000001-f1',
        },
        {
          'name': 'crm.frappe.cloud',
          'server': 'f1-mumbai.frappe.cloud',
          'bench': 'bench-0001-000001-f1',
        },
      ],
    });

    test('deselected apps and sites stay out of the payload', () async {
      await container
          .read(deployTriggerProvider('bench-0001').notifier)
          .deploy(
            richInfo(),
            selectedApps: {'frappe'},
            selectedSites: {'crm.frappe.cloud'},
          );
      final call = repository.deployCalls.single;
      final apps = call['apps'] as List<Map<String, dynamic>>? ?? [];
      expect(apps.single['app'], 'frappe');
      final sites = call['sites'] as List<Map<String, dynamic>>? ?? [];
      expect(sites.single['name'], 'crm.frappe.cloud');
      expect(sites.single['server'], 'f1-mumbai.frappe.cloud');
    });

    test('skip toggles stamp every selected site', () async {
      await container
          .read(deployTriggerProvider('bench-0001').notifier)
          .deploy(
            richInfo(),
            selectedApps: {'frappe', 'erpnext'},
            selectedSites: {'shop.frappe.cloud', 'crm.frappe.cloud'},
            skipFailingPatches: true,
            skipBackups: true,
          );
      final sites =
          repository.deployCalls.single['sites'] as List<Map<String, dynamic>>;
      expect(sites, hasLength(2));
      for (final site in sites) {
        expect(site['skip_failing_patches'], isTrue);
        expect(site['skip_backups'], isTrue);
        // Press's get_bench_update reads these — they must survive stamping.
        expect(site['server'], isNotNull);
        expect(site['bench'], isNotNull);
      }
    });

    test('empty site selection sends sites: [] (build-only deploy)', () async {
      await container
          .read(deployTriggerProvider('bench-0001').notifier)
          .deploy(
            richInfo(),
            selectedApps: {'frappe', 'erpnext'},
            selectedSites: const <String>{},
          );
      final call = repository.deployCalls.single;
      expect(call['sites'], isEmpty);
      final apps = call['apps'] as List<Map<String, dynamic>>? ?? [];
      expect(apps, hasLength(2));
    });
  });
}
