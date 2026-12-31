import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flame_riverpod/flame_riverpod.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/core/api_client.dart';
import 'package:pickstarpet/core/router.dart';
import 'package:pickstarpet/models/subscription_status.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/providers/family_provider.dart';
import 'package:pickstarpet/providers/subscription_provider.dart';
import 'package:pickstarpet/screens/family/family_screen.dart';
import 'package:pickstarpet/screens/family/widgets/family_member_card.dart';
import 'package:pickstarpet/screens/home/game/home_scene_game.dart';
import 'package:pickstarpet/screens/home/game/home_scene_layout.dart';
import 'package:pickstarpet/screens/home/guide/home_guide_controller.dart';
import 'package:pickstarpet/screens/home/guide/home_guide_overlay.dart';
import 'package:pickstarpet/screens/home/home_scene_screen.dart';
import 'package:pickstarpet/screens/pet/widgets/pet_detail_view.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:pickstarpet/services/personal_service.dart';
import 'package:pickstarpet/services/subscription_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Member extends Fake implements AuthService {
  _Member({required this.role});
  final String role;

  @override
  Future<String?> getSavedToken() async => 'token';

  @override
  Future<DateTime?> getTokenExpiresAt() async =>
      DateTime.now().toUtc().add(const Duration(days: 20));

  @override
  Future<User> getMe() async => User(
    id: 1,
    familyId: 8,
    publicId: '112233',
    nickname: '小星',
    role: role,
    points: 46,
  );
}

class _Personal extends Fake implements PersonalService {
  bool returned = false;
  final opened = <String>[];
  static const when = '2026-12-31T00:20:00+08:00';
  @override
  Future<Json> home() async => returned
      ? {
          'adopted': true,
          'day': '2026-12-31',
          'name': '星芽',
          'companion_id': 'old-friend',
          'goals': [],
          'journeys': [
            {
              'id': 72,
              'day': '2026-12-30',
              'ready': true,
              'returns_at': when,
              'title': '雨中的种子',
              'text': '种子发芽啦。',
              'read': false,
              'place': '雨后庭院',
              'answers': ['等雨停', '去看看'],
              'stars': 3,
            },
          ],
        }
      : {'adopted': false, 'enrollment_open': false};

  @override
  Future<Json> post(String path, [Json? data, String? proof]) async {
    if (path.endsWith('/read')) opened.add(path);
    return {};
  }
}

class _Subscription extends Fake implements SubscriptionService {
  @override
  Future<SubscriptionStatus> fetchStatus() =>
      Completer<SubscriptionStatus>().future;
}

class _FamilyApi extends Fake implements ApiClient {
  final bool partialFamily;
  final bool twins;
  @override
  final dio = Dio();
  int familyReads = 0;
  Completer<void>? waitForRefresh;
  bool failRefresh = false;
  final historyRequests = <RequestOptions>[];
  final checkIns = <RequestOptions>[];

  _FamilyApi({this.partialFamily = false, this.twins = false}) {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          if (request.path == '/api/tasks/3/completions') {
            checkIns.add(request);
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 201,
                data: {
                  'id': 7,
                  'task_id': 3,
                  'task_title': '去散步',
                  'task_points': 5,
                  'member_id': request.data['member_id'],
                  'status': 'approved',
                  'created_at': '2026-12-31T08:00:00Z',
                },
              ),
            );
            return;
          }
          if (request.path == '/api/families/8') {
            familyReads++;
            await waitForRefresh?.future;
            if (failRefresh) {
              handler.reject(
                DioException(
                  requestOptions: request,
                  type: DioExceptionType.connectionError,
                ),
              );
              return;
            }
          }
          if (request.path.endsWith('/completions')) {
            historyRequests.add(request);
          }
          handler.resolve(
            Response(
              requestOptions: request,
              data: switch (request.path) {
                '/api/families/8' => {
                  'name': '家庭',
                  'members': [
                    {
                      'id': 1,
                      'nickname': familyReads == 1 ? '小星' : '小星星',
                      'points': 46,
                      if (partialFamily) 'pet_id': 24,
                    },
                    if (partialFamily) {'id': 2, 'nickname': '小月'},
                    if (twins)
                      for (final id in [7, 8])
                        {'id': id, 'nickname': '小雨', 'role': 'child'},
                  ],
                  'pets': [
                    if (partialFamily)
                      {
                        'id': 24,
                        'name': '团团',
                        'owner_id': 1,
                        'family_id': 8,
                        'pet_type': 'cat',
                        'level': 2,
                        'experience': 35,
                      },
                  ],
                },
                '/api/families/8/tasks' => [
                  {'id': 3, 'title': '去散步', 'points': 5, 'is_active': true},
                ],
                '/api/families/8/completions' => [
                  {
                    'member_id': 1,
                    'task_title': '倒垃圾',
                    'task_points': 5,
                    'status': 'approved',
                  },
                  {
                    'member_id': 2,
                    'task_title': '家人的记录',
                    'task_points': 50,
                    'status': 'approved',
                  },
                ],
                _ => [],
              },
            ),
          );
        },
      ),
    );
  }
}

ProviderContainer _container(_FamilyApi api, {String role = 'member'}) {
  SharedPreferences.setMockInitialValues({});
  final container = ProviderContainer(
    overrides: [
      authServiceProvider.overrideWithValue(_Member(role: role)),
      apiClientProvider.overrideWithValue(api),
      subscriptionServiceProvider.overrideWithValue(_Subscription()),
      personalServiceProvider.overrideWithValue(_Personal()),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<void> _advance(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 4; i++) {
    // Allow pending native canvas image decodes to advance with the fake clock.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 250));
  }
}

Future<void> _openFamily(
  WidgetTester tester,
  ProviderContainer container,
) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(() async {
    await HomeSceneLayout.load();
    await HomePetPositions.load();
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: container.read(routerProvider)),
    ),
  );
  await _advance(tester);
  await tester.tap(find.text('我的'));
  await _advance(tester);
  await tester.ensureVisible(find.text('家庭'));
  await tester.tap(find.text('家庭'));
  await _advance(tester);
}

Future<void> _waitForScene(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 300 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 32));
  }
  expect(ready(), isTrue);
}

void main() {
  for (final adding in [true, false]) {
    testWidgets('家庭草稿在${adding ? "添加成员" : "领养宠物"}失败时保留，提交确认后刷新失败也不重复写入', (
      tester,
    ) async {
      final api = _FamilyApi(partialFamily: true);
      final container = _container(api, role: 'admin');
      final writes = <RequestOptions>[];
      final allowSave = Completer<void>();
      final path = adding
          ? '/api/families/8/members'
          : '/api/families/8/members/2/pet';
      api.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (request, handler) async {
            if (request.path != path) {
              handler.next(request);
              return;
            }
            writes.add(request);
            if (writes.length == 1) {
              handler.reject(
                DioException(
                  requestOptions: request,
                  type: DioExceptionType.badResponse,
                  response: Response(requestOptions: request, statusCode: 422),
                ),
              );
              return;
            }
            await allowSave.future;
            api.failRefresh = true;
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 200,
                data: {
                  'id': 3,
                  'nickname': '小松',
                  'pet_type': request.data['pet_type'],
                },
              ),
            );
          },
        ),
      );
      await _openFamily(tester, container);
      await _waitForScene(
        tester,
        () => find.semantics.byLabel('打开家庭相框').evaluate().isNotEmpty,
      );
      tester.semantics.tap(find.semantics.byLabel('打开家庭相框'));
      await _advance(tester);
      if (adding) {
        await tester.tap(find.text('添加'));
      } else {
        tester.semantics.tap(find.semantics.byLabel('小月，还没有宠物'));
      }
      await _advance(tester);
      if (adding) {
        await tester.enterText(
          find.byKey(const Key('family_add_member_nickname_field')),
          '小松',
        );
      }
      final pet = find.byKey(
        Key(
          adding
              ? 'family_add_member_pet_name_field'
              : 'family_select_pet_name_field',
        ),
      );
      await tester.enterText(pet, '小橘');
      final submit = find.byKey(
        Key(
          adding
              ? 'family_add_member_submit_button'
              : 'family_select_pet_submit_button',
        ),
      );
      await tester.tap(submit);
      await _advance(tester);
      expect(writes, hasLength(1));
      expect(find.text('小橘'), findsOneWidget);
      if (adding) expect(find.text('小松'), findsOneWidget);
      expect(find.textContaining('未保存'), findsOneWidget);
      await tester.tap(submit);
      await _advance(tester);
      await tester.tap(submit, warnIfMissed: false);
      await _advance(tester);
      expect(writes, hasLength(2));
      expect(writes.last.data, writes.first.data);
      if (adding) {
        expect(
          writes.last.data['submission_id'],
          matches(RegExp(r'^[a-f0-9]{32}$')),
        );
      } else {
        expect(writes.last.data, isNot(contains('submission_id')));
      }
      allowSave.complete();
      await _advance(tester);
      expect(submit, findsNothing);
      expect(find.textContaining('家庭资料暂未同步'), findsOneWidget);
      expect(writes, hasLength(2));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }

  for (final family in [true, false]) {
    testWidgets('在${family ? "家庭页" : "会员页"}切到后台再点归来提醒，回到个人页只读该篇故事一次', (
      tester,
    ) async {
      final container = _container(_FamilyApi());
      final api = container.read(personalServiceProvider) as _Personal;
      const channel = MethodChannel('pickstarpet/reminders');
      final messenger = tester.binding.defaultBinaryMessenger;
      String? tapped;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'takeArrival') return null;
        final result = tapped;
        tapped = null;
        return result;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      if (family) {
        await _openFamily(tester, container);
        expect(find.byType(HomeSceneScreen), findsOneWidget);
      } else {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(
              routerConfig: container.read(routerProvider),
            ),
          ),
        );
        await _advance(tester);
        await tester.tap(find.text('我的'));
        await _advance(tester);
        final membership = find.text('主题会员与恢复购买');
        await tester.ensureVisible(membership);
        await tester.tap(membership);
        await _advance(tester);
        expect(
          container.read(routerProvider).state.matchedLocation,
          '/paywall',
        );
      }
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      api.returned = true;
      tapped = 'scheduled';
      await (await SharedPreferences.getInstance())
          .setStringList('arrival_target_1', [
            'scheduled',
            'old-friend',
            '72',
            DateTime.parse(_Personal.when).millisecondsSinceEpoch.toString(),
          ]);
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('arrivalTapped'),
        ),
        (_) {},
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _advance(tester);
      await _advance(tester);
      expect(api.opened, ['/journeys/72/read']);
      expect(find.text('雨中的种子'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }

  testWidgets('成员创建结果待核对，核对失败不会再给添加入口，重试只读取成员', (tester) async {
    final api = _FamilyApi(partialFamily: true);
    final container = _container(api, role: 'admin');
    var writes = 0;
    api.dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (r, h) {
          if (r.path == '/api/families/8/members' && r.method == 'POST') {
            writes++;
            api.failRefresh = true;
            h.reject(
              DioException(
                requestOptions: r,
                type: DioExceptionType.badResponse,
                response: Response(requestOptions: r, statusCode: 503),
              ),
            );
            return;
          }
          h.next(r);
        },
      ),
    );
    await _openFamily(tester, container);
    await _waitForScene(
      tester,
      () => find.semantics.byLabel('打开家庭相框').evaluate().isNotEmpty,
    );
    tester.semantics.tap(find.semantics.byLabel('打开家庭相框'));
    await _advance(tester);
    await tester.tap(find.text('添加'));
    await _advance(tester);
    await tester.enterText(
      find.byKey(const Key('family_add_member_nickname_field')),
      '小松',
    );
    await tester.enterText(
      find.byKey(const Key('family_add_member_pet_name_field')),
      '小橘',
    );
    await tester.tap(find.byKey(const Key('family_add_member_submit_button')));
    await _advance(tester);
    expect(find.textContaining('暂未收到确认'), findsOneWidget);
    final before = api.familyReads;
    await tester.tap(find.byKey(const Key('family_add_member_close_button')));
    await _advance(tester);
    expect(api.familyReads, before + 1);
    expect(find.text('添加结果待核对'), findsOneWidget);
    expect(find.text('添加'), findsNothing);
    expect(find.textContaining('已添加'), findsNothing);
    api.failRefresh = false;
    await tester.tap(find.text('重试'));
    await _advance(tester);
    expect(find.text('添加'), findsOneWidget);
    expect(find.text('添加结果待核对'), findsNothing);
    expect(writes, 1);
    expect(api.familyReads, before + 2);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  for (final count in [6, 8]) {
    testWidgets('横屏小相框 480×320 大字下 $count 人的宠物和姓名完整显示，两页都能点', (tester) async {
      tester.view.physicalSize = const Size(480, 320);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(top: 35, bottom: 20);
      tester.view.viewPadding = tester.view.padding;
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final api = _FamilyApi();
      api.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (r, h) {
            if (r.path == '/api/families/8') {
              h.resolve(
                Response(
                  requestOptions: r,
                  data: {
                    'name': '家庭',
                    'members': [
                      for (int i = 1; i <= count; i++)
                        {'id': i, 'nickname': '小星$i', 'pet_id': 20 + i},
                    ],
                    'pets': [
                      for (int i = 1; i <= count; i++)
                        {
                          'id': 20 + i,
                          'owner_id': i,
                          'family_id': 8,
                          'pet_type': 'cat',
                          'name': '团团$i',
                          'level': 2,
                          'experience': 35,
                        },
                    ],
                  },
                ),
              );
              return;
            }
            h.next(r);
          },
        ),
      );
      final container = _container(api, role: 'admin');
      container.read(authProvider);
      await tester.pump();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showFamilyDialog(context),
                  child: const Text('相框'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('相框'));
      await tester.pumpAndSettle();
      for (final page in [1, 2]) {
        expect(tester.takeException(), isNull);
        final cards = find.byType(FamilyMemberCard);
        final end = page == 1 ? 4 : count;
        expect(cards, findsNWidgets(page == 1 ? 4 : count - 4));
        expect(find.text('小星$end').hitTestable(), findsOneWidget);
        expect(find.text('团团$end').hitTestable(), findsOneWidget);
        final footer = tester.getTopLeft(find.text('$page / 2 页')).dy;
        for (final card in cards.evaluate()) {
          final bounds = tester.getRect(find.byWidget(card.widget));
          expect(bounds.bottom, lessThanOrEqualTo(footer));
          expect(bounds.width, greaterThan(90));
        }
        if (page == 1) {
          await tester.tap(find.byKey(const Key('family_member_grid_next')));
          await tester.pumpAndSettle();
        }
      }
    });
  }

  testWidgets('横屏小相框左右的空白仍是可关闭的遮罩', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = _container(_FamilyApi());
    container.read(authProvider);
    await tester.pump();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showFamilyDialog(context),
                child: const Text('相框'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('相框'));
    await tester.pumpAndSettle();
    expect(find.text('请家长添加家人'), findsOneWidget);
    await tester.tapAt(const Offset(180, 195));
    await tester.pumpAndSettle();
    expect(find.byType(FamilyScreen), findsNothing);
  });

  for (final cached in [true, false]) {
    testWidgets('相框首次刷新失败，加载中和失败后都能关闭，重试能看成员，已有缓存=$cached', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _FamilyApi();
      final container = _container(api);
      container.read(authProvider);
      await tester.pump();
      if (cached) {
        unawaited(container.read(familyProvider.notifier).loadFamily());
        await _advance(tester);
        expect(container.read(familyProvider).members.single.nickname, '小星');
      }
      api.waitForRefresh = Completer<void>();
      api.failRefresh = true;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showFamilyDialog(context),
                  child: const Text('相框'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('相框'));
      await _advance(tester);
      expect(find.byTooltip('关闭').hitTestable(), findsOneWidget);
      api.waitForRefresh!.complete();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      expect(find.byTooltip('关闭').hitTestable(), findsOneWidget);
      if (cached) expect(find.text('小星'), findsOneWidget);
      expect(find.text('重试').hitTestable(), findsOneWidget);
      expect(find.semantics.byLabel('重试'), findsOneWidget);
      api.failRefresh = false;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('小星星'), findsOneWidget);
      expect(find.text('重试'), findsNothing);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(FamilyScreen), findsNothing);
    });
  }

  testWidgets('首次引导直接给同名孩子打卡，保留实际收分人和分值的回执', (tester) async {
    final api = _FamilyApi(twins: true);
    await _openFamily(tester, _container(api));
    await _waitForScene(
      tester,
      () => find.bySemanticsLabel('打开任务面板').evaluate().isNotEmpty,
    );
    expect(
      tester.widget<HomeGuideOverlay>(find.byType(HomeGuideOverlay)).step,
      HomeGuideStep.taskSticker,
    );
    tester.semantics.tap(find.semantics.byLabel('打开任务面板'));
    await _waitForScene(tester, () => find.text('任务清单').evaluate().isNotEmpty);
    await _advance(tester);
    tester.semantics.tap(find.semantics.byLabel(RegExp('^完成任务，去散步，5 分')));
    await _advance(tester);
    await tester.tap(find.text('小雨 #7 · 孩子'));
    await _advance(tester);
    await tester.tap(find.text('给小雨 #7 记 5 分'));
    await _advance(tester);
    await _advance(tester);
    expect(api.checkIns.single.data['member_id'], 7);
    expect(find.byType(HomeGuideOverlay), findsNothing);
    expect(find.text('已给小雨 #7 记了 5 分'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.text('已给小雨 #7 记了 5 分'), findsOneWidget);
    expect(find.textContaining('引导已完成'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('家长进入部分成员缺宠物的家庭，读屏打开相框、查看宠物、给指定成员打卡并返回', (tester) async {
    final api = _FamilyApi(partialFamily: true);
    final container = _container(api, role: 'admin');
    await _openFamily(tester, container);
    final game = tester
        .widget<RiverpodAwareGameWidget<HomeSceneGame>>(
          find.byType(RiverpodAwareGameWidget<HomeSceneGame>),
        )
        .game!;
    await _waitForScene(
      tester,
      () => game.familyPhotoRect() != null && game.primaryPetRect() != null,
    );
    expect(
      tester.widget<HomeGuideOverlay>(find.byType(HomeGuideOverlay)).step,
      HomeGuideStep.familyFrame,
    );
    expect(game.primaryPetId(), 24);
    expect(find.byTooltip('返回我的').hitTestable(), findsOneWidget);
    tester.semantics.tap(find.semantics.byLabel('打开家庭相框'));
    await _advance(tester);
    expect(find.byType(FamilyScreen), findsOneWidget);
    tester.semantics.tap(
      find.semantics.byPredicate(
        (node) => node.getSemanticsData().tooltip == '关闭',
      ),
    );
    await _advance(tester);
    await _waitForScene(
      tester,
      () => find.bySemanticsLabel('查看宠物详情').evaluate().isNotEmpty,
    );
    tester.semantics.tap(find.semantics.byLabel('查看宠物详情'));
    await _advance(tester);
    expect(find.byType(PetDetailView), findsOneWidget);
    tester.semantics.tap(find.semantics.byLabel('关闭'));
    await _advance(tester);
    expect(find.byType(HomeGuideOverlay), findsNothing);
    final pet = find.semantics.byLabel(RegExp('查看宠物.*团团'));
    tester.semantics.tap(pet);
    await _advance(tester);
    expect(find.byType(PetDetailView), findsOneWidget);
    tester.semantics.tap(find.semantics.byLabel('关闭'));
    await _advance(tester);
    tester.semantics.tap(find.semantics.byLabel('打开任务面板'));
    await _waitForScene(tester, () => find.text('任务清单').evaluate().isNotEmpty);
    await _advance(tester);
    tester.semantics.tap(find.semantics.byLabel(RegExp('^完成任务，去散步，5 分')));
    await _advance(tester);
    tester.semantics.tap(find.semantics.byLabel(RegExp('^小月 · 成员')));
    await _advance(tester);
    expect(api.checkIns, isEmpty);
    tester.semantics.tap(find.semantics.byLabel('给小月 记 5 分'));
    await _advance(tester);
    await _advance(tester);
    expect(api.checkIns.single.data['member_id'], 2);
    tester.semantics.tap(find.semantics.byLabel('返回我的'));
    await _advance(tester);
    expect(find.text('家庭'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('恢复普通成员登录，点击家庭、跳过、设置、我的记录即可查看，返回后不重播', (tester) async {
    final api = _FamilyApi();
    final container = _container(api);
    await _openFamily(tester, container);
    expect(
      tester.widget<HomeGuideOverlay>(find.byType(HomeGuideOverlay)).step,
      HomeGuideStep.taskSticker,
    );
    expect(find.byTooltip('返回我的').hitTestable(), findsOneWidget);
    await tester.tap(find.text('跳过引导'));
    await _advance(tester);
    expect(find.byType(HomeGuideOverlay), findsNothing);
    await tester.tap(find.byTooltip('返回我的'));
    await _advance(tester);
    await tester.tap(find.text('家庭'));
    await _advance(tester);
    expect(find.byType(HomeGuideOverlay), findsNothing);
    final gear = find.bySemanticsLabel('打开设置');
    await _waitForScene(tester, () => gear.evaluate().isNotEmpty);
    await tester.tapAt(tester.getCenter(gear));
    await _advance(tester);
    await tester.tap(find.text('我的记录'));
    await _advance(tester);
    await _advance(tester);
    expect(find.text('当前积分'), findsOneWidget);
    expect(find.text('46'), findsOneWidget);
    expect(find.text('还没有宠物'), findsOneWidget);
    expect(find.text('倒垃圾'), findsOneWidget);
    expect(find.text('家人的记录'), findsNothing);
    expect(api.historyRequests.single.queryParameters['mine'], isTrue);
    expect(api.historyRequests.single.extra['expectedUserId'], 1);
    await tester.tap(find.byTooltip('返回'));
    await _advance(tester);
    expect(find.byType(HomeSceneScreen), findsOneWidget);
    await tester.tap(find.byTooltip('返回我的'));
    await _advance(tester);
    expect(find.text('家庭'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
