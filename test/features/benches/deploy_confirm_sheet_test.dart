import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:presspilot/core/network/connectivity_provider.dart';
import 'package:presspilot/core/network/frappe_api.dart';
import 'package:presspilot/core/theme/app_theme.dart';
import 'package:presspilot/features/benches/application/benches_providers.dart';
import 'package:presspilot/features/benches/data/benches_repository.dart';
import 'package:presspilot/features/benches/domain/bench_models.dart';
import 'package:presspilot/features/benches/presentation/deploy_confirm_sheet.dart';

class _FakeBenchesRepository extends BenchesRepository {
  _FakeBenchesRepository() : super(FrappeApi(Dio()));

  final deployCalls = <Map<String, dynamic>>[];

  @override
  Future<String> deployAndUpdate({
    required String name,
    required List<Map<String, dynamic>> apps,
    required List<Map<String, dynamic>> sites,
    bool runWillFailCheck = true,
  }) async {
    deployCalls.add({'name': name, 'apps': apps, 'sites': sites});
    return 'rp-0001';
  }

  @override
  Future<DeployStatus> deployStatus(String name) async =>
      const DeployStatus(isDeployInProgress: true, candidate: 'rp-0001');

  @override
  Future<DeployBuild> getBuild(String name) async =>
      DeployBuild.fromJson({'name': 'rp-0001', 'status': 'Running'});
}

/// Two deployable apps (one with resolved branch names), one update without
/// a release yet (unselectable), two sites carrying the server/bench keys
/// the wire contract must preserve.
final _info = DeployInformation.fromJson({
  'update_available': true,
  'apps': [
    {
      'app': 'erpnext',
      'title': 'ERPNext',
      'source': 'src-erpnext',
      'next_release': 'rel-9',
      'update_available': true,
      'will_branch_change': 1,
      'current_branch': 'version-15',
      'branch': 'develop',
      'releases': [
        {'name': 'rel-9', 'hash': 'ccccccc3333333'},
      ],
    },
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
    {
      'app': 'hrms',
      'title': 'Frappe HR',
      'source': 'src-hrms',
      'update_available': true,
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

Widget _harness(_FakeBenchesRepository repository) {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => Scaffold(
          body: Center(
            child: Consumer(
              builder: (context, ref, _) {
                // Mirrors bench_detail_screen, which watches the trigger for
                // its loading state — without a listener the autoDispose
                // provider dies mid-deploy.
                ref.watch(deployTriggerProvider('bench-0001'));
                return FilledButton(
                  onPressed: () => showDeployConfirmSheet(
                    context: context,
                    ref: ref,
                    benchName: 'bench-0001',
                    info: _info,
                  ),
                  child: const Text('open'),
                );
              },
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/benches/:name/deploy',
        builder: (context, state) =>
            const Scaffold(body: Text('progress-screen')),
      ),
    ],
  );
  return ProviderScope(
    overrides: [
      benchesRepositoryProvider.overrideWithValue(repository),
      isOnlineProvider.overrideWith((ref) => Stream.value(true)),
    ],
    child: MaterialApp.router(theme: AppTheme.light(), routerConfig: router),
  );
}

Future<void> _openSheet(WidgetTester tester) async {
  await tester.tap(find.text('open'));
  // Safe to settle here: nothing has been deployed yet, so no poll timers.
  await tester.pumpAndSettle();
}

/// Kills the deploy-progress poll timers started by trackNewDeploy — the
/// same disposal pattern deploy_progress_screen_test uses. Never
/// pumpAndSettle after tapping Deploy.
Future<void> _tearDownTimers(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

void main() {
  testWidgets('pre-checks deployable apps and all sites; branch changes '
      'show branch names', (tester) async {
    final repository = _FakeBenchesRepository();
    await tester.pumpWidget(_harness(repository));
    await _openSheet(tester);

    expect(find.text('version-15 → develop'), findsOneWidget);
    expect(find.textContaining('(branch change)'), findsNothing);
    expect(find.text('aaaaaaa → bbbbbbb'), findsOneWidget);
    expect(find.text('Deploy & update 2 sites'), findsOneWidget);

    // The sheet's ListView inflates lazily — only the app rows exist above
    // the fold; the release-less app is neither checked nor toggleable
    // (the server would reject it).
    final appTiles = tester
        .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
        .toList();
    expect(appTiles, hasLength(3));
    expect(appTiles.where((tile) => tile.value ?? false), hasLength(2));
    final hrms = tester.widget<CheckboxListTile>(
      find.widgetWithText(CheckboxListTile, 'Frappe HR'),
    );
    expect(hrms.onChanged, isNull);
    expect(hrms.value, isFalse);

    // Scroll the site rows into existence and check they are pre-selected.
    for (final site in ['shop.frappe.cloud', 'crm.frappe.cloud']) {
      await tester.scrollUntilVisible(find.text(site), 100);
      final tile = tester.widget<CheckboxListTile>(
        find.widgetWithText(CheckboxListTile, site),
      );
      expect(tile.value, isTrue);
    }
  });

  testWidgets('deselecting every app disables the deploy CTA', (tester) async {
    final repository = _FakeBenchesRepository();
    await tester.pumpWidget(_harness(repository));
    await _openSheet(tester);

    await tester.tap(find.text('ERPNext'));
    await tester.pump();
    await tester.tap(find.text('Frappe Framework'));
    await tester.pump();

    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Deploy & update 2 sites'),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('no sites selected → build-only deploy with sites: []', (
    tester,
  ) async {
    final repository = _FakeBenchesRepository();
    await tester.pumpWidget(_harness(repository));
    await _openSheet(tester);

    await tester.scrollUntilVisible(find.text('Select none'), 100);
    await tester.tap(find.text('Select none'));
    await tester.pump();

    expect(find.textContaining('No sites move to it'), findsOneWidget);
    await tester.tap(find.text('Deploy (build only)'));
    await tester.pump();
    await tester.pump();

    final call = repository.deployCalls.single;
    expect(call['sites'], isEmpty);
    final apps = call['apps'] as List<Map<String, dynamic>>? ?? [];
    expect(apps, hasLength(2));

    await _tearDownTimers(tester);
  });

  testWidgets('subset selection and skip flag reach the wire payload', (
    tester,
  ) async {
    final repository = _FakeBenchesRepository();
    await tester.pumpWidget(_harness(repository));
    await _openSheet(tester);

    await tester.tap(find.text('Frappe Framework'));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('crm.frappe.cloud'), 100);
    await tester.tap(find.text('crm.frappe.cloud'));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Skip failing patches'), 100);
    await tester.tap(find.text('Skip failing patches'));
    await tester.pump();

    await tester.tap(find.text('Deploy & update 1 site'));
    await tester.pump();
    await tester.pump();

    final call = repository.deployCalls.single;
    expect(call['name'], 'bench-0001');
    final apps = call['apps'] as List<Map<String, dynamic>>? ?? [];
    expect(apps.single['app'], 'erpnext');
    expect(apps.single['release'], 'rel-9');
    expect(apps.single['hash'], 'ccccccc3333333');
    final sites = call['sites'] as List<Map<String, dynamic>>? ?? [];
    expect(sites.single['name'], 'shop.frappe.cloud');
    // Press's get_bench_update reads server/bench — they must pass through.
    expect(sites.single['server'], 'f1-mumbai.frappe.cloud');
    expect(sites.single['bench'], 'bench-0001-000001-f1');
    expect(sites.single['skip_failing_patches'], isTrue);
    expect(sites.single['skip_backups'], isFalse);

    await _tearDownTimers(tester);
  });
}
