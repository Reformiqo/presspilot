import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/analytics/screen_names.dart';

void main() {
  group('screenNameFor', () {
    test('reduces identifier-bearing routes to their pattern', () {
      expect(screenNameFor('/sites/acme.frappe.cloud'), '/sites/:name');
      expect(
        screenNameFor('/sites/acme.frappe.cloud/logs/web.error.log'),
        '/sites/:name/logs/:log',
      );
      expect(
        screenNameFor('/billing/invoices/ACC-INV-2026-00042'),
        '/billing/invoices/:name',
      );
      expect(
        screenNameFor('/benches/prod-group/bench/bench-0042/logs/worker.log'),
        '/benches/:name/bench/:bench/logs/:log',
      );
      expect(screenNameFor('/team/roles/Site Manager'), '/team/roles/:name');
    });

    test('prefers the literal route over the parameterised sibling', () {
      expect(screenNameFor('/sites/new'), '/sites/new');
      expect(screenNameFor('/benches/new'), '/benches/new');
      expect(screenNameFor('/servers/new'), '/servers/new');
      expect(screenNameFor('/partner/leads/new'), '/partner/leads/new');
      // ...while a real resource named the same still maps to the pattern.
      expect(screenNameFor('/partner/leads/CRM-LEAD-0001'),
          '/partner/leads/:name');
    });

    test('drops the query string', () {
      // The log browser passes the document and log names as query
      // parameters, which are every bit as identifying as a path segment.
      expect(
        screenNameFor(
          '/log-browser/view?type=site&doc=acme.frappe.cloud&log=web.error.log',
        ),
        '/log-browser/view',
      );
    });

    test('fails closed on anything unrecognised', () {
      expect(screenNameFor('/not/a/real/route'), fallbackScreenName);
      expect(screenNameFor('/sites/a/b/c/d/e'), fallbackScreenName);
      expect(screenNameFor('/'), fallbackScreenName);
      expect(screenNameFor(''), fallbackScreenName);
    });

    test('handles trailing slashes and repeated separators', () {
      expect(screenNameFor('/dashboard/'), '/dashboard');
      expect(screenNameFor('//sites//acme.frappe.cloud//'), '/sites/:name');
    });

    // The load-bearing guarantee. Rather than trusting the case list above,
    // substitute a sentinel into every parameter slot of every declared
    // pattern and assert the sentinel never survives into the reported name.
    // A new route added to _patterns is covered automatically.
    test('no identifier can survive any declared route', () {
      const sentinel = 'acme-secret.frappe.cloud';
      for (final pattern in declaredScreenPatterns) {
        final location = pattern
            .split('/')
            .map((segment) => segment.startsWith(':') ? sentinel : segment)
            .join('/');
        final reported = screenNameFor(location);
        expect(
          reported,
          isNot(contains(sentinel)),
          reason: 'pattern $pattern leaked its identifier as "$reported"',
        );
        expect(
          reported,
          pattern,
          reason: 'pattern $pattern did not round-trip',
        );
      }
    });
  });
}
