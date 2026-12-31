import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/core/api_client.dart';
import 'package:pickstarpet/core/auth_session_bus.dart';
import 'package:pickstarpet/core/constants.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/services/apple_sign_in_service.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Storage extends Fake implements SharedPreferences {
  _Storage(this.disk) : cache = Map.of(disk);

  final Map<String, Object> disk;
  final Map<String, Object> cache;
  final started = Completer<void>();
  final firstRemoval = Completer<bool>();
  bool retry = false;
  bool writable = true;
  bool canMark = true;
  int removals = 0;
  int tokenReads = 0;

  @override
  String? getString(String key) {
    if (key == ApiConstants.tokenKey) tokenReads++;
    return cache[key] as String?;
  }

  @override
  Object? get(String key) => cache[key];

  @override
  bool containsKey(String key) => cache.containsKey(key);

  @override
  Future<bool> setBool(String key, bool value) async {
    if (!writable || !canMark) return false;
    disk[key] = cache[key] = value;
    return true;
  }

  @override
  Future<bool> setString(String key, String value) async {
    if (!writable) return false;
    disk[key] = cache[key] = value;
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    removals++;
    if (!started.isCompleted) started.complete();
    if (!writable) return false;
    // The plugin updates the process cache even when the device refuses deletion.
    cache.remove(key);
    if (!retry && !await firstRemoval.future) return false;
    disk.remove(key);
    return true;
  }
}

class _Wire implements HttpClientAdapter {
  final requests = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancel,
  ) async {
    requests.add(options.path);
    if (options.path.startsWith('/api/auth/login')) {
      return ResponseBody.fromString(
        '{"access_token":"fresh","expires_in":2592000}',
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path == '/api/auth/me') {
      final id = options.headers['Authorization'] == 'Bearer fresh' ? 2 : 1;
      return ResponseBody.fromString(
        '{"id":$id,"nickname":"test","role":"admin"}',
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    return ResponseBody.fromString('{}', 401);
  }

  @override
  void close({bool force = false}) {}
}

const _limit = Duration(seconds: 2);

Future<({ApiClient client, AuthNotifier auth, _Wire wire})> _restart(
  _Storage storage, {
  String? base,
}) async {
  final bus = AuthSessionBus();
  addTearDown(bus.dispose);
  final wire = _Wire();
  final client = ApiClient(bus, null, () async => storage, base);
  client.dio.httpClientAdapter = wire;
  addTearDown(client.dio.close);
  final auth = AuthNotifier(AuthService(client), AppleSignInService(), bus);
  addTearDown(auth.dispose);
  final loaded = Completer<void>();
  auth.addListener((state) {
    if (state.isInitialized &&
        !state.isClearingCredentials &&
        (!state.isAuthenticated || state.user != null) &&
        !loaded.isCompleted) {
      loaded.complete();
    }
  });
  await loaded.future.timeout(_limit);
  return (client: client, auth: auth, wire: wire);
}

void main() {
  for (final recovered in [false, true]) {
    test('主动退出删除失败，重启时先清理且不读取旧令牌，存储已恢复 $recovered', () async {
      final disk = <String, Object>{ApiConstants.tokenKey: 'old'};
      final first = await _restart(
        _Storage(disk)..firstRemoval.complete(false),
      );
      expect(first.auth.state.user?.id, 1);
      await first.auth.logout().timeout(_limit);
      expect(first.auth.state.needsLogoutRetry, isTrue);
      expect(disk[ApiConstants.tokenKey], 'old');

      final prefs = _Storage(disk)..firstRemoval.complete(recovered);
      final restarted = await _restart(prefs);
      expect(restarted.auth.state.isAuthenticated, isFalse);
      expect(restarted.auth.state.needsLogoutRetry, !recovered);
      expect(restarted.wire.requests, isEmpty);
      expect(prefs.tokenReads, 0);
      if (!recovered) {
        prefs.retry = true;
        await restarted.auth.logout().timeout(_limit);
      }
      expect(disk.containsKey(ApiConstants.tokenKey), isFalse);
      expect(restarted.auth.state.needsLogoutRetry, isFalse);
      final next = _Storage(disk)..firstRemoval.complete(true);
      final clean = await _restart(next);
      expect(next.removals, 0);
      expect(clean.auth.state.isAuthenticated, isFalse);
    });
  }

  test('本机完全不可写时立即退出，旧凭据也不能用于当前进程的请求', () async {
    final disk = <String, Object>{ApiConstants.tokenKey: 'old'};
    final prefs = _Storage(disk)..writable = false;
    final first = await _restart(prefs);
    await first.auth.logout().timeout(_limit);
    expect(first.auth.state.needsLogoutRetry, isTrue);
    expect(first.auth.state.user, isNull);
    await expectLater(
      first.client.dio.get('/api/private'),
      throwsA(isA<DioException>()),
    );
    expect(first.wire.requests, ['/api/auth/me']);
    prefs.writable = prefs.retry = true;
    await first.auth.logout().timeout(_limit);
    expect(first.auth.state.needsLogoutRetry, isFalse);
    expect(disk.containsKey(ApiConstants.tokenKey), isFalse);
  });

  test('设备无法新增标记但已确认删除令牌时，可以正常退出', () async {
    final disk = <String, Object>{ApiConstants.tokenKey: 'old'};
    final prefs = _Storage(disk)
      ..canMark = false
      ..firstRemoval.complete(true);
    final first = await _restart(prefs);
    await first.auth.logout().timeout(_limit);
    expect(disk.containsKey(ApiConstants.tokenKey), isFalse);
    expect(first.auth.state.needsLogoutRetry, isFalse);
    expect(await first.client.getToken(), isNull);
  });

  test('重启时旧令牌即使仍在磁盘，也不能读出、续期或用于接口请求', () async {
    final disk = <String, Object>{
      ApiConstants.tokenKey: 'old',
      ApiConstants.logoutPendingKeyFor(ApiConstants.serviceUri()): true,
    };
    final prefs = _Storage(disk);
    final bus = AuthSessionBus();
    addTearDown(bus.dispose);
    final api = ApiClient(bus, null, () async => prefs);
    final wire = _Wire();
    api.dio.httpClientAdapter = wire;
    addTearDown(api.dio.close);
    await expectLater(api.getToken(), throwsA(isA<PendingLogout>()));
    await expectLater(api.getTokenExpiresAt(), throwsA(isA<PendingLogout>()));
    await expectLater(
      api.saveToken('renewed', replacingBearer: 'Bearer old'),
      throwsA(isA<PendingLogout>()),
    );
    await expectLater(
      api.dio.get('/api/private'),
      throwsA(isA<DioException>()),
    );
    expect(wire.requests, isEmpty);
    final session = AuthNotifier(AuthService(api), AppleSignInService(), bus);
    addTearDown(session.dispose);
    await prefs.started.future.timeout(_limit);
    expect(session.state.isClearingCredentials, isTrue);
    expect(session.state.isAuthenticated, isFalse);
    expect(prefs.tokenReads, 0);
    prefs.firstRemoval.complete(true);
    await Future<void>.delayed(Duration.zero);
    expect(session.state.isClearingCredentials, isFalse);
    expect(session.state.needsLogoutRetry, isFalse);
  });

  test('退出失败仅隔离当前服务，成功覆盖凭据后新账号可正常重启', () async {
    const other = 'https://example.invalid/other';
    final disk = <String, Object>{
      ApiConstants.tokenKey: 'old',
      ApiConstants.tokenKeyFor(Uri.parse(other)): 'fresh',
    };
    final first = await _restart(_Storage(disk)..firstRemoval.complete(false));
    await first.auth.logout().timeout(_limit);
    final isolated = await _restart(
      _Storage(disk)..firstRemoval.complete(false),
      base: other,
    );
    expect(isolated.auth.state.user?.id, 2);
    expect(await first.auth.login('13800000002', '123456'), isTrue);
    expect(first.auth.state.user?.id, 2);
    final fresh = await _restart(_Storage(disk)..firstRemoval.complete(true));
    expect(fresh.auth.state.user?.id, 2);
  });

  test('401 立即隐藏资料，本机清理失败时通知欢迎页，重试无需等待另一轮 401', () async {
    final disk = <String, Object>{ApiConstants.tokenKey: 'old'};
    final storage = _Storage(disk);
    final (:auth, :client, wire: _) = await _restart(storage);
    final denied = expectLater(
      client.dio.get('/api/private'),
      throwsA(isA<DioException>()),
    );
    await storage.started.future.timeout(_limit);
    expect(
      disk[ApiConstants.logoutPendingKeyFor(ApiConstants.serviceUri())],
      isTrue,
    );
    await Future<void>.delayed(Duration.zero);
    expect(auth.state.user, isNull);
    expect(auth.state.isAuthenticated, isFalse);
    storage.firstRemoval.complete(false);
    await denied.timeout(_limit);
    expect(auth.state.error, contains('本机登录信息'));
    expect(auth.state.needsLogoutRetry, isTrue);
    expect(storage.removals, 2);
    final reboot = await _restart(
      _Storage(Map.of(disk))..firstRemoval.complete(false),
    );
    expect(reboot.auth.state.needsLogoutRetry, isTrue);
    expect(reboot.wire.requests, isEmpty);
    storage.retry = true;
    await auth.logout().timeout(_limit);
    expect(
      storage.removals,
      5,
    ); // Token and expiry twice, then their pending flag.
    expect(disk, isEmpty);
    expect(auth.state.error, isNull);
    expect(auth.state.needsLogoutRetry, isFalse);
  });
}
