import 'package:presspilot/core/analytics/analytics_event.dart';
import 'package:presspilot/core/analytics/analytics_service.dart';

/// Test double in the house style (see test/features/auth/fakes.dart): records
/// calls in order so tests can assert on the sequence.
class RecordingAnalytics implements AnalyticsService {
  final List<AnalyticsEvent> events = <AnalyticsEvent>[];
  final List<String> screens = <String>[];
  final List<bool> collectionChanges = <bool>[];
  int activationMarks = 0;

  /// Event names in call order — the usual assertion target.
  List<String> get names => events.map((event) => event.name).toList();

  /// Every parameter value that ever reached the pipeline. Used by the
  /// leak-guard assertions.
  Iterable<Object> get allParamValues =>
      events.expand((event) => event.params.values);

  AnalyticsEvent? lastNamed(String name) =>
      events.where((event) => event.name == name).lastOrNull;

  @override
  Future<void> log(AnalyticsEvent event) async => events.add(event);

  @override
  Future<void> logScreen(String screenName) async => screens.add(screenName);

  @override
  Future<void> setCollectionEnabled({required bool enabled}) async =>
      collectionChanges.add(enabled);

  @override
  Future<void> markActivated() async => activationMarks++;
}
