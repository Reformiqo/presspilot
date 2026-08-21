import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/network/frappe_api.dart';

/// Records `call` invocations instead of hitting the wire.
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
  group('FrappeApi.setValue (press.api.client.set_value)', () {
    test('sends the values dict as `fieldname` and returns the doc', () async {
      final api = RecordingApi()
        ..response = {'name': 'SA-001', 'status': 'Accepted'};

      final doc = await api.setValue(
        doctype: 'Support Access',
        name: 'SA-001',
        values: {'status': 'Accepted'},
      );

      final call = api.calls.single;
      expect(call.method, 'press.api.client.set_value');
      // Upstream signature: set_value(doctype, name, fieldname, value=None)
      // where fieldname may be a dict of updates (press/api/client.py).
      expect(call.args, {
        'doctype': 'Support Access',
        'name': 'SA-001',
        'fieldname': {'status': 'Accepted'},
      });
      expect(doc['status'], 'Accepted');
    });
  });
}
