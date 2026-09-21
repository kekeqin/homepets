import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/core/api_client.dart';
import 'package:pickstarpet/core/auth_session_bus.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/services/apple_sign_in_service.dart';
import 'package:pickstarpet/services/auth_service.dart';

void main() {
  late _HarnessAuthService authService;
  late AuthSessionBus sessionBus;
  late AuthNotifier notifier;

  final user = User(
    id: 1,
    publicId: 'A3K9M2',
    phone: '13800000001',
    nickname: '家长',
    role: 'admin',
    familyId: 99,
  );

  setUp(() {
    authService = _HarnessAuthService();
    sessionBus = AuthSessionBus();
    notifier = AuthNotifier(authService, AppleSignInService(), sessionBus);
  });

  tearDown(() {
    notifier.dispose();
    sessionBus.dispose();
  });

  test('restores local session before getMe returns', () async {
    expect(notifier.state.isInitialized, isFalse);
    expect(notifier.state.isAuthenticated, isFalse);

    authService.tokenCompleter.complete('token');
    await _flushMicrotasks();

    expect(notifier.state.isInitialized, isTrue);
    expect(notifier.state.isAuthenticated, isTrue);
    expect(notifier.state.user, isNull);

    authService.getMeCompleter.complete(user);
    await _flushMicrotasks();

    expect(notifier.state.isAuthenticated, isTrue);
    expect(notifier.state.user?.id, 1);
    expect(notifier.state.user?.familyId, 99);
  });

  test('goes to signed-out state when no saved token exists', () async {
    authService.tokenCompleter.complete(null);
    await _flushMicrotasks();

    expect(notifier.state.isInitialized, isTrue);
    expect(notifier.state.isAuthenticated, isFalse);
    expect(notifier.state.user, isNull);
    expect(authService.logoutCalls, 0);
    expect(authService.getMeCalls, 0);
  });

  test('forces re-login when the stored token is expired', () async {
    authService.expiresAt = DateTime.now().toUtc().subtract(
      const Duration(seconds: 1),
    );
    authService.tokenCompleter.complete('token');
    await _flushMicrotasks();

    expect(notifier.state.isInitialized, isTrue);
    expect(notifier.state.isAuthenticated, isFalse);
    expect(authService.logoutCalls, 1);
    expect(authService.getMeCalls, 0);
  });

  test(
    'keeps restored session when getMe fails with a network error',
    () async {
      authService.getMeError = DioException(
        requestOptions: RequestOptions(path: '/api/auth/me'),
        type: DioExceptionType.connectionTimeout,
      );
      authService.tokenCompleter.complete('token');
      await _flushMicrotasks();

      expect(notifier.state.isInitialized, isTrue);
      expect(notifier.state.isAuthenticated, isTrue);
      expect(authService.logoutCalls, 0);
    },
  );

  test('clears restored session when getMe rejects the token', () async {
    authService.getMeError = DioException(
      requestOptions: RequestOptions(path: '/api/auth/me'),
      response: Response<Map<String, dynamic>>(
        requestOptions: RequestOptions(path: '/api/auth/me'),
        statusCode: 401,
        data: const <String, dynamic>{'detail': '无效的认证凭据'},
      ),
      type: DioExceptionType.badResponse,
    );
    authService.tokenCompleter.complete('token');
    await _flushMicrotasks();

    expect(notifier.state.isInitialized, isTrue);
    expect(notifier.state.isAuthenticated, isFalse);
    expect(authService.logoutCalls, 1);
  });
}

Future<void> _flushMicrotasks() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _HarnessAuthService extends AuthService {
  _HarnessAuthService() : super(_FakeApiClient());

  final tokenCompleter = Completer<String?>();
  final getMeCompleter = Completer<User>();
  DateTime? expiresAt = DateTime.now().toUtc().add(const Duration(days: 20));
  Object? getMeError;
  int getMeCalls = 0;
  int logoutCalls = 0;

  @override
  Future<String?> getSavedToken() => tokenCompleter.future;

  @override
  Future<DateTime?> getTokenExpiresAt() async => expiresAt;

  @override
  Future<void> refreshAccessTokenIfNeeded({DateTime? now}) async {}

  @override
  Future<User> getMe() async {
    getMeCalls++;
    final error = getMeError;
    if (error != null) {
      throw error;
    }
    return getMeCompleter.future;
  }

  @override
  Future<void> logout() async {
    logoutCalls++;
  }
}

class _FakeApiClient extends ApiClient {
  _FakeApiClient() : super(AuthSessionBus());
}
