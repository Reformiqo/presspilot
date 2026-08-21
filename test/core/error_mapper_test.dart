import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/errors/error_mapper.dart';
import 'package:presspilot/core/errors/failure.dart';

DioException _responseError(int status, Map<String, dynamic> body) {
  final options = RequestOptions(path: '/api/method/x');
  return DioException(
    requestOptions: options,
    type: DioExceptionType.badResponse,
    response: Response<dynamic>(
      requestOptions: options,
      statusCode: status,
      data: body,
    ),
  );
}

void main() {
  group('ErrorMapper', () {
    test('maps connection timeout to NetworkFailure', () {
      final failure = ErrorMapper.map(
        DioException(
          requestOptions: RequestOptions(path: '/x'),
          type: DioExceptionType.connectionTimeout,
        ),
      );
      expect(failure, isA<NetworkFailure>());
    });

    test('maps connection error to NetworkFailure', () {
      final failure = ErrorMapper.map(
        DioException(
          requestOptions: RequestOptions(path: '/x'),
          type: DioExceptionType.connectionError,
        ),
      );
      expect(failure, isA<NetworkFailure>());
    });

    test('maps 401 invalid login to AuthFailure.invalidCredentials', () {
      // Exact live shape from POST /api/method/login with wrong password.
      final failure = ErrorMapper.map(
        _responseError(401, {
          'message': 'Invalid login credentials',
          'exc_type': 'AuthenticationError',
        }),
      );
      expect(failure, isA<AuthFailure>());
      expect((failure as AuthFailure).kind, AuthFailureKind.invalidCredentials);
    });

    test('maps other 401s to sessionInvalid', () {
      final failure = ErrorMapper.map(_responseError(401, const {}));
      expect(failure, isA<AuthFailure>());
      expect((failure as AuthFailure).kind, AuthFailureKind.sessionInvalid);
    });

    test('maps 403 to PermissionFailure and keeps the server message', () {
      const raw =
          '["{\\"message\\": \\"<details><summary>You are not permitted to access this resource.</summary>x</details>\\"}"]';
      final failure = ErrorMapper.map(
        _responseError(403, {
          'exc_type': 'PermissionError',
          '_server_messages': raw,
        }),
      );
      expect(failure, isA<PermissionFailure>());
      expect(failure.message, contains('not permitted'));
      expect(failure.detail, contains('403'));
    });

    test('maps 417 ValidationError with server message', () {
      const raw =
          '["{\\"message\\": \\"Please wait for 30 seconds before requesting a new OTP\\"}"]';
      final failure = ErrorMapper.map(
        _responseError(417, {
          'exc_type': 'ValidationError',
          '_server_messages': raw,
        }),
      );
      expect(failure, isA<ValidationFailure>());
      expect(failure.message, contains('30 seconds'));
      expect((failure as ValidationFailure).excType, 'ValidationError');
    });

    test('maps 429 to RateLimitFailure', () {
      final failure = ErrorMapper.map(_responseError(429, const {}));
      expect(failure, isA<RateLimitFailure>());
    });

    test('maps 500 to ServerFailure', () {
      final failure = ErrorMapper.map(_responseError(500, const {}));
      expect(failure, isA<ServerFailure>());
    });

    test('passes through an existing Failure unchanged', () {
      const original = ValidationFailure(message: 'x');
      expect(ErrorMapper.map(original), same(original));
    });

    test('wraps unknown errors', () {
      final failure = ErrorMapper.map(StateError('boom'));
      expect(failure, isA<UnknownFailure>());
      expect(failure.detail, contains('boom'));
    });
  });
}
