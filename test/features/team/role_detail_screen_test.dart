import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/network/frappe_api.dart';
import 'package:presspilot/features/sites/application/sites_providers.dart';
import 'package:presspilot/features/team/application/team_providers.dart';
import 'package:presspilot/features/team/data/team_repository.dart';
import 'package:presspilot/features/team/domain/team_models.dart';
import 'package:presspilot/features/team/presentation/role_detail_screen.dart';
import 'package:presspilot/shared/widgets/section_card.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart' show Override;

import '../sites/fakes.dart';

class FakeTeamRepository extends TeamRepository {
  FakeTeamRepository() : super(FrappeApi(Dio()));

  PressRole role = const PressRole(name: 'ROLE-9', title: 'Ops');
  UserPermissions perms = const UserPermissions(owner: true, admin: true);
  final removed = <(String, String)>[];
  final added = <({String documentType, String documentName})>[];

  @override
  Future<PressRole> roleDoc(String name) async => role;

  @override
  Future<UserPermissions> userPermissions() async => perms;

  @override
  Future<void> addRoleResources(
    String role,
    List<({String documentType, String documentName})> resources,
  ) async {
    added.addAll(resources);
  }

  @override
  Future<void> removeRoleResource(
    String role,
    String documentType,
    String documentName,
  ) async {
    removed.add((documentType, documentName));
  }
}

/// Partner is off (the default), so the partner sub-permissions start inert.
const _role = PressRole(
  name: 'ROLE-9',
  title: 'Ops',
  resources: [
    RoleResource(
      documentType: pressSiteDoctype,
      documentName: 'shop.frappe.cloud',
    ),
    RoleResource(
      documentType: pressReleaseGroupDoctype,
      documentName: 'bench-0001',
      documentTitle: 'Production',
    ),
  ],
);

void main() {
  late FakeTeamRepository repository;
  late FakeSitesRepository sitesRepository;

  setUp(() {
    repository = FakeTeamRepository();
    sitesRepository = FakeSitesRepository()
      ..sites = [summary(), summary(name: 'blog.frappe.cloud')];
  });

  /// The Permissions tab is a long list; give it a surface tall enough that
  /// every group is laid out, so the switch assertions see real widgets.
  void useTallSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  List<Override> overrides() => [
    teamRepositoryProvider.overrideWithValue(repository),
    // Let the real list notifiers run against fake repositories — the picker
    // reads whatever they cached, so this exercises the actual wiring.
    sitesRepositoryProvider.overrideWithValue(sitesRepository),
  ];

  Widget harness() => ProviderScope(
    overrides: overrides(),
    child: const MaterialApp(home: RoleDetailScreen(roleName: 'ROLE-9')),
  );

  group('Role detail tabs', () {
    testWidgets('renders Members / Resources / Permissions', (tester) async {
      repository.role = _role;
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();

      expect(find.widgetWithText(Tab, 'Members'), findsOne);
      expect(find.widgetWithText(Tab, 'Resources'), findsOne);
      expect(find.widgetWithText(Tab, 'Permissions'), findsOne);
      expect(find.text('Ops'), findsOne);
    });

    testWidgets('Resources tab groups rows by type and titles them', (
      tester,
    ) async {
      repository.role = _role;
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(Tab, 'Resources'));
      await tester.pumpAndSettle();

      // Section per type — Servers is absent because nothing is attached.
      expect(find.text('Sites'), findsOne);
      expect(find.text('Benches'), findsOne);
      expect(find.text('Servers'), findsNothing);

      expect(find.text('shop.frappe.cloud'), findsOne);
      // document_title wins over the raw docname.
      expect(find.text('Production'), findsOne);
      expect(find.text('bench-0001'), findsOne);
      expect(find.widgetWithText(FloatingActionButton, 'Include'), findsOne);
    });

    testWidgets('empty resources show the empty state, not bare cards', (
      tester,
    ) async {
      repository.role = const PressRole(name: 'ROLE-9', title: 'Ops');
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(Tab, 'Resources'));
      await tester.pumpAndSettle();

      expect(find.textContaining('No resources yet'), findsOne);
    });

    testWidgets('an all_* flag explains that attached rows are moot', (
      tester,
    ) async {
      repository.role = _role.copyWith(allSites: true);
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(Tab, 'Resources'));
      await tester.pumpAndSettle();

      expect(find.textContaining('has no effect'), findsOne);
    });

    testWidgets('Include → pick a site → add_resource gets the pair', (
      tester,
    ) async {
      useTallSurface(tester);
      repository.role = _role;
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(Tab, 'Resources'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FloatingActionButton, 'Include'));
      await tester.pumpAndSettle();

      // shop is already attached, so only blog is offered.
      expect(
        find.widgetWithText(CheckboxListTile, 'blog.frappe.cloud'),
        findsOne,
      );
      expect(
        find.widgetWithText(CheckboxListTile, 'shop.frappe.cloud'),
        findsNothing,
      );

      await tester.tap(
        find.widgetWithText(CheckboxListTile, 'blog.frappe.cloud'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Include 1 resource'));
      await tester.pumpAndSettle();

      expect(repository.added, [
        (documentType: pressSiteDoctype, documentName: 'blog.frappe.cloud'),
      ]);
    });
  });

  group('Permissions tab', () {
    Future<void> openPermissions(WidgetTester tester) async {
      useTallSurface(tester);
      await tester.pumpWidget(harness());
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Tab, 'Permissions'));
      await tester.pumpAndSettle();
    }

    testWidgets('renders the four upstream groups', (tester) async {
      repository.role = _role;
      await openPermissions(tester);

      // Scoped to SectionCard: "Resources" is also a tab label.
      for (final group in ['Important', 'General', 'Resources', 'Partner']) {
        expect(find.widgetWithText(SectionCard, group), findsOne);
      }
      // admin_access is now editable, not a read-only pill.
      expect(find.widgetWithText(SwitchListTile, 'Administrator'), findsOne);
    });

    testWidgets('partner sub-permissions are inert while Partner is off', (
      tester,
    ) async {
      repository.role = _role;
      await openPermissions(tester);

      final dashboard = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Dashboard'),
      );
      expect(dashboard.onChanged, isNull);

      final billing = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Billing'),
      );
      expect(billing.onChanged, isNotNull);
    });

    testWidgets('partner sub-permissions enable once Partner is on', (
      tester,
    ) async {
      repository.role = _role.copyWith(allowPartner: true);
      await openPermissions(tester);

      final dashboard = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Dashboard'),
      );
      expect(dashboard.onChanged, isNotNull);
    });

    testWidgets('a non-owner admin gets read-only permissions', (tester) async {
      repository
        ..role = _role.copyWith(allowPartner: true)
        ..perms = const UserPermissions(admin: true);
      await openPermissions(tester);

      expect(find.textContaining('Only the team owner'), findsOne);
      final billing = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Billing'),
      );
      expect(billing.onChanged, isNull);
    });
  });
}
