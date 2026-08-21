import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/errors/failure.dart';
import 'package:presspilot/features/auth/data/auth_repository_impl.dart';
import 'package:presspilot/features/auth/domain/auth_models.dart';

/// Serves canned responses so the token-exchange branches can be exercised
/// without a live Press instance.
class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => handler(options);
}

ResponseBody _json(Map<String, dynamic> body, int status) =>
    ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

/// The verbatim shape cloud.frappe.io returns for a guest call to a
/// non-guest method — Frappe reuses this wording for "you are not signed
/// in", which is what makes it so misleading (API_MAP §2.2).
Map<String, dynamic> _notWhitelistedBody() {
  final message = jsonEncode({
    'message':
        '<details><summary>You are not permitted to access this resource.'
        '</summary>Function <strong>press.api.account.create_api_secret'
        '</strong> is not whitelisted.</details>',
    'title': 'Method Not Allowed',
    'indicator': 'red',
    'raise_exception': 1,
  });
  return {
    'exc_type': 'PermissionError',
    '_server_messages': jsonEncode([message]),
  };
}

AuthRepositoryImpl _repository(_StubAdapter adapter) {
  const serverUrl = 'https://cloud.frappe.io';
  final dio = Dio(
    BaseOptions(baseUrl: serverUrl, contentType: Headers.jsonContentType),
  )..httpClientAdapter = adapter;
  return AuthRepositoryImpl(serverUrl: serverUrl, dio: dio);
}

void main() {
  group('exchangeToken', () {
    test(
      '403 "not whitelisted" → actionable TokenExchangeFailure, not a dead end',
      () async {
        final repository = _repository(
          _StubAdapter((options) => _json(_notWhitelistedBody(), 403)),
        );

        await expectLater(
          repository.exchangeToken(),
          throwsA(
            isA<TokenExchangeFailure>()
                .having((f) => f.message, 'message', contains('API key'))
                .having(
                  (f) => f.detail,
                  'detail',
                  allOf(contains('403'), contains('absent from jar')),
                ),
          ),
        );
      },
    );

    test(
      '404 → null so cookie-session fallback still applies (SPEC §5.4)',
      () async {
        final repository = _repository(
          _StubAdapter((options) => _json(const {}, 404)),
        );
        expect(await repository.exchangeToken(), isNull);
      },
    );

    test('417 "Failed to get method" → null (old self-hosted Press)', () async {
      final repository = _repository(
        _StubAdapter(
          (options) => _json(const {
            'exc_type': 'ValidationError',
            '_server_messages':
                '["{\\"message\\": \\"Failed to get method for command '
                'press.api.account.create_api_secret\\"}"]',
          }, 417),
        ),
      );
      expect(await repository.exchangeToken(), isNull);
    });

    test('mints the token with the session cookie alone — no CSRF preflight, '
        'no CSRF header (verified live 2026-07-26)', () async {
      final requests = <RequestOptions>[];
      final repository = _repository(
        _StubAdapter((options) {
          requests.add(options);
          return _json(const {
            'message': {'api_key': 'k', 'api_secret': 's'},
          }, 200);
        }),
      );

      final credentials = await repository.exchangeToken();

      expect(credentials?.apiKey, 'k');
      expect(credentials?.apiSecret, 's');
      expect(requests, hasLength(1));
      expect(requests.single.path, contains('create_api_secret'));
      expect(
        requests.single.headers.keys.map((key) => key.toLowerCase()),
        isNot(contains('x-frappe-csrf-token')),
      );
    });

    test('400 CSRFTokenError → reads window.csrf_token from /dashboard HTML '
        'and retries once with the header', () async {
      final requests = <RequestOptions>[];
      final repository = _repository(
        _StubAdapter((options) {
          requests.add(options);
          if (options.path.contains('/dashboard')) {
            return ResponseBody.fromString(
              '<script>window.csrf_token = "tok123";</script>',
              200,
              headers: {
                Headers.contentTypeHeader: ['text/html; charset=utf-8'],
              },
            );
          }
          final attempts = requests
              .where((request) => request.path.contains('create_api_secret'))
              .length;
          return attempts > 1
              ? _json(const {
                  'message': {'api_key': 'k', 'api_secret': 's'},
                }, 200)
              : _json(const {'exc_type': 'CSRFTokenError'}, 400);
        }),
      );

      final credentials = await repository.exchangeToken();

      expect(credentials?.apiKey, 'k');
      expect(requests, hasLength(3));
      expect(requests[0].path, contains('create_api_secret'));
      expect(requests[1].path, contains('/dashboard'));
      expect(requests[2].headers['X-Frappe-CSRF-Token'], 'tok123');
    });

    test('CSRF retry gives up when the dashboard fetch fails', () async {
      final requests = <RequestOptions>[];
      final repository = _repository(
        _StubAdapter((options) {
          requests.add(options);
          if (options.path.contains('/dashboard')) {
            return _json(const {}, 500);
          }
          return _json(const {'exc_type': 'CSRFTokenError'}, 400);
        }),
      );

      await expectLater(
        repository.exchangeToken(),
        throwsA(
          isA<ValidationFailure>().having(
            (f) => f.detail,
            'detail',
            contains('CSRFTokenError'),
          ),
        ),
      );
      expect(requests, hasLength(2)); // No blind retry without a token.
    });

    test(
      'CSRF retry gives up when the dashboard has no usable token',
      () async {
        final requests = <RequestOptions>[];
        final repository = _repository(
          _StubAdapter((options) {
            requests.add(options);
            if (options.path.contains('/dashboard')) {
              // A guest-rendered dashboard embeds the literal string "None".
              return ResponseBody.fromString(
                '<script>window.csrf_token = "None";</script>',
                200,
                headers: {
                  Headers.contentTypeHeader: ['text/html; charset=utf-8'],
                },
              );
            }
            return _json(const {'exc_type': 'CSRFTokenError'}, 400);
          }),
        );

        await expectLater(
          repository.exchangeToken(),
          throwsA(isA<ValidationFailure>()),
        );
        expect(requests, hasLength(2));
      },
    );

    test(
      'a second CSRFTokenError is surfaced — the retry never loops',
      () async {
        final requests = <RequestOptions>[];
        final repository = _repository(
          _StubAdapter((options) {
            requests.add(options);
            if (options.path.contains('/dashboard')) {
              return ResponseBody.fromString(
                '<script>window.csrf_token = "tok123";</script>',
                200,
                headers: {
                  Headers.contentTypeHeader: ['text/html; charset=utf-8'],
                },
              );
            }
            return _json(const {'exc_type': 'CSRFTokenError'}, 400);
          }),
        );

        await expectLater(
          repository.exchangeToken(),
          throwsA(
            isA<ValidationFailure>().having(
              (f) => f.detail,
              'detail',
              contains('CSRFTokenError'),
            ),
          ),
        );
        expect(requests, hasLength(3)); // attempt → dashboard → one retry.
      },
    );
  });

  group('team resolution', () {
    /// Verbatim shape from cloud.frappe.io for a user who owns a disabled
    /// team: `get_current_team()` checks ownership without an `enabled`
    /// filter, then loads the team with one, and raises on the gap.
    Map<String, dynamic> disabledTeamBody() => {
      'exc_type': 'DoesNotExistError',
      '_server_messages': jsonEncode([
        jsonEncode({
          'message':
              "Team {'user': 'mrinal.anand@reformiqo.com', 'enabled': 1} "
              'not found',
          'title': 'Not Found',
          'indicator': 'red',
        }),
      ]),
    };

    test(
      '404 on the Team doc → TeamResolutionFailure, not a raw dict',
      () async {
        final repository = _repository(
          _StubAdapter((options) => _json(disabledTeamBody(), 404)),
        );

        await expectLater(
          repository.fetchAccount(),
          throwsA(
            isA<TeamResolutionFailure>()
                // The Python repr must never reach the user.
                .having((f) => f.message, 'message', isNot(contains('enabled')))
                .having((f) => f.detail, 'detail', contains('no X-Press-Team')),
          ),
        );
      },
    );

    test('"not part of any team" maps to the same failure', () async {
      final repository = _repository(
        _StubAdapter(
          (options) => _json(const {
            'exc_type': 'AuthenticationError',
            'message': 'User mrinal@example.com is not part of any team',
          }, 401),
        ),
      );

      await expectLater(
        repository.fetchAccount(),
        throwsA(isA<TeamResolutionFailure>()),
      );
    });

    test('a genuine 401 is still an AuthFailure, not a team problem', () async {
      final repository = _repository(
        _StubAdapter(
          (options) =>
              _json(const {'message': 'Invalid login credentials'}, 401),
        ),
      );

      await expectLater(repository.fetchAccount(), throwsA(isA<AuthFailure>()));
    });

    test('the supplied team rides on X-Press-Team', () async {
      final requests = <RequestOptions>[];
      final repository = _repository(
        _StubAdapter((options) {
          requests.add(options);
          return _json(const {
            'message': {
              'user': {'email': 'mrinal@example.com'},
              'team': {'name': '72bfa20c8e'},
              'teams': [
                {'name': '72bfa20c8e', 'team_title': 'Reformiqo'},
              ],
            },
          }, 200);
        }),
      );

      final account = await repository.fetchAccount(team: '72bfa20c8e');
      expect(requests.single.headers['X-Press-Team'], '72bfa20c8e');
      // The server echoes the header team back as `team`, which is what makes
      // a separate "preferred team" concept unnecessary upstream.
      expect(account.defaultTeam, '72bfa20c8e');
    });

    test('no team supplied → no header at all', () async {
      final requests = <RequestOptions>[];
      final repository = _repository(
        _StubAdapter((options) {
          requests.add(options);
          return _json(const {
            'message': {
              'user': {'email': 'jane@example.com'},
              'team': {'name': 'team-1'},
              'teams': [
                {'name': 'team-1', 'team_title': 'Acme'},
              ],
            },
          }, 200);
        }),
      );

      await repository.fetchAccount();
      expect(requests.single.headers.containsKey('X-Press-Team'), isFalse);
    });

    AuthRepositoryImpl dashboardStub(String script) => _repository(
      _StubAdapter(
        (options) => ResponseBody.fromString(
          '<script>$script</script>',
          200,
          headers: {
            Headers.contentTypeHeader: ['text/html; charset=utf-8'],
          },
        ),
      ),
    );

    test('fetchTeamBootstrap parses the production page — jinjaBootData emits '
        'bracket notation and tojson values', () async {
      // Verbatim shape of the built dashboard (frappe-ui vite plugin):
      // window["<key>"] = <boot[key] | tojson>;
      final repository = dashboardStub(
        '\n              window["csrf_token"] = "tok123";\n'
        '              window["default_team"] = "72bfa20c8e";\n'
        '              window["valid_teams"] = '
        '[{"name": "72bfa20c8e", "user": "kushal@reformiqo.com"}, '
        '{"name": "a1b2c3d4e5", "user": "other@example.com"}];\n',
      );

      final boot = await repository.fetchTeamBootstrap();
      expect(boot.defaultTeam, '72bfa20c8e');
      expect(boot.teams, const [
        TeamInfo(name: '72bfa20c8e', title: 'kushal@reformiqo.com'),
        TeamInfo(name: 'a1b2c3d4e5', title: 'other@example.com'),
      ]);
    });

    test('fetchTeamBootstrap still accepts dot notation', () async {
      final repository = dashboardStub(
        'window.default_team = "72bfa20c8e";\n'
        'window.valid_teams = [{"name": "72bfa20c8e", "user": "k@r.com"}];',
      );

      final boot = await repository.fetchTeamBootstrap();
      expect(boot.defaultTeam, '72bfa20c8e');
      expect(boot.teams.single.name, '72bfa20c8e');
    });

    test('a guest-rendered page (null boot values) yields nothing', () async {
      final repository = dashboardStub(
        'window["default_team"] = null;\nwindow["valid_teams"] = [];',
      );

      final boot = await repository.fetchTeamBootstrap();
      expect(boot.defaultTeam, isNull);
      expect(boot.teams, isEmpty);
    });

    test('fetchTeamBootstrap degrades to empty instead of throwing', () async {
      final repository = _repository(
        _StubAdapter((options) => _json(const {}, 500)),
      );

      // A recovery attempt must never become the error the user sees.
      final boot = await repository.fetchTeamBootstrap();
      expect(boot.defaultTeam, isNull);
      expect(boot.teams, isEmpty);
    });

    test('the CSRF scrape reads the bracket notation the built page really '
        'uses', () async {
      final requests = <RequestOptions>[];
      final repository = _repository(
        _StubAdapter((options) {
          requests.add(options);
          if (options.path.contains('/dashboard')) {
            return ResponseBody.fromString(
              '<script>window["csrf_token"] = "tok456";</script>',
              200,
              headers: {
                Headers.contentTypeHeader: ['text/html; charset=utf-8'],
              },
            );
          }
          final attempts = requests
              .where((request) => request.path.contains('create_api_secret'))
              .length;
          return attempts > 1
              ? _json(const {
                  'message': {'api_key': 'k', 'api_secret': 's'},
                }, 200)
              : _json(const {'exc_type': 'CSRFTokenError'}, 400);
        }),
      );

      final credentials = await repository.exchangeToken();
      expect(credentials?.apiKey, 'k');
      expect(requests.last.headers['X-Frappe-CSRF-Token'], 'tok456');
    });
  });
}
