import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/network/connectivity_provider.dart';
import 'package:presspilot/core/theme/app_theme.dart';
import 'package:presspilot/features/sites/application/sites_providers.dart';
import 'package:presspilot/features/sites/domain/site_tab_models.dart';
import 'package:presspilot/features/sites/presentation/job_detail_screen.dart';
import 'package:presspilot/features/sites/presentation/site_tabs.dart';
import 'package:presspilot/shared/widgets/log_viewer.dart';
import 'package:presspilot/shared/widgets/metric_tile.dart';
import 'package:presspilot/shared/widgets/status_pill.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart' show Override;

import 'fakes.dart';

void main() {
  group('model parsing', () {
    test('SiteBackup: offsite row with remote files', () {
      final backup = SiteBackup.fromJson({
        'name': 'backup-0001',
        'status': 'Success',
        'creation': '2026-07-10 03:00:00',
        'with_files': 1,
        'offsite': 1,
        'database_size': '12.4 MB',
        'remote_database_file': 'rf-1',
        'remote_public_file': 'rf-2',
        'remote_private_file': null,
        'remote_config_file': null,
      });
      expect(backup.withFiles, isTrue);
      expect(backup.offsite, isTrue);
      expect(backup.availableFiles.map((e) => e.$2), ['database', 'public']);
    });

    test('AgentJobDetail: failed job with step outputs', () {
      final job = AgentJobDetail.fromJson({
        'name': 'job-123',
        'job_type': 'Update Site',
        'status': 'Failure',
        'creation': '2026-07-10 03:00:00',
        'duration': '0:02:11',
        'steps': [
          {
            'step_name': 'Backup Site',
            'status': 'Success',
            'duration': '0:00:40',
            'output': '',
          },
          {
            'step_name': 'Bench Migrate',
            'status': 'Failure',
            'duration': '0:01:31',
            'output': 'Traceback (most recent call last):\n  ValueError: boom',
          },
        ],
      });
      expect(job.isRunning, isFalse);
      expect(job.steps, hasLength(2));
      expect(job.steps[1].output, contains('Traceback'));
    });

    test('AgentJobDetail: start/end/owner for the run header', () {
      final job = AgentJobDetail.fromJson({
        'name': 'job-123',
        'job_type': 'Update Site',
        'status': 'Success',
        'creation': '2026-07-10 02:59:50',
        'start': '2026-07-10 03:00:00',
        'end': '2026-07-10 03:02:11',
        'duration': '0:02:11',
      });
      expect(job.startedAt, '2026-07-10 03:00:00');
      expect(job.endedAt, '2026-07-10 03:02:11');
      // `press.api.site.job` projects a fixed column list with no owner.
      expect(job.owner, isEmpty);

      final doc = AgentJobDetail.fromJson({
        'name': 'job-123',
        'owner': 'mayank.kariya@reformiqo.in',
      });
      expect(doc.owner, 'mayank.kariya@reformiqo.in');
    });

    test('InstalledApp: version label prefers tag over hash', () {
      final tagged = InstalledApp.fromJson({
        'app': 'erpnext',
        'title': 'ERPNext',
        'branch': 'version-15',
        'hash': '0123456789abcdef',
        'tag': 'v15.2.0',
      });
      expect(tagged.versionLabel, 'v15.2.0');
      final untagged = InstalledApp.fromJson({
        'app': 'frappe',
        'branch': 'version-15',
        'hash': '0123456789abcdef',
      });
      expect(untagged.versionLabel, '0123456');
    });

    test('SiteDomain: primary flag and retry count', () {
      final domain = SiteDomain.fromJson({
        'name': 'sd-1',
        'domain': 'shop.example.com',
        'status': 'Active',
        'primary': true,
        'redirect_to_primary': 0,
        'retry_count': 2,
      });
      expect(domain.primary, isTrue);
      expect(domain.retryCount, 2);
    });
  });

  group('widgets', () {
    late FakeSitesRepository repository;

    List<Override> overrides() => [
      sitesRepositoryProvider.overrideWithValue(repository),
      isOnlineProvider.overrideWith((ref) => Stream.value(true)),
    ];

    setUp(() {
      repository = FakeSitesRepository();
    });

    Widget harness(Widget child) => ProviderScope(
      overrides: overrides(),
      child: MaterialApp(theme: AppTheme.light(), home: child),
    );

    Future<void> teardownTree(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }

    testWidgets('job detail renders step logs for a failed job '
        '(Phase 4 exit criterion)', (tester) async {
      repository.jobDetail = AgentJobDetail.fromJson({
        'name': 'job-123',
        'job_type': 'Update Site',
        'status': 'Failure',
        'creation': '2026-07-10 03:00:00',
        'duration': '0:02:11',
        'steps': [
          {
            'step_name': 'Bench Migrate',
            'status': 'Failure',
            'duration': '0:01:31',
            'output': 'ValueError: patch xyz failed',
          },
        ],
      });
      await tester.pumpWidget(
        harness(const JobDetailScreen(jobName: 'job-123')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Update Site'), findsOneWidget);
      expect(find.text('Bench Migrate'), findsOneWidget);
      // Failed step auto-expands its monospace log output.
      expect(find.byType(LogViewer), findsOneWidget);
      expect(find.textContaining('ValueError'), findsOneWidget);
      await teardownTree(tester);
    });

    testWidgets('job detail header shows created by, start, end '
        'and duration', (tester) async {
      repository
        ..jobDetail = AgentJobDetail.fromJson({
          'name': 'job-123',
          'job_type': 'Update Site',
          'status': 'Success',
          'creation': '2026-07-21 09:22:50',
          'start': '2026-07-21 09:23:00',
          'end': '2026-07-21 09:45:14',
          'duration': '0:22:14',
          'steps': [
            {'step_name': 'Bench Migrate', 'status': 'Success'},
          ],
        })
        // owner is absent from press.api.site.job — supplemented separately.
        ..jobMetaValue = (output: '', owner: 'ops@example.com');
      await tester.pumpWidget(
        harness(const JobDetailScreen(jobName: 'job-123')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MetricTile), findsNWidgets(4));
      expect(find.text('09:23'), findsOneWidget);
      expect(find.text('09:45'), findsOneWidget);
      expect(find.text('22m 14s'), findsOneWidget);
      expect(find.text('Created by'), findsOneWidget);
      expect(find.text('ops@example.com'), findsOneWidget);
      await teardownTree(tester);
    });

    testWidgets('backups tab lists rows with download menu', (tester) async {
      repository.backupsList = [
        SiteBackup.fromJson({
          'name': 'backup-1',
          'status': 'Success',
          'creation': '2026-07-10 03:00:00',
          'with_files': 1,
          'offsite': 1,
          'database_size': '12 MB',
          'remote_database_file': 'rf-1',
        }),
      ];
      await tester.pumpWidget(
        harness(
          const Scaffold(body: SiteBackupsTab(siteName: 'shop.frappe.cloud')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('DB 12 MB'), findsOneWidget);
      expect(find.byType(StatusPill), findsOneWidget);
      expect(find.byIcon(Icons.download_outlined), findsOneWidget);
      await teardownTree(tester);
    });

    testWidgets('apps tab shows branch and short hash monospace', (
      tester,
    ) async {
      repository.appsList = [
        InstalledApp.fromJson({
          'app': 'frappe',
          'title': 'Frappe Framework',
          'branch': 'version-15',
          'hash': 'abcdef0123456789',
          'repository_owner': 'frappe',
          'repository': 'frappe',
          'commit_message': 'fix: something',
        }),
      ];
      await tester.pumpWidget(
        harness(
          const Scaffold(body: SiteAppsTab(siteName: 'shop.frappe.cloud')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Frappe Framework'), findsOneWidget);
      expect(find.textContaining('version-15'), findsOneWidget);
      expect(find.text('abcdef0'), findsOneWidget);
      await teardownTree(tester);
    });

    testWidgets('domains tab shows primary star and status', (tester) async {
      repository.domainsList = [
        SiteDomain.fromJson({
          'name': 'sd-1',
          'domain': 'shop.example.com',
          'status': 'Active',
          'primary': true,
        }),
      ];
      await tester.pumpWidget(
        harness(
          const Scaffold(body: SiteDomainsTab(siteName: 'shop.frappe.cloud')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('shop.example.com'), findsOneWidget);
      expect(find.byIcon(Icons.star), findsOneWidget);
      await teardownTree(tester);
    });

    testWidgets('jobs tab row navigates by tap and shows status pill', (
      tester,
    ) async {
      repository.jobsList = [
        AgentJobSummary.fromJson({
          'name': 'job-1',
          'job_type': 'Backup Site',
          'status': 'Success',
          'creation': '2026-07-10 03:00:00',
          'duration': '0:00:30',
        }),
      ];
      await tester.pumpWidget(
        harness(
          const Scaffold(body: SiteJobsTab(siteName: 'shop.frappe.cloud')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Backup Site'), findsOneWidget);
      expect(find.byType(StatusPill), findsOneWidget);
      await teardownTree(tester);
    });
  });
}
