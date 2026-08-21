import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/features/auth/domain/auth_models.dart';
import 'package:presspilot/features/partner/domain/partner_models.dart';

void main() {
  group('PartnerDetails parsing (API_MAP §13)', () {
    test('parses the frappe.io Partner doc', () {
      final details = PartnerDetails.fromJson({
        'partner_name': 'Jane Doe',
        'company_name': 'Tiny Apps Co',
        'partner_type': 'Gold',
        'email': 'partners@tiny.co',
        'custom_number_of_certified_members': 3,
      });
      expect(details.displayName, 'Tiny Apps Co');
      expect(details.partnerType, 'Gold');
      expect(details.certifiedMembers, 3);
    });
  });

  group('PartnerContributionRow parsing', () {
    test('parses invoice contribution', () {
      final row = PartnerContributionRow.fromJson({
        'customer_name': 'Acme',
        'due_date': '2026-07-31',
        'status': 'Paid',
        'currency': 'INR',
        'total_before_discount': 8300,
        'partner_total': 100.0,
      });
      expect(row.partnerTotal, 100);
      expect(row.status, 'Paid');
    });
  });

  group('Leads parsing (get_partner_leads / get_lead_details)', () {
    test('LeadRow falls back to organization for display', () {
      final row = LeadRow.fromJson({
        'name': 'LEAD-0001',
        'organization_name': 'Acme Ltd',
        'lead_name': 'Jane Roe',
        'status': 'Open',
        'lead_source': 'Referral',
      });
      expect(row.displayName, 'Acme Ltd');
      expect(row.status, 'Open');
      expect(row.source, 'Referral');
    });

    test('LeadRow with no org uses the contact name', () {
      final row = LeadRow.fromJson({
        'name': 'LEAD-0002',
        'lead_name': 'John Roe',
        'status': 'Won',
      });
      expect(row.displayName, 'John Roe');
    });

    test('LeadDetail parses the Partner Lead doc subset', () {
      final detail = LeadDetail.fromJson({
        'name': 'LEAD-0003',
        'organization_name': 'Beta Inc',
        'full_name': 'Sam Lee',
        'email': 'sam@beta.example',
        'contact_no': '+1 555',
        'domain': 'beta.example',
        'lead_source': 'Web',
        'lead_type': 'Managed',
        'status': 'Proposal/Quotation',
        'proposed_plan': 'USD 100',
        'expected_close_date': '2026-08-15',
      });
      expect(detail.displayName, 'Beta Inc');
      expect(detail.proposedPlan, 'USD 100');
      expect(detail.status, 'Proposal/Quotation');
    });
  });

  group('Dashboard parsing (stats / MRR)', () {
    test('LeadStats parses counts', () {
      final stats = LeadStats.fromJson({
        'total': 12,
        'open': 5,
        'won': 4,
        'lost': 3,
      });
      expect(stats.total, 12);
      expect(stats.open, 5);
      expect(stats.won, 4);
      expect(stats.lost, 3);
    });

    test('PartnerMrrPoint parses month total', () {
      final point = PartnerMrrPoint.fromJson({
        'due_date': '2026-07-31',
        'total_amount': 1450.0,
      });
      expect(point.dueDate, '2026-07-31');
      expect(point.totalAmount, 1450.0);
    });

    test('DashboardStatRow parses plan count', () {
      final row = DashboardStatRow.fromJson({'plan': 'USD 25', 'count': 7});
      expect(row.plan, 'USD 25');
      expect(row.count, 7);
    });

    test('LeadOwner parses label/value', () {
      final owner = LeadOwner.fromJson({
        'label': 'Jane Roe',
        'value': 'jane@tiny.co',
      });
      expect(owner.label, 'Jane Roe');
      expect(owner.value, 'jane@tiny.co');
    });
  });

  group('AccountInfo partner gate', () {
    test('empty partner email means not a partner', () {
      const account = AccountInfo(
        userEmail: 'jane@example.com',
        defaultTeam: 'team-1',
        teams: [],
      );
      expect(account.isPartner, isFalse);
    });

    test('partner email set means partner', () {
      const account = AccountInfo(
        userEmail: 'jane@example.com',
        defaultTeam: 'team-1',
        teams: [],
        partnerEmail: 'partners@tiny.co',
      );
      expect(account.isPartner, isTrue);
    });
  });
}
