import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pickstarpet/core/api_client.dart';
import 'package:pickstarpet/core/auth_session_bus.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/services/apple_sign_in_service.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:pickstarpet/services/personal_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
    notifier = AuthNotifier(authService, _Apple(), sessionBus);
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

  test('启动时重新获取账号后，迟到的旧资料不会覆盖当前家庭', () async {
    authService.tokenCompleter.complete('token');
    await _flushMicrotasks();
    final startup = authService.getMeCompleter;
    expect(authService.getMeCalls, 1);

    authService.getMeCompleter = Completer<User>()..complete(user);
    await notifier.refreshUser();
    expect(notifier.state.user?.familyId, 99);

    startup.complete(
      User(id: user.id, publicId: user.publicId, nickname: '家长', role: 'admin'),
    );
    await _flushMicrotasks();
    expect(notifier.state.user?.familyId, 99);
  });

  for (final method in ['短信', 'Apple']) {
    test('$method 登录成功后获取资料超时，恢复网络即可继续', () async {
      authService.tokenCompleter.complete(null);
      await _flushMicrotasks();
      authService.getMeError = DioException(
        requestOptions: RequestOptions(path: '/api/auth/me'),
        type: DioExceptionType.receiveTimeout,
      );
      final accepted = method == 'Apple'
          ? await notifier.loginWithApple()
          : await notifier.login('13800000001', '123456');
      expect(accepted, isTrue);
      expect(authService.logoutCalls, 0);
      expect(notifier.state.isAuthenticated, isTrue);
      expect(notifier.state.user, isNull);
      authService.getMeError = null;
      authService.getMeCompleter.complete(user);
      await notifier.refreshUser();
      expect(notifier.state.user?.id, user.id);
    });
  }

  test('退出后迟到的个人资料不能重新填进页面', () async {
    authService.tokenCompleter.complete('token');
    authService.getMeCompleter.complete(user);
    await _flushMicrotasks();
    authService.getMeCompleter = Completer<User>();
    final refresh = notifier.refreshUser();
    await notifier.logout();
    authService.getMeCompleter.complete(user);
    await refresh;
    expect(notifier.state.user, isNull);
    expect(notifier.state.isAuthenticated, isFalse);
  });

  test('主动退出遇到本机存储故障时隐藏个人资料并在登录页提醒', () async {
    authService.tokenCompleter.complete('token');
    authService.getMeCompleter.complete(user);
    await _flushMicrotasks();
    expect(notifier.state.isAuthenticated, isTrue);
    authService.failLogout = true;
    await notifier.logout();
    expect(notifier.state.isAuthenticated, isFalse);
    expect(notifier.state.user, isNull);
    expect(notifier.state.error, contains('本机登录信息'));
    await notifier.sendSmsCode('13800000001');
    expect(notifier.state.error, contains('本机登录信息'));
    authService.failLogout = false;
    await notifier.logout();
    expect(notifier.state.error, isNull);
    expect(authService.logoutCalls, 2);
  });

  test('服务端已注销后即使本地退出报错仍能正常结束并清理旧账号', () async {
    SharedPreferences.setMockInitialValues({
      'home_space_1': '/personal',
      'pending_completion_1_9_8_7': 'retry',
      'pending_completion_10_9_8_7': 'other',
      'active_reminder_uid': 1,
    });
    authService.tokenCompleter.complete('token');
    authService.getMeCompleter.complete(user);
    await _flushMicrotasks();
    authService.failLogout = true;
    expect(
      await notifier.deleteAccount(1, {'public_id': user.publicId}),
      isTrue,
    );
    expect(notifier.state.isAuthenticated, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('home_space_1'), isNull);
    expect(prefs.getString('pending_completion_1_9_8_7'), isNull);
    expect(prefs.getInt('active_reminder_uid'), isNull);
    expect(prefs.getString('pending_completion_10_9_8_7'), 'other');
  });

  test('短信被限流时提示稍后再试', () async {
    authService.tokenCompleter.complete(null);
    await _flushMicrotasks();
    final result = await notifier.sendSmsCode('13800000001');
    expect(result, isNull);
    expect(notifier.state.error, contains('频繁'));
  });

  test('凭据读取异常时结束启动等待，允许重新登录', () async {
    authService.tokenCompleter.completeError(StateError('设备暂时不可用'));
    await _flushMicrotasks();
    expect(notifier.state.isInitialized, isTrue);
    expect(notifier.state.isAuthenticated, isFalse);
    expect(notifier.state.error, isNotEmpty);
    expect(authService.logoutCalls, 0);
    authService.getMeCompleter.complete(user);
    expect(await notifier.login('13800000001', '123456'), isTrue);
    expect(notifier.state.error, isNull);
  });

  test('短信回执晚于登录成功，不覆盖新账号状态', () async {
    authService.tokenCompleter.complete(null);
    authService.getMeCompleter.complete(user);
    await _flushMicrotasks();
    final sms = authService.pendingSms = Completer<SmsCodeSendResult>();
    final sending = notifier.sendSmsCode('13800000001');
    await notifier.loginWithApple();
    sms.completeError(StateError('offline'));
    expect(await sending, isNull);
    expect(notifier.state.user, user);
    expect(notifier.state.error, isNull);
  });

  test('短信登录正在验证时不会同时开启另一种登录', () async {
    authService.tokenCompleter.complete(null);
    await _flushMicrotasks();
    authService.getMeCompleter.complete(user);
    final first = notifier.login('13800000001', '123456');
    expect(await notifier.loginWithApple(), isFalse);
    expect(await first, isTrue);
    expect(authService.getMeCalls, 1);
  });

  test('换号后旧个人空间操作仍绑定原用户，旧缓存不能载入新账号数据', () async {
    final container = ProviderContainer(
      overrides: [authServiceProvider.overrideWithValue(authService)],
    );
    addTearDown(container.dispose);
    final auth = container.read(authProvider.notifier);
    authService.tokenCompleter.complete(null);
    authService.getMeCompleter.complete(user);
    await auth.login('13800000001', '123456');
    final old = container.read(personalServiceProvider);
    old.dio.interceptors
      ..clear()
      ..add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            handler.resolve(
              Response(requestOptions: request, data: <String, dynamic>{}),
            );
          },
        ),
      );
    authService.getMeCompleter = Completer<User>()
      ..complete(
        User(id: 2, publicId: 'A12345', nickname: '家长', role: 'admin'),
      );
    await auth.login('13800000002', '123456');
    final current = container.read(personalServiceProvider);
    expect(current.options().extra?['expectedUserId'], 2);
    expect(old.options().extra?['expectedUserId'], 1);
    await expectLater(
      container.read(personalHomeProvider(1).future),
      throwsStateError,
    );
  });

  test('续期仍在等待时手动获取账号，完成后不再重复读取', () async {
    authService.expiresAt = DateTime.now().toUtc().add(const Duration(days: 1));
    final renewal = authService.renewal = Completer<void>();
    authService.tokenCompleter.complete('token');
    await _flushMicrotasks();
    expect(authService.getMeCalls, 0);
    authService.getMeCompleter.complete(user);
    await notifier.refreshUser();
    renewal.complete();
    await _flushMicrotasks();
    expect(authService.getMeCalls, 1);
    expect(notifier.state.user, user);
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
  var getMeCompleter = Completer<User>();
  Completer<SmsCodeSendResult>? pendingSms;
  Completer<void>? renewal;
  DateTime? expiresAt = DateTime.now().toUtc().add(const Duration(days: 20));
  Object? getMeError;
  int getMeCalls = 0;
  int logoutCalls = 0;
  bool failLogout = false;

  @override
  Future<String> login({required String phone, required String code}) async =>
      'token';

  @override
  Future<String> loginWithApple({
    required String identityToken,
    required String authorizationCode,
    String? nonce,
    String? fullName,
  }) async => 'token';

  @override
  Future<bool> deleteAccount(
    int accountId,
    Map<String, dynamic> confirmation,
  ) async => true;

  @override
  Future<SmsCodeSendResult> sendSmsCode({required String phone}) async {
    if (pendingSms != null) return pendingSms!.future;
    final request = RequestOptions(path: '/api/auth/sms');
    throw DioException(
      requestOptions: request,
      response: Response<void>(requestOptions: request, statusCode: 429),
      type: DioExceptionType.badResponse,
    );
  }

  @override
  Future<String?> getSavedToken() => tokenCompleter.future;

  @override
  Future<DateTime?> getTokenExpiresAt() async => expiresAt;

  @override
  Future<void> refreshAccessTokenIfNeeded({DateTime? now}) async {
    await renewal?.future;
  }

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
    if (failLogout) throw Exception("设备暂时不能写入");
  }
}

class _FakeApiClient extends ApiClient {
  _FakeApiClient() : super(AuthSessionBus());
}

class _Apple extends AppleSignInService {
  @override
  Future<AppleSignInCredential> signIn() async => const AppleSignInCredential(
    identityToken: 'identity',
    authorizationCode: 'approved',
    nonce: 'nonce',
  );
}
