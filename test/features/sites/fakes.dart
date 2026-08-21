import 'package:dio/dio.dart';
import 'package:presspilot/core/errors/failure.dart';
import 'package:presspilot/core/network/frappe_api.dart';
import 'package:presspilot/features/sites/data/sites_repository.dart';
import 'package:presspilot/features/sites/domain/site_models.dart';
import 'package:presspilot/features/sites/domain/site_tab_models.dart';

SiteSummary summary({
  String name = 'shop.frappe.cloud',
  String status = 'Active',
  bool updateAvailable = false,
  String? trialEndDate,
}) {
  return SiteSummary(
    name: name,
    hostName: name,
    status: status,
    plan: 'USD 25',
    version: 'Version 15',
    regionInfo: const RegionInfo(title: 'Mumbai'),
    updateAvailable: updateAvailable,
    trialEndDate: trialEndDate,
  );
}

SiteDetails details({
  String name = 'shop.frappe.cloud',
  String status = 'Active',
}) {
  return SiteDetails(
    name: name,
    hostName: name,
    status: status,
    group: 'bench-0001',
    frappeVersion: 'Version 15',
    regionInfo: const RegionInfo(title: 'Mumbai'),
    info: const SiteOwnerInfo(
      createdOn: '2026-01-15 10:00:00',
      lastDeployed: '2026-07-01 09:00:00',
      autoUpdatesEnabled: true,
    ),
  );
}

class FakeSitesRepository extends SitesRepository {
  FakeSitesRepository() : super(FrappeApi(Dio()));

  List<SiteSummary> sites = [summary()];
  SiteDetails detail = details();
  SitePlanUsage? usage = const SitePlanUsage(
    usageInPercent: {'cpu': 12, 'database': 30, 'disk': 8},
    totalCpuUsageHours: 0.4,
    totalDatabaseUsage: 210,
    maxDatabaseUsage: 1024,
    totalStorageUsage: 80,
    maxStorageUsage: 10240,
  );
  SiteUpdateInfo? updateInfo = const SiteUpdateInfo();
  Failure? listFailure;
  Failure? detailFailure;
  Failure? actionFailure;
  final actions = <(String, SiteAction, bool)>[];

  List<SiteBackup> backupsList = [];
  List<AgentJobSummary> jobsList = [];
  AgentJobDetail jobDetail = const AgentJobDetail(name: 'job-0');
  AgentJobMeta jobMetaValue = (output: '', owner: '');
  List<InstalledApp> appsList = [];
  List<SiteDomain> domainsList = [];

  @override
  Future<List<SiteBackup>> backups(String name) async => backupsList;

  @override
  Future<String> backupDownloadLink({
    required String name,
    required String backup,
    required String file,
  }) async => 'https://example.com/$backup/$file';

  @override
  Future<List<AgentJobSummary>> jobs(
    String name, {
    int start = 0,
    int limit = 20,
  }) async => jobsList;

  @override
  Future<AgentJobDetail> job(String jobName) async => jobDetail;

  @override
  Future<AgentJobMeta> jobMeta(String jobName) async => jobMetaValue;

  @override
  Future<List<InstalledApp>> installedApps(String name) async => appsList;

  @override
  Future<List<SiteDomain>> domains(String name) async => domainsList;

  @override
  Future<List<SiteSummary>> listSites() async {
    final error = listFailure;
    if (error != null) {
      throw error;
    }
    return sites;
  }

  @override
  Future<SiteDetails> getSite(String name) async {
    final error = detailFailure;
    if (error != null) {
      throw error;
    }
    return detail;
  }

  @override
  Future<SitePlanUsage> currentPlan(String name) async {
    final value = usage;
    if (value == null) {
      throw const ServerFailure();
    }
    return value;
  }

  @override
  Future<SiteUpdateInfo> checkForUpdates(String name) async {
    final value = updateInfo;
    if (value == null) {
      throw const ServerFailure();
    }
    return value;
  }

  @override
  Future<void> performAction(
    String name,
    SiteAction action, {
    bool withFiles = false,
    bool skipFailingPatches = false,
  }) async {
    final error = actionFailure;
    if (error != null) {
      throw error;
    }
    actions.add((name, action, withFiles));
    // Simulate server truth: lifecycle actions flip the status.
    if (action == SiteAction.deactivate) {
      detail = details(name: name, status: 'Inactive');
      sites = [
        for (final site in sites)
          if (site.name == name)
            summary(name: name, status: 'Inactive')
          else
            site,
      ];
    } else if (action == SiteAction.activate) {
      detail = details(name: name);
      sites = [
        for (final site in sites)
          if (site.name == name) summary(name: name) else site,
      ];
    }
  }
}
