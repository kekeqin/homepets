import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/api_error_helper.dart';
import '../core/auth_session_bus.dart';
import '../core/subscription_access_bus.dart';
import '../core/token_refresh_policy.dart';
import '../models/user.dart';
import '../services/apple_sign_in_service.dart';
import '../services/auth_service.dart';
import '../services/companion_reminders.dart';

final authSessionBusProvider = Provider<AuthSessionBus>((ref) {
  final bus = AuthSessionBus();
  ref.onDispose(bus.dispose);
  return bus;
});

final apiClientProvider = Provider<ApiClient>((ref) {
  return ApiClient(
    ref.read(authSessionBusProvider),
    ref.read(subscriptionAccessBusProvider),
  );
});

final subscriptionAccessBusProvider = Provider<SubscriptionAccessBus>((ref) {
  final bus = SubscriptionAccessBus();
  ref.onDispose(bus.dispose);
  return bus;
});

final authServiceProvider = Provider<AuthService>((ref) {
  return AuthService(ref.read(apiClientProvider));
});

final appleSignInServiceProvider = Provider<AppleSignInService>((ref) {
  return AppleSignInService();
});

class AuthState {
  static const _unset = Object();

  final bool isAuthenticated;
  final bool isLoading;
  final bool isInitialized;
  final User? user;
  final String? error;
  final bool isClearingCredentials;
  final bool needsLogoutRetry;
  final bool viewOnly;

  const AuthState({
    this.isAuthenticated = false,
    this.isLoading = false,
    this.isInitialized = false,
    this.user,
    this.error,
    this.isClearingCredentials = false,
    this.needsLogoutRetry = false,
    this.viewOnly = false,
  });

  AuthState copyWith({
    bool? isAuthenticated,
    bool? isLoading,
    bool? isInitialized,
    Object? user = _unset,
    Object? error = _unset,
    bool? isClearingCredentials,
    bool? viewOnly,
  }) {
    return AuthState(
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      isLoading: isLoading ?? this.isLoading,
      isInitialized: isInitialized ?? this.isInitialized,
      user: identical(user, _unset) ? this.user : user as User?,
      error: identical(error, _unset) ? this.error : error as String?,
      isClearingCredentials:
          isClearingCredentials ?? this.isClearingCredentials,
      needsLogoutRetry: needsLogoutRetry,
      viewOnly: viewOnly ?? this.viewOnly,
    );
  }
}

class AuthNotifier extends StateNotifier<AuthState> {
  AuthNotifier(
    this._authService,
    this._appleSignInService,
    this._authSessionBus,
  ) : super(const AuthState()) {
    _authSessionSubscription = _authSessionBus.stream.listen((_) {
      handleUnauthorized();
    });
    _checkAuth();
  }

  final AuthService _authService;
  final AppleSignInService _appleSignInService;
  final AuthSessionBus _authSessionBus;
  late final StreamSubscription<void> _authSessionSubscription;
  int _authRequestVersion = 0;
  bool _handlingUnauthorized = false;

  int _profileVersion = 0;
  int _smsVersion = 0;

  bool _isAuthRequestActive(int version) =>
      mounted && version == _authRequestVersion;

  Future<void> _checkAuth() async {
    final version = ++_authRequestVersion;
    final DateTime? expiresAt;
    try {
      final token = await _authService.getSavedToken();
      if (!_isAuthRequestActive(version)) return;
      if (token == null || token.isEmpty) {
        state = const AuthState(isInitialized: true);
        return;
      }
      expiresAt = await _authService.getTokenExpiresAt();
    } on PendingLogout {
      if (!_isAuthRequestActive(version)) return;
      state = const AuthState(isInitialized: true, isClearingCredentials: true);
      await _endSession();
      return;
    } catch (error) {
      debugPrint('登录凭据读取失败：${error.runtimeType}');
      if (_isAuthRequestActive(version)) {
        state = const AuthState(
          isInitialized: true,
          error: '无法读取本机登录信息，请重新登录。',
        );
      }
      return;
    }

    if (!_isAuthRequestActive(version)) return;
    final now = DateTime.now().toUtc();
    if (expiresAt != null &&
        TokenRefreshPolicy.isExpired(now: now, expiresAt: expiresAt)) {
      await _endSession();
      return;
    }
    state = state.copyWith(
      isAuthenticated: true,
      isInitialized: true,
      error: null,
    );
    await _readProfile(
      version,
      renew:
          expiresAt != null &&
          TokenRefreshPolicy.shouldRefresh(now: now, expiresAt: expiresAt),
    );
  }

  Future<void> refreshUser() => state.isAuthenticated
      ? _readProfile(_authRequestVersion)
      : Future.value();

  Future<void> _readProfile(int version, {bool renew = false}) async {
    final refresh = ++_profileVersion;
    bool current() =>
        _isAuthRequestActive(version) && refresh == _profileVersion;
    // The entry screen can retry while renewal or the first read is pending.
    try {
      if (renew) {
        await _authService.refreshAccessTokenIfNeeded();
        if (!current()) return;
      }
      final user = await _authService.getMe();
      if (current()) state = state.copyWith(user: user, error: null);
    } catch (error) {
      if (!current()) return;
      if (shouldForceReLoginOnSessionError(error)) {
        await _endSession();
      } else {
        debugPrint('账号资料读取失败：${error.runtimeType}');
        if (state.user == null) {
          state = state.copyWith(error: '暂时无法读取账号，请检查网络后重试。');
        }
      }
    }
  }

  // SMS limits use integer seconds. Ignore malformed or unbounded delays.
  static int? _retrySeconds(Object error) {
    if (error is! DioException || error.response?.statusCode != 429) {
      return null;
    }
    final response = error.response!;
    final body = response.data;
    final detail = body is Map ? body['detail'] : null;
    final delay = detail is Map ? detail['retry_after_seconds'] : null;
    final header = response.headers['retry-after']?.firstOrNull;
    for (final value in [delay, header]) {
      final seconds = value is int
          ? value
          : int.tryParse(value?.toString() ?? '');
      if (seconds != null && seconds > 0 && seconds <= Duration.secondsPerDay) {
        return seconds;
      }
    }
    return null;
  }

  Future<SmsCodeSendResult?> sendSmsCode(
    String phone, {
    bool Function()? stillEditing,
    void Function(int seconds)? onCooldown,
  }) async {
    if (state.needsLogoutRetry || state.isClearingCredentials) return null;
    final version = _authRequestVersion;
    final request = ++_smsVersion;
    bool current() => request == _smsVersion && (stillEditing?.call() ?? true);
    void rememberLimit(int? seconds) {
      // Failed sign-ins also advance the auth version. The SMS was sent
      // regardless, so its resend limit stays with the original form.
      if (seconds != null &&
          mounted &&
          !state.isAuthenticated &&
          !state.needsLogoutRetry &&
          !state.isClearingCredentials) {
        onCooldown?.call(seconds);
      }
    }

    state = state.copyWith(error: null);
    try {
      final result = await _authService.sendSmsCode(phone: phone);
      rememberLimit(result.cooldownSeconds);
      return _isAuthRequestActive(version) && current() ? result : null;
    } catch (error) {
      rememberLimit(_retrySeconds(error));
      if (!_isAuthRequestActive(version) || !current()) return null;
      state = state.copyWith(
        isInitialized: true,
        error: friendlyApiErrorMessage(
          error,
          fallbackMessage: '验证码发送失败，请稍后重试',
          networkMessage: '暂时连不上服务，请检查网络后重试',
          statusMessages: const {
            429: '获取太频繁，请稍后再试',
            422: '请输入有效手机号',
            503: '短信服务尚未配置',
          },
        ),
      );
      return null;
    }
  }

  Future<bool> login(String phone, String code) =>
      _login(sms: (phone: phone, code: code));

  Future<bool> loginWithApple() => _login();

  Future<bool> _login({({String phone, String code})? sms}) async {
    if (state.isLoading) return false;
    final version = ++_authRequestVersion;
    state = state.copyWith(
      isLoading: true,
      isInitialized: true,
      isClearingCredentials: false,
      error: null,
    );
    try {
      if (sms != null) {
        await _authService.login(phone: sms.phone, code: sms.code);
      } else {
        final credential = await _appleSignInService.signIn();
        if (!_isAuthRequestActive(version)) return false;
        await _authService.loginWithApple(
          identityToken: credential.identityToken,
          authorizationCode: credential.authorizationCode,
          nonce: credential.nonce,
          fullName: credential.fullName,
        );
      }
      if (!_isAuthRequestActive(version)) return false;
      state = const AuthState(isAuthenticated: true, isInitialized: true);
      await _readProfile(version);
      return _isAuthRequestActive(version);
    } on AppleSignInCanceledException {
      if (_isAuthRequestActive(version)) {
        state = state.copyWith(isLoading: false);
      }
    } on AppleSignInFailure catch (error) {
      if (_isAuthRequestActive(version)) {
        state = state.copyWith(
          isLoading: false,
          error: _appleSignInFailureMessage(error),
        );
      }
    } catch (error) {
      if (!_isAuthRequestActive(version)) return false;
      final apple = sms == null;
      await _endSession(
        errorMessage: friendlyApiErrorMessage(
          error,
          fallbackMessage: apple ? '苹果登录失败，请稍后重试' : '登录失败，请稍后重试',
          unauthorizedMessage: apple ? '苹果登录凭证无效，请重新授权' : '验证码错误或已过期',
          networkMessage: '暂时连不上服务，请检查网络后重试',
          statusMessages: apple
              ? const {422: '苹果登录返回的信息不完整', 503: '苹果登录服务尚未配置'}
              : const {429: '尝试次数过多，请稍后再试', 422: '请检查手机号和验证码', 503: '短信服务尚未配置'},
        ),
      );
    }
    return false;
  }

  String _appleSignInFailureMessage(AppleSignInFailure error) {
    final message = error.message.trim().toLowerCase();
    if (message.contains('not available') ||
        message.contains('not supported')) {
      return '当前设备不支持苹果登录';
    }
    if (message.contains('network') || message.contains('internet')) {
      return '网络异常，请检查网络后重试';
    }
    if (message.contains('missing apple identity token')) {
      return '苹果登录返回的信息不完整';
    }
    return '苹果登录失败，请稍后重试';
  }

  Future<bool> deleteAccount(int uid, Map<String, dynamic> confirmation) async {
    if (state.user?.id != uid) throw StateError('账号已切换，请重新操作');
    final requestVersion = _authRequestVersion;
    final manual = await _authService.deleteAccount(uid, confirmation);
    if (_isAuthRequestActive(requestVersion) && state.user?.id == uid) {
      await _endSession();
    }
    try {
      await CompanionReminders.forget(uid, account: true);
    } on Exception catch (error) {
      debugPrint('账号已注销，本机偏好清理失败：${error.runtimeType}');
    }
    return manual;
  }

  Future<void> logout() =>
      state.isClearingCredentials ? Future.value() : _endSession();

  Future<void> _endSession({String? errorMessage}) async {
    final version = ++_authRequestVersion;
    if (state.isAuthenticated || state.needsLogoutRetry) {
      // Hide private data immediately, even when the platform write stalls.
      state = AuthState(
        isInitialized: true,
        isClearingCredentials: true,
        needsLogoutRetry: state.needsLogoutRetry,
        error: state.needsLogoutRetry ? state.error : null,
      );
    }
    var failed = false;
    try {
      await _authService.logout();
    } catch (error) {
      debugPrint('本机登录凭据清理失败：${error.runtimeType}');
      failed = true;
      errorMessage = '无法确认本机登录信息已清除，请重试。确认退出前，请不要将设备交给他人。';
    }
    if (_isAuthRequestActive(version)) {
      state = AuthState(
        isInitialized: true,
        error: errorMessage,
        needsLogoutRetry: failed,
      );
    }
  }

  Future<void> handleUnauthorized() async {
    if (_handlingUnauthorized) return;
    _handlingUnauthorized = true;
    try {
      await _endSession();
    } finally {
      _handlingUnauthorized = false;
    }
  }

  void toggleViewOnly() {
    state = state.copyWith(viewOnly: !state.viewOnly);
  }

  void setViewOnly(bool viewOnly) {
    if (state.viewOnly == viewOnly) {
      return;
    }
    state = state.copyWith(viewOnly: viewOnly);
  }

  @override
  void dispose() {
    // Invalidate in-flight bootstrap / login work so it cannot touch state
    // after this notifier is disposed (e.g. unit tests tearing down early).
    _authRequestVersion++;
    _authSessionSubscription.cancel();
    super.dispose();
  }
}

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  return AuthNotifier(
    ref.read(authServiceProvider),
    ref.read(appleSignInServiceProvider),
    ref.read(authSessionBusProvider),
  );
});
