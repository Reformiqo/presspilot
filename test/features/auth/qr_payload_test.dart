import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/features/auth/domain/qr_payload.dart';

void main() {
  group('QrSignInPayload', () {
    test('round-trips encode → parse', () {
      const payload = QrSignInPayload(
        serverUrl: 'https://cloud.frappe.io',
        apiKey: 'key123',
        apiSecret: 's3cr3t/with+chars==',
      );
      final parsed = QrSignInPayload.parse(payload.encode());
      expect(parsed, isNotNull);
      expect(parsed!.serverUrl, 'https://cloud.frappe.io');
      expect(parsed.apiKey, 'key123');
      expect(parsed.apiSecret, 's3cr3t/with+chars==');
    });

    test('server is optional', () {
      final parsed = QrSignInPayload.parse(
        'presspilot://add-profile?key=k&secret=s',
      );
      expect(parsed, isNotNull);
      expect(parsed!.serverUrl, isNull);
    });

    test('rejects foreign QR content', () {
      expect(QrSignInPayload.parse('https://example.com'), isNull);
      expect(QrSignInPayload.parse('otpauth://totp/x?secret=abc'), isNull);
      expect(QrSignInPayload.parse('random text'), isNull);
    });

    test('rejects missing key or secret', () {
      expect(QrSignInPayload.parse('presspilot://add-profile?key=k'), isNull);
      expect(
        QrSignInPayload.parse('presspilot://add-profile?secret=s'),
        isNull,
      );
    });

    test('rejects a non-http server', () {
      expect(
        QrSignInPayload.parse(
          'presspilot://add-profile?key=k&secret=s&server=ftp%3A%2F%2Fx',
        ),
        isNull,
      );
    });
  });
}
