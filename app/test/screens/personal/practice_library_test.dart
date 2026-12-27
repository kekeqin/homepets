import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/screens/personal/companion_day.dart';
import 'package:pickstarpet/screens/personal/personal_theme.dart';
import 'package:pickstarpet/screens/personal/practice_library.dart';
import 'package:pickstarpet/services/personal_service.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _day = CompanionDay({
  'day': '2026-12-23',
  'companion_id': 'p',
  'coat': 'cream',
  'name': '团团',
  'goals': [
    {'id': 1, 'title': '喝水', 'done': true, 'visible': true},
    {'id': 2, 'title': '放松一下', 'done': false, 'visible': true},
    {'id': 3, 'title': '打扫', 'done': false, 'visible': false},
  ],
});

const _today = <String, dynamic>{
  'adopted': true,
  'day': '2026-12-24',
  'companion_id': 'p',
  'coat': 'cream',
  'name': '团团',
  'goals': [
    {'id': 2, 'title': '放松一下', 'visible': true},
    {'id': 4, 'title': '散步', 'visible': true, 'count': 1, 'target': 2},
    {'id': 5, 'title': '早睡', 'visible': true, 'done': true},
  ],
};

class _Api extends Fake implements PersonalService {
  final writes = <Json>[];
  final dates = <String?>[];
  String serverDay = _day.date;
  Json snapshot = _today;
  Completer<Json>? reading;
  bool alreadySaved = false;
  bool goalUnavailable = false;
  bool fail = false;
  int refreshes = 0;
  Completer<Json>? response;
  @override
  Future<Json> home() async => reading?.future ?? snapshot;

  @override
  Future<Json> postInSpace(
    String companionId,
    String path, {
    String? day,
    Json? data,
  }) async {
    expect(companionId, 'p');
    expect(path, '/practices');
    dates.add(day);
    writes.add({...data!});
    if (fail) throw TimeoutException('连接超时');
    if (day != serverDay || alreadySaved || goalUnavailable) {
      final request = RequestOptions(path: path);
      throw DioException.badResponse(
        statusCode: 409,
        requestOptions: request,
        response: Response(
          requestOptions: request,
          statusCode: 409,
          headers: Headers.fromMap({
            if (goalUnavailable) 'x-practice-conflict': ['goal-unavailable'],
          }),
        ),
      );
    }
    return response?.future ?? {'ok': true};
  }
}

class _Accounts extends Fake implements AuthService {
  @override
  Future<String?> getSavedToken() async => null;
  @override
  Future<String> login({required String phone, required String code}) async =>
      'token';
  @override
  Future<User> getMe() async =>
      User(id: 2, publicId: 'ABC234', nickname: '换号', role: 'admin');
}

Future<void> _show(
  WidgetTester tester,
  _Api api, {
  DateTime Function()? now,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 568);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authServiceProvider.overrideWithValue(_Accounts()),
        personalServiceProvider.overrideWithValue(api),
      ],
      child: MaterialApp(
        theme: personalTheme(ThemeData()),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: true,
            textScaler: const TextScaler.linear(1.8),
          ),
          child: child!,
        ),
        home: PracticeLibrary(
          day: _day,
          onRefresh: () async => api.refreshes++,
          now: now,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _writeNote(WidgetTester tester) async {
  await _tap(tester, '随手记录');
  await tester.enterText(find.byType(TextField), '只写在这里的文字');
  await _tap(tester, '写好了');
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('同一天另一台设备暂停了目标，练习可以不关联重试', (tester) async {
    final api = _Api()
      ..goalUnavailable = true
      ..snapshot = {
        ..._today,
        'day': _day.date,
        'goals': [
          {'id': 2, 'title': '放松一下', 'visible': false, 'paused': true},
        ],
      };
    await _show(tester, api);
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    expect(find.textContaining('关联的小事已更新'), findsOneWidget);
    expect(find.text('放松一下'), findsNothing);
    api.goalUnavailable = false;
    await _tap(tester, '记录这次练习');
    expect(api.writes.last, {
      'kind': 'note',
      'submission_id': api.writes.first['submission_id'],
    });
    expect(find.text('练习已记录'), findsOneWidget);
  });

  testWidgets('午夜前开始专注，跨天后确认新日期、重选小事并更新练习库计数', (tester) async {
    var time = DateTime(2026, 12, 23, 23, 59);
    final api = _Api();
    await _show(tester, api, now: () => time);
    await _tap(tester, '专注计时');
    await _tap(tester, '开始练习');
    time = time.add(const Duration(minutes: 5));
    api.serverDay = _today['day'];
    await tester.pump(const Duration(seconds: 1));
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    expect(api.dates, [_day.date]);
    expect(find.textContaining('2026-12-24'), findsOneWidget);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '不关联'))
          .selected,
      isTrue,
    );
    expect(find.text('早睡'), findsNothing);
    await _tap(tester, '散步');
    await _tap(tester, '记录到今天');
    expect(api.dates, [_day.date, _today['day']]);
    expect(api.writes.last, {...api.writes.first, 'goal_id': 4});
    expect(api.refreshes, 1);
    await _writeNote(tester);
    expect(find.text('散步'), findsNothing);
    expect(find.text('放松一下'), findsOneWidget);
    await _tap(tester, '记录这次练习');
    expect(api.dates.last, _today['day']);
    expect(
      api.writes.last['submission_id'],
      isNot(api.writes.first['submission_id']),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('超时后跨天可不关联，原编号若已入账就返回刷新，不再反复提交', (tester) async {
    final api = _Api()..fail = true;
    await _show(tester, api);
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    api
      ..fail = false
      ..serverDay = _today['day']
      ..alreadySaved = true;
    await _tap(tester, '重试记录');
    expect(api.writes.last, api.writes.first);
    await _tap(tester, '记录到今天');
    expect(api.dates, [_day.date, _day.date, _today['day']]);
    expect(api.writes.last, {
      'kind': 'note',
      'submission_id': api.writes.first['submission_id'],
    });
    expect(find.text('练习库'), findsOneWidget);
    expect(find.textContaining('可能已记录'), findsOneWidget);
    expect(find.text('重试记录'), findsNothing);
    expect(api.refreshes, 1);
  });

  testWidgets('读取今天失败只重试读取，清除昨天的打卡计数，取消后练习库保留今天', (tester) async {
    final api = _Api();
    await _show(tester, api);
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    await _writeNote(tester);
    expect(find.text('放松一下'), findsNothing);
    api
      ..serverDay = _today['day']
      ..reading = Completer<Json>();
    await _tap(tester, '记录这次练习');
    api.reading!.completeError(TimeoutException('读取超时'));
    await tester.pumpAndSettle();
    api.reading = null;
    await _tap(tester, '重新加载今天');
    expect(find.text('放松一下'), findsOneWidget);
    expect(find.text('记录到今天'), findsOneWidget);
    await _tap(tester, '不记录，返回');
    expect(api.dates, [_day.date, _day.date]);
    expect(api.refreshes, 1);
    await _writeNote(tester);
    expect(find.text('散步'), findsOneWidget);
    await _tap(tester, '记录这次练习');
    expect(api.dates.last, _today['day']);
    expect(api.writes.last.keys, unorderedEquals(['kind', 'submission_id']));
  });

  for (final adopted in [true, false]) {
    testWidgets('刷新时${adopted ? "小猪已更换" : "未领养"}，不能把练习记入另一个空间', (tester) async {
      final api = _Api()
        ..serverDay = _today['day']
        ..snapshot = adopted
            ? {..._today, 'companion_id': 'other'}
            : {'adopted': false};
      await _show(tester, api);
      await _writeNote(tester);
      await _tap(tester, '记录这次练习');
      expect(find.text('记录到今天'), findsNothing);
      expect(find.text('重试记录'), findsNothing);
      expect(find.text('专注计时'), findsNothing);
      expect(api.dates, [_day.date]);
      expect(api.refreshes, 1);
    });
  }

  testWidgets('跨日读取今天期间换号，旧练习不可再提交', (tester) async {
    final api = _Api()
      ..serverDay = _today['day']
      ..reading = Completer<Json>();
    await _show(tester, api);
    await _writeNote(tester);
    await _tap(tester, '记录这次练习');
    expect(find.text('正在加载今天…'), findsOneWidget);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold)),
    );
    await container.read(authProvider.notifier).login('13800000002', '123456');
    api.reading!.complete(_today);
    await tester.pumpAndSettle();
    expect(find.text('账号已切换，请重新打开练习库。'), findsOneWidget);
    expect(find.text('记录到今天'), findsNothing);
    expect(api.dates, [_day.date]);
    expect(api.refreshes, 0);
  });

  testWidgets('账号更换后旧练习内容不可见，也不能提交', (tester) async {
    final api = _Api();
    await _show(tester, api);
    await _tap(tester, '感谢练习');
    await tester.enterText(find.byType(TextField), '旧账号的感谢内容');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TextField)),
    );
    await container.read(authProvider.notifier).login('13800000002', '123456');
    await tester.pumpAndSettle();
    expect(find.text('旧账号的感谢内容'), findsNothing);
    expect(find.text('写好了'), findsNothing);
    expect(find.text('账号已切换，请重新打开练习库。'), findsOneWidget);
    expect(api.writes, isEmpty);
  });
  testWidgets('随手记录切后台遮住正文。重试保留关联目标和本次编号，不发正文', (tester) async {
    final api = _Api()..fail = true;
    await _show(tester, api);
    await _tap(tester, '随手记录');
    await tester.enterText(find.byType(TextField), '仅此刻可见的私密文字');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.text('仅此刻可见的私密文字'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('仅此刻可见的私密文字'), findsOneWidget);
    await _tap(tester, '写好了');
    expect(api.writes, isEmpty);
    expect(find.text('喝水'), findsNothing);
    expect(find.text('打扫'), findsNothing);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    expect(
      api.writes.single.keys,
      unorderedEquals(['kind', 'submission_id', 'goal_id']),
    );
    expect(api.writes.single['goal_id'], 2);
    expect(api.writes.single['kind'], 'note');
    expect(
      api.writes.single['submission_id'],
      matches(RegExp('^[a-f0-9]{32}\$')),
    );
    expect(api.refreshes, 0);
    api.fail = false;
    await _tap(tester, '重试记录');
    expect(api.writes, hasLength(2));
    expect(api.writes.last, api.writes.first);
    expect(api.refreshes, 1);
    expect(find.text('记录这次练习'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('计时包含经过的后台时间，排除暂停，不自动提交', (tester) async {
    var time = DateTime.utc(2026, 12, 23, 11);
    final api = _Api();
    await _show(tester, api, now: () => time);
    await _tap(tester, '专注计时');
    await _tap(tester, '1 分钟');
    await _tap(tester, '开始练习');
    time = time.add(const Duration(seconds: 7));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('00:53'), findsOneWidget);
    await _tap(tester, '暂停');
    time = time.add(const Duration(minutes: 2));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('00:53'), findsOneWidget);
    await _tap(tester, '继续');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    time = time.add(const Duration(seconds: 30));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('00:23'), findsOneWidget);
    time = time.add(const Duration(seconds: 23));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('记录这次练习'), findsOneWidget);
    expect(api.writes, isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(api.refreshes, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('呼吸、舒展和感谢可以随时退出，提交中连点或离开不重复写入', (tester) async {
    final api = _Api()..response = Completer<Json>();
    await _show(tester, api);
    for (final label in ['呼吸练习', '舒展练习']) {
      await _tap(tester, label);
      await _tap(tester, '开始练习');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    expect(api.writes, isEmpty);
    await _tap(tester, '感谢练习');
    await tester.enterText(find.byType(TextField), '谢谢你');
    await _tap(tester, '写好了');
    final button = find.text('记录这次练习');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.tap(button);
    await tester.pump();
    expect(api.writes, hasLength(1));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    api.response!.complete({'ok': true});
    await tester.pumpAndSettle();
    expect(find.text('练习库'), findsOneWidget);
    expect(api.refreshes, 0);
    expect(tester.takeException(), isNull);
  });
}
