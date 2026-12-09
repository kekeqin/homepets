import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_session_bus.dart';
import 'constants.dart';
import 'jwt_payload.dart';
import 'subscription_access_bus.dart';

class ApiClient {
  ApiClient(
    this._authSessionBus, [
    SubscriptionAccessBus? subscriptionAccessBus,
  ]) : _subscriptionAccessBus = subscriptionAccessBus {
    _dio = Dio(
      BaseOptions(
        baseUrl: ApiConstants.baseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        headers: {'Content-Type': 'application/json'},
      ),
    );

    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          final version = _sessionVersion;
          final token = await getToken();
          final expected = options.extra['expectedUserId'];
          if (version != _sessionVersion ||
              (expected != null &&
                  (token == null || readJwtUserId(token) != expected))) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.cancel,
                message: '账号已切换，请重新操作',
              ),
            );
            return;
          }
          options.extra['_authVersion'] = version;
          const publicPaths = {
            '/api/auth/login',
            '/api/auth/apple',
            '/api/auth/sms-code',
          };
          if (token != null && !publicPaths.contains(options.uri.path)) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          handler.next(options);
        },
        onError: (error, handler) async {
          final options = error.requestOptions;
          final bearer = options.headers['Authorization'];
          if (bearer != null &&
              (error.response?.statusCode == 401 ||
                  _isEntitlementRequired(error))) {
            await _changeCredentials((prefs) async {
              if (options.extra['_authVersion'] != _sessionVersion ||
                  bearer !=
                      'Bearer ${prefs.getString(ApiConstants.tokenKey)}') {
                return;
              }
              if (error.response?.statusCode == 401) {
                final invalidated = beginSessionChange();
                await _removeCredentials(prefs);
                if (_sessionVersion == invalidated) {
                  _authSessionBus.notifyUnauthorized();
                }
              } else {
                final detail = _detailMap(error.response?.data);
                _subscriptionAccessBus?.notifyEntitlementRequired(
                  reason: detail?['reason']?.toString(),
                  trialEndsAt: DateTime.tryParse(
                    detail?['trial_ends_at']?.toString() ?? '',
                  ),
                );
              }
            });
          }
          handler.next(error);
        },
      ),
    );
  }

  final AuthSessionBus _authSessionBus;
  final SubscriptionAccessBus? _subscriptionAccessBus;
  late final Dio _dio;

  Dio get dio => _dio;

  int _sessionVersion = 0;
  Future<void> _credentialWrites = Future<void>.value();
  int get sessionVersion => _sessionVersion;
  int beginSessionChange() => ++_sessionVersion;

  Future<void> _changeCredentials(
    Future<void> Function(SharedPreferences) write,
  ) {
    final change = _credentialWrites.then(
      (_) async => write(await SharedPreferences.getInstance()),
    );
    _credentialWrites = change.then<void>((_) {}, onError: (Object _) {});
    return change;
  }

  Future<void> saveToken(
    String token, {
    Duration? expiresIn,
    int? forSession,
    String? replacingBearer,
  }) => _changeCredentials((prefs) async {
    if ((forSession != null && forSession != _sessionVersion) ||
        (replacingBearer != null &&
            replacingBearer !=
                'Bearer ${prefs.getString(ApiConstants.tokenKey)}')) {
      throw StateError('登录会话已更新');
    }
    final expiresAt = expiresIn != null
        ? DateTime.now().toUtc().add(expiresIn)
        : readJwtExpiry(token);
    await prefs.setString(ApiConstants.tokenKey, token);
    if (expiresAt != null) {
      await prefs.setString(
        ApiConstants.tokenExpiresAtKey,
        expiresAt.toUtc().toIso8601String(),
      );
    } else {
      await prefs.remove(ApiConstants.tokenExpiresAtKey);
    }
  });

  Future<void> clearToken() {
    beginSessionChange();
    return _changeCredentials(_removeCredentials);
  }

  Future<void> _removeCredentials(SharedPreferences prefs) async {
    await prefs.remove(ApiConstants.tokenKey);
    await prefs.remove(ApiConstants.tokenExpiresAtKey);
  }

  Future<String?> getToken() async {
    await _credentialWrites;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(ApiConstants.tokenKey);
  }

  Future<DateTime?> getTokenExpiresAt() async {
    await _credentialWrites;
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(ApiConstants.tokenExpiresAtKey);
    if (stored != null && stored.isNotEmpty) {
      final parsed = DateTime.tryParse(stored);
      if (parsed != null) {
        return parsed.toUtc();
      }
    }

    final token = prefs.getString(ApiConstants.tokenKey);
    if (token == null || token.isEmpty) {
      return null;
    }
    return readJwtExpiry(token);
  }

  bool _isEntitlementRequired(DioException error) {
    if (error.response?.statusCode != 402) {
      return false;
    }
    return _detailMap(error.response?.data)?['code'] == 'ENTITLEMENT_REQUIRED';
  }

  Map<String, dynamic>? _detailMap(dynamic payload) {
    if (payload is Map && payload['detail'] is Map) {
      return Map<String, dynamic>.from(payload['detail'] as Map);
    }
    return null;
  }
}
