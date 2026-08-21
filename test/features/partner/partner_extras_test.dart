import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/network/frappe_api.dart';
import 'package:presspilot/features/partner/data/partner_repository.dart';
import 'package:presspilot/features/partner/domain/partner_extra_models.dart';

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
  late PartnerRepository repository;

  setUp(() {
    api = RecordingApi();
    repository = PartnerRepository(api);
  });

  group('Partner extras wire contracts (API_MAP §21)', () {
    test(
      'apply_for_certificate sends member_name + certificate_type',
      () async {
        await repository.applyForCertificate(
          memberName: 'Jane Doe',
          certificateType: 'Framework',
        );

        final call = api.calls.single;
        expect(call.method, 'press.api.partner.apply_for_certificate');
        expect(call.args, {
          'member_name': 'Jane Doe',
          'certificate_type': 'Framework',
        });
      },
    );

    test('create_audit_request sends audit_date + audit_type', () async {
      await repository.createAuditRequest(
        auditDate: '2026-08-01',
        auditType: 'Onsite',
      );

      expect(api.calls.single.args, {
        'audit_date': '2026-08-01',
        'audit_type': 'Onsite',
      });
    });

    test('audits/non-conformances read the partner doctypes', () async {
      api.response = <Map<String, dynamic>>[];
      await repository.audits('team-a');
      await repository.nonConformances('AUDIT-1');

      expect(api.calls.first.args?['doctype'], 'Partner Audit');
      expect(api.calls.first.args?['filters'], {'team': 'team-a'});
      expect(api.calls.last.args?['doctype'], 'Partner Non Conformance');
      expect(api.calls.last.args?['filters'], {'partner_audit': 'AUDIT-1'});
    });

    test('followups pass id + lead; delete passes id only', () async {
      api.response = <Map<String, dynamic>>[];
      await repository.followups('PL-001', 'CRM-LEAD-9');
      await repository.deleteFollowup('FU-1');

      expect(
        api.calls.first.method,
        'press.api.partner.fetch_followup_details',
      );
      expect(api.calls.first.args, {'id': 'PL-001', 'lead': 'CRM-LEAD-9'});
      expect(api.calls.last.args, {'id': 'FU-1'});
    });

    test('update_website_info wraps the dict', () async {
      await repository.updateWebsiteInfo({'website': 'https://x.dev'});

      expect(api.calls.single.args, {
        'website_info': {'website': 'https://x.dev'},
      });
    });
  });

  group('Model parsing', () {
    test('PartnerAuditRow + NonConformanceRow tolerate nulls', () {
      final audit = PartnerAuditRow.fromJson({
        'name': 'AUDIT-1',
        'status': 'Scheduled',
        'proposed_audit_date': '2026-08-01',
      });
      expect(audit.auditDate, '');
      expect(audit.proposedAuditDate, '2026-08-01');

      final nc = NonConformanceRow.fromJson({'name': 'NC-1'});
      expect(nc.status, '');
    });
  });
}
