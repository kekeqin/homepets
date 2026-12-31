import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/core/api_client.dart';
import 'package:pickstarpet/core/api_error_helper.dart';
import 'package:pickstarpet/core/auth_session_bus.dart';
import 'package:pickstarpet/core/constants.dart';
import 'package:pickstarpet/core/subscription_access_bus.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/services/apple_sign_in_service.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:pickstarpet/services/family_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StalledStorageClient extends ApiClient {
  _StalledStorageClient(super.bus);

  @override
  Future<String?> getToken() => Completer<String?>().future;
}

class _DelayedRemoval extends Fake implements SharedPreferences {
  final removal = Completer<bool>();
  final started = Completer<void>();
  final values = <String, String>{ApiConstants.tokenKey: 'initial'};
  final flags = <String, bool>{};
  final writes = <String>[];
  Future<bool>? nextTokenWrite;

  @override
  String? getString(String key) => values[key];
  @override
  Object? get(String key) => flags[key] ?? getString(key);
  @override
  bool containsKey(String key) =>
      values.containsKey(key) || flags.containsKey(key);
  @override
  Future<bool> setBool(String key, bool value) async {
    flags[key] = value;
    return true;
  }

  @override
  Future<bool> setString(String key, String value) async {
    writes.add(key);
    values[key] = value;
    final pending = nextTokenWrite;
    if (key == ApiConstants.tokenKey && pending != null) {
      nextTokenWrite = null;
      return pending;
    }
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    values.remove(key);
    if (!started.isCompleted) started.complete();
    final result = await removal.future;
    // Simulate the platform applying the deletion after its local cache.
    values.remove(key);
    if (result) flags.remove(key);
    return result;
  }
}

class _Wire implements HttpClientAdapter {
  final pending = <(RequestOptions, Completer<ResponseBody>)>[];
  Future<RequestOptions> request(int index) async {
    while (pending.length <= index) {
      await Future<void>.delayed(Duration.zero);
    }
    return pending[index].$1;
  }

  void reply(int index, Map<String, dynamic> json, [int status = 200]) {
    pending[index].$2.complete(
      ResponseBody.fromString(
        jsonEncode(json),
        status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      ),
    );
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancel,
  ) {
    final reply = Completer<ResponseBody>();
    pending.add((options, reply));
    return reply.future;
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ApiClient api;
  late _Wire wire;
  late AuthService auth;
  late AuthSessionBus bus;
  late SubscriptionAccessBus access;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    bus = AuthSessionBus();
    access = SubscriptionAccessBus();
    api = ApiClient(bus, access);
    wire = _Wire();
    api.dio.httpClientAdapter = wire;
    auth = AuthService(api);
    addTearDown(bus.dispose);
    addTearDown(access.dispose);
  });

  const wait = Duration(seconds: 2);
  test('覆盖旧版后不再把来源不明的令牌或到期时间带到当前环境', () async {
    SharedPreferences.setMockInitialValues({
      'access_token': 'old-unscoped',
      'access_token_expires_at': '2030-01-01T00:00:00Z',
    });
    final profile = api.dio.get('/api/auth/me');
    final request = await wire.request(0).timeout(wait);
    wire.reply(0, {});
    await profile;
    expect(request.headers['Authorization'], isNull);
    expect(await api.getToken(), isNull);
    expect(await api.getTokenExpiresAt(), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('access_token'), isFalse);
    expect(prefs.containsKey('access_token_expires_at'), isFalse);
  });
  ApiClient clientAt(String base) {
    final client = ApiClient(bus, access, SharedPreferences.getInstance, base);
    client.dio.httpClientAdapter = wire;
    return client;
  }

  test('同一应用按服务地址隔离登录、续期和退出', () async {
    final live = clientAt(ApiConstants.productionBaseUrl);
    final beta = clientAt('https://Beta.invalid:443/my/app/');
    await live.saveToken('live', expiresIn: const Duration(days: 2));
    final liveExpiry = await live.getTokenExpiresAt();
    expect(await beta.getToken(), isNull);
    expect(await beta.getTokenExpiresAt(), isNull);
    await beta.saveToken('beta', expiresIn: const Duration(hours: 1));
    final reopened = clientAt('https://beta.invalid/my/app');
    final refresh = AuthService(reopened).refreshAccessToken();
    final request = await wire.request(0).timeout(wait);
    expect(
      request.uri.toString(),
      'https://beta.invalid/my/app/api/auth/refresh',
    );
    expect(request.headers['Authorization'], 'Bearer beta');
    expect(request.followRedirects, isFalse);
    wire.reply(0, {'access_token': 'renewed', 'expires_in': 1800});
    await refresh;
    expect(await beta.getToken(), 'renewed');
    for (final different in [
      'http://beta.invalid/my/app',
      'https://beta.invalid:444/my/app',
      'https://beta.invalid/my/other',
    ]) {
      final client = clientAt(different);
      expect(await client.getToken(), isNull);
      expect(await client.getTokenExpiresAt(), isNull);
    }
    await beta.clearToken();
    expect(await reopened.getToken(), isNull);
    expect(await reopened.getTokenExpiresAt(), isNull);
    expect(await live.getToken(), 'live');
    expect(await live.getTokenExpiresAt(), liveExpiry);
  });
  test('拒绝非当前服务的地址，同一服务下的完整地址仍可用', () async {
    const prefix = 'https://beta.invalid/test';
    final client = clientAt(prefix);
    await client.saveToken('local');
    for (final outside in [
      'https://outside.invalid/test/api/auth/me',
      'http://beta.invalid/test/api/auth/me',
      'https://beta.invalid:444/test/api/auth/me',
      'https://beta.invalid/testing/api/auth/me',
      '/../../api/auth/me',
    ]) {
      await expectLater(
        client.dio.get(outside).timeout(wait),
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
    }
    expect(wire.pending, isEmpty);
    final profile = client.dio.get('$prefix/api/auth/me');
    final request = await wire.request(0).timeout(wait);
    expect(request.headers['Authorization'], 'Bearer local');
    wire.reply(0, {});
    await profile;
    final signIn = client.dio.post('$prefix/api/auth/login?personal=true');
    expect(
      (await wire.request(1).timeout(wait)).headers['Authorization'],
      isNull,
    );
    wire.reply(1, {});
    await signIn;
  });
  test('运行中改写基础地址也不能把会话带到另一套服务', () async {
    final client = clientAt('https://example.invalid');
    await client.saveToken('initial');
    client.dio.options.baseUrl = 'https://example.invalid/beta';
    await expectLater(
      client.dio.get('/api/auth/me').timeout(wait),
      throwsA(isA<DioException>()),
    );
    expect(wire.pending, isEmpty);
    expect(await client.getToken(), 'initial');
  });
  const limit = Duration(milliseconds: 50);
  final storageTimeout = throwsA(
    isA<TimeoutException>()
        .having((e) => e.duration, 'duration', limit)
        .having((e) => e.message, 'message', contains('本机')),
  );
  test('登录写入和退出都超时后，迟到的写入不能恢复登录', () async {
    final saved = Completer<bool>();
    final prefs = _DelayedRemoval()
      ..values.clear()
      ..nextTokenWrite = saved.future
      ..removal.complete(true);
    final client = ApiClient(bus, access, () async => prefs);
    client.dio.httpClientAdapter = wire;
    client.dio.options.connectTimeout = limit;
    final session = AuthNotifier(
      AuthService(client),
      AppleSignInService(),
      bus,
    );
    addTearDown(session.dispose);
    await Future<void>.delayed(Duration.zero);
    final login = session.login('13800000001', '123456');
    await wire.request(0).timeout(wait);
    wire.reply(0, {'access_token': 'late', 'expires_in': 3600});
    expect(await login.timeout(wait), isFalse);
    expect(session.state.isAuthenticated, isFalse);
    expect(prefs.values[ApiConstants.tokenKey], 'late');
    saved.complete(true);
    expect(await client.getToken().timeout(wait), isNull);
    expect(await client.getTokenExpiresAt().timeout(wait), isNull);
    expect(prefs.values, isEmpty);
    final retry = session.login('13800000002', '123456');
    await wire.request(1).timeout(wait);
    wire.reply(1, {'access_token': 'fresh', 'expires_in': 3600});
    await wire.request(2).timeout(wait);
    wire.reply(2, {'id': 2, 'nickname': '我', 'role': 'admin'});
    expect(await retry.timeout(wait), isTrue);
    expect(await client.getToken(), 'fresh');
    expect(await client.getTokenExpiresAt(), isNotNull);
  });
  test('平台拒绝保存令牌时，不能保留失败的凭据与过期时间', () async {
    final prefs = _DelayedRemoval()
      ..nextTokenWrite = Future.value(false)
      ..removal.complete(true);
    final client = ApiClient(bus, access, () async => prefs);
    await expectLater(
      client.saveToken('rejected', expiresIn: const Duration(hours: 1)),
      throwsStateError,
    );
    expect(prefs.values, isEmpty);
  });
  test('平台返回删除失败时向调用方报告错误', () async {
    final prefs = _DelayedRemoval()..removal.complete(false);
    final client = ApiClient(bus, access, () async => prefs);
    await expectLater(client.clearToken(), throwsStateError);
  });
  test('同一会话续期写入失败时恢复原来的令牌和到期时间', () async {
    final prefs = _DelayedRemoval()
      ..nextTokenWrite = Future.value(false)
      ..values[ApiConstants.tokenExpiresAtKey] = '2030-01-01T00:00:00Z';
    final client = ApiClient(bus, access, () async => prefs);
    await expectLater(
      client.saveToken(
        'rejected',
        expiresIn: const Duration(hours: 1),
        replacingBearer: 'Bearer initial',
      ),
      throwsStateError,
    );
    expect(await client.getToken(), 'initial');
    expect(await client.getTokenExpiresAt(), DateTime.utc(2030));
  });
  for (final fail in [false, true]) {
    test('当前令牌被拒绝时立即退出，迟到的清理不干扰下一次登录，清理异常 $fail', () async {
      final prefs = _DelayedRemoval();
      final client = ApiClient(bus, access, () async => prefs);
      client.dio.httpClientAdapter = wire;
      client.dio.options.connectTimeout = limit;
      final session = AuthNotifier(
        AuthService(client),
        AppleSignInService(),
        bus,
      );
      addTearDown(session.dispose);
      var notifications = 0;
      addTearDown(bus.stream.listen((_) => notifications++).cancel);
      final loaded = Completer<void>();
      session.addListener((state) {
        if (state.user?.id == 1 && !loaded.isCompleted) loaded.complete();
      });
      await wire.request(0).timeout(wait);
      wire.reply(0, {'id': 1, 'nickname': '我', 'role': 'admin'});
      await loaded.future.timeout(wait);
      expect(session.state.user?.id, 1);
      final denied = client.dio.get('/api/example');
      await wire.request(1).timeout(wait);
      wire.reply(1, {}, 401);
      if (fail) {
        await prefs.started.future.timeout(wait);
        prefs.removal.completeError(StateError('offline'));
      }
      await expectLater(denied.timeout(wait), throwsA(isA<DioException>()));
      expect(prefs.getString(ApiConstants.tokenKey), isNull);
      expect(session.state.isAuthenticated, isFalse);
      expect(notifications, 1);
      var index = 2;
      if (!fail) {
        final pending = session.login('13800000002', '123456');
        await wire.request(index).timeout(wait);
        wire.reply(index++, {'access_token': 'late', 'expires_in': 3600});
        expect(await pending.timeout(wait), isFalse);
        expect(session.state.isLoading, isFalse);
        expect(session.state.isAuthenticated, isFalse);
        expect(session.state.error, contains('重试'));
        prefs.removal.complete(true);
        await Future<void>.delayed(Duration.zero);
        expect(prefs.writes, isEmpty);
      }
      final login = session.login('13800000002', '123456');
      await wire.request(index).timeout(wait);
      wire.reply(index++, {'access_token': 'fresh', 'expires_in': 3600});
      await wire.request(index).timeout(wait);
      wire.reply(index, {'id': 2, 'nickname': '我', 'role': 'admin'});
      expect(await login.timeout(wait), isTrue);
      expect(session.state.user?.id, 2);
      expect(await client.getToken().timeout(wait), 'fresh');
      expect(await client.getTokenExpiresAt().timeout(wait), isNotNull);
      expect(notifications, 1);
    });
  }
  test('退出清理永久卡住时读写都能结束，不乱序写入', () async {
    final prefs = _DelayedRemoval();
    final client = ApiClient(bus, access, () async => prefs);
    client.dio.options.connectTimeout = limit;
    await expectLater(client.clearToken().timeout(wait), storageTimeout);
    await Future.wait([
      expectLater(client.saveToken('fresh').timeout(wait), storageTimeout),
      expectLater(client.getToken().timeout(wait), storageTimeout),
      expectLater(client.getTokenExpiresAt().timeout(wait), storageTimeout),
    ]);
    expect(prefs.writes, isEmpty);
  });
  test('退出等待存储期间切换了会话时，旧退出不再发起删除', () async {
    final ready = Completer<SharedPreferences>();
    final prefs = _DelayedRemoval();
    final client = ApiClient(bus, access, () => ready.future);
    final logout = client.clearToken();
    final version = client.beginSessionChange();
    ready.complete(prefs);
    await logout.timeout(wait);
    expect(prefs.started.isCompleted, isFalse);
    await client.saveToken(
      'fresh',
      expiresIn: const Duration(hours: 1),
      forSession: version,
    );
    expect(await client.getToken(), 'fresh');
  });
  final storageFailure = throwsA(
    isA<DioException>()
        .having((e) => e.type, 'type', DioExceptionType.cancel)
        .having((e) => e.message, 'message', contains('本机'))
        .having((e) => e.response, 'response', isNull)
        .having((e) => e.error, 'cause', isNull)
        .having((e) => e.requestOptions.data, 'data', isNull)
        .having(
          (e) => e.requestOptions.headers['Authorization'],
          'auth',
          isNull,
        )
        .having(
          (e) => e.requestOptions.headers['X-Journal-Proof'],
          'proof',
          isNull,
        ),
  );
  test('本机凭据损坏时私有请求正常结束，不发出请求或强制退出', () async {
    var signedOut = false;
    addTearDown(bus.stream.listen((_) => signedOut = true).cancel);
    SharedPreferences.setMockInitialValues({ApiConstants.tokenKey: 42});
    for (final path in [
      '/api/personal/moods',
      '/api/auth/login?journal=true',
    ]) {
      final request = api.dio.post(
        path,
        data: {'entry': 'private'},
        options: Options(
          headers: {'X-Journal-Proof': 'private'},
          extra: {'expectedUserId': 1},
        ),
      );
      await expectLater(request.timeout(wait), storageFailure);
    }
    expect(wire.pending, isEmpty);
    expect(signedOut, isFalse);
  });

  test('系统存储没有响应时请求也遵守连接超时，不发送无凭据请求', () async {
    final client = _StalledStorageClient(bus);
    client.dio.httpClientAdapter = wire;
    client.dio.options.connectTimeout = const Duration(milliseconds: 50);
    await expectLater(
      client.dio.get('/api/auth/me').timeout(wait),
      storageFailure,
    );
    expect(wire.pending, isEmpty);
  });

  test('API 地址带路径前缀时，普通登录也能直接换掉损坏的凭据', () async {
    const prefix = 'https://example.invalid/prefix';
    final client = clientAt(prefix);
    SharedPreferences.setMockInitialValues({
      ApiConstants.tokenKeyFor(Uri.parse(prefix)): 42,
    });
    final login = AuthService(
      client,
    ).login(phone: '13800000001', code: '123456');
    final request = await wire.request(0).timeout(wait);
    expect(request.headers['Authorization'], isNull);
    wire.reply(0, {'access_token': 'new'});
    await login;
    expect(await client.getToken(), 'new');
  });

  test('仅过期时间缓存格式异常时沿用令牌自带的过期时间', () async {
    final payload = base64Url.encode(utf8.encode('{"exp":1900000000}'));
    SharedPreferences.setMockInitialValues({
      ApiConstants.tokenKey: 'a.$payload.c',
      ApiConstants.tokenExpiresAtKey: 42,
    });
    expect(
      await api.getTokenExpiresAt(),
      DateTime.fromMillisecondsSinceEpoch(1900000000000, isUtc: true),
    );
  });

  for (final status in [401, 402]) {
    test('处理 $status 时凭据读取异常不会卡住请求、误退出或发出权限变更', () async {
      var signedOut = false;
      var blocked = false;
      addTearDown(bus.stream.listen((_) => signedOut = true).cancel);
      addTearDown(access.stream.listen((_) => blocked = true).cancel);
      await api.saveToken('private-token');
      final request = api.dio.post(
        '/api/personal/moods',
        data: {'entry': 'private'},
        options: Options(headers: {'X-Journal-Proof': 'private'}),
      );
      await wire.request(0);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(ApiConstants.tokenKey, 42);
      wire.reply(0, {
        'detail': {'code': 'ENTITLEMENT_REQUIRED'},
      }, status);
      await expectLater(request.timeout(wait), storageFailure);
      await api.saveToken('recovered');
      expect(await api.getToken(), 'recovered');
      expect(signedOut, isFalse);
      expect(blocked, isFalse);
    });
  }
  test('已退出账号的刷新结果不能恢复旧会话', () async {
    await api.saveToken('first');
    final refresh = auth.refreshAccessToken().then<void>(
      (_) {},
      onError: (Object _) {},
    );
    await wire.request(0);
    await auth.logout();
    wire.reply(0, {'access_token': 'late', 'expires_in': 600});
    await refresh;
    expect(await api.getToken(), isNull);
    expect(await api.getTokenExpiresAt(), isNull);
  });

  for (final renewed in [false, true]) {
    test('只有当前凭据被拒绝才能触发强制登录，已续期 $renewed', () async {
      var signedOut = false;
      addTearDown(bus.stream.listen((_) => signedOut = true).cancel);
      await api.saveToken('initial');
      final profile = auth.getMe();
      await wire.request(0);
      if (renewed) await api.saveToken('fresh');
      wire.reply(0, {}, 401);
      await expectLater(
        profile,
        throwsA(
          isA<DioException>().having(
            shouldForceReLoginOnSessionError,
            'shouldForceReLoginOnSessionError',
            !renewed,
          ),
        ),
      );
      expect(signedOut, !renewed);
      expect(await api.getToken(), renewed ? 'fresh' : null);
    });
  }
  test('两个登录请求逆序返回时只保存最后选择的账号', () async {
    final old = auth
        .login(phone: '13800000001', code: '123456')
        .then<void>((_) {}, onError: (Object _) {});
    await wire.request(0);
    final newest = auth.login(phone: '13800000002', code: '123456');
    await wire.request(1);
    wire.reply(1, {'access_token': 'second'});
    await newest;
    wire.reply(0, {'access_token': 'first'});
    await old;
    expect(await api.getToken(), 'second');
  });
  test('旧账号受限的响应不会发给新账号', () async {
    final reasons = <String?>[];
    final sub = access.stream.listen((e) => reasons.add(e.reason));
    addTearDown(sub.cancel);
    await api.saveToken('first');
    final request = api.dio
        .get('/api/example')
        .then<void>((_) {}, onError: (Object _) {});
    await wire.request(0);
    await api.saveToken('second');
    wire.reply(0, {
      'detail': {'code': 'ENTITLEMENT_REQUIRED', 'reason': 'blocked'},
    }, 402);
    await request;
    expect(reasons, isEmpty);
  });
  test('切换账号后旧页面的写操作在发送前取消', () async {
    final token = 'a.${base64Url.encode(utf8.encode('{"sub":"1"}'))}.c';
    await api.saveToken(token);
    await expectLater(
      auth.deleteAccount(2, {'public_id': 'OLD'}),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
    expect(wire.pending, isEmpty);
    final current = api.dio.post(
      '/api/example',
      options: Options(extra: {'expectedUserId': 1}),
    );
    await wire.request(0);
    wire.reply(0, {});
    await current;
  });

  test('同一个家庭打卡在连接中断后沿用原来的提交编号', () async {
    final family = FamilyService(api);
    final token = 'a.${base64Url.encode(utf8.encode('{"sub":"1"}'))}.c';
    await api.saveToken(token);
    const target = (accountId: 1, familyId: 5, memberId: 8, taskId: 2);
    final attempt = expectLater(
      family.submitCompletion(target),
      throwsA(isA<DioException>()),
    );
    final first = await wire.request(0);
    wire.reply(0, {}, 503);
    await attempt;
    final restarted = FamilyService(api);
    final pending = (await restarted.pendingCompletion(target))!;
    expect(pending, first.data['submission_id']);
    await expectLater(restarted.submitCompletion(target), throwsStateError);
    final lookup = restarted.lookupCompletion(target, pending);
    final read = await wire.request(1);
    expect(read.path, endsWith('/completions/lookup'));
    expect(read.data['submission_id'], pending);
    wire.reply(1, {'receipt': null});
    expect(await lookup, isNull);
    expect(await restarted.pendingCompletion(target), pending);
    final retry = restarted.submitCompletion(
      target,
      retrySubmissionId: pending,
    );
    final second = await wire.request(2);
    expect(second.data['submission_id'], isNotEmpty);
    expect(second.data['submission_id'], first.data['submission_id']);
    const receipt = {
      'id': 13,
      'member_id': 8,
      'task_id': 2,
      'status': 'approved',
      'created_at': '2026-12-27T10:00:00Z',
      'task_title': '喝水',
      'task_points': 7,
    };
    wire.reply(2, receipt, 200);
    final result = await retry;
    expect(result.points, 7);
    expect(result.isReplay, isTrue);
    final next = restarted.submitCompletion(target, expectedRecentId: 13);
    final third = await wire.request(3);
    expect(third.data['submission_id'], isNot(second.data['submission_id']));
    expect(third.data['expected_recent_id'], 13);
    wire.reply(3, {...receipt, 'id': 14}, 201);
    expect((await next).isReplay, isFalse);
    expect(await restarted.pendingCompletion(target), isNull);
  });
}
