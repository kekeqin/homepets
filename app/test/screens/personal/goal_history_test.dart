import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/screens/personal/companion_day.dart';
import 'package:pickstarpet/screens/personal/goal_history.dart';
import 'package:pickstarpet/services/personal_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _day = CompanionDay({
  'adopted': true,
  'day': '2026-12-23',
  'companion_id': 'pet',
  'coat': 'rose',
});

DateTime _noon() => DateTime(2026, 12, 23, 12);

class _Account extends StateNotifier<AuthState> implements AuthNotifier {
  _Account() : super(const AuthState()) {
    change(1);
  }

  void change(int id) => state = AuthState(
    isAuthenticated: true,
    user: User(id: id, publicId: 'A$id', nickname: '我', role: 'admin'),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _History extends Fake implements PersonalService {
  final reads = <String>[];
  final writes = <String>[];
  final completedDays = <String>{};
  bool fail = false;
  Completer<void>? writing;
  bool checkAfterDelay = false;
  String? serverDay;
  String? conflict;
  String companion = 'pet';
  int homes = 0;
  Completer<Json>? pendingHome;
  bool offline = false;

  @override
  Future<Json> home() async {
    homes++;
    if (offline) throw TimeoutException('读取首页超时');
    if (pendingHome case final pending?) return pending.future;
    return {..._day.home, 'day': serverDay, 'companion_id': companion};
  }

  void validateDay(String? day) {
    if (conflict == null && (serverDay == null || serverDay == day)) return;
    final options = RequestOptions(path: '/history');
    throw DioException(
      requestOptions: options,
      response: Response(
        requestOptions: options,
        statusCode: 409,
        data: {'detail': conflict ?? '日期已更新，请查看今天的安排后再试'},
      ),
    );
  }

  @override
  Future<Json> readInSpace(
    String companionId,
    String path, {
    required String day,
    Json? query,
  }) async {
    final selected = query!['day'];
    reads.add('$companionId $day $path $selected');
    validateDay(day);
    if (fail) throw TimeoutException('读取超时');
    final completed = completedDays.contains(selected);
    return {
      'day': selected,
      'goals': [
        {
          'id': 1,
          'title': '喝水',
          'area': '饮食',
          'target': 2,
          'count': 1,
          'done': completed,
          'backfilled': completed,
        },
        if (selected == '2026-12-23')
          {'id': 2, 'title': '读书', 'area': '阅读', 'done': true},
      ],
      'practices': ['breathing'],
      'journeys': [
        {
          'id': 1,
          'title': '落叶',
          'ready': true,
          'read': true,
          'place': '小院',
          'day': selected,
        },
      ],
    };
  }

  @override
  Future<Json> postInSpace(
    String companionId,
    String path, {
    String? day,
    Json? data,
  }) async {
    writes.add('$companionId $day $path ${data!['day']}');
    if (!checkAfterDelay) validateDay(day);
    await writing?.future;
    if (checkAfterDelay) validateDay(day);
    completedDays.add(data['day']);
    return {'ok': true};
  }
}

class _Session {
  final api = _History()..serverDay = _day.date;
  final account = _Account();
  final home = personalHomeProvider(1);
  late final scope = ProviderContainer(
    overrides: [
      authProvider.overrideWith((_) => account),
      personalServiceProvider.overrideWithValue(api),
    ],
  );
  int refreshes = 0;
  DateTime now = _noon();

  Future<void> open(WidgetTester tester, {bool areas = false}) async {
    addTearDown(scope.dispose);
    scope.listen(home, (_, _) {});
    final day = CompanionDay(await scope.read(home.future));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          initialRoute: '/history',
          routes: {
            '/': (_) => const Scaffold(body: Text('首页')),
            '/history': (_) => GoalHistory(
              day: day,
              areasOnly: areas,
              now: () => now,
              onRefresh: () async {
                refreshes++;
                scope.invalidate(home);
                try {
                  await scope.read(home.future);
                } on TimeoutException {
                  // The parent reports failure via the shared provider.
                }
              },
              onStory: (_, _, _) async {},
            ),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void resume(WidgetTester tester) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }
}

Widget _history(
  _History api,
  DateTime Function() now, {
  CompanionDay day = _day,
  bool areas = false,
}) => ProviderScope(
  overrides: [personalServiceProvider.overrideWithValue(api)],
  child: MaterialApp(
    home: GoalHistory(
      day: day,
      now: now,
      areasOnly: areas,
      onRefresh: () async {},
      onStory: (_, _, _) async {},
    ),
  ),
);

Future<void> _press(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final areas in [false, true]) {
    testWidgets('首页同步：${areas ? '领域' : '历史'}跨午夜只刷新一次，返回即为新日期', (tester) async {
      final session = _Session()..now = DateTime(2026, 12, 23, 23, 59, 55);
      await session.open(tester, areas: areas);
      session.api.serverDay = '2026-12-24';
      session.now = DateTime(2026, 12, 24);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      session.resume(tester);
      await tester.pumpAndSettle();
      expect(session.refreshes, 1);
      expect(session.api.homes, 2);
      expect(session.api.reads, hasLength(areas ? 7 : 2));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('首页'), findsOneWidget);
      expect(
        session.scope.read(session.home).requireValue['day'],
        '2026-12-24',
      );
    });
  }

  for (final opening in [false, true]) {
    testWidgets('首页同步：设备先过午夜，${opening ? '初次打开' : '跨日'}沿用服务器当天，恢复后追上', (
      tester,
    ) async {
      final session = _Session();
      final ahead = DateTime(2026, 12, 24, 0, 1);
      if (opening) session.now = ahead;
      await session.open(tester);
      if (!opening) {
        session.now = ahead;
        session.resume(tester);
        await tester.pumpAndSettle();
      }
      expect(find.text('喝水'), findsOneWidget);
      expect(find.text('补记'), findsNothing);
      expect(session.api.reads.last, 'pet 2026-12-23 /history 2026-12-23');
      expect(session.refreshes, 1);
      await _press(tester, '前一天');
      expect(session.api.reads.last, 'pet 2026-12-23 /history 2026-12-22');
      expect(session.refreshes, 1);
      session.api.serverDay = '2026-12-24';
      session.now = DateTime(2026, 12, 24, 0, 3);
      session.resume(tester);
      await tester.pumpAndSettle();
      expect(session.refreshes, 2);
      expect(session.api.reads.last, 'pet 2026-12-24 /history 2026-12-22');
      await _press(tester, '今天');
      expect(session.api.reads.last, 'pet 2026-12-24 /history 2026-12-24');
    });
  }

  testWidgets('首页同步：一周多条日期冲突只核对一次，其他冲突不重发', (tester) async {
    final session = _Session();
    await session.open(tester, areas: true);
    session.api.serverDay = '2026-12-24';
    await _press(tester, '上一周');
    expect(session.refreshes, 1);
    expect(session.api.reads, hasLength(3 + 7 + 7));
    expect(session.api.reads.last, 'pet 2026-12-24 /history 2026-12-20');
    expect(find.byType(ChoiceChip), findsNWidgets(7));
    session.api.conflict = '个人空间已更换，请回到首页刷新';
    await _press(tester, '下一周');
    expect(find.text(session.api.conflict!), findsOneWidget);
    expect(session.refreshes, 1);
    expect(session.api.reads, hasLength(3 + 7 + 7 + 4));
  });

  testWidgets('首页同步：跨日读取失败，重试核对最新首页，不使用失败前缓存', (tester) async {
    final session = _Session();
    await session.open(tester);
    session.api.offline = true;
    session.now = DateTime(2026, 12, 24);
    session.resume(tester);
    await tester.pumpAndSettle();
    expect(find.text('重试'), findsOneWidget);
    expect(session.api.reads, hasLength(1));
    session.api.offline = false;
    session.api.serverDay = '2026-12-24';
    await _press(tester, '重试');
    expect(session.refreshes, 2);
    expect(session.api.reads.last, 'pet 2026-12-24 /history 2026-12-23');
  });

  testWidgets('首页同步：复用的首页请求跨日返回旧快照，日期冲突只再核对一次', (tester) async {
    final session = _Session();
    await session.open(tester);
    final pending = session.api.pendingHome = Completer<Json>();
    session.scope.invalidate(session.home);
    final waiting = session.scope.read(session.home.future);
    session.now = DateTime(2026, 12, 24);
    session.resume(tester);
    await tester.pump();
    session.api.serverDay = '2026-12-24';
    session.api.pendingHome = null;
    pending.complete(_day.home);
    await waiting;
    await tester.pumpAndSettle();
    expect(session.refreshes, 1);
    expect(session.api.reads, hasLength(3));
    expect(session.api.reads.last, 'pet 2026-12-24 /history 2026-12-23');
    expect(find.text('喝水'), findsOneWidget);
  });

  testWidgets('首页同步：时钟偏差时可手动点今天重新核对日期', (tester) async {
    final session = _Session()..now = DateTime(2026, 12, 24, 0, 1);
    await session.open(tester);
    expect(find.textContaining('服务器日期'), findsOneWidget);
    session.api.serverDay = '2026-12-24';
    await _press(tester, '今天');
    expect(session.refreshes, 2);
    expect(session.api.reads.last, 'pet 2026-12-24 /history 2026-12-24');
    expect(find.textContaining('服务器日期'), findsNothing);
  });

  for (final change in ['原用户', '换账号', '换伙伴']) {
    testWidgets('首页同步：复用进行中的首页读取，返回时核对归属（$change）', (tester) async {
      final session = _Session();
      await session.open(tester);
      final pending = session.api.pendingHome = Completer<Json>();
      session.scope.invalidate(session.home);
      final waiting = session.scope.read(session.home.future);
      session.now = DateTime(2026, 12, 24);
      session.resume(tester);
      session.resume(tester);
      await tester.pump();
      expect(session.api.homes, 2);
      expect(session.api.reads, hasLength(1));
      if (change == '换账号') session.account.change(2);
      session.api.serverDay = '2026-12-24';
      pending.complete({
        ..._day.home,
        'day': session.api.serverDay,
        if (change == '换伙伴') 'companion_id': 'other',
      });
      await waiting;
      await tester.pumpAndSettle();
      expect(session.refreshes, 0);
      expect(session.api.reads, hasLength(change == '原用户' ? 2 : 1));
      expect(find.text('喝水'), change == '原用户' ? findsOneWidget : findsNothing);
    });

    testWidgets('首页同步：已提交补记可先返回，回执只刷新原账号和伙伴（$change）', (tester) async {
      final session = _Session();
      await session.open(tester);
      final pending = session.api.writing = Completer<void>();
      await _press(tester, '前一天');
      await _press(tester, '补记');
      await tester.tap(find.text('确定'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('首页'), findsOneWidget);
      if (change == '换账号') session.account.change(2);
      if (change == '换伙伴') {
        session.api.companion = 'other';
        session.scope.invalidate(session.home);
        await session.scope.read(session.home.future);
      }
      session.api.serverDay = '2026-12-24';
      pending.complete();
      await tester.pumpAndSettle();
      expect(session.refreshes, change == '原用户' ? 1 : 0);
      expect(session.api.reads, hasLength(2));
      expect(session.api.writes, hasLength(1));
    });
  }

  testWidgets('从过期首页进入直接核对今天，同日恢复和离开页面不额外读取', (tester) async {
    final api = _History();
    var now = DateTime(2026, 12, 24, 23, 59, 58);
    await tester.pumpWidget(_history(api, () => now));
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    now = DateTime(2026, 12, 25);
    await tester.pump(const Duration(seconds: 2));
    expect(api.reads, ['pet 2026-12-24 /history 2026-12-24']);
  });

  testWidgets('跨日回前台，保留正在查看的历史日，并能切换到新的今天', (tester) async {
    final api = _History();
    var now = _noon();
    await tester.pumpWidget(_history(api, () => now));
    await tester.pumpAndSettle();
    await _press(tester, '前一天');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    now = DateTime(2026, 12, 24);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(api.reads.last, 'pet 2026-12-24 /history 2026-12-22');
    await _press(tester, '今天');
    expect(api.reads.last, 'pet 2026-12-24 /history 2026-12-24');
    expect(find.text('补记'), findsNothing);
  });

  testWidgets('跨年午夜保留原日期，补记只写所选日并携带新的今天', (tester) async {
    final api = _History();
    var now = DateTime(2026, 12, 31, 23, 59, 58);
    final day = CompanionDay({..._day.home, 'day': '2026-12-31'});
    await tester.pumpWidget(_history(api, () => now, day: day));
    await tester.pumpAndSettle();
    expect(find.text('补记'), findsNothing);
    now = DateTime(2027, 1, 1);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(api.reads.last, 'pet 2027-01-01 /history 2026-12-31');
    await _press(tester, '补记');
    await _press(tester, '确定');
    expect(api.writes, ['pet 2027-01-01 /goals/1/backfill 2026-12-31']);
    await _press(tester, '后一天');
    expect(api.reads.last, 'pet 2027-01-01 /history 2027-01-01');
  });

  testWidgets('照顾领域跨月到周一保留上周，可切换本周，周内跨日更新日期列表', (tester) async {
    final api = _History();
    var now = DateTime(2027, 1, 31, 23, 59, 58);
    final day = CompanionDay({..._day.home, 'day': '2027-01-31'});
    await tester.pumpWidget(_history(api, () => now, day: day, areas: true));
    await tester.pumpAndSettle();
    await _press(tester, '周三 27日');
    now = DateTime(2027, 2, 1);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('2027年1月25日起'), findsOneWidget);
    expect(find.text('2027年1月27日'), findsOneWidget);
    expect(api.reads.last, 'pet 2027-02-01 /history 2027-01-31');
    await _press(tester, '下一周');
    expect(api.reads.last, 'pet 2027-02-01 /history 2027-02-01');
    expect(find.byType(ChoiceChip), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    now = DateTime(2027, 2, 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byType(ChoiceChip), findsNWidgets(2));
    expect(api.reads.last, 'pet 2027-02-02 /history 2027-02-02');
    await _press(tester, '今天');
    expect(find.text('2027年2月2日'), findsOneWidget);
    expect(find.text('补记'), findsNothing);
  });

  testWidgets('读取失败后跨日重试，确认补记前日期退回所选日则不写入', (tester) async {
    final api = _History()..fail = true;
    var now = _noon();
    await tester.pumpWidget(_history(api, () => now));
    await tester.pumpAndSettle();
    api.fail = false;
    now = DateTime(2026, 12, 24);
    await _press(tester, '重试');
    expect(api.reads.last, 'pet 2026-12-24 /history 2026-12-23');
    await _press(tester, '补记');
    now = _noon();
    await _press(tester, '确定');
    expect(api.writes, isEmpty);
    expect(api.reads.last, 'pet 2026-12-23 /history 2026-12-23');
    expect(find.text('补记'), findsNothing);
  });

  testWidgets('补记确认框跨日，刷新失败时旧确认失效，重试后可重新确认', (tester) async {
    final api = _History();
    var now = _noon();
    await tester.pumpWidget(_history(api, () => now));
    await tester.pumpAndSettle();
    await _press(tester, '前一天');
    await _press(tester, '补记');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    now = DateTime(2026, 12, 24);
    api.fail = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    await _press(tester, '确定');
    expect(api.writes, isEmpty);
    expect(find.text('重试'), findsOneWidget);
    api.fail = false;
    await _press(tester, '重试');
    await _press(tester, '补记');
    await _press(tester, '确定');
    expect(api.writes, ['pet 2026-12-24 /goals/1/backfill 2026-12-22']);
  });

  for (final conflict in [false, true]) {
    testWidgets('首页同步：补记跨午夜${conflict ? '冲突' : '成功'}后各核对一次，不重复提交', (
      tester,
    ) async {
      final session = _Session()..now = DateTime(2026, 12, 23, 23, 59, 50);
      await session.open(tester);
      final api = session.api
        ..writing = Completer<void>()
        ..checkAfterDelay = conflict;
      await _press(tester, '前一天');
      await _press(tester, '补记');
      await tester.tap(find.text('确定'));
      await tester.pump();
      session.now = DateTime(2026, 12, 24);
      api.serverDay = '2026-12-24';
      await tester.pump(const Duration(seconds: 10));
      expect(api.reads, hasLength(2));
      expect(session.refreshes, 0);
      api.writing!.complete();
      await tester.pumpAndSettle();
      expect(session.refreshes, 1);
      expect(api.reads, hasLength(3));
      expect(api.reads.last, 'pet 2026-12-24 /history 2026-12-22');
      expect(api.writes, ['pet 2026-12-23 /goals/1/backfill 2026-12-22']);
      expect(
        find.textContaining('已补记'),
        conflict ? findsNothing : findsOneWidget,
      );
      expect(find.text('补记'), conflict ? findsOneWidget : findsNothing);
      await _press(tester, '今天');
      expect(api.reads.last, 'pet 2026-12-24 /history 2026-12-24');
    });
  }

  for (final accountChanged in [true, false]) {
    testWidgets('切换${accountChanged ? '账号' : '伙伴'}后，回前台不再读写原记录', (
      tester,
    ) async {
      final api = _History();
      final account = _Account();
      final home = StateProvider((_) => _day.home);
      var now = _noon();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith((_) => account),
            personalHomeProvider(1).overrideWith((ref) => ref.watch(home)),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              ref.watch(personalHomeProvider(1));
              return _history(api, () => now);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _press(tester, '前一天');
      await _press(tester, '补记');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      if (accountChanged) {
        account.change(2);
      } else {
        final container = ProviderScope.containerOf(
          tester.element(find.byType(GoalHistory)),
          listen: false,
        );
        container.read(home.notifier).state = {
          ..._day.home,
          'companion_id': 'other',
        };
      }
      now = DateTime(2026, 12, 24);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await _press(tester, '确定');
      expect(find.text('喝水'), findsNothing);
      expect(api.reads, hasLength(2));
      expect(api.writes, isEmpty);
    });
  }

  for (final areas in [false, true]) {
    testWidgets(areas ? '领域汇总只读取本周已过去的日期' : '补记只写过去当天，不触发今天的奖励与旅行', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _History();
      var refreshed = 0;
      int? story;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [personalServiceProvider.overrideWithValue(api)],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.8)),
              child: child!,
            ),
            home: GoalHistory(
              day: _day,
              now: _noon,
              areasOnly: areas,
              onRefresh: () async => refreshed++,
              onStory: (trip, changed, stillHere) async => story = trip['id'],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> press(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      if (areas) {
        expect(api.reads, hasLength(3));
        expect(api.reads.first, 'pet 2026-12-23 /history 2026-12-21');
        expect(find.textContaining('阅读'), findsWidgets);
      } else {
        expect(api.reads, ['pet 2026-12-23 /history 2026-12-23']);
        expect(find.text('补记'), findsNothing);
        expect(find.text('呼吸练习'), findsOneWidget);
        await press('落叶');
        expect(story, 1);
        expect(api.reads, hasLength(1));
        expect(refreshed, 0);
        await press('前一天');
        await press('补记');
        expect(api.writes, isEmpty);
        await press('确定');
        expect(api.writes, ['pet 2026-12-23 /goals/1/backfill 2026-12-22']);
        expect(refreshed, 1);
        expect(find.textContaining('已补记'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('打开历史故事期间能切换日期，重复点击和切回原日期都不会弹出旧故事', (tester) async {
    final api = _History();
    final pending = Completer<void>();
    final shown = <String>[];
    var opened = 0;
    var refreshed = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: MaterialApp(
          home: GoalHistory(
            day: _day,
            now: _noon,
            onRefresh: () async => refreshed++,
            onStory: (trip, changed, stillHere) async {
              opened++;
              if (opened == 1) await pending.future;
              if (stillHere()) shown.add(trip['day']);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> press(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await press('落叶');
    await press('落叶');
    expect(opened, 1);
    await press('前一天');
    await press('落叶');
    expect(shown, ['2026-12-22']);
    await press('后一天');
    pending.complete();
    await tester.pumpAndSettle();
    expect(shown, ['2026-12-22']);
    expect(api.reads, hasLength(3));
    expect(refreshed, 0);
  });

  for (final mode in ['已回应', '回执丢失', '冲突']) {
    testWidgets('历史故事$mode时首页与当天历史各刷新一次', (tester) async {
      final api = _History();
      var refreshed = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [personalServiceProvider.overrideWithValue(api)],
          child: MaterialApp(
            home: GoalHistory(
              day: _day,
              now: _noon,
              onRefresh: () async => refreshed++,
              onStory: (trip, changed, stillHere) async {
                if (mode == '冲突') {
                  final options = RequestOptions(path: '/read');
                  throw DioException(
                    requestOptions: options,
                    response: Response(
                      requestOptions: options,
                      statusCode: 409,
                    ),
                  );
                }
                changed();
                changed();
                if (mode == '回执丢失') throw TimeoutException('回应超时');
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('落叶'));
      await tester.tap(find.text('落叶'));
      await tester.pumpAndSettle();
      expect(refreshed, 1);
      expect(api.reads, hasLength(2));
    });
  }
}
