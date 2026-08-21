import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/errors/failure.dart';
import 'package:presspilot/core/errors/feature_gate.dart';
import 'package:presspilot/features/billing/domain/billing_models.dart';

void main() {
  group('UpcomingInvoiceInfo parsing (API_MAP §12)', () {
    test('parses invoice + formatted credits', () {
      final info = UpcomingInvoiceInfo.fromJson({
        'upcoming_invoice': {
          'name': 'INV-0001',
          'status': 'Draft',
          'total': 125.5,
          'currency': 'USD',
          'period_start': '2026-07-01',
          'period_end': '2026-07-31',
          'items': [
            {
              'document_name': 'shop.frappe.cloud',
              'plan': 'USD 25',
              'quantity': 1,
              'rate': 25,
              'amount': 25,
            },
          ],
        },
        'available_credits': r'$ 10.00',
      });
      expect(info.upcomingInvoice?.total, 125.5);
      expect(info.upcomingInvoice?.items.single.amount, 25);
      expect(info.availableCredits, r'$ 10.00');
    });

    test('null invoice is fine (no charges yet)', () {
      final info = UpcomingInvoiceInfo.fromJson({
        'upcoming_invoice': null,
        'available_credits': '',
      });
      expect(info.upcomingInvoice, isNull);
    });
  });

  group('InvoiceRow (past_invoices shape, team.py:959)', () {
    test('canPayOnline needs unpaid + link + not expired', () {
      final payable = InvoiceRow.fromJson({
        'name': 'INV-1',
        'status': 'Unpaid',
        'stripe_invoice_url': 'https://stripe.com/pay/x',
        'stripe_link_expired': false,
        'total': 10,
        'currency': 'USD',
      });
      expect(payable.canPayOnline, isTrue);

      final expired = InvoiceRow.fromJson({
        'name': 'INV-2',
        'status': 'Unpaid',
        'stripe_invoice_url': 'https://stripe.com/pay/y',
        'stripe_link_expired': true,
      });
      expect(expired.canPayOnline, isFalse);

      final paid = InvoiceRow.fromJson({
        'name': 'INV-3',
        'status': 'Paid',
        'stripe_invoice_url': 'https://stripe.com/pay/z',
      });
      expect(paid.canPayOnline, isFalse);
    });
  });

  group('PaymentMethodRow', () {
    test('labels and expiry', () {
      final method = PaymentMethodRow.fromJson({
        'name': 'PM-1',
        'brand': 'visa',
        'last_4': '4242',
        'expiry_month': '12',
        'expiry_year': '2030',
        'is_default': 1,
      });
      expect(method.label, 'visa •••• 4242');
      expect(method.expiry, '12/2030');
      expect(method.isDefault, isTrue);
    });
  });

  group('BalanceTransaction (balances shape)', () {
    test('parses amount, ending balance, source/type', () {
      final txn = BalanceTransaction.fromJson({
        'name': 'BT-1',
        'creation': '2026-07-01 10:00:00',
        'amount': -25.0,
        'currency': 'USD',
        'source': 'Prepaid Credits',
        'type': 'Applied To Invoice',
        'ending_balance': 75.0,
        'description': 'Invoice payment',
        'formatted': {'amount': r'-$25.00', 'ending_balance': r'$75.00'},
      });
      expect(txn.amount, -25.0);
      expect(txn.endingBalance, 75.0);
      expect(txn.source, 'Prepaid Credits');
      expect(txn.type, 'Applied To Invoice');
    });
  });

  group('BillingForecast (billing_forecast shape)', () {
    test('parses MTD, projection, and change percentages', () {
      final forecast = BillingForecast.fromJson({
        'current_month_to_date_cost': 40.0,
        'forecasted_month_end': 120.0,
        'last_month_cost': 100.0,
        'month_over_month_change': 20.0,
        'mtd_change': 5.5,
        'currency': 'USD',
        'usage_breakdown': {'ignored': true},
      });
      expect(forecast.monthToDate, 40.0);
      expect(forecast.forecastedMonthEnd, 120.0);
      expect(forecast.lastMonth, 100.0);
      expect(forecast.momChange, 20.0);
      expect(forecast.mtdChange, 5.5);
      expect(forecast.currency, 'USD');
    });
  });

  group('feature gate (billing/partner degrade rule)', () {
    test('403 PermissionFailure locks', () {
      expect(isFeatureUnavailable(const PermissionFailure()), isTrue);
    });

    test('old Press missing endpoint (417) locks', () {
      expect(
        isFeatureUnavailable(
          const ValidationFailure(
            message:
                'Failed to get method for command '
                'press.api.billing.upcoming_invoice',
          ),
        ),
        isTrue,
      );
    });

    test('ordinary failures do NOT lock', () {
      expect(isFeatureUnavailable(const NetworkFailure()), isFalse);
      expect(isFeatureUnavailable(const ServerFailure()), isFalse);
      expect(
        isFeatureUnavailable(const ValidationFailure(message: 'Bad value')),
        isFalse,
      );
    });
  });
}
