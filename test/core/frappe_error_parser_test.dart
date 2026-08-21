import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/errors/frappe_error_parser.dart';

void main() {
  group('FrappeErrorParser.serverMessages', () {
    test('parses the double-encoded _server_messages list', () {
      // Shape captured live from cloud.frappe.io (Phase 0 research).
      const raw =
          '["{\\"message\\": \\"Invalid login credentials\\", \\"title\\": \\"Message\\", \\"indicator\\": \\"red\\"}"]';
      final messages = FrappeErrorParser.serverMessages({
        '_server_messages': raw,
      });
      expect(messages, ['Invalid login credentials']);
    });

    test('strips HTML details/summary wrappers', () {
      const raw =
          '["{\\"message\\": \\"<details><summary>You are not permitted to access this resource.</summary>Function <strong>press.api.account.me</strong> is not whitelisted.</details>\\"}"]';
      final messages = FrappeErrorParser.serverMessages({
        '_server_messages': raw,
      });
      expect(messages, hasLength(1));
      expect(messages.first, contains('You are not permitted'));
      expect(messages.first, isNot(contains('<')));
    });

    test('parses multiple messages in order', () {
      const raw =
          '["{\\"message\\": \\"first\\"}", "{\\"message\\": \\"second\\"}"]';
      expect(FrappeErrorParser.serverMessages({'_server_messages': raw}), [
        'first',
        'second',
      ]);
    });

    test('tolerates plain-string entries', () {
      const raw = '["\\"just a string\\""]';
      expect(FrappeErrorParser.serverMessages({'_server_messages': raw}), [
        'just a string',
      ]);
    });

    test('returns empty for garbage input', () {
      expect(
        FrappeErrorParser.serverMessages({'_server_messages': '{not json'}),
        isEmpty,
      );
      expect(
        FrappeErrorParser.serverMessages({'_server_messages': 42}),
        isEmpty,
      );
      expect(FrappeErrorParser.serverMessages(const {}), isEmpty);
    });
  });

  group('FrappeErrorParser.firstServerMessage', () {
    test('prefers _server_messages over message', () {
      const raw = '["{\\"message\\": \\"from list\\"}"]';
      final result = FrappeErrorParser.firstServerMessage({
        '_server_messages': raw,
        'message': 'top-level',
      });
      expect(result, 'from list');
    });

    test('falls back to top-level message', () {
      expect(
        FrappeErrorParser.firstServerMessage({
          'message': 'Invalid login credentials',
        }),
        'Invalid login credentials',
      );
    });

    test('falls back to exception text after the class name', () {
      expect(
        FrappeErrorParser.firstServerMessage({
          'exception':
              'frappe.exceptions.ValidationError: Please wait before retrying',
        }),
        'Please wait before retrying',
      );
    });

    test('returns null when nothing usable', () {
      expect(FrappeErrorParser.firstServerMessage(const {}), isNull);
    });
  });

  group('FrappeErrorParser.excType', () {
    test('reads exc_type', () {
      expect(
        FrappeErrorParser.excType({'exc_type': 'AuthenticationError'}),
        'AuthenticationError',
      );
      expect(FrappeErrorParser.excType(const {}), isNull);
    });
  });
}
