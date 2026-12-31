import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_session_bus.dart';
import 'constants.dart';
import 'jwt_payload.dart';
import 'subscription_access_bus.dart';

/// A previous sign-out must finish before restoring this service's session.
class PendingLogout implements Exception {
  const PendingLogout();
}

class ApiClient {
  ApiClient(
    this._authSessionBus, [
    this._subscriptionAccessBus,
    this._preferences = SharedPreferences.getInstance,
    String? baseUrl,
  ]) : _service = ApiConstants.serviceUri(baseUrl) {
    _dio = Dio(
      BaseOptions(
        baseUrl: _service.toString(),
        connectTimeout: _defaultTimeout,
        receiveTimeout: const Duration(seconds: 10),
        headers: {'Content-Type': 'application/json'},
      ),
    );

    _dio.interceptors.add(
      InterceptorsWrapper(onRequest: _attachCredentials, onError: _handleError),
    );
  }

  static const _defaultTimeout = Duration(seconds: 10);
  static const _publicPaths = {
    '/api/auth/login',
    '/api/auth/apple',
    '/api/auth/sms-code',
  };

  Future<void> _attachCredentials(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    // Check Dio's resolved destination, including any path prefix. An absolute
    // request URL can bypass BaseOptions.baseUrl.
    final Uri target;
    try {
      target = options.uri;
    } on FormatException {
      handler.reject(_cancel(options, '服务地址无效'));
      return;
    }
    if (options.baseUrl != _service.toString() ||
        target.scheme != _service.scheme ||
        target.authority != _service.authority ||
        (target.path != _service.path &&
            !target.path.startsWith('${_service.path}/'))) {
      handler.reject(_cancel(options, '服务地址已变更，请检查设置'));
      return;
    }
    // Redirects handled by the transport do not pass through this check.
    options.followRedirects = false;
    final public = _publicPaths.contains(
      target.path.substring(_service.path.length),
    );
    final expected = options.extra['expectedUserId'];
    // Journal verification uses the login endpoint but is bound to its owner.
    if (public && expected == null) {
      handler.next(options);
      return;
    }
    final version = _sessionVersion;
    final String? token;
    try {
      token = await _bounded(options, getToken());
    } catch (_) {
      handler.reject(_cancel(options));
      return;
    }
    if (version != _sessionVersion ||
        (expected != null &&
            (token == null || readJwtUserId(token) != expected))) {
      handler.reject(_cancel(options, '账号已切换，请重新操作'));
      return;
    }
    options.extra['_authVersion'] = version;
    if (!public && token != null) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    handler.next(options);
  }

  Future<void> _handleError(
    DioException error,
    ErrorInterceptorHandler handler,
  ) async {
    final options = error.requestOptions;
    final bearer = options.headers['Authorization'];
    final detail = _entitlementDetail(error);
    if (bearer != null &&
        (error.response?.statusCode == 401 || detail != null)) {
      final bool current;
      try {
        final update = _changeCredentials((prefs) async {
          if (handler.isCompleted ||
              options.extra['_authVersion'] != _sessionVersion ||
              _logoutPending(prefs) ||
              bearer != 'Bearer ${prefs.getString(_tokenKey)}') {
            return false;
          }
          if (detail != null) {
            _subscriptionAccessBus?.notifyEntitlementRequired(
              reason: detail['reason']?.toString(),
              trialEndsAt: DateTime.tryParse(
                detail['trial_ends_at']?.toString() ?? '',
              ),
            );
            return true;
          }
          final invalidated = beginSessionChange();
          final removal = _removeCredentials(prefs);
          _invalidatingSession = (version: invalidated, removal: removal);
          try {
            // This bearer was rejected. Do not wait for the platform write
            // before telling the app, and never notify from a late callback.
            _authSessionBus.notifyUnauthorized();
            await removal;
            return _sessionVersion == invalidated;
          } finally {
            _invalidatingSession = null;
          }
        });
        current = await _bounded(options, update);
      } catch (_) {
        // Storage failure alone is not evidence of a rejected session.
        handler.next(_cancel(options));
        return;
      }
      // Forwarding a stale 401 would make the profile reader log out again.
      if (!current) {
        handler.next(_cancel(options, '登录信息已更新，请重新操作'));
        return;
      }
    }
    handler.next(error);
  }

  // Dio's connection timer does not run while waiting in an interceptor.
  Future<T> _bounded<T>(RequestOptions options, Future<T> operation) {
    final limit = options.connectTimeout;
    return limit == null || limit == Duration.zero
        ? operation
        : operation.timeout(limit);
  }

  // Do not attach the original body, credential headers or platform exception.
  DioException _cancel(
    RequestOptions options, [
    String message = '本机登录信息暂时不可用，请稍后重试。',
  ]) => DioException(
    requestOptions: RequestOptions(
      path: Uri.tryParse(options.path)?.path ?? '',
      method: options.method,
    ),
    type: DioExceptionType.cancel,
    message: message,
  );

  final AuthSessionBus _authSessionBus;
  final SubscriptionAccessBus? _subscriptionAccessBus;
  final Future<SharedPreferences> Function() _preferences;
  final Uri _service;
  late final String _tokenKey = ApiConstants.tokenKeyFor(_service);
  late final String _expiryKey = ApiConstants.expiryKeyFor(_service);
  late final String _logoutKey = ApiConstants.logoutPendingKeyFor(_service);
  late final Dio _dio;

  Dio get dio => _dio;

  int _sessionVersion = 0;
  bool _credentialsBlocked = false;
  ({int version, Future<void> removal})? _invalidatingSession;
  Future<void>? _credentialWrite;
  int get sessionVersion => _sessionVersion;
  int beginSessionChange() => ++_sessionVersion;

  Future<T> _storage<T>(Future<T> operation) {
    final configured = _dio.options.connectTimeout;
    final limit = configured == null || configured == Duration.zero
        ? _defaultTimeout
        : configured;
    return operation.timeout(
      limit,
      onTimeout: () => throw TimeoutException('本机登录信息暂时不可用，请稍后重试。', limit),
    );
  }

  bool _logoutPending(SharedPreferences prefs) =>
      _credentialsBlocked || prefs.get(_logoutKey) == true;

  Future<void> _removeLegacyCredentials(SharedPreferences prefs) async {
    // Old versions could reuse a signed-out session after a downgrade.
    // These two keys have no origin. Never read or migrate their values.
    for (final key in const ['access_token', 'access_token_expires_at']) {
      if (prefs.containsKey(key) && !await prefs.remove(key)) {
        throw StateError('无法清理旧版登录信息，请稍后重试。');
      }
    }
  }

  Future<T> _changeCredentials<T>(
    Future<T> Function(SharedPreferences) write,
  ) async {
    // Platform writes cannot be cancelled. A timed-out caller must neither
    // release an in-progress write nor enqueue a mutation that runs later.
    while (_credentialWrite != null) {
      await _storage(_credentialWrite!);
    }
    final change = _storage(_preferences()).then(write);
    _credentialWrite = change
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _credentialWrite = null);
    return _storage(change);
  }

  Future<SharedPreferences> _readCredentials() async {
    while (_credentialWrite != null) {
      await _storage(_credentialWrite!);
    }
    final prefs = await _storage(_preferences());
    if (_logoutPending(prefs)) throw const PendingLogout();
    await _storage(_removeLegacyCredentials(prefs));
    return prefs;
  }

  Future<void> saveToken(
    String token, {
    Duration? expiresIn,
    int? forSession,
    String? replacingBearer,
  }) async {
    final version = forSession ?? _sessionVersion;
    var timedOut = false;
    try {
      await _changeCredentials((prefs) async {
        final pending = _logoutPending(prefs);
        if (pending && replacingBearer != null) throw const PendingLogout();
        await _removeLegacyCredentials(prefs);
        final previous = replacingBearer == null
            ? null
            : prefs.getString(_tokenKey);
        if (timedOut ||
            version != _sessionVersion ||
            (replacingBearer != null &&
                replacingBearer != 'Bearer $previous')) {
          throw StateError('登录会话已更新');
        }
        final oldExpiry = previous == null ? null : prefs.get(_expiryKey);
        final expiresAt = expiresIn != null
            ? DateTime.now().toUtc().add(expiresIn)
            : readJwtExpiry(token);
        try {
          await _storeCredentials(
            prefs,
            token,
            expiresAt?.toUtc().toIso8601String(),
          );
          // A fresh sign-in can replace both keys even on devices where
          // deleting them failed. Never unblock on a token refresh.
          if (pending && !timedOut && version == _sessionVersion) {
            await _setLogoutPending(prefs, false);
          }
          if (timedOut || version != _sessionVersion) {
            throw StateError('登录会话已更新');
          }
          _credentialsBlocked = false;
        } catch (_) {
          // SharedPreferences changes its cache before confirming persistence.
          // Undo this write before another account can acquire the same keys.
          if (prefs.get(_tokenKey) == token) {
            if (previous != null && version == _sessionVersion) {
              await _storeCredentials(
                prefs,
                previous,
                oldExpiry is String ? oldExpiry : null,
              );
            } else {
              await _removeCredentials(prefs);
            }
          }
          rethrow;
        }
      });
    } on TimeoutException {
      timedOut = true;
      rethrow;
    }
  }

  Future<void> clearToken() {
    // The 401 listener needs the actual deletion result. Join the platform
    // write directly, without enqueuing another change behind this one.
    final invalidating = _invalidatingSession;
    if (invalidating != null && invalidating.version == _sessionVersion) {
      return _storage(invalidating.removal);
    }
    final version = beginSessionChange();
    _credentialsBlocked = true;
    return _changeCredentials((prefs) async {
      if (version == _sessionVersion) await _removeCredentials(prefs);
    });
  }

  Future<void> _setLogoutPending(SharedPreferences prefs, bool pending) async {
    if (!await prefs.setBool(_logoutKey, pending)) {
      throw StateError('本机退出状态保存失败，请重试。');
    }
  }

  Future<void> _removeCredentials(SharedPreferences prefs) async {
    _credentialsBlocked = true;
    // The platform can refuse a deletion after clearing only its memory cache.
    // Persist the intent first, and still attempt removal if that write fails.
    try {
      await _setLogoutPending(prefs, true);
    } catch (error) {
      debugPrint('本机退出标记写入失败：${error.runtimeType}');
    }
    await Future.wait([
      _storeCredentials(prefs, null, null),
      _removeLegacyCredentials(prefs),
    ]);
    if (prefs.containsKey(_logoutKey) && !await prefs.remove(_logoutKey)) {
      throw StateError('本机退出状态清除失败，请重试。');
    }
    _credentialsBlocked = false;
  }

  Future<void> _storeCredentials(
    SharedPreferences prefs,
    String? token,
    String? expiry,
  ) async {
    Future<bool> write(String key, String? value) async =>
        value == null ? prefs.remove(key) : prefs.setString(key, value);
    final results = await Future.wait([
      write(_tokenKey, token),
      write(_expiryKey, expiry),
    ]);
    if (results.contains(false)) throw StateError('本机登录信息保存失败，请稍后重试。');
  }

  Future<String?> getToken() async {
    final prefs = await _readCredentials();
    return prefs.getString(_tokenKey);
  }

  Future<DateTime?> getTokenExpiresAt() async {
    final prefs = await _readCredentials();
    final stored = prefs.get(_expiryKey);
    if (stored is String && stored.isNotEmpty) {
      final parsed = DateTime.tryParse(stored);
      if (parsed != null) {
        return parsed.toUtc();
      }
    }

    final token = prefs.getString(_tokenKey);
    if (token == null || token.isEmpty) {
      return null;
    }
    return readJwtExpiry(token);
  }

  Map? _entitlementDetail(DioException error) {
    final payload = error.response?.data;
    if (error.response?.statusCode != 402 || payload is! Map) return null;
    final detail = payload['detail'];
    return detail is Map && detail['code'] == 'ENTITLEMENT_REQUIRED'
        ? detail
        : null;
  }
}
