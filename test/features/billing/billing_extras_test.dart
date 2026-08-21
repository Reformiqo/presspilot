import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/features/billing/domain/billing_extra_models.dart';
import 'package:presspilot/features/billing/domain/billing_models.dart';

void main() {
  group('SubscriptionsOverview parsing (billing.subscriptions, §19.1)', () {
    test('parses the three kinds', () {
      final subs = SubscriptionsOverview.fromJson({
        'sites': [
          {'name': 'shop.frappe.cloud', 'plan': 'USD 25'},
        ],
        'servers': [
          {'name': 'f1-mumbai', 'plan': 'Server 8GB'},
        ],
        'marketplace_apps': [
          {
            'name': 'insights',
            'title': 'Frappe Insights',
            'plan': 'USD 10',
            'sites': ['shop.frappe.cloud'],
          },
        ],
      });
      expect(subs.isEmpty, isFalse);
      expect(subs.sites.single.plan, 'USD 25');
      expect(subs.marketplaceApps.single.displayTitle, 'Frappe Insights');
      expect(subs.marketplaceApps.single.sites, ['shop.frappe.cloud']);
    });

    test('empty payload reads as empty', () {
      final subs = SubscriptionsOverview.fromJson(const {});
      expect(subs.isEmpty, isTrue);
    });
  });

  group('BillingForecast usage breakdown (§19.2)', () {
    test('parses nested service buckets', () {
      final forecast = BillingForecast.fromJson({
        'current_month_to_date_cost': 42.5,
        'forecasted_month_end': 90,
        'currency': 'USD',
        'usage_breakdown': {
          'month_to_date_usage_breakdown': {'Sites': 30.5, 'Servers': 12},
          'forecasted_usage_breakdown': {'Sites': 60, 'Servers': 30},
        },
      });
      expect(forecast.monthToDateBreakdown['Sites'], 30.5);
      expect(forecast.forecastedBreakdown['Servers'], 30);
    });

    test('tolerates a missing breakdown', () {
      final forecast = BillingForecast.fromJson({'currency': 'USD'});
      expect(forecast.monthToDateBreakdown, isEmpty);
    });
  });

  group('PayoutOrderRow (§19.3)', () {
    test('formats dual-currency totals', () {
      final payout = PayoutOrderRow.fromJson({
        'name': 'PO-1',
        'status': 'Paid',
        'net_total_usd': 120.5,
        'net_total_inr': 0,
      });
      expect(payout.totalLabel, '\$120.50');

      final empty = PayoutOrderRow.fromJson({'name': 'PO-2'});
      expect(empty.totalLabel, '—');
    });
  });
}
