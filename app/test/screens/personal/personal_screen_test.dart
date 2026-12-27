import 'dart:io';
import 'dart:async';
import 'package:dio/dio.dart';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:pickstarpet/screens/personal/personal_screen.dart';
import 'package:pickstarpet/screens/personal/companion_scene.dart';
import 'package:pickstarpet/screens/personal/companion_profile.dart';
import 'package:pickstarpet/screens/personal/companion_backdrop.dart';
import 'package:pickstarpet/screens/personal/personal_dialogs.dart';
import 'package:pickstarpet/services/personal_service.dart';

class _Account extends Fake implements AuthService {
  int id = 1;
  @override
  Future<SmsCodeSendResult> sendSmsCode({required String phone}) async =>
      const SmsCodeSendResult(cooldownSeconds: 60);
  @override
  Future<String?> getSavedToken() async => null;
  @override
  Future<String> login({required String phone, required String code}) async =>
      'session';
  @override
  Future<User> getMe() async => User(
    id: id,
    publicId: 'ABC234',
    phone: '13800000001',
    nickname: '我',
    role: 'admin',
  );
}

class _PersonalApi extends Fake implements PersonalService {
  bool adopted = false, done = false, answered = false;
  int homeLoads = 0;
  Future<Json>? pendingHome;
  Json? displayedKeepsake;
  bool conflict = false;
  final calls = <String>[];
  final verification = Completer<String>();
  @override
  Future<String> verify(String method, Json data) {
    calls.add('/verify');
    return verification.future;
  }

  @override
  Future<JournalSnapshot> moods(String proof, {String? journalKey}) async => (
    entries: [
      {'id': 1, 'day': '2026-11-24', 'mood': '开心', 'note': '给自己的话'},
    ],
    key: 'space-key',
  );
  bool overnight = false, older = false, historicalRead = false;
  @override
  Future<Json> archive(int before) async => {
    'journeys': [
      {...trip, 'id': 6, 'title': '旧日的种子', 'read': historicalRead},
    ],
    'next_before': null,
  };
  String goalName = '喝几口水';
  Json? adoptionRequest;
  bool hasGoal = true;
  String goalDays = '135';
  @override
  Future<void> editGoal(int id, Json data) async {
    goalName = data['title'];
    goalDays = data['weekdays'];
    calls.add('edit/$id');
  }

  @override
  Future<Json> home() async {
    homeLoads++;
    if (pendingHome case final pending?) return pending;
    return {
      'adopted': adopted,
      if (!adopted) 'starter_goals': ['喝几口水', '让肩膀放松下来'],
      'name': '星芽',
      'experience': done ? 1 : 0,
      'day': '2026-11-24',
      'gentle': false,
      'energy': done ? 1 : 0,
      'needed': 1,
      'stars': answered ? 6 : 0,
      if (displayedKeepsake != null) 'keepsake_memory': displayedKeepsake,
      'goals': [
        if (hasGoal)
          {
            'id': 1,
            'title': goalName,
            'weekdays': goalDays,
            'visible': true,
            'done': done,
            'paused': false,
          },
      ],
      'templates': ['站起来伸个懒腰'],
      'shop': [
        {
          'id': 'find_0',
          'slot': 'keepsake',
          'title': '透明的叶子',
          'price': 0,
          'premium': false,
        },
      ],
      'equipped': [if (displayedKeepsake != null) 'find_0'],
      'owned': answered ? ['find_0'] : [],
      'premium': false,
      'places': ['雨后庭院', '潮汐书屋'],
      'journeys': overnight
          ? [
              {
                ...trip,
                'day': '2026-11-23',
                'ready': false,
                'returns_at': '2026-11-24T02:00:00Z',
              },
            ]
          : calls.contains('/journeys') || older
          ? [trip]
          : [],
      'next_before': older ? 7 : null,
    };
  }

  Json get trip => {
    'id': 7,
    'day': '2026-11-24',
    'place': '雨后庭院',
    'ready': true,
    'answer': answered ? 0 : null,
    'title': '透明的叶子',
    'text': '星芽从庭院捎来了一片叶子。',
    'answers': ['夹进书里', '对着窗看'],
    'companion_reply': answered ? '我把它夹在那一页了。' : null,
    'stars': 6,
    'keepsake': 'find_0',
  };
  @override
  Future<Json> postForDay(String path, String day, [Json? data]) {
    expect(day, '2026-11-24');
    return post(path, data);
  }

  @override
  Future<Json> post(String path, [Json? data, String? proof]) async {
    calls.add(path);
    switch (path) {
      case '/adopt':
        adopted = true;
        adoptionRequest = data;
        final starter = data?['first_goal'] as Json?;
        hasGoal = starter != null;
        if (starter != null) {
          goalName = starter['title'];
          goalDays = starter['weekdays'] ?? '';
        }
      case '/goals/1/complete':
        done = true;
        if (conflict) {
          final request = RequestOptions(path: path);
          throw DioException(
            requestOptions: request,
            response: Response(
              requestOptions: request,
              statusCode: 409,
              data: {'detail': '目标已由另一台设备完成'},
            ),
          );
        }
      case '/journeys':
        return trip;
      case '/journeys/6/read':
        historicalRead = true;
      case '/journeys/7/respond':
        answered = true;
        return trip;
    }
    return {'ok': true};
  }
}

class _AdoptionReceiptApi extends _PersonalApi {
  final submitted = <Json>[];

  @override
  Future<Json> post(String path, [Json? data, String? proof]) async {
    if (path == '/adopt') {
      submitted.add(data!);
      if (submitted.length == 1) {
        throw DioException.receiveTimeout(
          timeout: const Duration(seconds: 5),
          requestOptions: RequestOptions(path: path),
        );
      }
    }
    return super.post(path, data, proof);
  }
}

class _GoalDraftApi extends _PersonalApi {
  final requests = <Json>[];
  final spaces = <String>[];
  @override
  Future<Json> postInSpace(
    String companionId,
    String path, {
    Json? data,
    String? day,
  }) {
    spaces.add(companionId);
    return post(path, data);
  }

  @override
  Future<Json> home() async => {
    ...await super.home(),
    'companion_id': 'a' * 32,
    'goals': [
      for (final title in ['喝几口水', '站起来伸个懒腰'])
        {
          'id': 5,
          'title': title,
          'visible': false,
          'done': false,
          'paused': true,
        },
    ],
    'templates': ['喝几口水', '站起来伸个懒腰', '看看天空'],
  };
  @override
  Future<Json> post(String path, [Json? data, String? proof]) async {
    if (path != '/goals') return super.post(path, data, proof);
    requests.add({...data!});
    if (requests.length == 1) {
      throw DioException.connectionTimeout(
        timeout: const Duration(seconds: 5),
        requestOptions: RequestOptions(path: path),
      );
    }
    return {'id': 7};
  }
}

class _GoalReceiptApi extends _PersonalApi {
  _GoalReceiptApi({required this.credited});
  final bool credited;
  @override
  Future<Json> home() async => {
    ...await super.home(),
    'experience': done ? 8 : 6,
  };

  @override
  Future<Json> post(String path, [Json? data, String? proof]) async {
    if (path == '/goals/1/complete') {
      done = true;
      return {'ok': true, 'credited': credited, 'experience': 8};
    }
    return super.post(path, data, proof);
  }
}

class _DeletedOffline extends _PersonalApi {
  Completer<void>? delay;
  bool removed = false;
  bool offline = true;

  @override
  Future<Json> home() async {
    if (removed && offline) {
      throw DioException(
        requestOptions: RequestOptions(path: '/api/personal'),
        type: DioExceptionType.connectionTimeout,
      );
    }
    return {
      ...await super.home(),
      if (!removed) 'companion_id': 'deleted-space',
      if (!removed) 'coat': 'rose',
    };
  }

  @override
  Future<void> eraseCompanion(String companionId, String proof) async {
    expect(companionId, 'deleted-space');
    expect(proof, 'delete-proof');
    await delay?.future;
    removed = true;
    adopted = false;
  }
}

class _CountingApi extends _PersonalApi {
  int? revision;
  final receipts = <String>[];
  int count = 0;

  @override
  Future<Json> home() async => {
    ...await super.home(),
    'companion_id': 'my-pig',
    'coat': 'rose',
    'goals': [
      {
        'id': 1,
        'title': '浇花',
        if (revision != null) 'revision': revision,
        'weekdays': '1234567',
        'visible': true,
        'done': false,
        'count': count,
        'target': 3,
      },
    ],
    'egg': {'count': 1, 'target': 7},
  };

  @override
  Future<Json> readInSpace(
    String companionId,
    String path, {
    required String day,
    Json? query,
  }) async {
    expect(path, '/rewards');
    return {'daily': [], 'weekly': [], 'months': [], 'enabled': true};
  }

  @override
  Future<Json> postInSpace(
    String companionId,
    String path, {
    String? day,
    Json? data,
  }) async {
    expect(path, '/goals/1/complete');
    receipts.add(data!['submission_id'] as String);
    if (revision != null) {
      expect(data['expected_revision'], revision);
      // Another device undid the original tap before we could read home.
      revision = revision! + 2;
      return {'credited': false};
    }
    // The first projection still shows count 0 after a successful response.
    if (receipts.length >= 2) count = receipts.toSet().length;
    return {'credited': false};
  }
}

class _ProfileApi extends _PersonalApi {
  String name = '团栗';
  int attempts = 0;
  @override
  Future<Json> home() async => {
    ...await super.home(),
    'name': name,
    'adopted_on': '2026-11-02',
    'companion_id': 'current-pet',
  };
  @override
  Future<void> renameCompanion(
    String companionId,
    String previous,
    String next,
  ) async {
    expect(companionId, 'current-pet');
    expect(previous, '团栗');
    if (attempts++ == 0) {
      throw DioException(
        requestOptions: RequestOptions(path: '/companion/name'),
        type: DioExceptionType.connectionError,
      );
    }
    name = next;
  }
}

class _ExpiringShop extends _PersonalApi {
  bool premium = true;
  @override
  Future<Json> home() async => {
    ...await super.home(),
    'premium': premium,
    'stars': 12,
    'shop': [
      {
        'id': 'sea_head',
        'slot': 'head',
        'title': '水手帽',
        'price': 12,
        'premium': true,
      },
    ],
  };
  @override
  Future<Json> post(String path, [Json? data, String? proof]) async {
    if (path == '/redeem/sea_head') {
      premium = false;
      final request = RequestOptions(path: path);
      throw DioException(
        requestOptions: request,
        response: Response(
          requestOptions: request,
          statusCode: 403,
          data: {'detail': '这件装扮需要主题会员'},
        ),
      );
    }
    return super.post(path, data, proof);
  }
}

class _AnsweredOnAnotherDevice extends _PersonalApi {
  @override
  Future<Json> post(String path, [Json? data, String? proof]) async {
    if (path == '/journeys/7/read') return trip;
    if (path == '/journeys/7/respond') {
      answered = true;
      final request = RequestOptions(path: path);
      throw DioException(
        requestOptions: request,
        response: Response(requestOptions: request, statusCode: 409),
      );
    }
    return super.post(path, data, proof);
  }
}

class _FittingRoomShop extends _PersonalApi {
  bool placed = false;

  @override
  Future<Json> home() async => {
    ...await super.home(),
    'companion_id': 'first-companion',
    'stars': placed ? 0 : 6,
    'shop': [
      {
        'id': 'cup',
        'slot': 'desk',
        'title': '陶土茶杯',
        'price': 6,
        'premium': false,
      },
    ],
    'owned': [if (placed) 'cup'],
    'equipped': [if (placed) 'cup'],
  };

  @override
  Future<Json> postInSpace(
    String companionId,
    String path, {
    Json? data,
    String? day,
  }) async {
    calls.add('$companionId$path');
    if (path == '/redeem/cup?wear=true') placed = true;
    return {'ok': true, 'equipped': placed};
  }
}

Future<void> nextFrame(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final navigating in [false, true]) {
    testWidgets('删除个人空间成功后遇上网络超时，不再显示旧伙伴或练习目标（切换路由 $navigating）', (
      tester,
    ) async {
      const channel = MethodChannel('pickstarpet/reminders');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (method) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final api = _DeletedOffline()..adopted = true;
      if (navigating) api.delay = Completer<void>();
      api.verification.complete('delete-proof');
      final container = ProviderContainer(
        overrides: [
          personalServiceProvider.overrideWithValue(api),
          authServiceProvider.overrideWithValue(_Account()),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(authProvider.notifier)
          .login('13800000001', '123456');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: PersonalScreen()),
        ),
      );
      await nextFrame(tester);
      expect(find.bySemanticsLabel('摸摸星芽'), findsOneWidget);
      Future<void> select(String label) async {
        final button = find.text(label).last;
        await tester.ensureVisible(button);
        await nextFrame(tester);
        await tester.tap(button);
        await nextFrame(tester);
      }

      await select('我的');
      await select('数据管理');
      await select('删除个人空间');
      await select('确定');
      await select('确定');
      await tester.enterText(find.byType(TextFormField), '123456');
      await select('确定');
      if (navigating) {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: PersonalScreen(key: ValueKey('from-widget')),
            ),
          ),
        );
        await nextFrame(tester);
        api.delay!.complete();
        await nextFrame(tester);
      }
      expect(api.removed, isTrue);
      expect(find.text('重新加载'), findsOneWidget);
      expect(find.bySemanticsLabel('摸摸星芽'), findsNothing);
      expect(find.text('先做个放松练习'), findsNothing);
      expect(find.text('喝几口水'), findsNothing);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: PersonalScreen(key: ValueKey('back-from-family')),
          ),
        ),
      );
      await nextFrame(tester);
      expect(find.bySemanticsLabel('摸摸星芽'), findsNothing);
      expect(find.text('先做个放松练习'), findsNothing);
      api.offline = false;
      await select('重新加载');
      expect(find.text('领养伙伴'), findsOneWidget);
    });
  }

  testWidgets('另一台设备刚刚撤销时，同一计数可以重新打卡', (tester) async {
    final api = _CountingApi()
      ..adopted = true
      ..revision = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    for (var i = 0; i < 2; i++) {
      final button = find.byKey(const ValueKey('check-1'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await nextFrame(tester);
    }
    expect(api.receipts.toSet(), hasLength(2));
    expect(api.revision, 4);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('相同旧快照的重复点击复用收据，计数改变后才提交下一次', (tester) async {
    final api = _CountingApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    expect(find.text('今天轻松一点'), findsNothing);
    for (var i = 0; i < 3; i++) {
      final check = find.byKey(const ValueKey('check-1'));
      await tester.ensureVisible(check);
      await tester.tap(check);
      await nextFrame(tester);
    }
    expect(api.receipts, hasLength(3));
    expect(api.receipts[1], api.receipts[0]);
    expect(api.receipts[2], isNot(api.receipts[1]));
    expect(api.count, 2);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('奖励中的伙伴蛋直达背包孵化页，再从底栏进入时打开衣橱', (tester) async {
    final api = _CountingApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    await tester.tap(find.byKey(const ValueKey('tab-rewards')));
    await nextFrame(tester);
    await tester.ensureVisible(find.text('照顾一枚蛋'));
    await tester.tap(find.text('照顾一枚蛋'));
    await nextFrame(tester);
    expect(find.text('小伙伴的蛋'), findsOneWidget);
    expect(find.text('浇花'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tab-today')));
    await nextFrame(tester);
    await tester.tap(find.byKey(const ValueKey('tab-bag')));
    await nextFrame(tester);
    expect(find.text('小伙伴的蛋'), findsNothing);
    expect(find.text('逛逛商店'), findsOneWidget);
  });

  testWidgets('原有伙伴打开今天，六项导航里只有我的可以进家庭', (tester) async {
    final api = _PersonalApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    for (final label in ['今天', '奖励', '商店', '好友', '背包', '我的']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('家庭'), findsNothing);
    expect(find.text('今天的小事'), findsOneWidget);
    expect(
      tester.widget<CompanionScene>(find.byType(CompanionScene)).edgeToEdge,
      isTrue,
    );
    await tester.tap(find.text('我的'));
    await nextFrame(tester);
    expect(find.text('家庭'), findsOneWidget);
    expect(find.text('旅行手记'), findsOneWidget);
    expect(find.text('私密心情'), findsOneWidget);
    expect(api.calls, isNot(contains('/family')));
  });

  testWidgets('旧家庭链接在未领养时只高亮家庭按钮，不能自己创建家庭', (tester) async {
    final api = _PersonalApi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen(familyPanel: 'tasks')),
      ),
    );
    await nextFrame(tester);
    expect(find.text('家庭'), findsOneWidget);
    expect(find.text('领养伙伴'), findsNothing);
    expect(api.calls, isNot(contains('/family')));
    await tester.tap(find.text('今天').last);
    await nextFrame(tester);
    expect(find.text('家庭'), findsNothing);
    expect(find.text('领养伙伴'), findsOneWidget);
  });

  testWidgets('下拉刷新、定时同步和切回前台共用进行中的首页请求', (tester) async {
    final api = _PersonalApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    final next = await api.home();
    final loads = api.homeLoads;
    final pending = Completer<Json>();
    api.pendingHome = pending.future;
    final refresh = tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh;
    final first = refresh();
    await tester.pump(const Duration(minutes: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await nextFrame(tester);
    final second = refresh();
    await tester.pump();
    pending.complete({...next, 'name': '团团'});
    await Future.wait([first, second]);
    await nextFrame(tester);
    expect(api.homeLoads - loads, 1);
    expect(find.bySemanticsLabel('摸摸团团'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('打卡后强制读取写入结果，较早的首页请求不能覆盖新进度', (tester) async {
    tester.view.physicalSize = const Size(414, 896);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _PersonalApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    final outdated = await api.home();
    final pending = Completer<Json>();
    api.pendingHome = pending.future;
    await tester.pump(const Duration(minutes: 1));
    await nextFrame(tester);
    final loads = api.homeLoads;
    api.pendingHome = null;
    final goal = find.byKey(const ValueKey('check-1'));
    await tester.ensureVisible(goal);
    await tester.tap(goal);
    await nextFrame(tester);
    expect(api.homeLoads - loads, 1);
    expect(find.text('一起出发'), findsOneWidget);
    pending.complete(outdated);
    await nextFrame(tester);
    expect(find.text('一起出发'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('试穿时首页同步失败，不可再用旧余额兑换', (tester) async {
    final api = _ExpiringShop()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    for (final label in ['商店', '水手帽']) {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await nextFrame(tester);
    }
    expect(find.text('用 12 颗星星兑换'), findsOneWidget);
    final pending = Completer<Json>();
    api.pendingHome = pending.future;
    await tester.pump(const Duration(minutes: 1));
    await nextFrame(tester);
    pending.completeError(
      DioException(
        requestOptions: RequestOptions(path: '/api/personal'),
        type: DioExceptionType.connectionError,
      ),
    );
    await nextFrame(tester);
    expect(find.text('用 12 颗星星兑换'), findsNothing);
    expect(find.text('返回衣橱'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('房间里的纪念品唤起领取时的那句话', (tester) async {
    final api = _PersonalApi()
      ..adopted = true
      ..answered = true
      ..older = true
      ..displayedKeepsake = {
        ..._PersonalApi().trip,
        'title': '风的铃声',
        'answers': ['记住节拍', '跟着哼唱'],
        'answer': 1,
      };
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    expect(find.textContaining('跟着哼唱'), findsNothing);
    await tester.tap(find.bySemanticsLabel('透明的叶子'));
    await nextFrame(tester);
    expect(find.text('风的铃声'), findsOneWidget);
    expect(find.text('你说：跟着哼唱'), findsOneWidget);
    expect(api.calls, contains('/journeys/7/read'));
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('从成长入口查看相遇日期，改名失败保留草稿，成功后首页更新', (tester) async {
    final api = _ProfileApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    await tester.tap(find.text('我的'));
    await nextFrame(tester);
    await tester.tap(find.text('团栗'));
    await nextFrame(tester);
    expect(find.text('我们相遇在 2026年11月2日'), findsOneWidget);
    await tester.tap(find.text('修改名字'));
    await nextFrame(tester);
    await tester.enterText(find.byType(TextFormField), '晚栗');
    await tester.pump();
    await tester.tap(find.text('保存名字'));
    await nextFrame(tester);
    expect(api.attempts, 1);
    expect(find.text('晚栗'), findsOneWidget);
    expect(find.text('连接未成功，请检查网络后重试。'), findsOneWidget);
    await tester.tap(find.text('保存名字'));
    await nextFrame(tester);
    expect(find.text('晚栗'), findsOneWidget);
    await tester.tap(find.text('今天'));
    await nextFrame(tester);
    expect(find.bySemanticsLabel('摸摸晚栗'), findsOneWidget);
    expect(find.byType(CompanionProfile), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  for (final credited in [true, false]) {
    testWidgets('成长回应以服务端是否实际增加经验为准 ($credited)', (tester) async {
      tester.view.physicalSize = const Size(414, 896);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _GoalReceiptApi(credited: credited)..adopted = true;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [personalServiceProvider.overrideWithValue(api)],
          child: const MaterialApp(home: PersonalScreen()),
        ),
      );
      await nextFrame(tester);
      final goal = find.byKey(const ValueKey('check-1'));
      await tester.tap(goal);
      await nextFrame(tester);
      final scene = tester.widget<CompanionScene>(find.byType(CompanionScene));
      expect(scene.message, credited ? '我又长大一点啦！' : '这件小事记下啦！');
      expect(scene.celebrating, isTrue);
      expect(
        find.byWidgetPredicate(
          (w) => w is Text && w.semanticsLabel == scene.message,
        ),
        findsOneWidget,
      );
    });
  }
  testWidgets('短暂掉线时仍能摸摸本次打开的伙伴，重连后恢复今日目标', (tester) async {
    final api = _PersonalApi()..adopted = true;
    final container = ProviderContainer(
      overrides: [personalServiceProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    final interrupted = Completer<Json>();
    api.pendingHome = interrupted.future;
    final refresh = expectLater(
      tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh(),
      completes,
    );
    await tester.pump();
    interrupted.completeError(
      DioException(
        requestOptions: RequestOptions(path: '/api/personal'),
        type: DioExceptionType.connectionError,
      ),
    );
    await refresh;
    await nextFrame(tester);
    expect(find.byType(CompanionScene), findsOneWidget);
    expect(find.text('喝几口水'), findsNothing);
    final scene = find.bySemanticsLabel('摸摸星芽');
    await tester.drag(scene, const Offset(56, 0));
    await tester.pump();
    expect(find.text('眯起眼睛，轻轻蹭了蹭你的手。'), findsOneWidget);
    expect(api.calls.where((p) => p.contains('complete')), isEmpty);
    api.pendingHome = null;
    await tester.tap(find.text('重新加载'));
    await nextFrame(tester);
    await tester.ensureVisible(find.text('喝几口水'));
    expect(find.text('喝几口水'), findsOneWidget);
    final request = RequestOptions(path: '/api/personal');
    final denied = Completer<Json>();
    api.pendingHome = denied.future;
    container.invalidate(personalHomeProvider(null));
    await tester.pump();
    denied.completeError(
      DioException.badResponse(
        statusCode: 403,
        requestOptions: request,
        response: Response(requestOptions: request, statusCode: 403),
      ),
    );
    await nextFrame(tester);
    expect(find.byType(CompanionScene), findsNothing);
    expect(find.bySemanticsLabel('摸摸星芽'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('今日建议尊重已推迟或暂停的小事，断网后可重试同一份目标草稿', (tester) async {
    final api = _GoalDraftApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    expect(find.text('喝几口水'), findsNothing);
    expect(find.text('站起来伸个懒腰'), findsNothing);
    expect(find.text('看看天空'), findsOneWidget);
    final add = find.byKey(const Key('add-goal'));
    await tester.ensureVisible(add);
    await tester.tap(add);
    await nextFrame(tester);
    await tester.enterText(find.byType(TextFormField), '换好睡衣');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '加入目标'));
    await nextFrame(tester);
    expect(find.text('换好睡衣'), findsOneWidget);
    await tester.tap(find.text('重试保存'));
    await nextFrame(tester);
    expect(api.requests, hasLength(2));
    expect(api.requests.last, api.requests.first);
    expect(api.spaces, ['a' * 32, 'a' * 32]);
    expect(api.requests.first['submission_id'], matches(r'^[0-9a-f]{32}$'));
    expect(find.byType(AlertDialog), findsNothing);
  });

  test('按天操作以展示日期和当前账号标记请求', () async {
    final seen = <RequestOptions>[];
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          seen.add(request);
          handler.resolve(
            Response(
              requestOptions: request,
              data: <String, dynamic>{},
              statusCode: 200,
            ),
          );
        },
      ),
    );
    var account = 19;
    final api = PersonalService(dio, owner: () => account);
    await api.postForDay('/journeys', '2026-11-24', {'place': 1});
    account = 27;
    await api.post('/goals', {'title': '喝水'});
    expect(seen.first.headers['X-Personal-Day'], '2026-11-24');
    expect(seen.first.extra['expectedUserId'], 19);
    expect(seen.first.data, {'place': 1});
    expect(seen.last.headers.containsKey('X-Personal-Day'), isFalse);
    expect(seen.last.extra['expectedUserId'], 27);
  });

  testWidgets('换号时关掉旧目标草稿，等待新首页期间隐藏旧账号进度', (tester) async {
    final accounts = _Account();
    final api = _PersonalApi()..adopted = true;
    final container = ProviderContainer(
      overrides: [
        personalServiceProvider.overrideWithValue(api),
        authServiceProvider.overrideWithValue(accounts),
      ],
    );
    addTearDown(container.dispose);
    final auth = container.read(authProvider.notifier);
    await auth.login('13800000001', '123456');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    final add = find.byKey(const Key('add-goal'));
    await tester.ensureVisible(add);
    await tester.tap(add);
    await nextFrame(tester);
    await tester.enterText(find.byType(TextFormField), '只属于第一个账号的目标');
    final next = Completer<Json>();
    api.pendingHome = next.future;
    accounts.id = 2;
    await auth.login('13800000002', '123456');
    await nextFrame(tester);
    expect(find.text('只属于第一个账号的目标'), findsNothing);
    expect(find.bySemanticsLabel('摸摸星芽'), findsNothing);
    expect(find.text('喝几口水'), findsNothing);
    next.complete({'adopted': false});
    await nextFrame(tester);
    expect(find.text('领养伙伴'), findsOneWidget);
    expect(api.calls, isNot(contains('/goals')));
  });

  testWidgets('小屏大字下目的地可取消，切换账号会关闭旧选择', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final accounts = _Account();
    final api = _PersonalApi()
      ..adopted = true
      ..done = true;
    final container = ProviderContainer(
      overrides: [
        personalServiceProvider.overrideWithValue(api),
        authServiceProvider.overrideWithValue(accounts),
      ],
    );
    addTearDown(container.dispose);
    final auth = container.read(authProvider.notifier);
    await auth.login('13800000001', '123456');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.7)),
            child: child!,
          ),
          home: const PersonalScreen(),
        ),
      ),
    );
    await nextFrame(tester);
    Future<void> press(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await nextFrame(tester);
    }

    await press('一起出发');
    expect(find.text('雨后庭院'), findsOneWidget);
    expect(find.text('潮汐书屋'), findsOneWidget);
    expect(find.text('主题会员'), findsOneWidget);
    await press('取消');
    expect(find.text('今天去哪里？'), findsNothing);
    await press('一起出发');
    accounts.id = 2;
    await auth.login('13800000002', '123456');
    await nextFrame(tester);
    expect(find.text('今天去哪里？'), findsNothing);
    expect(api.calls, isNot(contains('/journeys')));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '提醒设置保留时间选择与取消，也能直接关闭已有每日提醒',
    (tester) async {
      const channel = MethodChannel('pickstarpet/reminders');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async => true);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.setMockInitialValues({'daily_1': 420});
      final container = ProviderContainer(
        overrides: [
          personalServiceProvider.overrideWithValue(
            _PersonalApi()..adopted = true,
          ),
          authServiceProvider.overrideWithValue(_Account()),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(authProvider.notifier)
          .login('13800000001', '123456');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: PersonalScreen()),
        ),
      );
      await nextFrame(tester);
      Future<void> press(String label) async {
        final target = find.text(label).last;
        await tester.ensureVisible(target);
        await tester.tap(target);
        await nextFrame(tester);
      }

      await press('我的');
      await press('提醒设置');
      expect(find.text('开启归来提醒'), findsOneWidget);
      await press('更改提醒时间');
      expect(find.byType(TimePickerDialog), findsOneWidget);
      await press('取消');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('daily_1'), 420);
      await press('提醒设置');
      await press('关闭每日提醒');
      expect(prefs.getInt('daily_1'), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('打卡时服务端报告状态冲突会刷新今天的目标', (tester) async {
    tester.view.physicalSize = const Size(414, 896);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _PersonalApi()
      ..adopted = true
      ..conflict = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    final target = find.byKey(const ValueKey('check-1'));
    await tester.ensureVisible(target);
    await tester.tap(target);
    await nextFrame(tester);
    expect(find.text('目标已由另一台设备完成'), findsOneWidget);
    expect(find.text('一起出发'), findsOneWidget);
    expect(api.calls.where((p) => p == '/goals/1/complete'), hasLength(1));
  });

  testWidgets('兑换时会员刚到期会更新商店，预览打开时也能同步另一台设备续费', (tester) async {
    final api = _ExpiringShop()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    Future<void> tapLabel(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await nextFrame(tester);
    }

    await tapLabel('商店');
    await tapLabel('水手帽');
    await tapLabel('用 12 颗星星兑换');
    expect(find.text('这件装扮需要主题会员'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await nextFrame(tester);
    await tapLabel('水手帽');
    expect(find.text('查看会员'), findsOneWidget);
    api.premium = true;
    await tester.pump(const Duration(minutes: 1));
    await nextFrame(tester);
    expect(find.text('用 12 颗星星兑换'), findsOneWidget);
  });

  testWidgets('在小铺一次兑换并摆放，回首页就能看到同一件家具', (tester) async {
    final api = _FittingRoomShop()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    Future<void> tap(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await nextFrame(tester);
    }

    await tap('商店');
    await tap('家具');
    await tap('陶土茶杯');
    await tap('用 6 颗星星兑换并摆放');
    expect(api.calls, contains('first-companion/redeem/cup?wear=true'));
    expect(find.text('「陶土茶杯」已摆放'), findsOneWidget);
    await tap('今天');
    expect(
      tester
          .widget<CompanionScene>(find.byType(CompanionScene))
          .furniture['desk'],
      ('cup', '陶土茶杯'),
    );
  });

  testWidgets('打卡成功后等待新首页时旧按钮不能重复提交', (tester) async {
    tester.view.physicalSize = const Size(414, 896);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _PersonalApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    final pending = Completer<Json>();
    api.pendingHome = pending.future;
    final goal = find.byKey(const ValueKey('check-1'));
    await tester.tap(goal);
    await nextFrame(tester);
    await tester.tap(goal, warnIfMissed: false);
    await nextFrame(tester);
    expect(api.calls.where((v) => v == '/goals/1/complete'), hasLength(1));
    api.pendingHome = null;
    pending.complete(await api.home());
    await nextFrame(tester);
    expect(find.text('一起出发'), findsOneWidget);
  });

  testWidgets('减少动态效果时角色静止，放大对白留在场景下方', (tester) async {
    const memory = '我还记得你说过的话。下次我们再一起去看雨后的庭院。';
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            disableAnimations: true,
            textScaler: TextScaler.linear(2),
          ),
          child: const Scaffold(
            body: SingleChildScrollView(
              child: CompanionScene(name: '星芽', message: memory),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final art = find.descendant(
      of: find.byType(CompanionScene),
      matching: find.byType(CompanionBackdrop),
    );
    expect(
      tester.getBottomLeft(art).dy,
      lessThan(tester.getTopLeft(find.text(memory)).dy),
    );
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('领养时可以取消或跳过第一件小事', (tester) async {
    final api = _PersonalApi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    Future<void> press(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await nextFrame(tester);
    }

    await press('领养伙伴');
    await press('取消');
    expect(api.adoptionRequest, isNull);
    await press('领养伙伴');
    await press('喝几口水');
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
    await press('喝几口水');
    await press('确定');
    expect(api.adoptionRequest, {'name': '星芽'});
    expect(find.bySemanticsLabel('完成目标，喝几口水'), findsNothing);
  });

  testWidgets('领养确认超时后可以保留名字和第一件小事原样重试', (tester) async {
    final api = _AdoptionReceiptApi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    Future<void> press(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await nextFrame(tester);
    }

    await press('领养伙伴');
    await tester.enterText(find.byType(TextFormField), '团团');
    await press('喝几口水');
    await press('每天重复');
    await press('确定');
    expect(find.text('团团'), findsOneWidget);
    expect(api.submitted.single, {
      'name': '团团',
      'first_goal': {'title': '喝几口水', 'weekdays': '1234567'},
    });
    await press('重试领养');
    expect(api.submitted.last, api.submitted.first);
    expect(api.submitted, hasLength(2));
    expect(find.bySemanticsLabel('完成目标，喝几口水'), findsOneWidget);
  });

  testWidgets('领养响应超时后返回首页会读取已生效的领养', (tester) async {
    final api = _AdoptionReceiptApi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    await tester.ensureVisible(find.text('领养伙伴'));
    await tester.tap(find.text('领养伙伴'));
    await nextFrame(tester);
    await tester.tap(find.text('确定'));
    await nextFrame(tester);
    api.adopted = true;
    await tester.tap(find.text('返回首页'));
    await nextFrame(tester);
    expect(api.submitted, hasLength(1));
    expect(find.bySemanticsLabel('摸摸星芽'), findsOneWidget);
  });

  testWidgets('领养前今天和我的各有独立入口', (tester) async {
    final api = _PersonalApi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    expect(find.byKey(const ValueKey('tab-today')), findsOneWidget);
    expect(find.byKey(const ValueKey('tab-me')), findsOneWidget);
    for (final key in ['shop', 'friends', 'bag', 'rewards']) {
      expect(find.byKey(ValueKey('tab-$key')), findsNothing);
    }
    expect(find.text('领养伙伴'), findsOneWidget);
    await tester.tap(find.text('我的').last);
    await nextFrame(tester);
    expect(find.text('领养伙伴'), findsNothing);
    final loads = api.homeLoads;
    await tester.tap(find.text('家庭'));
    await nextFrame(tester);
    await tester.tap(find.text('取消'));
    await nextFrame(tester);
    expect(api.calls, isNot(contains('/family')));
    expect(api.homeLoads, loads);
  });

  testWidgets('小屏大字可以读出能量并完成小事', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = _PersonalApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: const PersonalScreen(),
        ),
      ),
    );
    await nextFrame(tester);
    await tester.ensureVisible(find.text('0 / 1'));
    await nextFrame(tester);
    expect(find.bySemanticsLabel('出发能量，已完成 0 件，需要 1 件'), findsOneWidget);
    final goal = find.byKey(const ValueKey('check-1'));
    await tester.ensureVisible(goal);
    await tester.tap(goal);
    await nextFrame(tester);
    expect(api.calls, contains('/goals/1/complete'));
    expect(find.text('一起出发'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('已登录用户看到领养页算一次访问，后台停留不刷新', (tester) async {
    final api = _PersonalApi();
    final container = ProviderContainer(
      overrides: [
        personalServiceProvider.overrideWithValue(api),
        authServiceProvider.overrideWithValue(_Account()),
      ],
    );
    addTearDown(container.dispose);
    final auth = container.read(authProvider.notifier);
    await auth.login('13800000001', '123456');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    expect(find.text('领养伙伴'), findsOneWidget);
    expect(api.calls.where((p) => p == '/visits'), hasLength(1));
    final loads = api.homeLoads;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(minutes: 2));
    expect(api.homeLoads, loads);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await nextFrame(tester);
    expect(api.homeLoads, greaterThan(loads));
    expect(api.calls.where((p) => p == '/visits'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('验证响应迟到时不能在用户回到前台后自动打开心情手记', (tester) async {
    final api = _PersonalApi()..adopted = true;
    final container = ProviderContainer(
      overrides: [
        personalServiceProvider.overrideWithValue(api),
        authServiceProvider.overrideWithValue(_Account()),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authProvider.notifier).login('13800000001', '123456');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    await tester.tap(find.text('我的'));
    await nextFrame(tester);
    await tester.tap(find.text('旅行手记'));
    await nextFrame(tester);
    await tester.tap(find.text('我的心情'));
    await nextFrame(tester);
    await tester.tap(find.text('确定'));
    await nextFrame(tester);
    await tester.enterText(find.byType(TextFormField), '123456');
    await tester.tap(find.text('确定'));
    await nextFrame(tester);
    expect(api.calls, contains('/verify'));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    api.verification.complete('proof');
    await nextFrame(tester);
    expect(find.text('给自己的话'), findsNothing);
    expect(find.text('验证身份后打开'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('手机切到后台时，心情手记和打开的编辑弹窗一起收起', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(_PersonalApi())],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                child: const Text('查看'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    settings: const RouteSettings(name: 'privateJournal'),
                    builder: (_) => const PrivateJournal(proof: 'fixture'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('查看'));
    await tester.pumpAndSettle();
    expect(find.text('给自己的话'), findsOneWidget);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.text('此刻感觉如何？'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('查看'), findsOneWidget);
    expect(find.text('给自己的话'), findsNothing);
    expect(find.text('此刻感觉如何？'), findsNothing);
  });

  testWidgets('昨天仍在旅行时可以给今天选轻松日', (tester) async {
    final api = _PersonalApi()
      ..adopted = true
      ..overnight = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    final gentle = find.text('今天轻松一点');
    await tester.ensureVisible(gentle);
    await nextFrame(tester);
    await tester.tap(gentle);
    await nextFrame(tester);
    await tester.tap(find.text('确定'));
    await nextFrame(tester);
    expect(api.calls, contains('/gentle'));
    expect(find.text('一起出发'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('tab-bag')));
    await nextFrame(tester);
    expect(
      tester.widget<CompanionScene>(find.byType(CompanionScene)).away,
      isFalse,
    );
  });

  testWidgets('翻看更早的旅行，关掉未回应的故事也会标记已读', (tester) async {
    final api = _PersonalApi()
      ..adopted = true
      ..older = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    await tester.tap(find.text('我的'));
    await nextFrame(tester);
    await tester.tap(find.text('旅行手记'));
    await nextFrame(tester);
    await tester.tap(find.text('更早的旅行'));
    await nextFrame(tester);
    await tester.tap(find.text('旧日的种子'));
    await nextFrame(tester);
    await tester.binding.handlePopRoute();
    await nextFrame(tester);
    expect(find.byTooltip('已读'), findsOneWidget);
    expect(api.calls, isNot(contains('/journeys/6/respond')));
  });

  testWidgets('另一台设备先回应时，在同一篇故事读到已确认的对话', (tester) async {
    final api = _AnsweredOnAnotherDevice()
      ..adopted = true
      ..older = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    await tester.tap(find.text('我的'));
    await nextFrame(tester);
    await tester.tap(find.text('旅行手记'));
    await nextFrame(tester);
    await tester.tap(find.text('透明的叶子'));
    await nextFrame(tester);
    await tester.tap(find.text('对着窗看'));
    await nextFrame(tester);
    expect(find.text('你说：夹进书里'), findsOneWidget);
    expect(find.text('我把它夹在那一页了。'), findsOneWidget);
    expect(find.textContaining('收下了'), findsNothing);
    expect(find.text('合上手记'), findsOneWidget);
  });

  testWidgets('领养、完成小事、出发并将发现收进手记', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(414, 896);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final loader = FontLoader('PickStarPetFont')
      ..addFont(rootBundle.load('assets/fonts/TsangerShuYuanW03.ttf'));
    await tester.runAsync(loader.load);
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await tester.runAsync(icons.load);
    final api = _PersonalApi();
    final boundary = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              fontFamily: 'PickStarPetFont',
              colorScheme: ColorScheme.fromSeed(seedColor: Colors.orange),
            ),
            home: const PersonalScreen(),
          ),
        ),
      ),
    );
    Future<void> frame() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
    }

    Future<void> press(String label) async {
      final destination = find.widgetWithText(NavigationDestination, label);
      final filter = find.widgetWithText(FilterChip, label);
      final target = destination.evaluate().isNotEmpty
          ? destination
          : filter.evaluate().isNotEmpty
          ? filter
          : find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await frame();
    }

    await frame();
    await press('领养伙伴');
    await press('喝几口水');
    await press('每天重复');
    await press('确定');
    expect(api.adoptionRequest, {
      'name': '星芽',
      'first_goal': {'title': '喝几口水', 'weekdays': '1234567'},
    });
    expect(find.text('喝几口水'), findsOneWidget);
    if (const bool.fromEnvironment('EXPORT_PERSONAL_PREVIEW')) {
      await tester.runAsync(() async {
        final layer =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final img = await layer.toImage(pixelRatio: 3);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '../website/assets/personal-home.png',
        ).writeAsBytes(png!.buffer.asUint8List());
        img.dispose();
      });
    }
    await tester.tap(find.byKey(const ValueKey('check-1')));
    await frame();
    await press('一起出发');
    await press('雨后庭院');
    await press('夹进书里');
    expect(find.text('我把它夹在那一页了。'), findsOneWidget);
    await press('合上手记');
    expect(
      api.calls,
      containsAllInOrder([
        '/adopt',
        '/goals/1/complete',
        '/journeys',
        '/journeys/7/read',
        '/journeys/7/respond',
      ]),
    );
    await press('我的');
    await press('旅行手记');
    expect(find.text('透明的叶子'), findsOneWidget);
    expect(find.text('验证身份后打开'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await frame();
    await frame();
    expect(find.text('验证身份后打开'), findsNothing);
    await press('背包');
    await press('纪念品');
    await press('透明的叶子');
    await press('重温发现它的故事');
    expect(find.textContaining('你说：夹进书里'), findsOneWidget);
    expect(find.text('我把它夹在那一页了。'), findsOneWidget);
    await press('合上手记');
    await frame();
    await tester.tap(find.byKey(const ValueKey('tab-me')));
    await frame();
    expect(find.text('旅行手记'), findsOneWidget);
    await press('管理目标');
    expect(find.text('每天'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('管理喝几口水'));
    await tester.tap(find.byTooltip('管理喝几口水'));
    await frame();
    await press('编辑目标');
    await tester.enterText(find.byType(TextFormField), '喝温水');
    final weekly = find.widgetWithText(ChoiceChip, '选择星期');
    await tester.ensureVisible(weekly);
    await tester.tap(weekly);
    await frame();
    await press('二');
    await press('四');
    await press('保存修改');
    expect(api.calls, contains('edit/1'));
    expect(find.text('喝温水'), findsOneWidget);
    expect(find.text('每周一、三、五'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
