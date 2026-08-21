import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/network/connectivity_provider.dart';
import 'package:presspilot/core/network/frappe_api.dart';
import 'package:presspilot/core/theme/app_theme.dart';
import 'package:presspilot/features/benches/application/benches_providers.dart';
import 'package:presspilot/features/benches/data/benches_repository.dart';
import 'package:presspilot/features/benches/domain/bench_models.dart';
import 'package:presspilot/features/benches/presentation/deploy_progress_screen.dart';
import 'package:presspilot/shared/widgets/metric_tile.dart';

class _StubBenchesRepository extends BenchesRepository {
  _StubBenchesRepository(this.build) : super(FrappeApi(Dio()));

  final DeployBuild build;

  @override
  Future<DeployBuild> getBuild(String name) async => build;
}

MetricTile _durationTile(WidgetTester tester) => tester.widget<MetricTile>(
  find.byWidgetPredicate(
    (widget) => widget is MetricTile && widget.label == 'Duration',
  ),
);

void main() {
  Widget harness(DeployBuild build) => ProviderScope(
    overrides: [
      benchesRepositoryProvider.overrideWithValue(
        _StubBenchesRepository(build),
      ),
      isOnlineProvider.overrideWith((ref) => Stream.value(true)),
    ],
    child: MaterialApp(
      theme: AppTheme.light(),
      home: const DeployProgressScreen(
        benchName: 'bench-0001',
        buildName: 'dcb-1',
      ),
    ),
  );

  testWidgets('finished deploy shows created by, start, end and duration', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        DeployBuild.fromJson({
          'name': 'dcb-1',
          'status': 'Success',
          'creation': '2026-07-21 09:22:40',
          'build_start': '2026-07-21 09:23:00',
          'build_end': '2026-07-21 09:45:14',
          // Frappe Duration fieldtype — seconds, not a formatted string.
          'build_duration': 1334.0,
          'owner': 'mayank.kariya@reformiqo.in',
          'build_steps': [
            {'step_name': 'Clone Repositories', 'status': 'Success'},
            {'step_name': 'Build Image', 'status': 'Success'},
          ],
        }),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(MetricTile), findsNWidgets(4));
    expect(find.text('09:23'), findsOneWidget);
    expect(find.text('09:45'), findsOneWidget);
    expect(find.text('21 Jul 2026'), findsNWidgets(2));
    expect(find.text('22m 14s'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('Created by'), findsOneWidget);
    expect(find.text('mayank.kariya@reformiqo.in'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('running deploy ticks elapsed time and hides the end', (
    tester,
  ) async {
    final start = DateTime.now().subtract(const Duration(seconds: 30));
    await tester.pumpWidget(
      harness(
        DeployBuild.fromJson({
          'name': 'dcb-1',
          'status': 'Running',
          'build_start': start.toIso8601String(),
          'build_steps': [
            {'step_name': 'Clone Repositories', 'status': 'Success'},
            {'step_name': 'Build Image', 'status': 'Running'},
          ],
        }),
      ),
    );
    // Never pumpAndSettle here: the 1Hz elapsed ticker schedules a frame
    // every second and would spin until the settle timeout.
    await tester.pump();
    await tester.pump();

    expect(find.text('in progress'), findsOneWidget);
    expect(find.text('1 / 2'), findsOneWidget);
    // The elapsed counter runs off the wall clock, which pump() does not
    // fake — assert its shape, not an exact second.
    expect(_durationTile(tester).caption, 'elapsed');
    expect(_durationTile(tester).value, matches(RegExp(r'^\d+s$')));

    // The 1Hz ticker rebuilds without throwing or settling.
    await tester.pump(const Duration(seconds: 2));
    expect(_durationTile(tester).caption, 'elapsed');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
