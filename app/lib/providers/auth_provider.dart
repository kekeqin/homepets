import 'dart:async';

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
  final bool viewOnly;

  const AuthState({
    this.isAuthenticated = false,
    this.isLoading = false,
    this.isInitialized = false,
    this.user,
    this.error,
    this.viewOnly = false,
  });

  AuthState copyWith({
    bool? isAuthenticated,
    bool? isLoading,
    bool? isInitialized,
    Object? user = _unset,
    Object? error = _unset,
    bool? viewOnly,
  }) {
    return AuthState(
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      isLoading: isLoading ?? this.isLoading,
      isInitialized: isInitialized ?? this.isInitialized,
      user: identical(user, _unset) ? this.user : user as User?,
      error: identical(error, _unset) ? this.error : error as String?,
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

  Future<void> _checkAuth() async {
    final requestVersion = ++_authRequestVersion;
    final token = await _authService.getSavedToken();

    if (!_isAuthRequestActive(requestVersion)) {
      return;
    }

    if (token == null || token.isEmpty) {
      state = state.copyWith(
        isAuthenticated: false,
        isLoading: false,
        isInitialized: true,
        user: null,
        error: null,
      );
      return;
    }

    // Local expiry means the credential itself is gone — force re-login.
    final expiresAt = await _authService.getTokenExpiresAt();
    if (!_isAuthRequestActive(requestVersion)) {
      return;
    }
    if (expiresAt != null &&
        TokenRefreshPolicy.isExpired(
          now: DateTime.now().toUtc(),
          expiresAt: expiresAt.toUtc(),
        )) {
      await _forceUnauthenticated();
      return;
    }

    // The entry screen can retry the profile while this request is in flight.
    final refresh = ++_profileVersion;
    state = state.copyWith(
      isAuthenticated: true,
      isLoading: false,
      isInitialized: true,
      error: null,
      viewOnly: false,
    );

    try {
      await _authService.refreshAccessTokenIfNeeded();
      if (!_isAuthRequestActive(requestVersion)) {
        return;
      }

      final user = await _authService.getMe();
      if (!_isAuthRequestActive(requestVersion) || refresh != _profileVersion) {
        return;
      }

      state = state.copyWith(
        isAuthenticated: true,
        isLoading: false,
        isInitialized: true,
        user: user,
        error: null,
        viewOnly: false,
      );
    } catch (error) {
      if (!_isAuthRequestActive(requestVersion)) {
        return;
      }

      // Only clear the session when the server rejects the token.
      // Network jitter / timeouts / 5xx must not force re-login.
      if (shouldForceReLoginOnSessionError(error)) {
        await _forceUnauthenticated();
      } else if (refresh == _profileVersion && state.user == null) {
        state = state.copyWith(error: '暂时无法读取账号，请检查网络后重试。');
      }
    }
  }

  bool _isAuthRequestActive(int requestVersion) {
    return mounted && requestVersion == _authRequestVersion;
  }

  Future<void> _forceUnauthenticated() async {
    final version = ++_authRequestVersion;
    await _authService.logout();
    if (!_isAuthRequestActive(version)) {
      return;
    }
    state = state.copyWith(
      isAuthenticated: false,
      isLoading: false,
      isInitialized: true,
      user: null,
      error: null,
    );
  }

  Future<SmsCodeSendResult?> sendSmsCode(String phone) async {
    state = state.copyWith(error: null);

    try {
      return await _authService.sendSmsCode(phone: phone);
    } catch (error) {
      state = state.copyWith(
        isInitialized: true,
        error: friendlyApiErrorMessage(
          error,
          fallbackMessage:
              '\u9a8c\u8bc1\u7801\u53d1\u9001\u5931\u8d25\uff0c\u8bf7\u7a0d\u540e\u91cd\u8bd5',
          networkMessage: '暂时连不上服务，请检查网络后重试',
          statusMessages: const {
            429:
                '\u83b7\u53d6\u592a\u9891\u7e41\uff0c\u8bf7\u7a0d\u540e\u518d\u8bd5',
            422: '\u8bf7\u8f93\u5165\u6709\u6548\u624b\u673a\u53f7',
            503: '\u77ed\u4fe1\u670d\u52a1\u5c1a\u672a\u914d\u7f6e',
          },
        ),
      );
      return null;
    }
  }

  Future<bool> _loadSignedInUser(int version) async {
    if (!_isAuthRequestActive(version)) return false;
    final refresh = ++_profileVersion;
    state = const AuthState(isAuthenticated: true, isInitialized: true);
    try {
      final user = await _authService.getMe();
      if (_isAuthRequestActive(version) && refresh == _profileVersion) {
        state = state.copyWith(user: user);
      }
    } catch (error) {
      if (shouldForceReLoginOnSessionError(error)) rethrow;
      if (_isAuthRequestActive(version) && refresh == _profileVersion) {
        state = state.copyWith(error: '暂时无法读取账号，请检查网络后重试。');
      }
    }
    return _isAuthRequestActive(version);
  }

  Future<bool> login(String phone, String code) async {
    final requestVersion = ++_authRequestVersion;
    state = state.copyWith(isLoading: true, isInitialized: true, error: null);

    try {
      await _authService.login(phone: phone, code: code);
      return await _loadSignedInUser(requestVersion);
    } catch (error) {
      if (requestVersion != _authRequestVersion) {
        return false;
      }

      await _authService.logout();
      if (!_isAuthRequestActive(requestVersion)) return false;
      state = state.copyWith(
        isAuthenticated: false,
        isLoading: false,
        isInitialized: true,
        user: null,
        error: friendlyApiErrorMessage(
          error,
          fallbackMessage:
              '\u767b\u5f55\u5931\u8d25\uff0c\u8bf7\u7a0d\u540e\u91cd\u8bd5',
          unauthorizedMessage:
              '\u9a8c\u8bc1\u7801\u9519\u8bef\u6216\u5df2\u8fc7\u671f',
          networkMessage: '暂时连不上服务，请检查网络后重试',
          statusMessages: const {
            429:
                '\u5c1d\u8bd5\u6b21\u6570\u8fc7\u591a\uff0c\u8bf7\u7a0d\u540e\u518d\u8bd5',
            422: '\u8bf7\u68c0\u67e5\u624b\u673a\u53f7\u548c\u9a8c\u8bc1\u7801',
            503: '\u77ed\u4fe1\u670d\u52a1\u5c1a\u672a\u914d\u7f6e',
          },
        ),
      );
      return false;
    }
  }

  Future<bool> loginWithApple() async {
    final requestVersion = ++_authRequestVersion;
    state = state.copyWith(isLoading: true, isInitialized: true, error: null);

    try {
      final credential = await _appleSignInService.signIn();
      if (!_isAuthRequestActive(requestVersion)) return false;
      await _authService.loginWithApple(
        identityToken: credential.identityToken,
        authorizationCode: credential.authorizationCode,
        nonce: credential.nonce,
        fullName: credential.fullName,
      );
      return await _loadSignedInUser(requestVersion);
    } on AppleSignInCanceledException {
      if (requestVersion != _authRequestVersion) {
        return false;
      }
      state = state.copyWith(
        isLoading: false,
        isInitialized: true,
        error: null,
      );
      return false;
    } on AppleSignInFailure catch (error) {
      if (requestVersion != _authRequestVersion) {
        return false;
      }
      state = state.copyWith(
        isAuthenticated: false,
        isLoading: false,
        isInitialized: true,
        user: null,
        error: _appleSignInFailureMessage(error),
      );
      return false;
    } catch (error) {
      if (requestVersion != _authRequestVersion) {
        return false;
      }

      await _authService.logout();
      if (!_isAuthRequestActive(requestVersion)) return false;
      state = state.copyWith(
        isAuthenticated: false,
        isLoading: false,
        isInitialized: true,
        user: null,
        error: friendlyApiErrorMessage(
          error,
          fallbackMessage:
              '\u82f9\u679c\u767b\u5f55\u5931\u8d25\uff0c\u8bf7\u7a0d\u540e\u91cd\u8bd5',
          unauthorizedMessage:
              '\u82f9\u679c\u767b\u5f55\u51ed\u8bc1\u65e0\u6548\uff0c\u8bf7\u91cd\u65b0\u6388\u6743',
          networkMessage: '暂时连不上服务，请检查网络后重试',
          statusMessages: const {
            422:
                '\u82f9\u679c\u767b\u5f55\u8fd4\u56de\u7684\u4fe1\u606f\u4e0d\u5b8c\u6574',
            503: '\u82f9\u679c\u767b\u5f55\u670d\u52a1\u5c1a\u672a\u914d\u7f6e',
          },
        ),
      );
      return false;
    }
  }

  String _appleSignInFailureMessage(AppleSignInFailure error) {
    final message = error.message.trim();
    if (message.isEmpty) {
      return '\u82f9\u679c\u767b\u5f55\u5931\u8d25\uff0c\u8bf7\u7a0d\u540e\u91cd\u8bd5';
    }
    final lower = message.toLowerCase();
    if (lower.contains('not available') || lower.contains('not supported')) {
      return '\u5f53\u524d\u8bbe\u5907\u4e0d\u652f\u6301\u82f9\u679c\u767b\u5f55';
    }
    if (lower.contains('network') || lower.contains('internet')) {
      return '\u7f51\u7edc\u5f02\u5e38\uff0c\u8bf7\u68c0\u67e5\u7f51\u7edc\u540e\u91cd\u8bd5';
    }
    if (lower.contains('missing apple identity token')) {
      return '\u82f9\u679c\u767b\u5f55\u8fd4\u56de\u7684\u4fe1\u606f\u4e0d\u5b8c\u6574';
    }
    return '\u82f9\u679c\u767b\u5f55\u5931\u8d25\uff0c\u8bf7\u7a0d\u540e\u91cd\u8bd5';
  }

  Future<bool> deleteAccount(int uid, Map<String, dynamic> confirmation) async {
    if (state.user?.id != uid) throw StateError('账号已切换，请重新操作');
    final requestVersion = _authRequestVersion;
    final manual = await _authService.deleteAccount(uid, confirmation);
    if (_isAuthRequestActive(requestVersion) && state.user?.id == uid) {
      await _endSession(accountErased: true);
    }
    try {
      await CompanionReminders.forget(uid, account: true);
    } on Exception catch (error) {
      debugPrint('账号已注销，本机偏好清理失败：${error.runtimeType}');
    }
    return manual;
  }

  Future<void> logout() => _endSession();

  Future<void> _endSession({bool accountErased = false}) async {
    final version = ++_authRequestVersion;
    try {
      await _authService.logout();
    } on Exception catch (error) {
      if (!accountErased) rethrow;
      debugPrint('账号已注销，本机登录凭据清理失败：${error.runtimeType}');
    }
    if (_isAuthRequestActive(version)) {
      state = const AuthState(isInitialized: true);
    }
  }

  Future<void> handleUnauthorized() async {
    if (_handlingUnauthorized) {
      return;
    }

    _handlingUnauthorized = true;
    try {
      await logout();
    } finally {
      _handlingUnauthorized = false;
    }
  }

  int _profileVersion = 0;

  Future<void> refreshUser() async {
    if (!state.isAuthenticated) {
      return;
    }

    final version = _authRequestVersion;
    final refresh = ++_profileVersion;
    try {
      final user = await _authService.getMe();
      if (_isAuthRequestActive(version) &&
          refresh == _profileVersion &&
          state.isAuthenticated) {
        state = state.copyWith(user: user, error: null);
      }
    } catch (error) {
      debugPrint('Account refresh failed: ${error.runtimeType}');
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
