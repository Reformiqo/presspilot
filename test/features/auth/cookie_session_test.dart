import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/network/frappe_dio.dart';
import 'package:presspilot/features/auth/data/auth_repository_impl.dart';

import '../../helpers/frappe_cookie_fixture.dart';
import '../../helpers/stub_adapter.dart';

/// End-to-end cookie survival through the REAL production interceptor stack
/// (buildFrappeDio + the cookie manager the repository installs). Frappe's
/// sibling cookies must never cost us the sid: one malformed Set-Cookie used
/// to fail the whole login response and leave the jar empty, so the later
/// create_api_secret call arrived as Guest → 403 (API_MAP §2.2).
void main() {
  group('session cookie survival (live-verified batch, 2026-07-26)', () {
    test('sid survives the real Frappe Set-Cookie batch end to end', () async {
      final requests = <RequestOptions>[];
      const serverUrl = 'https://cloud.frappe.io';
      final dio = buildFrappeDio(baseUrl: serverUrl)
        ..httpClientAdapter = StubAdapter((options) {
          requests.add(options);
          if (options.path.contains('/api/method/login')) {
            return ResponseBody.fromString(
              jsonEncode(const {'message': 'Logged In'}),
              200,
              headers: {
                Headers.contentTypeHeader: [Headers.jsonContentType],
                'set-cookie': frappeLoginSetCookies(),
              },
            );
          }
          if (options.path.contains('create_api_secret')) {
            final cookie = options.headers['cookie'];
            final hasSid = cookie is String && cookie.contains('sid=$kTestSid');
            // Truthful server: mints the token only when the session arrived.
            return hasSid
                ? jsonBody(const {
                    'message': {'api_key': 'k', 'api_secret': 's'},
                  }, 200)
                : jsonBody(const {'exc_type': 'PermissionError'}, 403);
          }
          return jsonBody(const {}, 404);
        });
      final repository = AuthRepositoryImpl(serverUrl: serverUrl, dio: dio);

      await repository.login(email: 'jane@example.com', password: 'pw');
      expect(await repository.sessionId(), kTestSid);

      final credentials = await repository.exchangeToken();
      expect(credentials?.apiKey, 'k');

      final secretRequest = requests.singleWhere(
        (request) => request.path.contains('create_api_secret'),
      );
      final cookieHeader = secretRequest.headers['cookie'] as String;
      expect(cookieHeader, contains('sid=$kTestSid'));
      // The malformed sibling was salvaged (re-encoded), never forwarded raw.
      expect(cookieHeader, isNot(contains('Jane María')));
      // Confirmed live 2026-07-26: no CSRF preflight, no CSRF header.
      expect(
        secretRequest.headers.keys.map((key) => key.toLowerCase()),
        isNot(contains('x-frappe-csrf-token')),
      );
      expect(
        requests.where((request) => request.path.contains('get_csrf_token')),
        isEmpty,
      );
    });

    test('Set-Cookie on a redirect hop still reaches the jar', () async {
      const serverUrl = 'https://cloud.frappe.io';
      var loginCalls = 0;
      final dio = buildFrappeDio(baseUrl: serverUrl)
        ..httpClientAdapter = StubAdapter((options) {
          if (options.path.contains('/api/method/login')) {
            loginCalls += 1;
            if (loginCalls == 1) {
              // frappecloud.com-style hop: the session rides the 3xx itself.
              return ResponseBody.fromString(
                '',
                307,
                headers: {
                  'location': ['/api/method/login'],
                  'set-cookie': [
                    'sid=$kTestSid; Path=/; Secure; HttpOnly; SameSite=Lax',
                  ],
                },
              );
            }
            return jsonBody(const {'message': 'Logged In'}, 200);
          }
          return jsonBody(const {}, 404);
        });
      final repository = AuthRepositoryImpl(serverUrl: serverUrl, dio: dio);

      await repository.login(email: 'jane@example.com', password: 'pw');
      expect(await repository.sessionId(), kTestSid);
    });
  });
}
