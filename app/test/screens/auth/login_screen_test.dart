import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/core/api_client.dart';
import 'package:pickstarpet/core/auth_session_bus.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/screens/auth/login_screen.dart';
import 'package:pickstarpet/screens/personal/pig_choice.dart';
import 'package:pickstarpet/screens/personal/piglet.dart';
import 'package:pickstarpet/services/apple_sign_in_service.dart';
import 'package:pickstarpet/services/auth_service.dart';

void main() {
  testWidgets('先遇见小猪，再选颜色并验证，返回时保留预览', (tester) async {
    final auth = _FakeAuthService();
    _setPhoneViewport(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWithValue(auth)],
        child: const MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNothing);
    expect(tester.widget<Piglet>(find.byType(Piglet)).coat, 'rose');
    expect(find.text('用户协议'), findsOneWidget);
    expect(find.text('隐私政策'), findsOneWidget);
    await tester.tap(find.text('认识我的小猪'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('蜜桃橘'));
    await tester.pumpAndSettle();
    expect(tester.widget<Piglet>(find.byType(Piglet)).coat, 'peach');
    await tester.tap(find.text('选蜜桃橘，继续'));
    await tester.pumpAndSettle();
    expect(auth.loginCalls, 0);
    await tester.tap(find.byKey(LoginScreen.submitButtonKey));
    await tester.pumpAndSettle();
    expect(find.text('请输入有效手机号'), findsOneWidget);
    final scope = ProviderScope.containerOf(
      tester.element(find.byType(LoginScreen)),
    );
    auth.loginError = Exception('invalid credential');
    await tester.enterText(find.byType(TextFormField).first, '13800000001');
    await tester.enterText(find.byType(TextFormField).last, '123456');
    await tester.tap(find.byKey(LoginScreen.submitButtonKey));
    await tester.pumpAndSettle();
    expect(auth.loginCalls, 1);
    expect(find.text('登录失败，请稍后重试'), findsOneWidget);
    expect(scope.read(pigChoiceProvider), 'peach');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('选蜜桃橘，继续'), findsOneWidget);
    expect(scope.read(pigChoiceProvider), isNull);
    await tester.tap(find.text('我已有小猪'));
    await tester.pumpAndSettle();
    expect(scope.read(pigChoiceProvider), isNull);
    expect(tester.widget<Piglet>(find.byType(Piglet)).coat, 'rose');
    expect(find.text('13800000001'), findsNothing);
    expect(find.text('123456'), findsNothing);
  });

  testWidgets('临时颜色跟随本次成功登录，退出后清空', (tester) async {
    _setPhoneViewport(tester);
    final auth = _FakeAuthService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWithValue(auth)],
        child: const MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final scope = ProviderScope.containerOf(
      tester.element(find.byType(LoginScreen)),
    );
    for (final label in ['认识我的小猪', '奶油白', '选奶油白，继续']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    await tester.enterText(find.byType(TextFormField).first, '13800000001');
    await tester.enterText(find.byType(TextFormField).last, '123456');
    await tester.tap(find.byKey(LoginScreen.submitButtonKey));
    await tester.pumpAndSettle();
    expect(scope.read(authProvider).user?.id, 1);
    expect(scope.read(pigChoiceProvider), 'cream');
    await scope.read(authProvider.notifier).logout();
    expect(scope.read(pigChoiceProvider), isNull);
  });

  testWidgets('login button submits phone and sms code', (tester) async {
    final authService = _FakeAuthService();

    _setPhoneViewport(tester);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWithValue(authService)],
        child: const MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await _quickLogin(tester);

    await tester.enterText(find.byType(TextFormField).at(0), '13800000001');
    await tester.enterText(find.byType(TextFormField).at(1), '123456');
    await tester.tap(find.byKey(LoginScreen.submitButtonKey));
    await tester.pumpAndSettle();

    expect(authService.loginCalls, 1);
    expect(authService.lastPhone, '13800000001');
    expect(authService.lastCode, '123456');
  });

  testWidgets('send code button starts 60 second countdown', (tester) async {
    final authService = _FakeAuthService();

    _setPhoneViewport(tester);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWithValue(authService)],
        child: const MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await _quickLogin(tester);

    await tester.enterText(find.byType(TextFormField).first, '13800000001');
    await tester.tap(find.byKey(LoginScreen.sendCodeButtonKey));
    await tester.pump();

    expect(authService.sendCodeCalls, 1);
    expect(find.text('60s'), findsOneWidget);

    await tester.pump(const Duration(seconds: 60));

    expect(find.text('\u91cd\u65b0\u53d1\u9001'), findsOneWidget);
  });

  testWidgets('send code button stays available for zero cooldown', (
    tester,
  ) async {
    final authService = _FakeAuthService()..sendCodeCooldownSeconds = 0;

    _setPhoneViewport(tester);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWithValue(authService)],
        child: const MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await _quickLogin(tester);

    await tester.enterText(find.byType(TextFormField).first, '13800000001');
    await tester.tap(find.byKey(LoginScreen.sendCodeButtonKey));
    await tester.pump();

    expect(authService.sendCodeCalls, 1);
    expect(find.text('\u91cd\u65b0\u53d1\u9001'), findsOneWidget);

    await tester.tap(find.byKey(LoginScreen.sendCodeButtonKey));
    await tester.pump();

    expect(authService.sendCodeCalls, 2);
  });

  testWidgets('send code fills development sms code when backend returns it', (
    tester,
  ) async {
    final authService = _FakeAuthService()
      ..sendCodeCooldownSeconds = 0
      ..sendCodeDevCode = '123456';

    _setPhoneViewport(tester);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWithValue(authService)],
        child: const MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await _quickLogin(tester);

    await tester.enterText(find.byType(TextFormField).first, '13800000001');
    await tester.tap(find.byKey(LoginScreen.sendCodeButtonKey));
    await tester.pump();

    expect(find.text('123456'), findsOneWidget);
    expect(find.text('开发验证码：123456'), findsOneWidget);
  });

  testWidgets('小屏和大字号下可滚动到验证码、登录和协议', (tester) async {
    final auth = _FakeAuthService();
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWithValue(auth),
          appleSignInServiceProvider.overrideWithValue(
            _FakeAppleSignInService(),
          ),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: const LoginScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _quickLogin(tester);
    final send = find.byKey(LoginScreen.sendCodeButtonKey);
    await tester.ensureVisible(send);
    expect(tester.getSize(send).height, greaterThanOrEqualTo(48));
    await tester.enterText(find.byType(TextFormField).first, '13800000001');
    await tester.ensureVisible(send);
    await tester.tap(send);
    await tester.pump();
    expect(auth.sendCodeCalls, 1);
    expect(find.text('验证码已发送到尾号 0001 的手机'), findsOneWidget);
    final apple = find.byKey(LoginScreen.appleButtonKey);
    await tester.ensureVisible(apple);
    await tester.pump();
    expect(tester.getSize(apple).height, greaterThan(52));
    await tester.ensureVisible(find.text('隐私政策'));
    expect(find.text('隐私政策').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('键盘打开后可以填写验证码并点到登录', (tester) async {
    final auth = _FakeAuthService();
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWithValue(auth)],
        child: const MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await _quickLogin(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    for (final (index, value) in [(0, '13800000001'), (1, '123456')]) {
      final field = find.byType(TextFormField).at(index);
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
    }
    final submit = find.byKey(LoginScreen.submitButtonKey);
    await tester.ensureVisible(submit);
    await tester.pumpAndSettle();
    expect(tester.getRect(submit).bottom, lessThanOrEqualTo(268));
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(auth.loginCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('send code failure shows visible feedback', (tester) async {
    final authService = _FakeAuthService()
      ..sendCodeError = Exception('network unavailable');

    _setPhoneViewport(tester);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWithValue(authService)],
        child: const MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await _quickLogin(tester);

    await tester.enterText(find.byType(TextFormField).first, '13800000001');
    await tester.tap(find.byKey(LoginScreen.sendCodeButtonKey));
    await tester.pumpAndSettle();

    expect(authService.sendCodeCalls, 1);
    expect(
      find.text(
        '\u9a8c\u8bc1\u7801\u53d1\u9001\u5931\u8d25\uff0c\u8bf7\u7a0d\u540e\u91cd\u8bd5',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'invalid credentials show visible feedback when login is tapped',
    (tester) async {
      final authService = _FakeAuthService();

      _setPhoneViewport(tester);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [authServiceProvider.overrideWithValue(authService)],
          child: const MaterialApp(home: LoginScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await _quickLogin(tester);

      await tester.tap(find.byKey(LoginScreen.submitButtonKey));
      await tester.pumpAndSettle();

      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.data ==
                  '\u8bf7\u8f93\u5165\u6709\u6548\u624b\u673a\u53f7' &&
              widget.style?.fontSize == 13,
        ),
        findsOneWidget,
      );
      expect(authService.loginCalls, 0);
    },
  );

  testWidgets('apple login button submits apple credential', (tester) async {
    final authService = _FakeAuthService();
    final appleSignInService = _FakeAppleSignInService();

    _setPhoneViewport(tester);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWithValue(authService),
          appleSignInServiceProvider.overrideWithValue(appleSignInService),
        ],
        child: const MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await _quickLogin(tester);

    await tester.tap(find.byKey(LoginScreen.appleButtonKey));
    await tester.pumpAndSettle();

    expect(appleSignInService.signInCalls, 1);
    expect(authService.appleLoginCalls, 1);
    expect(authService.lastIdentityToken, 'identity-token');
    expect(authService.lastAuthorizationCode, 'authorization-code');
    expect(authService.lastNonce, 'nonce-value');
    expect(authService.lastFullName, 'Apple Parent');
  });
}

Future<void> _quickLogin(WidgetTester tester) async {
  final action = find.text('已有账号，登录');
  await tester.ensureVisible(action);
  await tester.pumpAndSettle();
  await tester.tap(action);
  await tester.pumpAndSettle();
}

void _setPhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(517, 997);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

class _FakeAuthService extends AuthService {
  _FakeAuthService() : super(_FakeApiClient());

  int sendCodeCalls = 0;
  int loginCalls = 0;
  int appleLoginCalls = 0;
  String? lastPhone;
  String? lastCode;
  String? lastIdentityToken;
  String? lastAuthorizationCode;
  String? lastNonce;
  String? lastFullName;
  Object? sendCodeError;
  Object? loginError;
  int sendCodeCooldownSeconds = 60;
  String? sendCodeDevCode;

  @override
  Future<String?> getSavedToken() async {
    return null;
  }

  @override
  Future<void> refreshAccessTokenIfNeeded({DateTime? now}) async {}

  @override
  Future<SmsCodeSendResult> sendSmsCode({required String phone}) async {
    sendCodeCalls++;
    lastPhone = phone;
    final error = sendCodeError;
    if (error != null) {
      throw error;
    }
    return SmsCodeSendResult(
      cooldownSeconds: sendCodeCooldownSeconds,
      devCode: sendCodeDevCode,
    );
  }

  @override
  Future<String> login({required String phone, required String code}) async {
    loginCalls++;
    if (loginError case final error?) throw error;
    lastPhone = phone;
    lastCode = code;
    return 'token';
  }

  @override
  Future<String> loginWithApple({
    required String identityToken,
    required String authorizationCode,
    String? nonce,
    String? fullName,
  }) async {
    appleLoginCalls++;
    lastIdentityToken = identityToken;
    lastAuthorizationCode = authorizationCode;
    lastNonce = nonce;
    lastFullName = fullName;
    return 'token';
  }

  @override
  Future<User> getMe() async {
    return User(
      id: 1,
      publicId: 'A3K9M2',
      phone: lastPhone,
      nickname: '\u7238\u7238',
      role: 'admin',
      familyId: 1,
    );
  }

  @override
  Future<void> logout() async {}
}

class _FakeAppleSignInService extends AppleSignInService {
  int signInCalls = 0;

  @override
  Future<bool> isAvailable() async {
    return true;
  }

  @override
  Future<AppleSignInCredential> signIn() async {
    signInCalls++;
    return const AppleSignInCredential(
      identityToken: 'identity-token',
      authorizationCode: 'authorization-code',
      nonce: 'nonce-value',
      fullName: 'Apple Parent',
    );
  }
}

class _FakeApiClient extends ApiClient {
  _FakeApiClient() : super(AuthSessionBus());

  final Dio _dio = Dio()..httpClientAdapter = _NoopAdapter();

  @override
  Dio get dio => _dio;
}

class _NoopAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString('{}', 200);
  }

  @override
  void close({bool force = false}) {}
}
