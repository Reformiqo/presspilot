import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/network/lenient_cookie_manager.dart';

import '../../helpers/frappe_cookie_fixture.dart';
import '../../helpers/stub_adapter.dart';

void main() {
  group('parseSetCookiesLeniently', () {
    test('the live Frappe batch survives in full (API_MAP §2.2)', () {
      final result = parseSetCookiesLeniently(frappeLoginSetCookies());

      expect(result.cookies, hasLength(6));
      final sid = result.cookies.singleWhere((cookie) => cookie.name == 'sid');
      expect(sid.value, kTestSid);
      expect(sid.httpOnly, isTrue);
      expect(sid.secure, isTrue);
      expect(sid.path, '/');

      final names = result.cookies.map((cookie) => cookie.name);
      expect(
        names,
        containsAll([
          'system_user',
          'full_name',
          'user_id',
          'user_lang',
          'user_image',
        ]),
      );
      // Only the RFC-illegal values needed salvage; sid never does.
      expect(result.salvagedNames, containsAll(['full_name', 'user_image']));
      expect(result.salvagedNames, isNot(contains('sid')));
      expect(result.skippedNames, isEmpty);

      final fullName = result.cookies.singleWhere(
        (cookie) => cookie.name == 'full_name',
      );
      expect(fullName.value, Uri.encodeComponent('Jane María Doe'));
    });

    test('garbage lines never throw and never cost the batch', () {
      final result = parseSetCookiesLeniently([
        '',
        '   ',
        'noequals',
        '=orphanvalue',
        'a=b; Expires=NotADate; Max-Age=NaN',
        'sid=$kTestSid; Path=/',
      ]);

      expect(
        result.cookies.map((cookie) => cookie.name),
        containsAllInOrder(['a', 'sid']),
      );
      final survivor = result.cookies.singleWhere(
        (cookie) => cookie.name == 'a',
      );
      expect(survivor.value, 'b');
      expect(survivor.expires, isNull);
      expect(result.skippedNames, hasLength(2));
    });

    test('quoted values are unwrapped before re-validation', () {
      final result = parseSetCookiesLeniently([
        'full_name="Jane Doe"; Path=/',
      ]);
      expect(result.cookies.single.value, Uri.encodeComponent('Jane Doe'));
    });

    test('a deletion cookie keeps its expiry so the jar purges it', () async {
      final jar = CookieJar();
      final uri = Uri.parse('https://cloud.frappe.io');
      await jar.saveFromResponse(
        uri,
        parseSetCookiesLeniently(['sid=$kTestSid; Path=/']).cookies,
      );
      expect(await jar.loadForRequest(uri), hasLength(1));

      await jar.saveFromResponse(
        uri,
        parseSetCookiesLeniently([
          'sid=; Path=/; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Max-Age=0',
        ]).cookies,
      );
      expect(await jar.loadForRequest(uri), isEmpty);
    });
  });

  group('LenientCookieManager', () {
    Dio dioWith(
      CookieJar jar,
      ResponseBody Function(RequestOptions options) handler,
    ) {
      final dio = Dio(BaseOptions(baseUrl: 'https://cloud.frappe.io'))
        ..httpClientAdapter = StubAdapter(handler);
      dio.interceptors.insert(0, LenientCookieManager(jar));
      return dio;
    }

    test('a malformed sibling never drops the batch or fails the call', () async {
      final jar = CookieJar();
      final dio = dioWith(jar, (options) {
        if (options.path == '/login') {
          return ResponseBody.fromString(
            'ok',
            200,
            headers: {
              'set-cookie': frappeLoginSetCookies(),
            },
          );
        }
        return ResponseBody.fromString('ok', 200);
      });

      final response = await dio.get<String>('/login');
      expect(response.statusCode, 200);

      final cookies = await jar.loadForRequest(
        Uri.parse('https://cloud.frappe.io'),
      );
      expect(cookies.map((cookie) => cookie.name), contains('sid'));
    });

    test('the next request carries the jar as a merged Cookie header', () async {
      final jar = CookieJar();
      String? seenCookieHeader;
      final dio = dioWith(jar, (options) {
        if (options.path == '/login') {
          return ResponseBody.fromString(
            'ok',
            200,
            headers: {
              'set-cookie': ['sid=$kTestSid; Path=/'],
            },
          );
        }
        seenCookieHeader = options.headers['cookie'] as String?;
        return ResponseBody.fromString('ok', 200);
      });

      await dio.get<String>('/login');
      await dio.get<String>('/next');

      expect(seenCookieHeader, contains('sid=$kTestSid'));
    });

    test('a preset Cookie header is deduped with the jar winning', () async {
      final jar = CookieJar();
      await jar.saveFromResponse(Uri.parse('https://cloud.frappe.io'), [
        Cookie('sid', kTestSid)..path = '/',
      ]);
      String? seenCookieHeader;
      final dio = dioWith(jar, (options) {
        seenCookieHeader = options.headers['cookie'] as String?;
        return ResponseBody.fromString('ok', 200);
      });

      await dio.get<String>(
        '/next',
        options: Options(headers: {'cookie': 'sid=stale; other=1'}),
      );

      expect(seenCookieHeader, contains('sid=$kTestSid'));
      expect(seenCookieHeader, isNot(contains('sid=stale')));
      expect(seenCookieHeader, contains('other=1'));
    });

    test('cookies on error responses are still saved', () async {
      final jar = CookieJar();
      final dio = dioWith(jar, (options) {
        return ResponseBody.fromString(
          'denied',
          403,
          headers: {
            'set-cookie': ['sid=$kTestSid; Path=/'],
          },
        );
      });

      await expectLater(dio.get<String>('/guarded'), throwsA(isA<DioException>()));
      final cookies = await jar.loadForRequest(
        Uri.parse('https://cloud.frappe.io'),
      );
      expect(cookies.map((cookie) => cookie.name), contains('sid'));
    });
  });
}
