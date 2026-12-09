import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/core/api_client.dart';
import 'package:pickstarpet/core/auth_session_bus.dart';
import 'package:pickstarpet/core/subscription_access_bus.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:pickstarpet/services/family_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  late SubscriptionAccessBus access;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final bus = AuthSessionBus();
    access = SubscriptionAccessBus();
    api = ApiClient(bus, access);
    wire = _Wire();
    api.dio.httpClientAdapter = wire;
    auth = AuthService(api);
    addTearDown(bus.dispose);
    addTearDown(access.dispose);
  });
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
    Future<int?> send() => family.submitCompletion(
      accountId: 1,
      familyId: 5,
      memberId: 8,
      taskId: 2,
    );
    final attempt = send().then<void>((_) {}, onError: (Object _) {});
    final first = await wire.request(0);
    wire.reply(0, {}, 503);
    await attempt;
    final retry = send();
    final second = await wire.request(1);
    expect(second.data['submission_id'], isNotEmpty);
    expect(second.data['submission_id'], first.data['submission_id']);
    wire.reply(1, {'task_title': '喝水', 'task_points': 7});
    expect(await retry, 7);
    final next = send();
    final third = await wire.request(2);
    expect(third.data['submission_id'], isNot(second.data['submission_id']));
    wire.reply(2, {});
    await next;
  });
}
