import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flame_riverpod/flame_riverpod.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show MethodChannel, SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pickstarpet/core/api_client.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/providers/family_provider.dart';
import 'package:pickstarpet/screens/family/models/family_member_view_data.dart';
import 'package:pickstarpet/screens/family/widgets/family_sprite_slice.dart';
import 'package:pickstarpet/screens/home/game/home_scene_game.dart';
import 'package:pickstarpet/screens/home/game/home_scene_layout.dart';
import 'package:pickstarpet/screens/home/guide/home_guide_overlay.dart';
import 'package:pickstarpet/screens/home/home_scene_screen.dart';
import 'package:pickstarpet/screens/home/task_completion_dialog.dart';
import 'package:pickstarpet/screens/home/task_panel_row.dart';
import 'package:pickstarpet/screens/home/task_panel_sprite_catalog.dart';
import 'package:pickstarpet/screens/personal/mode_entry.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends Fake implements AuthService {
  _Auth(this.role);
  String role;
  int id = 1;
  int familyId = 9;

  @override
  Future<String?> getSavedToken() async => 'token';

  @override
  Future<DateTime?> getTokenExpiresAt() async => null;

  @override
  Future<User> getMe() async => User(
    id: id,
    publicId: 'ABC234',
    nickname: '家长',
    role: role,
    familyId: familyId,
  );
}

class _Api extends Fake implements ApiClient {
  @override
  final dio = Dio();
  int taskReads = 0;
  int familyReads = 0;
  bool createdTask = false;
  Object? creationReplay;
  Map<String, dynamic>? createdMember, createdPet;
  int petLevel = 2;
  bool twinsLeft = false;
  bool failNextRead = false;

  _Api({
    this.creationReplay,
    bool withPet = false,
    bool withTwins = false,
    String twinName = '小雨',
    bool withNumberedName = false,
    int points = 1,
    int taskCount = 9,
    List<String> titles = const [],
    int? nextPoints,
    List<Map<String, dynamic>> recent = const [],
    void Function(RequestOptions, RequestInterceptorHandler)? onWrite,
  }) {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          if (request.method != 'GET' && onWrite != null) {
            onWrite(request, handler);
            return;
          }
          if (request.path == '/api/families/9') familyReads++;
          if (request.path.endsWith('/tasks')) {
            taskReads++;
            if (failNextRead) {
              failNextRead = false;
              handler.reject(
                DioException(
                  requestOptions: request,
                  type: DioExceptionType.connectionError,
                ),
              );
              return;
            }
          }
          handler.resolve(
            Response(
              requestOptions: request,
              data: switch (request.path) {
                '/api/families/9' || '/api/families/10' => {
                  'name': '家庭',
                  'supports_creation_replay': ?creationReplay,
                  'members': [
                    ?createdMember,
                    if (withPet)
                      {
                        'id': 1,
                        'nickname': '家长',
                        'role': 'admin',
                        'pet_id': 24,
                      },
                    if (withTwins && !twinsLeft)
                      for (final id in [7, 8])
                        {'id': id, 'nickname': twinName, 'role': 'child'},
                    if (withNumberedName)
                      {'id': 9, 'nickname': '小雨 #7', 'role': 'child'},
                  ],
                  'pets': [
                    ?createdPet,
                    if (withPet)
                      {
                        'id': 24,
                        'owner_id': 1,
                        'family_id': 9,
                        'pet_type': 'dog',
                        'name': '团团',
                        'level': petLevel,
                        'experience': 101,
                      },
                  ],
                },
                '/api/families/9/tasks' || '/api/families/10/tasks' => [
                  if (createdTask)
                    {
                      'id': 2,
                      'title': '浇花',
                      'points': 12,
                      'recent_completions': [],
                    },
                  for (int i = 1; i <= taskCount; i++)
                    {
                      'id': i,
                      'title': i <= titles.length ? titles[i - 1] : '任务$i',
                      'points': i == 1
                          ? (taskReads > 1 ? nextPoints ?? points : points)
                          : i,
                      'recent_completions': i == 1 ? recent : [],
                    },
                ],
                _ => <String, dynamic>{},
              },
            ),
          );
        },
      ),
    );
  }
}

Future<HomeSceneGame> _mountHome(
  WidgetTester tester,
  _Api api, {
  String role = 'admin',
  GoRouter? router,
}) async {
  final container = ProviderContainer(
    overrides: [
      authServiceProvider.overrideWithValue(_Auth(role)),
      apiClientProvider.overrideWithValue(api),
    ],
  );
  addTearDown(container.dispose);
  container.read(authProvider);
  await tester.pumpWidget(const MaterialApp(home: Scaffold()));
  final context = tester.element(find.byType(Scaffold));
  await tester.runAsync(() async {
    await Future.wait([
      HomeSceneLayout.load(),
      HomePetPositions.load(),
      for (final path in [
        ...TaskBoardReferenceAsset.runtimeAssets,
        'assets/images/ui/task_note.webp',
        FamilyPopupAssets.closeButton,
      ])
        precacheImage(AssetImage(path), context),
    ]);
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: router == null
          ? const MaterialApp(home: Scaffold(body: HomeSceneScreen()))
          : MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pump();
  return tester
      .widget<RiverpodAwareGameWidget<HomeSceneGame>>(
        find.byType(RiverpodAwareGameWidget<HomeSceneGame>),
      )
      .game!;
}

Future<void> _waitUntil(WidgetTester tester, bool Function() ready) async {
  // Flame decodes the scene on the engine thread, outside the fake clock.
  for (var i = 0; i < 120 && !ready(); i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _openTasks(
  WidgetTester tester,
  _Api api, {
  String role = 'admin',
  String? pending,
  Map<String, Object> saved = const {},
}) async {
  SharedPreferences.setMockInitialValues({
    ...saved,
    'home_guide_v4_user_1_family_9_skipped': true,
    'pending_completion_1_9_1_7': ?pending,
  });
  final game = await _mountHome(tester, api, role: role);
  game.openTaskPanel();
  await _waitUntil(tester, () => find.text('任务清单').evaluate().isNotEmpty);
  await tester.pump(const Duration(milliseconds: 450));
  await tester.pump();
}

Future<void> _tapAndWait(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
}

Future<void> _openOldReceipts(WidgetTester tester) async {
  await _tapAndWait(tester, find.text('核对旧记录'));
  // The modal starts its animation after checking current family membership.
  await _waitUntil(
    tester,
    () => find.text('核对').hitTestable().evaluate().isNotEmpty,
  );
}

Map<String, dynamic> _receipt(int memberId, int points) => {
  'id': 43,
  'task_id': 1,
  'task_title': '任务1',
  'task_points': points,
  'member_id': memberId,
  'status': 'approved',
  'created_at': '2026-11-03T01:00:00Z',
};

List<String> _recordHaptics(WidgetTester tester) {
  final calls = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'HapticFeedback.vibrate') {
      calls.add(call.arguments.toString());
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return calls;
}

List<String> _recordSounds(WidgetTester tester) {
  const channel = MethodChannel('pickstarpet/audio');
  final sounds = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'play') sounds.add(call.arguments as String);
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return sounds;
}

Future<(Finder, Finder)> _openCreationBoard(
  WidgetTester tester,
  _Api api,
  bool addingMember, {
  GoRouter? router,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 568);
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({
    'home_guide_v4_user_1_family_9_skipped': true,
  });
  await _mountHome(tester, api, router: router);
  await _showCreationBoard(tester, addingMember);
  return (
    addingMember
        ? find.textContaining(RegExp(r'^添加(家人)?$'))
        : find.bySemanticsLabel('添加任务'),
    addingMember
        ? find.byKey(const Key('family_add_member_submit_button'))
        : find.text('创建任务'),
  );
}

Future<void> _showCreationBoard(WidgetTester tester, bool addingMember) async {
  final view = find.byType(RiverpodAwareGameWidget<HomeSceneGame>);
  final game = tester
      .widget<RiverpodAwareGameWidget<HomeSceneGame>>(view)
      .game!;
  if (addingMember) {
    await _waitUntil(tester, () => game.familyPhotoRect() != null);
    await tester.tapAt(
      tester.getTopLeft(view) + game.familyPhotoRect()!.center,
    );
    await _waitUntil(
      tester,
      () => find
          .textContaining(RegExp(r'^添加(家人)?$'))
          .hitTestable()
          .evaluate()
          .isNotEmpty,
    );
    expect(find.text('1 / 1 页'), findsNothing);
  } else {
    game.openTaskPanel();
    await _waitUntil(tester, () => find.text('任务清单').evaluate().isNotEmpty);
  }
  await tester.pump(const Duration(milliseconds: 700));
  await tester.pump();
}

Future<void> _fillCreation(WidgetTester tester, Finder add, bool member) async {
  await _tapAndWait(tester, add);
  await tester.pump(const Duration(milliseconds: 320));
  await tester.enterText(find.byType(TextField).first, member ? '小松' : '浇花');
  await tester.enterText(find.byType(TextField).last, member ? '松果' : '12');
}

Future<void> _closeCreation(WidgetTester tester) async {
  await _tapAndWait(tester, find.text('取消'));
  await _waitUntil(tester, () => find.byType(TextField).evaluate().isEmpty);
}

GoRouter _notificationRouter() {
  final router = GoRouter(
    initialLocation: '/home',
    routes: [
      GoRoute(
        path: '/home',
        builder: (_, _) => const Scaffold(body: HomeSceneScreen()),
      ),
      GoRoute(
        path: '/personal',
        builder: (_, _) => const Scaffold(body: Text('归来通知')),
      ),
    ],
  );
  addTearDown(router.dispose);
  return router;
}

Future<void> _revisitAfterNotification(
  WidgetTester tester,
  GoRouter router,
  bool addingMember, {
  Completer<void>? release,
  bool openBoard = true,
  VoidCallback? beforeReturn,
}) async {
  router.go('/personal');
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 750));
  await tester.pump();
  expect(find.byType(HomeSceneScreen, skipOffstage: false), findsNothing);
  expect(find.byType(TextField, skipOffstage: false), findsNothing);
  if (release != null) {
    release.complete();
    await tester.pump(const Duration(milliseconds: 300));
  }
  beforeReturn?.call();
  router.go('/home');
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  if (openBoard) await _showCreationBoard(tester, addingMember);
}

Future<void> _reopenTaskBoard(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  expect(find.text('任务清单'), findsNothing);
  await _showCreationBoard(tester, false);
}

void main() {
  for (final haptics in [false, true]) {
    testWidgets('家庭反馈只在有效点按时触发，拖出与取消无触感，开关=$haptics', (tester) async {
      SharedPreferences.setMockInitialValues({
        'home_guide_v4_user_1_family_9_skipped': true,
        'companion_routine_1': jsonEncode({
          'wake': 420,
          'bed': 1320,
          'haptics': haptics,
        }),
      });
      final calls = _recordHaptics(tester);
      final game = await _mountHome(tester, _Api(withPet: true));
      await _waitUntil(tester, () => game.taskPanelOriginRect() != null);
      final origin = tester.getTopLeft(
        find.byType(RiverpodAwareGameWidget<HomeSceneGame>),
      );
      expect(find.text('我们的家'), findsOneWidget);
      final target = origin + game.taskPanelOriginRect()!.center;
      final held = await tester.startGesture(target);
      await tester.pump(const Duration(milliseconds: 200));
      expect(calls, isEmpty);
      await held.cancel();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.dragFrom(target, const Offset(-180, 170));
      await tester.pump(const Duration(milliseconds: 600));
      expect(calls, isEmpty);
      expect(find.text('任务清单'), findsNothing);
      await tester.tapAt(target);
      await tester.tapAt(target);
      await _waitUntil(tester, () => find.text('任务清单').evaluate().isNotEmpty);
      expect(find.text('任务清单'), findsOneWidget);
      expect(find.text('我们的家'), findsNothing);
      expect(calls, haptics ? ['HapticFeedbackType.selectionClick'] : isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }
  for (final interruption in ['切后台', '遮挡']) {
    testWidgets('家庭反馈点按热区后立即$interruption，回来不会补开旧面板', (tester) async {
      SharedPreferences.setMockInitialValues({
        'home_guide_v4_user_1_family_9_skipped': true,
        'companion_routine_1': jsonEncode({
          'wake': 420,
          'bed': 1320,
          'haptics': true,
        }),
      });
      final calls = _recordHaptics(tester);
      final game = await _mountHome(tester, _Api(withPet: true));
      await _waitUntil(tester, () => game.taskPanelOriginRect() != null);
      final view = find.byType(RiverpodAwareGameWidget<HomeSceneGame>);
      final target =
          tester.getTopLeft(view) + game.taskPanelOriginRect()!.center;
      await tester.tapAt(target);
      await tester.pump(const Duration(milliseconds: 40));
      if (interruption == '切后台') {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      } else {
        unawaited(
          showDialog<void>(
            context: tester.element(view),
            builder: (_) => const AlertDialog(title: Text('临时窗口')),
          ),
        );
        await tester.pump();
        Navigator.of(tester.element(find.text('临时窗口'))).pop();
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(calls, isEmpty);
      expect(find.text('任务清单'), findsNothing);
      await tester.tapAt(target);
      await _waitUntil(tester, () => find.text('任务清单').evaluate().isNotEmpty);
      expect(find.text('任务清单'), findsOneWidget);
      expect(calls, ['HapticFeedbackType.selectionClick']);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }
  for (final mode in [
    '系统',
    '应用',
    '后台',
    '升级',
    '遮挡',
    '选人时切后台',
    '遮挡后返回',
    '重开面板',
    '回执前遮挡',
  ]) {
    testWidgets('家庭反馈减少动态并且正分只反馈一次，来源=$mode', (tester) async {
      if (mode == '系统') {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
      }
      final calls = _recordHaptics(tester);
      final sounds = _recordSounds(tester);
      final upgrade = mode == '升级';
      final receipt = Completer<void>();
      late final _Api api;
      api = _Api(
        withPet: true,
        withTwins: true,
        onWrite: (request, handler) async {
          await receipt.future;
          if (upgrade) api.petLevel = 3;
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: 201,
              data: _receipt(upgrade ? 1 : 7, 10),
            ),
          );
        },
      );
      final refresh = Completer<void>();
      if (mode == '重开面板') {
        api.dio.interceptors.insert(
          0,
          InterceptorsWrapper(
            onRequest: (request, handler) async {
              if (request.path == '/api/families/9' && receipt.isCompleted) {
                await refresh.future;
              }
              handler.next(request);
            },
          ),
        );
      }
      await _openTasks(
        tester,
        api,
        saved: {
          'companion_routine_1': jsonEncode({
            'wake': 420,
            'bed': 1320,
            'haptics': true,
            'sound': mode != '应用',
            'reducedMotion': mode != '系统',
          }),
        },
      );
      final row = tester.element(find.byType(TaskPanelRow).first);
      expect(MediaQuery.disableAnimationsOf(row), isTrue);
      await _tapAndWait(tester, find.text('任务1'));
      if (mode == '选人时切后台') {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
      }
      await _tapAndWait(
        tester,
        upgrade ? find.textContaining('家长（我）') : find.text('小雨 #7 · 孩子'),
      );
      await _tapAndWait(
        tester,
        find.text(upgrade ? '给家长 记 1 分' : '给小雨 #7 记 1 分'),
      );
      expect(find.text('记录中…'), findsOneWidget);
      expect(sounds, isEmpty);
      calls.clear();
      if (mode == '后台') {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
      }
      if (mode == '回执前遮挡') {
        unawaited(
          showDialog<void>(
            context: tester.element(find.byType(TaskCompletionDialog)),
            builder: (_) => const AlertDialog(title: Text('临时窗口')),
          ),
        );
        await tester.pump();
        Navigator.of(tester.element(find.text('临时窗口'))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }
      receipt.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.text('+10'), findsNothing);
      if (mode.startsWith('遮挡')) {
        unawaited(
          showDialog<void>(
            context: row,
            builder: (_) => const AlertDialog(title: Text('其他操作')),
          ),
        );
        await tester.pump();
        if (mode == '遮挡后返回') {
          Navigator.of(tester.element(find.text('其他操作'))).pop();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));
        }
      } else if (mode == '重开面板') {
        await _tapAndWait(tester, find.byTooltip('关闭'));
        expect(find.text('任务清单'), findsNothing);
        final game = tester
            .widget<RiverpodAwareGameWidget<HomeSceneGame>>(
              find.byType(RiverpodAwareGameWidget<HomeSceneGame>),
            )
            .game!;
        game.openTaskPanel();
        await _waitUntil(tester, () => find.text('任务清单').evaluate().isNotEmpty);
        expect(find.text('任务清单'), findsOneWidget);
        refresh.complete();
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 980));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();
      final stale = mode.contains('遮挡') || mode == '重开面板';
      if (mode == '回执前遮挡') {
        expect(find.text('已核对上次记录'), findsOneWidget);
      }
      final muted = mode == '后台' || stale;
      expect(calls, muted ? isEmpty : ['HapticFeedbackType.lightImpact']);
      expect(
        sounds,
        muted || mode == '应用' ? isEmpty : [upgrade ? 'growth' : 'complete'],
      );
      if (stale) {
        expect(find.text('任务清单'), findsOneWidget);
        expect(find.textContaining('小雨 #7 记了 10 分'), findsNothing);
      } else {
        expect(
          find.textContaining(upgrade ? '团团升到 3 级' : '小雨 #7 记了 10 分'),
          findsOneWidget,
        );
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }

  for (final exit in ['取消', '系统返回', '点遮罩']) {
    testWidgets('创建结果待核对，$exit时读回清单，核对失败只可重试读取', (tester) async {
      final api = _Api(taskCount: 0);
      final release = Completer<void>();
      var writes = 0;
      var checks = 0;
      final failRead = exit != '取消';
      api.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (r, h) async {
            if (r.path != '/api/families/9/tasks') {
              h.next(r);
              return;
            }
            if (r.method == 'POST') {
              writes++;
              h.reject(
                exit == '系统返回'
                    ? DioException(
                        requestOptions: r,
                        type: DioExceptionType.badResponse,
                        response: Response(requestOptions: r, statusCode: 503),
                      )
                    : DioException.receiveTimeout(
                        requestOptions: r,
                        timeout: const Duration(seconds: 5),
                      ),
              );
              return;
            }
            if (writes == 0) {
              h.next(r);
              return;
            }
            checks++;
            if (checks == 1) {
              await release.future;
              if (failRead) {
                h.reject(
                  DioException(
                    requestOptions: r,
                    type: DioExceptionType.connectionError,
                  ),
                );
                return;
              }
            }
            h.resolve(
              Response(
                requestOptions: r,
                statusCode: 200,
                data: [
                  {
                    'id': 17,
                    'title': '帮忙浇花',
                    'points': 12,
                    'recent_completions': [],
                  },
                ],
              ),
            );
          },
        ),
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      await _openTasks(tester, api);
      final add = find.bySemanticsLabel('添加任务');
      await _tapAndWait(tester, add);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(find.byType(TextField).first, '帮忙浇花');
      await tester.enterText(find.byType(TextField).last, '12');
      await _tapAndWait(tester, find.text('创建任务'));
      expect(find.textContaining('暂未收到确认'), findsOneWidget);
      if (exit == '系统返回') {
        await tester.binding.handlePopRoute();
      } else if (exit == '点遮罩') {
        await tester.tapAt(const Offset(3, 3));
      } else {
        await tester.tap(find.text('取消'));
      }
      await tester.pump();
      await _waitUntil(tester, () => find.byType(TextField).evaluate().isEmpty);
      expect(checks, 1);
      expect(add, findsNothing);
      expect(find.text('今天还没有任务'), findsNothing);
      expect(find.text('正在核对任务…'), findsOneWidget);
      release.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      if (failRead) {
        expect(find.text('创建结果待核对'), findsOneWidget);
        expect(find.text('已保存，等待刷新'), findsNothing);
        expect(find.text('今天还没有任务'), findsNothing);
        expect(add, findsNothing);
        await _tapAndWait(tester, find.text('重新加载'));
      }
      expect(find.text('帮忙浇花'), findsOneWidget);
      expect(add, findsOneWidget);
      expect(checks, failRead ? 2 : 1);
      expect(writes, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });
  }

  testWidgets('创建在清单返回后才落库，重开任务板只在待确认时补查', (tester) async {
    final writes = <RequestOptions>[];
    final api = _Api(
      taskCount: 0,
      onWrite: (request, handler) {
        writes.add(request);
        handler.reject(
          DioException.receiveTimeout(
            requestOptions: request,
            timeout: const Duration(seconds: 5),
          ),
        );
      },
    );
    final (add, submit) = await _openCreationBoard(tester, api, false);
    final initial = api.taskReads;
    await _reopenTaskBoard(tester);
    expect(api.taskReads, initial);
    await _fillCreation(tester, add, false);
    await _tapAndWait(tester, submit);
    await _closeCreation(tester);
    expect(api.taskReads, initial + 1);
    expect(find.text('浇花'), findsNothing);
    api.createdTask = true;
    await _reopenTaskBoard(tester);
    expect(api.taskReads, initial + 2);
    expect(find.text('浇花'), findsOneWidget);
    expect(writes, hasLength(1));
    expect(add.hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  for (final timing in ['任务板已打开', '旧清单为空', '旧清单失败']) {
    testWidgets('创建回执在重新进入后才抵达，新页面只补查一次，$timing', (tester) async {
      final release = Completer<void>();
      var writes = 0;
      late final _Api api;
      api = _Api(
        taskCount: 0,
        onWrite: (request, handler) async {
          writes++;
          await release.future;
          api.createdTask = true;
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: 201,
              data: {'id': 2, ...request.data},
            ),
          );
        },
      );
      final router = _notificationRouter();
      final (add, submit) = await _openCreationBoard(
        tester,
        api,
        false,
        router: router,
      );
      await _fillCreation(tester, add, false);
      await _tapAndWait(tester, submit);
      final stale = Completer<void>();
      final alreadyOpen = timing == '任务板已打开';
      var held = false;
      void holdFirstRead() {
        api.dio.interceptors.insert(
          0,
          InterceptorsWrapper(
            onRequest: (r, h) async {
              if (held || r.method != 'GET' || !r.path.endsWith('/tasks')) {
                h.next(r);
                return;
              }
              held = true;
              await stale.future;
              if (timing == '旧清单为空') {
                h.resolve(
                  Response(requestOptions: r, statusCode: 200, data: []),
                );
              } else {
                h.reject(DioException(requestOptions: r));
              }
            },
          ),
        );
      }

      await _revisitAfterNotification(
        tester,
        router,
        false,
        openBoard: alreadyOpen,
        beforeReturn: alreadyOpen ? null : holdFirstRead,
      );
      expect(held, !alreadyOpen);
      final before = api.taskReads;
      expect(find.text('浇花'), findsNothing);
      release.complete();
      await tester.pump(const Duration(milliseconds: 500));
      if (!alreadyOpen) {
        await _showCreationBoard(tester, false);
        stale.complete();
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(api.taskReads, before + 1);
      expect(find.text('浇花'), findsOneWidget);
      await _reopenTaskBoard(tester);
      expect(api.taskReads, before + 1);
      expect(writes, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }

  for (final path in [
    '直接成功',
    '重开核对',
    '首次刷新失败',
    '分步选宠失败',
    '重进相框',
    '重进相框前已同步',
    '旧版一步回执',
  ]) {
    testWidgets('第5位家人$path时按回执编号翻页，同名和日常刷新不误跳', (tester) async {
      final router = path.startsWith('重进相框') ? _notificationRouter() : null;
      final release = Completer<void>();
      final writes = <RequestOptions>[];
      final split = path == '分步选宠失败';
      var failRead = false;
      late final _Api api;
      api = _Api(
        creationReplay: path == '重开核对' ? true : null,
        withPet: true,
        withTwins: true,
        withNumberedName: true,
        taskCount: 0,
        onWrite: (request, handler) async {
          writes.add(request);
          if (router != null) await release.future;
          if (path == '重开核对' && writes.length == 1) {
            handler.reject(
              DioException.receiveTimeout(
                requestOptions: request,
                timeout: const Duration(seconds: 5),
              ),
            );
            return;
          }
          if (request.method == 'PUT') {
            handler.reject(
              DioException(
                requestOptions: request,
                response: Response(requestOptions: request, statusCode: 409),
              ),
            );
            return;
          }
          failRead = path == '首次刷新失败';
          api.createdMember = {
            'id': 10,
            'nickname': '小雨',
            'role': 'child',
            'pet_id': split ? null : 25,
            'pet_type': split ? null : request.data['pet_type'],
            if (path != '旧版一步回执') 'needs_pet_selection': split,
          };
          if (!split) {
            api.createdPet = {
              'id': 25,
              'owner_id': 10,
              'family_id': 9,
              'pet_type': request.data['pet_type'],
              'name': '松果',
              'level': 1,
              'experience': 0,
            };
          }
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: writes.length == 1 ? 201 : 200,
              data: api.createdMember,
            ),
          );
        },
      );
      api.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (request, handler) {
            if (failRead && request.path == '/api/families/9') {
              failRead = false;
              handler.reject(DioException(requestOptions: request));
              return;
            }
            handler.next(request);
          },
        ),
      );
      final (add, submit) = await _openCreationBoard(
        tester,
        api,
        true,
        router: router,
      );
      Future<void> create() async {
        await _fillCreation(tester, add, true);
        await tester.enterText(find.byType(TextField).first, '小雨');
        await _tapAndWait(tester, submit);
        await tester.pump(const Duration(milliseconds: 420));
      }

      await create();
      if (router != null) {
        final finishedAway = path == '重进相框前已同步';
        final before = api.familyReads;
        await _revisitAfterNotification(
          tester,
          router,
          true,
          release: finishedAway ? release : null,
          beforeReturn: () {
            if (finishedAway) expect(api.familyReads, greaterThan(before));
          },
        );
        if (!finishedAway) release.complete();
        await tester.pump();
      }
      if (path == '重开核对') {
        await _closeCreation(tester);
        await create();
        await _tapAndWait(tester, find.text('继续上次提交'));
      }
      if (path == '首次刷新失败') {
        expect(find.text('重试'), findsOneWidget);
        await _tapAndWait(tester, find.text('重试'));
      }
      await tester.pump(const Duration(milliseconds: 600));
      final second = find.text('2 / 2 页');
      expect(second, findsOneWidget);
      expect(find.text('小雨 #10'), findsOneWidget);
      expect(
        writes
            .where((r) => r.method == 'POST')
            .map((r) => r.data['submission_id'])
            .toSet(),
        hasLength(1),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeSceneScreen)),
        listen: false,
      );
      Future<void> refresh() async {
        final release = Completer<void>();
        api.dio.interceptors.insert(
          0,
          InterceptorsWrapper(
            onRequest: (request, handler) async {
              if (request.path == '/api/families/9') await release.future;
              handler.next(request);
            },
          ),
        );
        final reload = container.read(familyProvider.notifier).loadFamily();
        await tester.pump(const Duration(milliseconds: 320));
        release.complete();
        await _waitUntil(tester, () => !container.read(familyProvider).loading);
        expect(container.read(familyProvider).loading, isFalse);
        await reload;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
      }

      await refresh();
      expect(second, findsOneWidget);
      await _tapAndWait(
        tester,
        find.byKey(const Key('family_member_grid_prev')),
      );
      await tester.pump(const Duration(milliseconds: 520));
      expect(find.text('1 / 2 页'), findsOneWidget);
      await refresh();
      expect(find.text('1 / 2 页'), findsOneWidget);
      if (router != null) {
        await _revisitAfterNotification(tester, router, true);
        expect(find.text('1 / 2 页'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }

  const noPet = {
    'id': 2,
    'nickname': '小松',
    'role': 'child',
    'family_profile': true,
    'pet_id': null,
    'pet_type': null,
    'needs_pet_selection': true,
  };

  for (final member in [true, false]) {
    final kind = member ? '成员' : '任务';
    testWidgets('旧服务创建$kind超时保留草稿，回清单核对只读取，另建才写新编号', (tester) async {
      final writes = <RequestOptions>[];
      late final _Api api;
      api = _Api(
        withPet: true,
        taskCount: 0,
        onWrite: (r, h) {
          writes.add(r);
          if (writes.length == 1) {
            if (member) {
              api.createdMember = noPet;
            } else {
              api.createdTask = true;
            }
            h.reject(
              DioException.receiveTimeout(
                requestOptions: r,
                timeout: const Duration(seconds: 5),
              ),
            );
            return;
          }
          h.resolve(
            Response(
              requestOptions: r,
              statusCode: 201,
              data: {'id': 3, ...r.data},
            ),
          );
        },
      );
      final (add, submit) = await _openCreationBoard(tester, api, member);
      int reads() => member ? api.familyReads : api.taskReads;
      final name = member ? '小松' : '浇花';
      final check = find.text('回清单核对').hitTestable();
      await _fillCreation(tester, add, member);
      await _tapAndWait(tester, submit);
      expect(find.textContaining('暂未收到确认'), findsOneWidget);
      expect(find.textContaining('可重试'), findsNothing);
      expect(check, findsOneWidget);
      expect(find.text(name), findsOneWidget);
      expect(find.text(member ? '松果' : '12'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, member ? '糯米' : '13');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(writes, hasLength(1), reason: '同一表单改内容也不能重发');
      expect(find.text(member ? '糯米' : '13'), findsOneWidget);
      final before = reads();
      await _tapAndWait(tester, check);
      await tester.pump(const Duration(milliseconds: 520));
      expect(reads(), before + 1);
      expect(find.byType(TextField), findsNothing);
      expect(find.text(name), findsOneWidget);
      expect(find.textContaining('已添加'), findsNothing);
      expect(writes, hasLength(1));

      Future<void> offer() async {
        await _tapAndWait(tester, submit);
        await tester.pump(const Duration(milliseconds: 420));
        expect(find.text('继续上次提交'), findsNothing);
        expect(check, findsOneWidget);
        expect(writes, hasLength(1));
      }

      await _fillCreation(tester, add, member);
      await offer();
      await _tapAndWait(tester, find.text('取消').last);
      await tester.pump(const Duration(milliseconds: 420));
      expect(find.text(member ? '松果' : '12'), findsOneWidget);
      await offer();
      await _tapAndWait(tester, check);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(TextField), findsNothing);
      expect(reads(), before + 2);
      await _fillCreation(tester, add, member);
      await offer();
      await _tapAndWait(tester, find.text('另建一份'));
      await tester.pump(const Duration(milliseconds: 520));
      expect(writes.map((r) => r.method), ['POST', 'POST']);
      expect(
        writes.last.data['submission_id'],
        isNot(writes.first.data['submission_id']),
      );
      expect(find.byType(TextField), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });

    for (final upgraded in [false, true]) {
      testWidgets('旧服务创建$kind在途通知重进，升级=$upgraded 时不重发', (tester) async {
        final post = Completer<void>();
        final writes = <RequestOptions>[];
        final api = _Api(
          creationReplay: !upgraded,
          withPet: true,
          taskCount: 0,
          onWrite: (r, h) async {
            writes.add(r);
            await post.future;
            h.reject(DioException(requestOptions: r));
          },
        );
        final router = _notificationRouter();
        final (add, submit) = await _openCreationBoard(
          tester,
          api,
          member,
          router: router,
        );
        await _fillCreation(tester, add, member);
        await _tapAndWait(tester, submit);
        api.creationReplay = upgraded ? true : null;
        await _revisitAfterNotification(tester, router, member);
        await _fillCreation(tester, add, member);
        await _tapAndWait(tester, submit);
        await tester.pump(const Duration(milliseconds: 450));
        expect(find.text('继续上次提交'), findsNothing);
        await _tapAndWait(tester, find.text('回清单核对'));
        await tester.pump(const Duration(milliseconds: 520));
        expect(find.byType(TextField), findsNothing);
        post.complete();
        await tester.pump();
        expect(writes, hasLength(1));
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
      });
    }
  }

  for (final away in [false, true]) {
    for (final conflict in [false, true]) {
      testWidgets('手动选宠写入后通知重进=$away，409=$conflict，核对完成后不能再次领养', (
        tester,
      ) async {
        final release = Completer<void>();
        final checked = Completer<void>();
        final writes = <RequestOptions>[];
        late final _Api api;
        api = _Api(
          withPet: true,
          taskCount: 0,
          onWrite: (r, h) async {
            writes.add(r);
            await release.future;
            api.createdMember = {
              ...noPet,
              'pet_id': 25,
              'needs_pet_selection': false,
            };
            api.createdPet = {
              'id': 25,
              'owner_id': 2,
              'family_id': 9,
              'pet_type': 'dog',
              'name': '桃子',
              'level': 1,
              'experience': 0,
            };
            h.reject(
              conflict
                  ? DioException(
                      requestOptions: r,
                      response: Response(requestOptions: r, statusCode: 409),
                    )
                  : DioException.receiveTimeout(
                      requestOptions: r,
                      timeout: const Duration(seconds: 5),
                    ),
            );
          },
        )..createdMember = noPet;
        final router = _notificationRouter();
        await _openCreationBoard(tester, api, true, router: router);
        tester.semantics.tap(find.semantics.byLabel('小松，还没有宠物'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 530));
        await tester.enterText(
          find.byKey(const Key('family_select_pet_name_field')),
          '松果',
        );
        final submit = find.byKey(const Key('family_select_pet_submit_button'));
        await _tapAndWait(tester, submit);
        if (away) await _revisitAfterNotification(tester, router, true);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(HomeSceneScreen)),
          listen: false,
        );
        final family = container.read(familyProvider.notifier);
        expect(family.isSelectingPet(2), isTrue);
        final before = api.familyReads;
        api.dio.interceptors.insert(
          0,
          InterceptorsWrapper(
            onRequest: (r, h) async {
              if (r.path == '/api/families/9') await checked.future;
              h.next(r);
            },
          ),
        );
        release.complete();
        await tester.pump(const Duration(milliseconds: 450));
        expect(family.isSelectingPet(2), isTrue, reason: '核对期间仍需持锁');
        checked.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 640));
        await _waitUntil(tester, () => submit.evaluate().isEmpty);
        expect(api.familyReads, before + 1);
        expect(family.isSelectingPet(2), isFalse);
        expect(find.text('桃子'), findsOneWidget);
        expect(find.textContaining('已领养 松果'), findsNothing);
        expect(submit, findsNothing);
        await expectLater(
          family.assignMemberPet(memberId: 2, petType: 'cat', petName: '糯米'),
          throwsStateError,
        );
        expect(writes.map((r) => r.method), ['PUT']);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
      });
    }
  }

  for (final reopen in [false, true]) {
    testWidgets('首次创建前已存在同名无宠孩子，重开=$reopen，连续两次 200 原编号均不能确认', (tester) async {
      final writes = <RequestOptions>[];
      final api = _Api(
        creationReplay: true,
        withPet: true,
        taskCount: 0,
        onWrite: (r, h) {
          writes.add(r);
          h.resolve(Response(requestOptions: r, statusCode: 200, data: noPet));
        },
      )..createdMember = noPet;
      final (add, submit) = await _openCreationBoard(tester, api, true);
      await _fillCreation(tester, add, true);
      await _tapAndWait(tester, submit);
      expect(find.textContaining('暂未收到确认'), findsOneWidget);
      if (reopen) {
        await _closeCreation(tester);
        await _fillCreation(tester, add, true);
        await _tapAndWait(tester, submit);
        await tester.pump(const Duration(milliseconds: 420));
        await _tapAndWait(tester, find.text('继续上次提交'));
      } else {
        await _tapAndWait(tester, submit);
      }
      await tester.pump(const Duration(milliseconds: 600));
      expect(writes.map((r) => r.method), ['POST', 'POST']);
      expect(writes.first.data, writes.last.data);
      expect(find.textContaining('点成员卡片选择宠物'), findsNothing);
      expect(find.textContaining('已添加'), findsNothing);
      expect(find.textContaining('暂未收到确认'), findsOneWidget);
      expect(find.byType(TextField), findsWidgets);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }

  for (final scenario in ['同号重放', '旧式同号重放', '新建回执', '主动另建', '不同孩子', '另一个编号']) {
    testWidgets('分步成员超时后列表已有孩子，$scenario不会误给已有成员选宠', (tester) async {
      final legacy = scenario == '旧式同号重放';
      final child = legacy
          ? {
              'id': 2,
              'nickname': '小松',
              'role': 'child',
              'needs_pet_selection': true,
            }
          : {...noPet, 'id': 10};
      final writes = <RequestOptions>[];
      late final _Api api;
      api = _Api(
        creationReplay: true,
        withPet: true,
        withTwins: !legacy,
        twinName: '小松',
        withNumberedName: !legacy,
        taskCount: 0,
        onWrite: (r, h) {
          writes.add(r);
          if (writes.length == 1) {
            api.createdMember = {
              ...child,
              if (scenario == '不同孩子') 'nickname': '小林',
            };
            h.reject(
              DioException.receiveTimeout(
                requestOptions: r,
                timeout: const Duration(seconds: 5),
              ),
            );
            return;
          }
          h.resolve(
            Response(
              requestOptions: r,
              statusCode: scenario == '新建回执' ? 201 : 200,
              data: {
                ...child,
                if (scenario == '另一个编号') 'submission_id': 'unrelated',
              },
            ),
          );
        },
      );
      final (add, submit) = await _openCreationBoard(tester, api, true);
      await _fillCreation(tester, add, true);
      await _tapAndWait(tester, submit);
      expect(find.textContaining('暂未收到确认'), findsOneWidget);
      final before = api.familyReads;
      await _closeCreation(tester);
      await tester.pump(const Duration(milliseconds: 400));
      expect(api.familyReads, before + 1);
      if (!legacy) expect(find.text('1 / 2 页'), findsOneWidget);
      await _fillCreation(tester, add, true);
      await _tapAndWait(tester, submit);
      await tester.pump(const Duration(milliseconds: 400));
      final another = scenario == '主动另建';
      await _tapAndWait(tester, find.text(another ? '另建一份' : '继续上次提交'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(writes.map((r) => r.method), ['POST', 'POST']);
      expect(
        writes.map((r) => r.data['submission_id']).toSet(),
        hasLength(another ? 2 : 1),
      );
      if (scenario == '同号重放' || legacy) {
        expect(find.byType(TextField), findsNothing);
        expect(find.textContaining('点成员卡片选择宠物'), findsOneWidget);
        if (!legacy) expect(find.text('2 / 2 页'), findsOneWidget);
        final name = legacy ? '小松' : '小松 #10';
        expect(find.text(name), findsOneWidget);
        expect(api.familyReads, before + 2);
        tester.semantics.tap(find.semantics.byLabel('$name，还没有宠物'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 530));
        expect(
          find.byKey(const Key('family_select_pet_name_field')),
          findsOneWidget,
        );
        expect(writes, hasLength(2));
      } else {
        expect(find.textContaining('暂未收到确认'), findsOneWidget);
        expect(find.byType(TextField), findsWidgets);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }

  testWidgets('分步成员自动选宠在途，重进后手动补选不并发，失败可手动恢复', (tester) async {
    final put = Completer<void>();
    final writes = <RequestOptions>[];
    late final _Api api;
    api = _Api(
      withPet: true,
      taskCount: 0,
      onWrite: (r, h) async {
        writes.add(r);
        if (r.method == 'POST') {
          api.createdMember = noPet;
          h.resolve(Response(requestOptions: r, statusCode: 201, data: noPet));
          return;
        }
        await put.future;
        h.reject(DioException(requestOptions: r));
      },
    );
    final router = _notificationRouter();
    final (add, submit) = await _openCreationBoard(
      tester,
      api,
      true,
      router: router,
    );
    await _fillCreation(tester, add, true);
    await _tapAndWait(tester, submit);
    expect(writes.map((r) => r.method), ['POST', 'PUT']);
    await _revisitAfterNotification(tester, router, true);
    Future<void> choosePet() async {
      tester.semantics.tap(find.semantics.byLabel('小松，还没有宠物'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 530));
      final name = find.byKey(const Key('family_select_pet_name_field'));
      if (name.evaluate().isEmpty) return;
      await tester.enterText(name, '松果');
      await _tapAndWait(
        tester,
        find.byKey(const Key('family_select_pet_submit_button')),
      );
    }

    await choosePet();
    expect(writes.map((r) => r.method), ['POST', 'PUT']);
    expect(find.byType(TextField), findsNothing);
    expect(find.textContaining('核对'), findsOneWidget);
    put.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await choosePet();
    expect(writes.map((r) => r.method), ['POST', 'PUT', 'PUT']);
    expect(
      writes.skip(1).map((r) => r.path),
      everyElement('/api/families/9/members/2/pet'),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  for (final action in ['继续上次提交', '另建一份', '切换只读']) {
    testWidgets('分步成员回执到达，$action时不会错发创建或选宠请求', (tester) async {
      final post = Completer<void>();
      final put = Completer<void>();
      final writes = <RequestOptions>[];
      late final _Api api;
      api = _Api(
        creationReplay: true,
        withPet: true,
        taskCount: 0,
        onWrite: (r, h) async {
          writes.add(r);
          if (r.method == 'PUT') {
            await put.future;
            h.resolve(Response(requestOptions: r, statusCode: 200, data: {}));
            return;
          }
          await post.future;
          api.createdMember ??= {
            'id': 2,
            'nickname': '小松',
            'role': 'child',
            'family_profile': true,
            'pet_id': null,
            'pet_type': null,
            'needs_pet_selection': true,
          };
          h.resolve(
            Response(
              requestOptions: r,
              statusCode: 201,
              data: writes.length == 1
                  ? api.createdMember
                  : {'id': 3, ...r.data},
            ),
          );
        },
      );
      final router = _notificationRouter();
      final (add, submit) = await _openCreationBoard(
        tester,
        api,
        true,
        router: router,
      );
      await _fillCreation(tester, add, true);
      await _tapAndWait(tester, submit);
      if (action == '切换只读') {
        final container = ProviderScope.containerOf(
          tester.element(find.byType(HomeSceneScreen)),
          listen: false,
        );
        container.read(authProvider.notifier).setViewOnly(true);
        await tester.pump();
        final before = api.familyReads;
        post.complete();
        await tester.pump(const Duration(milliseconds: 600));
        expect(writes.map((r) => r.method), ['POST']);
        expect(api.familyReads, before + 1);
        expect(find.textContaining('并领养'), findsNothing);
      } else {
        await _revisitAfterNotification(tester, router, true);
        post.complete();
        await tester.pump(const Duration(milliseconds: 300));
        expect(writes.map((r) => r.method), ['POST', 'PUT']);
        expect(writes.last.path, contains('/members/2/'));
        await _fillCreation(tester, add, true);
        await _tapAndWait(tester, submit);
        await tester.pump(const Duration(milliseconds: 350));
        expect(writes, hasLength(2));
        expect(find.text('上次提交已确认'), findsOneWidget);
        await _tapAndWait(tester, find.text(action));
        await tester.pump(const Duration(milliseconds: 400));
        final another = action == '另建一份';
        expect(writes, hasLength(another ? 3 : 2));
        if (another) {
          expect(writes.last.method, 'POST');
          expect(
            writes.last.data['submission_id'],
            isNot(writes.first.data['submission_id']),
          );
        }
        put.complete();
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(TextField), findsNothing);
      expect(find.text('小松'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }

  for (final (uncertain, status) in [(false, 201), (true, 201), (false, 200)]) {
    testWidgets('成员分步创建后选宠失败，回到成员卡片只补选宠物，超时=$uncertain，首次状态=$status', (
      tester,
    ) async {
      final writes = <RequestOptions>[];
      late final _Api api;
      api = _Api(
        withPet: true,
        taskCount: 0,
        onWrite: (request, handler) {
          writes.add(request);
          if (request.method == 'POST') {
            api.createdMember = {
              'id': 2,
              'nickname': '小松',
              'role': 'child',
              'pet_id': null,
              'pet_type': null,
              'needs_pet_selection': true,
            };
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: status,
                data: api.createdMember,
              ),
            );
            return;
          }
          if (writes.length == 2) {
            handler.reject(
              uncertain
                  ? DioException.receiveTimeout(
                      requestOptions: request,
                      timeout: const Duration(seconds: 5),
                    )
                  : DioException(
                      requestOptions: request,
                      response: Response(
                        requestOptions: request,
                        statusCode: 409,
                      ),
                    ),
            );
            return;
          }
          api.createdMember = {
            'id': 2,
            'nickname': '小松',
            'role': 'child',
            'pet_id': 25,
          };
          api.createdPet = {
            'id': 25,
            'owner_id': 2,
            'family_id': 9,
            'pet_type': request.data['pet_type'],
            'name': '松果',
            'level': 1,
            'experience': 0,
          };
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: 200,
              data: api.createdMember,
            ),
          );
        },
      );
      final (add, submit) = await _openCreationBoard(tester, api, true);
      final reads = api.familyReads;
      await _fillCreation(tester, add, true);
      await _tapAndWait(tester, submit);
      await tester.pump(const Duration(milliseconds: 420));
      expect(writes.map((request) => request.method), ['POST', 'PUT']);
      expect(find.byType(TextField), findsNothing);
      expect(api.familyReads, reads + 1);
      expect(find.textContaining('已添加小松'), findsOneWidget);
      expect(find.textContaining('选择宠物'), findsOneWidget);
      tester.semantics.tap(find.semantics.byLabel('小松，还没有宠物'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 530));
      await tester.enterText(
        find.byKey(const Key('family_select_pet_name_field')),
        '松果',
      );
      await _tapAndWait(
        tester,
        find.byKey(const Key('family_select_pet_submit_button')),
      );
      await tester.pump(const Duration(milliseconds: 420));
      expect(writes.map((request) => request.method), ['POST', 'PUT', 'PUT']);
      expect(
        writes.skip(1).map((request) => request.path),
        everyElement('/api/families/9/members/2/pet'),
      );
      expect(find.text('松果'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }

  for (final addingMember in [true, false]) {
    final kind = addingMember ? '成员' : '任务';
    for (final stillSending in [true, false]) {
      testWidgets('$kind创建被归来通知移除，重开时原请求在途=$stillSending', (tester) async {
        final release = Completer<void>();
        final writes = <RequestOptions>[];
        final created = <String>{};
        final api = _Api(
          creationReplay: true,
          withPet: true,
          taskCount: 0,
          onWrite: (request, handler) async {
            writes.add(request);
            final fresh = created.add(request.data['submission_id'] as String);
            if (writes.length == 1) {
              await release.future;
              handler.reject(
                DioException.receiveTimeout(
                  requestOptions: request,
                  timeout: const Duration(seconds: 5),
                ),
              );
              return;
            }
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: fresh ? 201 : 200,
                data: {'id': 2, ...request.data},
              ),
            );
          },
        );
        final router = _notificationRouter();
        final (add, submit) = await _openCreationBoard(
          tester,
          api,
          addingMember,
          router: router,
        );
        await _fillCreation(tester, add, addingMember);
        await _tapAndWait(tester, submit);
        expect(writes, hasLength(1));
        await _revisitAfterNotification(
          tester,
          router,
          addingMember,
          release: stillSending ? null : release,
        );
        await _fillCreation(tester, add, addingMember);
        await _tapAndWait(tester, submit);
        await tester.pump(const Duration(milliseconds: 340));
        expect(writes, hasLength(1), reason: '不得在确认前另建');
        await _tapAndWait(tester, find.text('继续上次提交'));
        await tester.pump(const Duration(milliseconds: 600));
        expect(writes, hasLength(2));
        expect(writes.first.data, writes.last.data);
        expect(created, hasLength(1));
        if (stillSending) {
          release.complete();
          await tester.pump(const Duration(milliseconds: 320));
        }
        expect(find.textContaining('暂未收到确认'), findsNothing);
        await _fillCreation(tester, add, addingMember);
        await _tapAndWait(tester, submit);
        await tester.pump(const Duration(milliseconds: 600));
        expect(writes, hasLength(3), reason: '迟到的超时不应恢复已确认的编号');
        expect(created, hasLength(2));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
      });
    }

    for (final timing in ['重填中成功', '选择中成功', '重填中拒绝', '重试后两次成功']) {
      testWidgets('$kind创建在$timing，回到相同表单不会误建两份', (tester) async {
        final release = Completer<void>();
        final writes = <RequestOptions>[];
        final rejected = timing == '重填中拒绝';
        final twice = timing == '重试后两次成功';
        late final _Api api;
        api = _Api(
          creationReplay: true,
          withPet: true,
          taskCount: 0,
          onWrite: (request, handler) async {
            writes.add(request);
            if (writes.length == 1) {
              await release.future;
              if (rejected) {
                handler.reject(
                  DioException(
                    requestOptions: request,
                    response: Response(
                      requestOptions: request,
                      statusCode: 422,
                    ),
                  ),
                );
                return;
              }
            }
            if (addingMember) {
              api.createdMember = {
                'id': 2,
                'role': 'child',
                'nickname': '小松',
                'pet_id': 25,
              };
              api.createdPet = {
                'id': 25,
                'owner_id': 2,
                'family_id': 9,
                'pet_type': request.data['pet_type'],
                'name': '松果',
                'level': 1,
                'experience': 0,
              };
            } else {
              api.createdTask = true;
            }
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 201,
                data: {'id': 2, ...request.data},
              ),
            );
          },
        );
        final router = _notificationRouter();
        final (add, submit) = await _openCreationBoard(
          tester,
          api,
          addingMember,
          router: router,
        );
        await _fillCreation(tester, add, addingMember);
        await _tapAndWait(tester, submit);
        await _revisitAfterNotification(tester, router, addingMember);
        await _fillCreation(tester, add, addingMember);
        int reads() => addingMember ? api.familyReads : api.taskReads;
        final before = reads();
        Future<void> finishFirst() async {
          release.complete();
          await tester.pump(const Duration(milliseconds: 540));
        }

        if (!twice && timing != '选择中成功') await finishFirst();
        await _tapAndWait(tester, submit);
        await tester.pump(const Duration(milliseconds: 330));
        if (rejected) {
          expect(find.text('继续上次提交'), findsNothing);
          expect(writes, hasLength(2));
          expect(
            writes.first.data['submission_id'],
            isNot(writes.last.data['submission_id']),
          );
        } else {
          expect(writes, hasLength(1), reason: '表单打开时正在处理的同一请求仍应被识别');
          expect(find.text('继续上次提交'), findsOneWidget);
          if (timing == '选择中成功') await finishFirst();
          expect(find.text(twice ? '上次提交待确认' : '上次提交已确认'), findsOneWidget);
          await _tapAndWait(tester, find.text('继续上次提交'));
          await tester.pump(const Duration(milliseconds: 600));
          if (twice) await finishFirst();
          expect(writes, hasLength(twice ? 2 : 1));
          expect(
            writes.map((r) => r.data['submission_id']).toSet(),
            hasLength(1),
          );
        }
        expect(find.byType(TextField), findsNothing);
        expect(reads(), before + 1);
        expect(find.text(addingMember ? '小松' : '浇花'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
      });
    }

    testWidgets('$kind创建返回空或损坏的 201 回执，保留原号并核对', (tester) async {
      final writes = <RequestOptions>[];
      final api = _Api(
        creationReplay: true,
        withPet: true,
        taskCount: 0,
        onWrite: (request, handler) {
          writes.add(request);
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: writes.length <= 4 ? 201 : 200,
              data: switch (writes.length) {
                1 => null,
                2 => <String, dynamic>{},
                3 => {
                  'id': 4,
                  ...request.data,
                  if (addingMember) 'family_profile': 1 else 'points': '损坏',
                },
                4 =>
                  addingMember
                      ? {
                          'id': 4,
                          'nickname': '小松',
                          'role': 'child',
                          'family_profile': true,
                          'avatar_url': null,
                          'points': 0,
                          'pet_id': 25,
                          'needs_pet_selection': false,
                        }
                      : {'id': 4, ...request.data, 'family_id': 10},
                _ => {'id': 4, ...request.data},
              },
            ),
          );
        },
      );
      final (add, submit) = await _openCreationBoard(tester, api, addingMember);
      await _fillCreation(tester, add, addingMember);
      for (var i = 0; i < 4; i++) {
        await _tapAndWait(tester, submit);
        expect(
          writes.map((r) => r.method),
          everyElement('POST'),
          reason: '缺宠物类型的矛盾回执不应补发选宠请求',
        );
        expect(find.textContaining('暂未收到确认'), findsOneWidget);
        expect(find.textContaining('未保存'), findsNothing);
      }
      final before = addingMember ? api.familyReads : api.taskReads;
      await _closeCreation(tester);
      expect(
        addingMember ? api.familyReads : api.taskReads,
        greaterThan(before),
      );
      await _fillCreation(tester, add, addingMember);
      await _tapAndWait(tester, submit);
      await tester.pump(const Duration(milliseconds: 320));
      expect(writes, hasLength(4));
      await _tapAndWait(tester, find.text('继续上次提交'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(writes, hasLength(5));
      expect(writes.map((w) => w.data['submission_id']).toSet(), hasLength(1));
      expect(find.byType(TextField), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });

    for (final change in ['切换家庭', '失去管理权限', '核对时切换家庭']) {
      testWidgets('$kind创建打开后$change会关闭原表单，旧输入不能提交', (tester) async {
        final writes = <RequestOptions>[];
        final api = _Api(
          creationReplay: true,
          withPet: true,
          taskCount: 0,
          onWrite: (r, h) {
            writes.add(r);
            h.reject(
              DioException.receiveTimeout(
                requestOptions: r,
                timeout: const Duration(seconds: 5),
              ),
            );
          },
        );
        final (add, submit) = await _openCreationBoard(
          tester,
          api,
          addingMember,
        );
        await _fillCreation(tester, add, addingMember);
        final choosing = change == '核对时切换家庭';
        if (choosing) {
          await _tapAndWait(tester, submit);
          await _closeCreation(tester);
          await _fillCreation(tester, add, addingMember);
          await _tapAndWait(tester, submit);
          await tester.pump(const Duration(milliseconds: 330));
          expect(find.text('继续上次提交'), findsOneWidget);
        }
        final container = ProviderScope.containerOf(
          tester.element(find.byType(HomeSceneScreen)),
          listen: false,
        );
        final auth = container.read(authServiceProvider) as _Auth;
        if (change != '失去管理权限') {
          auth.familyId = 10;
        } else {
          auth.role = 'member';
        }
        await container.read(authProvider.notifier).refreshUser();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 640));
        expect(submit, findsNothing);
        expect(find.byType(TextField, skipOffstage: false), findsNothing);
        expect(find.text('继续上次提交'), findsNothing);
        expect(writes, hasLength(choosing ? 1 : 0));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
      });
    }

    for (final choice in ['继续上次提交', '另建一份']) {
      testWidgets('${addingMember ? "成员" : "任务"}清单早于首次写入，重开取消后可$choice', (
        tester,
      ) async {
        final writes = <RequestOptions>[];
        final created = <String, int>{};
        final api = _Api(
          creationReplay: true,
          withPet: true,
          taskCount: 0,
          onWrite: (request, handler) {
            writes.add(request);
            if (writes.length == 1) {
              handler.reject(
                addingMember
                    ? DioException(
                        requestOptions: request,
                        type: DioExceptionType.badResponse,
                        response: Response(
                          requestOptions: request,
                          statusCode: 503,
                        ),
                      )
                    : DioException.receiveTimeout(
                        requestOptions: request,
                        timeout: const Duration(seconds: 5),
                      ),
              );
              return;
            }
            // The first POST commits only after the early GET and resubmission.
            created[writes.first.data['submission_id']] = 2;
            final key = request.data['submission_id'] as String;
            final replay = created.containsKey(key);
            final id = created.putIfAbsent(key, () => 2 + created.length);
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: replay ? 200 : 201,
                data: {
                  'id': id,
                  ...request.data,
                  if (addingMember) 'role': 'child',
                },
              ),
            );
          },
        );
        final (add, submit) = await _openCreationBoard(
          tester,
          api,
          addingMember,
        );
        final name = addingMember ? '小松' : '浇花';
        final detail = addingMember ? '松果' : '12';
        Future<void> openAndSubmit() async {
          await _tapAndWait(tester, add);
          await tester.pump(const Duration(milliseconds: 320));
          await tester.enterText(find.byType(TextField).first, name);
          await tester.enterText(find.byType(TextField).last, detail);
          await _tapAndWait(tester, submit);
          await tester.pump(const Duration(milliseconds: 420));
        }

        await openAndSubmit();
        final first = writes.single.data['submission_id'] as String;
        expect(find.textContaining('暂未收到确认'), findsOneWidget);
        int reads() => addingMember ? api.familyReads : api.taskReads;
        final beforeClose = reads();
        await _tapAndWait(tester, find.text('取消'));
        await _waitUntil(
          tester,
          () => find.byType(TextField).evaluate().isEmpty,
        );
        expect(reads(), greaterThan(beforeClose));
        expect(created, isEmpty);
        if (!addingMember) expect(find.text('今天还没有任务'), findsOneWidget);

        await openAndSubmit();
        expect(writes, hasLength(1), reason: '等待选择期间不能再写入');
        expect(find.text('继续上次提交').hitTestable(), findsOneWidget);
        expect(find.text('另建一份').hitTestable(), findsOneWidget);
        await _tapAndWait(tester, find.text('取消').last);
        await tester.pump(const Duration(milliseconds: 420));
        expect(writes, hasLength(1));
        expect(find.text(name), findsOneWidget);
        expect(find.text(detail), findsOneWidget);
        await _tapAndWait(tester, submit);
        await tester.pump(const Duration(milliseconds: 420));
        expect(writes, hasLength(1));
        await _tapAndWait(tester, find.text(choice));
        await tester.pump(const Duration(milliseconds: 650));
        expect(submit, findsNothing);
        expect(writes, hasLength(2));
        final resume = choice == '继续上次提交';
        expect(
          writes.last.data['submission_id'],
          resume ? equals(first) : isNot(first),
        );
        expect(created, hasLength(resume ? 1 : 2));
        if (resume) {
          expect(writes.last.data, writes.first.data);
          await openAndSubmit();
          expect(writes, hasLength(3), reason: '已有明确回执，再次新增无需确认');
          expect(writes.last.data['submission_id'], isNot(first));
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
      });
    }

    testWidgets('家庭草稿创建${addingMember ? "成员" : "任务"}超时后沿用原编号，主动新增同名内容才换号', (
      tester,
    ) async {
      final writes = <RequestOptions>[];
      final saved = <String?, int>{};
      final api = _Api(
        creationReplay: true,
        withPet: true,
        taskCount: 1,
        onWrite: (request, handler) {
          writes.add(request);
          final key = request.data['submission_id'] as String?;
          final replay = saved.containsKey(key);
          final id = saved.putIfAbsent(key, () => 2 + saved.length);
          if (writes.length == 1) {
            handler.reject(
              DioException.receiveTimeout(
                requestOptions: request,
                timeout: const Duration(seconds: 5),
              ),
            );
            return;
          }
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: replay ? 200 : 201,
              data: {
                'id': id,
                ...request.data,
                if (addingMember) 'role': 'child',
              },
            ),
          );
        },
      );
      final (add, submit) = await _openCreationBoard(tester, api, addingMember);
      for (var draft = 0; draft < 2; draft++) {
        await _tapAndWait(tester, add);
        await tester.pump(const Duration(milliseconds: 320));
        await tester.enterText(
          find.byType(TextField).first,
          addingMember ? '小松' : '浇花',
        );
        await tester.enterText(
          find.byType(TextField).last,
          addingMember ? '松果' : '12',
        );
        await _tapAndWait(tester, submit);
        if (draft == 0) {
          expect(find.textContaining('暂未收到确认'), findsOneWidget);
          expect(
            writes.single.data['submission_id'],
            matches(RegExp(r'^[a-f0-9]{32}$')),
          );
          await _tapAndWait(tester, submit);
          expect(writes.last.data, writes.first.data);
        }
        await tester.pump(const Duration(milliseconds: 500));
        expect(submit, findsNothing);
        expect(saved, hasLength(draft + 1));
      }
      expect(writes, hasLength(3));
      expect(
        writes.last.data['submission_id'],
        isNot(writes.first.data['submission_id']),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }

  testWidgets('任务保存失败保留草稿，保存已确认但列表断网时只能刷新，不能多次新建', (tester) async {
    final writes = <RequestOptions>[];
    late final _Api api;
    api = _Api(
      taskCount: 1,
      onWrite: (request, handler) {
        writes.add(request);
        if (writes.length == 1) {
          handler.reject(
            DioException(
              requestOptions: request,
              response: Response(
                requestOptions: request,
                statusCode: 422,
                data: {'detail': '换个任务名试试'},
              ),
            ),
          );
        } else {
          api.failNextRead = true;
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: 201,
              data: {'id': 2, 'title': '浇花', 'points': 12},
            ),
          );
        }
      },
    );
    await _openTasks(tester, api);
    final add = find.bySemanticsLabel('添加任务');
    await _tapAndWait(tester, add);
    await tester.pump(const Duration(milliseconds: 300));
    final name = find.byType(TextField).first;
    final points = find.byType(TextField).last;
    await _waitUntil(
      tester,
      () => find.byType(TextField).evaluate().isNotEmpty,
    );
    await tester.enterText(name, '帮忙浇花');
    await tester.enterText(points, '12');
    final save = find.text('创建任务');
    await _tapAndWait(tester, save);
    await _waitUntil(
      tester,
      () => find.textContaining('换个任务名试试').evaluate().isNotEmpty,
    );
    expect(find.textContaining('换个任务名试试'), findsOneWidget);
    expect(tester.widget<TextField>(name).controller!.text, '帮忙浇花');
    expect(tester.widget<TextField>(points).controller!.text, '12');
    await tester.enterText(name, '浇花');
    await tester.tap(save);
    await tester.tap(save);
    await tester.pump(const Duration(milliseconds: 180));
    await _waitUntil(tester, () => find.byType(TextField).evaluate().isEmpty);
    expect(writes, hasLength(2));
    final submission = writes.first.data['submission_id'];
    expect(submission, matches(RegExp(r'^[a-f0-9]{32}$')));
    expect(writes.last.data, {
      'title': '浇花',
      'points': 12,
      'submission_id': submission,
    });
    expect(add, findsNothing);
    expect(find.text('已保存，等待刷新'), findsOneWidget);
    expect(find.text('任务1'), findsOneWidget);
    await _tapAndWait(tester, find.text('重新加载'));
    expect(find.text('已保存，等待刷新'), findsNothing);
    expect(add, findsOneWidget);
    expect(writes, hasLength(2));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
  for (final size in const [Size(320, 568), Size(390, 844)]) {
    testWidgets('页码箭头有明确边界，轻触和横滑都能翻三页 $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.view.padding = const FakeViewPadding(top: 30, bottom: 20);
      tester.view.viewPadding = tester.view.padding;
      addTearDown(tester.view.reset);
      await _openTasks(tester, _Api());
      final prev = find.bySemanticsLabel('上一页');
      final next = find.bySemanticsLabel('下一页');
      for (final arrow in [prev, next]) {
        final hit = tester.getRect(arrow);
        expect(hit.width, greaterThanOrEqualTo(48 - .01));
        expect(hit.height, greaterThanOrEqualTo(48 - .01));
        for (final control in [
          find.byType(TaskPanelRow).last,
          find.bySemanticsLabel('添加任务'),
        ]) {
          expect(hit.intersect(tester.getRect(control)).isEmpty, isTrue);
        }
      }
      expect(find.byIcon(Icons.chevron_left_rounded), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
      expect(find.text('1 / 3'), findsOneWidget);
      await tester.tapAt(tester.getTopLeft(next) + const Offset(2, 2));
      await tester.pump();
      expect(find.text('2 / 3'), findsOneWidget);
      expect(find.text('任务5'), findsOneWidget);
      expect(find.byType(TaskCompletionDialog), findsNothing);
      await tester.drag(find.text('任务5'), const Offset(-145, 0));
      await tester.pump();
      expect(find.text('3 / 3'), findsOneWidget);
      expect(find.text('任务9'), findsOneWidget);
      await tester.tapAt(tester.getCenter(next));
      await tester.pump();
      expect(find.text('3 / 3'), findsOneWidget);
      await tester.tap(prev);
      await tester.pump();
      expect(find.text('2 / 3'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }

  testWidgets('大字任务行完整区分同开头标题、分值和点按动作，200 字可读全文', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.view.padding = const FakeViewPadding(top: 35, bottom: 20);
    tester.view.viewPadding = tester.view.padding;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.reset);
    final first = '整理好自己的书包';
    final second = '整理好自己的桌子';
    final long = '${'整理好自己的书包' * 24}准备迎接新的一天';
    await _openTasks(
      tester,
      _Api(withPet: true, points: 1000, titles: [first, second, long]),
      role: 'member',
    );
    for (final title in [first, second]) {
      final label = find.text(title);
      final text = tester.widget<Text>(label);
      expect(text.maxLines, 2);
      final span = tester.renderObject<RenderParagraph>(label);
      expect(span.didExceedMaxLines, isFalse);
      final complete = find.bySemanticsLabel(RegExp('^完成任务，$title，'));
      expect(complete.hitTestable(), findsOneWidget);
      expect(tester.getRect(complete).overlaps(tester.getRect(label)), isFalse);
    }
    expect(find.text('1000 分'), findsOneWidget);
    final show = find.bySemanticsLabel(RegExp('^查看任务，$long'));
    if (show.evaluate().isEmpty) {
      await _tapAndWait(tester, find.bySemanticsLabel('下一页'));
    }
    await _tapAndWait(tester, show);
    final detail = find.descendant(
      of: find.byType(TaskCompletionDialog),
      matching: find.text(long),
    );
    expect(detail, findsOneWidget);
    expect(tester.widget<Text>(detail).maxLines, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('小屏大字下家长也能看清任务标题和近期记录，状态不以省略号结尾', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.view.padding = const FakeViewPadding(top: 35, bottom: 20);
    tester.view.viewPadding = tester.view.padding;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _openTasks(
      tester,
      _Api(
        withPet: true,
        titles: ['整理好自己的书包'],
        recent: [
          {
            'member_id': 7,
            'count': 4,
            'latest_id': 4,
            'expires_at': DateTime.now()
                .toUtc()
                .add(const Duration(hours: 1))
                .toIso8601String(),
          },
        ],
      ),
    );
    expect(find.byType(TaskPanelRow), findsNWidgets(3));
    for (final scale in [1.6, 2.0]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await tester.pump();
      expect(find.text('整理好自己的书包'), findsOneWidget);
      final texts = find.descendant(
        of: find.byType(TaskPanelRow),
        matching: find.byType(Text),
      );
      for (final label in tester.renderObjectList<RenderParagraph>(texts)) {
        expect(
          label.didExceedMaxLines,
          isFalse,
          reason: label.text.toPlainText(),
        );
      }
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('清单首次读取失败、重试和加载中都不会谎报任务为空', (tester) async {
    final api = _Api(taskCount: 0)..failNextRead = true;
    await _openTasks(tester, api);
    expect(find.text('今天还没有任务'), findsNothing);
    final retry = find.text('重新加载');
    expect(retry.hitTestable(), findsOneWidget);
    expect(find.bySemanticsLabel('添加任务'), findsNothing);
    final slow = Completer<void>();
    api.dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          if (request.path.endsWith('/tasks')) await slow.future;
          handler.next(request);
        },
      ),
    );
    await _tapAndWait(tester, retry);
    expect(find.text('正在读取任务…'), findsOneWidget);
    expect(find.text('今天还没有任务'), findsNothing);
    slow.complete();
    await _waitUntil(tester, () => find.text('今天还没有任务').evaluate().isNotEmpty);
    expect(find.text('今天还没有任务'), findsOneWidget);
    expect(find.bySemanticsLabel('添加任务'), findsOneWidget);
    expect(api.taskReads, 2);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('软键盘和大字并存时任务表单可纠错且取消和保存始终能点', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    tester.view.padding = const FakeViewPadding(top: 24);
    tester.view.viewPadding = tester.view.padding;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.reset);
    await _openTasks(tester, _Api(withPet: true));
    await _tapAndWait(tester, find.bySemanticsLabel('编辑任务，任务1'));
    final name = find.byType(TextField).first;
    final points = find.byType(TextField).last;
    await _waitUntil(tester, () => name.evaluate().isNotEmpty);
    await tester.enterText(name, '');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final save = find.text('保存修改');
    final cancel = find.text('取消');
    void visible(Finder target) {
      final rect = tester.getRect(target);
      expect(rect.bottom, lessThanOrEqualTo(340));
      expect(rect.top, greaterThanOrEqualTo(24));
      expect(target.hitTestable(), findsOneWidget);
    }

    visible(save);
    visible(cancel);
    await _tapAndWait(tester, save);
    visible(find.text('请输入任务名'));
    visible(name);
    await tester.enterText(name, '整理玩具');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(points, '2000');
    await _tapAndWait(tester, save);
    visible(find.text('积分需在 1-1000 之间'));
    visible(points);
    visible(save);
    visible(cancel);
    await _tapAndWait(tester, cancel);
    await _waitUntil(tester, () => find.byType(TextField).evaluate().isEmpty);
    expect(find.byType(TextField), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  test('昵称碰到编号标签时，选人和回执仍能逐一对应全名、缩写和真实编号', () {
    const long = '小星星爱唱歌';
    const members = [
      FamilyMemberViewData(id: 2, nickname: '小雨', role: 'child'),
      FamilyMemberViewData(id: 5, nickname: '小雨', role: 'child'),
      FamilyMemberViewData(id: 6, nickname: '小雨 #2', role: 'child'),
      FamilyMemberViewData(id: 7, nickname: '「小雨 #2」 #6', role: 'child'),
      FamilyMemberViewData(id: 8, nickname: '六月 #3', role: 'member'),
      FamilyMemberViewData(id: 9, nickname: long, role: 'child'),
      FamilyMemberViewData(id: 10, nickname: long, role: 'child'),
      FamilyMemberViewData(id: 11, nickname: '小星星… #9', role: 'child'),
    ];
    final labels = [
      for (final member in members) taskRecipientName(members, member.id),
    ];
    expect(labels, [
      '小雨 #2',
      '小雨 #5',
      '「小雨 #2」 #6',
      '「「小雨 #2」 #6」 #7',
      '六月 #3',
      '$long #9',
      '$long #10',
      '「小星星… #9」 #11',
    ]);
    expect(taskRecipientName(members, 6, nickname: '小雨 #2'), labels[2]);
    expect(taskRecipientName(members, 5, nickname: '小雨'), labels[1]);
    expect(taskRecipientName(members, 271), '成员 #271');
  });

  for (final changed in [false, true]) {
    testWidgets('设备时钟快五分钟，服务端核对后只按确认过的最新记录记分，记录变化=$changed', (tester) async {
      final serverNow = DateTime.now().toUtc().subtract(
        const Duration(minutes: 5),
      );
      final recent = [
        {
          'member_id': 7,
          'count': 1,
          'latest_id': 42,
          'expires_at': serverNow
              .add(const Duration(minutes: 2))
              .toIso8601String(),
        },
      ];
      final writes = <RequestOptions>[];
      final api = _Api(
        withPet: true,
        withTwins: true,
        recent: recent,
        onWrite: (request, handler) {
          writes.add(request);
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: 201,
              data: _receipt(7, 1),
            ),
          );
        },
      );
      await _openTasks(tester, api);
      await _tapAndWait(tester, find.text('任务1'));
      await _tapAndWait(tester, find.text('小雨 #7 · 孩子'));
      final before = api.taskReads;
      if (changed) recent.single['latest_id'] = 43;
      final confirm = find.text('再记一次 · 给小雨 #7 记 1 分');
      await _tapAndWait(tester, confirm);
      expect(api.taskReads, greaterThan(before));
      if (changed) {
        expect(writes, isEmpty);
        await _tapAndWait(tester, find.text('已核对更新'));
        expect(writes, isEmpty);
        await _tapAndWait(tester, confirm);
      }
      expect(writes.single.data['member_id'], 7);
      expect(writes.single.data['expected_recent_id'], changed ? 43 : 42);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }

  testWidgets('设备时钟提前触发核对，等待服务器期间换号不提交', (tester) async {
    final writes = <RequestOptions>[];
    final api = _Api(
      withPet: true,
      withTwins: true,
      recent: [
        {
          'member_id': 7,
          'count': 1,
          'latest_id': 42,
          'expires_at': DateTime.now()
              .subtract(const Duration(minutes: 3))
              .toIso8601String(),
        },
      ],
      onWrite: (request, handler) {
        writes.add(request);
        handler.reject(DioException(requestOptions: request));
      },
    );
    await _openTasks(tester, api);
    await _tapAndWait(tester, find.text('任务1'));
    await _tapAndWait(tester, find.text('小雨 #7 · 孩子'));
    final paused = Completer<void>();
    api.dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          if (request.path.endsWith('/tasks') &&
              request.extra['expectedUserId'] == 1) {
            await paused.future;
          }
          handler.next(request);
        },
      ),
    );
    await _tapAndWait(tester, find.text('再记一次 · 给小雨 #7 记 1 分'));
    expect(find.text('正在同步任务…'), findsOneWidget);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeSceneScreen)),
      listen: false,
    );
    (container.read(authServiceProvider) as _Auth).id = 2;
    await container.read(authProvider.notifier).refreshUser();
    paused.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(writes, isEmpty);
    expect(find.byType(TaskCompletionDialog), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('四小时窗口滚动时已打开的选人页跟着清单更新', (tester) async {
    final recent = [
      {
        'member_id': 7,
        'count': 1,
        'latest_id': 42,
        'expires_at': DateTime.now()
            .add(const Duration(seconds: 10))
            .toIso8601String(),
      },
    ];
    final api = _Api(withPet: true, withTwins: true, recent: recent);
    await _openTasks(tester, api);
    await _tapAndWait(tester, find.text('任务1'));
    expect(find.textContaining('近 4 小时已记 1 次'), findsOneWidget);
    recent.clear();
    await tester.pump(const Duration(seconds: 12));
    await tester.pump();
    expect(api.taskReads, 2);
    await _tapAndWait(tester, find.text('小雨 #7 · 孩子'));
    expect(find.textContaining('近 4 小时已记 1 次'), findsNothing);
    expect(find.textContaining('再记一次'), findsNothing);
    expect(find.text('给小雨 #7 记 1 分'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('确认时近四小时次数和分值变化，需要核对更新后才能按新值记录', (tester) async {
    final recent = [
      {
        'member_id': 7,
        'count': 2,
        'latest_id': 42,
        'expires_at': DateTime.now()
            .add(const Duration(seconds: 10))
            .toIso8601String(),
      },
    ];
    final writes = <RequestOptions>[];
    final api = _Api(
      withPet: true,
      withTwins: true,
      recent: recent,
      nextPoints: -5,
      onWrite: (request, handler) {
        writes.add(request);
        handler.resolve(
          Response(
            requestOptions: request,
            statusCode: 201,
            data: _receipt(7, -5),
          ),
        );
      },
    );
    await _openTasks(tester, api);
    await _tapAndWait(tester, find.text('任务1'));
    await _tapAndWait(tester, find.text('小雨 #7 · 孩子'));
    expect(find.text('再记一次 · 给小雨 #7 记 1 分'), findsOneWidget);
    recent.clear();
    await tester.pump(const Duration(seconds: 12));
    await tester.pump();
    expect(find.textContaining('再记一次'), findsNothing);
    expect(find.textContaining('将减少 5'), findsOneWidget);
    await _tapAndWait(tester, find.text('已核对更新'));
    expect(writes, isEmpty);
    await _tapAndWait(tester, find.text('给小雨 #7 记 -5 分'));
    expect(writes.single.data['expected_points'], -5);
    expect(writes.single.data['expected_recent_id'], 0);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('四小时到期后断网，重试同步前不可按旧条件记分', (tester) async {
    final recent = [
      {
        'member_id': 7,
        'count': 1,
        'latest_id': 42,
        'expires_at': DateTime.now()
            .add(const Duration(seconds: 10))
            .toIso8601String(),
      },
    ];
    final api = _Api(withPet: true, withTwins: true, recent: recent);
    await _openTasks(tester, api);
    await _tapAndWait(tester, find.text('任务1'));
    await _tapAndWait(tester, find.text('小雨 #7 · 孩子'));
    api.failNextRead = true;
    recent.clear();
    await tester.pump(const Duration(seconds: 12));
    await tester.pump();
    expect(find.textContaining('给小雨 #7 记'), findsNothing);
    await _tapAndWait(tester, find.text('同步任务失败，点此重试'));
    expect(find.text('已核对更新'), findsOneWidget);
    await _tapAndWait(tester, find.text('已核对更新'));
    expect(find.text('给小雨 #7 记 1 分'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('旧设备断网后任务已删除，清单只提供本人家庭在册成员的只读核对', (tester) async {
    final reads = <RequestOptions>[];
    await _openTasks(
      tester,
      _Api(
        withPet: true,
        withTwins: true,
        taskCount: 0,
        onWrite: (request, handler) {
          reads.add(request);
          if (reads.length == 1) {
            handler.reject(
              DioException(
                requestOptions: request,
                type: DioExceptionType.connectionError,
              ),
            );
            return;
          }
          if (reads.length == 2) {
            handler.resolve(
              Response(requestOptions: request, data: {'receipt': null}),
            );
            return;
          }
          handler.resolve(
            Response(
              requestOptions: request,
              data: {
                'receipt': {
                  ..._receipt(7, 15),
                  'task_is_active': false,
                  'task_title': '旧散步任务',
                },
              },
            ),
          );
        },
      ),
      pending: 'old',
      saved: const {
        'pending_completion_2_9_2_7': 'other-account',
        'pending_completion_1_8_3_7': 'other-family',
        'pending_completion_1_9_4_5': 'former-member',
      },
    );
    await _openOldReceipts(tester);
    expect(find.textContaining('小雨 #7'), findsOneWidget);
    expect(find.textContaining('成员 #5'), findsNothing);
    await _tapAndWait(tester, find.text('核对'));
    expect(find.textContaining('未能核对'), findsOneWidget);
    await _tapAndWait(tester, find.text('核对'));
    expect(find.textContaining('未能核对'), findsOneWidget);
    expect(find.textContaining('用原编号重试'), findsNothing);
    await _tapAndWait(tester, find.text('核对'));
    expect(reads, hasLength(3));
    expect(
      reads.map((r) => r.path),
      everyElement('/api/tasks/1/completions/lookup'),
    );
    expect(reads.map((r) => r.data['submission_id']), everyElement('old'));
    expect(find.textContaining('旧散步任务'), findsOneWidget);
    expect(find.textContaining('任务已删除'), findsOneWidget);
    expect(find.textContaining('另记一次'), findsNothing);
    expect(find.text('+15'), findsNothing);
    await _tapAndWait(tester, find.text('关闭'));
    expect(find.text('核对旧记录'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('pending_completion_1_9_1_7'), isNull);
    expect(prefs.getString('pending_completion_1_9_4_5'), 'former-member');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('打开清单后成员被移除，核对时不再列出或请求他的记录', (tester) async {
    final api = _Api(withPet: true, withTwins: true, taskCount: 0);
    await _openTasks(tester, api, pending: 'old');
    api.twinsLeft = true;
    await _tapAndWait(tester, find.text('核对旧记录'));
    expect(find.textContaining('小雨'), findsNothing);
    expect(find.text('核对'), findsNothing);
    expect(find.text('核对旧记录'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('换号时关闭旧记录弹窗，迟到的回执不会显示在新账号', (tester) async {
    final response = Completer<void>();
    final api = _Api(
      withPet: true,
      withTwins: true,
      taskCount: 0,
      onWrite: (request, handler) async {
        await response.future;
        handler.resolve(
          Response(
            requestOptions: request,
            data: {
              'receipt': {
                ..._receipt(7, 15),
                'task_is_active': false,
                'task_title': '旧账号的任务',
              },
            },
          ),
        );
      },
    );
    await _openTasks(tester, api, pending: 'old');
    await _openOldReceipts(tester);
    await _tapAndWait(tester, find.text('核对'));
    expect(find.text('核对中…'), findsOneWidget);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeSceneScreen)),
      listen: false,
    );
    (container.read(authServiceProvider) as _Auth).id = 2;
    await container.read(authProvider.notifier).refreshUser();
    await tester.pump();
    response.complete();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('旧账号的任务'), findsNothing);
    expect(find.textContaining('小雨 #7'), findsNothing);
    expect(find.text('核对旧记录'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('清单尚未刷新时核对已删除任务也不提供另记', (tester) async {
    await _openTasks(
      tester,
      _Api(
        withPet: true,
        withTwins: true,
        onWrite: (request, handler) {
          expect(request.path, endsWith('/lookup'));
          handler.resolve(
            Response(
              requestOptions: request,
              data: {
                'receipt': {..._receipt(7, 15), 'task_is_active': false},
              },
            ),
          );
        },
      ),
      pending: 'old',
    );
    await _tapAndWait(tester, find.text('任务1'));
    await _tapAndWait(tester, find.text('小雨 #7 · 孩子'));
    await _tapAndWait(tester, find.text('核对上次结果'));
    expect(find.textContaining('已核对上次记录'), findsOneWidget);
    expect(find.textContaining('任务已删除'), findsOneWidget);
    expect(find.text('另记一次'), findsNothing);
    await _tapAndWait(tester, find.byTooltip('关闭打卡'));
    expect(find.text('任务1'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('任务行可分别查看、完成和编辑，普通成员点正文也能选收分人', (tester) async {
    final view = find.bySemanticsLabel(RegExp('^查看任务，任务1，1 分'));
    final complete = find.bySemanticsLabel(RegExp('^完成任务，任务1，1 分'));
    final edit = find.bySemanticsLabel('编辑任务，任务1');
    await _openTasks(tester, _Api(withPet: true), role: 'member');
    expect(edit, findsNothing);
    await _tapAndWait(tester, view);
    expect(find.text('谁完成了任务'), findsOneWidget);
    expect(find.text('任务1'), findsWidgets);
    expect(find.text('编辑任务'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));

    await _openTasks(tester, _Api(withPet: true));
    expect(edit, findsOneWidget);
    expect(tester.getRect(edit).overlaps(tester.getRect(view)), isFalse);
    final right = tester.getRect(complete);
    expect(right.width, greaterThanOrEqualTo(44));
    expect(tester.getRect(view).right, closeTo(right.left, 0.1));
    for (final offset in [-0.5, 0.5]) {
      for (var i = 0; i < 10; i++) {
        await tester.tapAt(right.centerLeft + Offset(offset, 0));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('谁完成了任务'), findsOneWidget);
        expect(find.text('编辑任务'), findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('编号重名时，头像使用原昵称首字，选人和确认展示真实编号', (tester) async {
    await _openTasks(
      tester,
      _Api(withPet: true, withTwins: true, withNumberedName: true),
    );
    await _tapAndWait(tester, find.text('任务1'));
    final target = find.text('「小雨 #7」 #9 · 孩子');
    expect(find.text('小雨 #7 · 孩子'), findsOneWidget);
    expect(target, findsOneWidget);
    expect(find.text('小'), findsNWidgets(3));
    await _tapAndWait(tester, target);
    expect(find.text('给「小雨 #7」 #9 记 1 分'), findsOneWidget);
    expect(find.text('小'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('同名无宠物需主动选人，代记和再记明确确认，到账前不飞星，按实际回执反馈', (tester) async {
    final writes = <RequestOptions>[];
    late RequestInterceptorHandler reply;
    await _openTasks(
      tester,
      _Api(
        withPet: true,
        withTwins: true,
        points: 10,
        recent: [
          {
            'member_id': 7,
            'count': 2,
            'latest_id': 42,
            'expires_at': DateTime.now()
                .toUtc()
                .add(const Duration(hours: 1))
                .toIso8601String(),
          },
        ],
        onWrite: (request, handler) {
          writes.add(request);
          reply = handler;
        },
      ),
    );
    expect(
      find.bySemanticsLabel(RegExp('^查看任务，任务1，10 分.*小雨.*2 次.*我还没做')),
      findsOneWidget,
    );
    await _tapAndWait(tester, find.text('任务1'));
    expect(find.text('谁完成了任务'), findsOneWidget);
    expect(find.textContaining('给家长记'), findsNothing);
    expect(find.text('小雨 #7 · 孩子'), findsOneWidget);
    expect(find.text('小雨 #8 · 孩子'), findsOneWidget);
    expect(find.textContaining('还没有宠物'), findsNWidgets(2));
    expect(find.textContaining('团团'), findsOneWidget);
    await _tapAndWait(tester, find.text('小雨 #7 · 孩子'));
    expect(find.textContaining('家长代小雨 #7'), findsOneWidget);
    expect(find.textContaining('已记 2 次'), findsWidgets);
    expect(writes, isEmpty);
    await _tapAndWait(tester, find.textContaining('再记一次'));
    expect(writes.single.data['member_id'], 7);
    expect(writes.single.data['expected_recent_id'], 42);
    expect(writes.single.data['expected_title'], '任务1');
    expect(writes.single.data['expected_points'], 10);
    expect(find.text('记录中…'), findsOneWidget);
    expect(find.text('+10'), findsNothing);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    reply.resolve(
      Response(
        requestOptions: writes.single,
        statusCode: 201,
        data: _receipt(7, 23),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.text('+23'), findsOneWidget);
    expect(find.text('+10'), findsNothing);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.textContaining('小雨 #7 记了 23 分'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('跨日旧回执只核对，另记需确认后才换编号', (tester) async {
    final writes = <RequestOptions>[];
    await _openTasks(
      tester,
      _Api(
        withPet: true,
        withTwins: true,
        onWrite: (request, handler) {
          writes.add(request);
          final lookup = request.path.endsWith('/lookup');
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: lookup ? 200 : 201,
              data: lookup ? {'receipt': _receipt(7, 15)} : _receipt(7, 1),
            ),
          );
        },
      ),
      pending: 'previous',
    );
    expect(
      find.bySemanticsLabel(RegExp('^查看任务，任务1，1 分.*上次结果待核对')),
      findsOneWidget,
    );
    await _tapAndWait(tester, find.text('任务1'));
    await _tapAndWait(tester, find.text('小雨 #7 · 孩子'));
    expect(find.text('上次结果待核对'), findsOneWidget);
    await _tapAndWait(tester, find.text('核对上次结果'));
    expect(writes.single.path, endsWith('/lookup'));
    expect(writes.single.data['submission_id'], 'previous');
    expect(find.textContaining('已核对上次记录'), findsOneWidget);
    expect(find.text('+15'), findsNothing);
    await _tapAndWait(tester, find.text('另记一次'));
    expect(writes, hasLength(1));
    await _tapAndWait(tester, find.textContaining('给小雨 #7 记 1 分'));
    expect(writes, hasLength(2));
    expect(writes.last.data['submission_id'], isNot('previous'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('本人被拒保留选择，同步其他设备的新记录后重问，断网只核对原编号', (tester) async {
    final requests = <RequestOptions>[];
    await _openTasks(
      tester,
      _Api(
        withPet: true,
        onWrite: (request, handler) {
          requests.add(request);
          void reject(int status, Object detail) => handler.reject(
            DioException(
              requestOptions: request,
              type: DioExceptionType.badResponse,
              response: Response(
                requestOptions: request,
                statusCode: status,
                data: {'detail': detail},
              ),
            ),
          );
          switch (requests.length) {
            case 1:
              reject(403, '暂时没有权限');
            case 2:
              reject(409, {
                'message': '家人也记了这次打卡，请确认',
                'recent': {
                  'member_id': 1,
                  'count': 1,
                  'latest_id': 71,
                  'expires_at': DateTime.now()
                      .toUtc()
                      .add(const Duration(hours: 1))
                      .toIso8601String(),
                },
              });
            case 3:
              handler.reject(
                DioException(
                  requestOptions: request,
                  type: DioExceptionType.receiveTimeout,
                ),
              );
            case 4:
              reject(404, '没有核对接口');
            case 5:
              handler.resolve(
                Response(requestOptions: request, data: {'receipt': null}),
              );
            default:
              handler.resolve(
                Response(
                  requestOptions: request,
                  statusCode: 200,
                  data: _receipt(1, 1),
                ),
              );
          }
        },
      ),
    );
    await _tapAndWait(tester, find.bySemanticsLabel(RegExp('^完成任务，任务1，1 分')));
    await _tapAndWait(tester, find.textContaining('家长（我）'));
    expect(find.textContaining('家长给自己'), findsOneWidget);
    expect(find.textContaining('无需审核'), findsOneWidget);
    await _tapAndWait(tester, find.text('给家长 记 1 分'));
    expect(find.text('暂时没有权限'), findsOneWidget);
    expect(find.text('+1'), findsNothing);
    await _tapAndWait(tester, find.text('给家长 记 1 分'));
    for (final surface in [TaskCompletionDialog, TaskPanelRow]) {
      expect(
        find.descendant(
          of: find.byType(surface),
          matching: find.textContaining('已记 1 次'),
        ),
        findsOneWidget,
      );
    }
    expect(find.text('+1'), findsNothing);
    await _tapAndWait(tester, find.textContaining('再记一次'));
    final pending = requests.last.data['submission_id'];
    expect(requests.last.data['expected_recent_id'], 71);
    expect(find.text('上次结果待核对'), findsOneWidget);
    expect(find.text('+1'), findsNothing);
    await _tapAndWait(tester, find.text('核对上次结果'));
    expect(find.text('上次结果待核对'), findsOneWidget);
    await _tapAndWait(tester, find.text('核对上次结果'));
    expect(
      requests.skip(3).map((r) => r.path),
      everyElement(endsWith('/lookup')),
    );
    expect(find.textContaining('暂未查到上次记录'), findsOneWidget);
    await _tapAndWait(tester, find.textContaining('用原编号重试'));
    expect(requests, hasLength(6));
    expect(
      requests.skip(2).map((r) => r.data['submission_id']),
      everyElement(pending),
    );
    expect(find.text('已核对上次记录'), findsOneWidget);
    expect(find.text('+1'), findsNothing);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('确认期间任务变成扣分，保留选人且必须重新核对', (tester) async {
    final writes = <RequestOptions>[];
    await _openTasks(
      tester,
      _Api(
        withPet: true,
        points: 10,
        onWrite: (request, handler) {
          writes.add(request);
          handler.reject(
            DioException(
              type: DioExceptionType.badResponse,
              requestOptions: request,
              response: Response(
                statusCode: 409,
                requestOptions: request,
                data: {
                  'detail': {
                    'message': '任务已修改，请核对后再确认',
                    'task': {'id': 1, 'title': '擦桌子', 'points': -5},
                  },
                },
              ),
            ),
          );
        },
      ),
    );
    await _tapAndWait(tester, find.text('任务1'));
    await _tapAndWait(tester, find.textContaining('家长（我）'));
    await _tapAndWait(tester, find.text('给家长 记 10 分'));
    expect(writes, hasLength(1));
    expect(find.text('任务已修改，请核对后再确认'), findsOneWidget);
    for (final surface in [TaskCompletionDialog, TaskPanelRow]) {
      expect(
        find.descendant(of: find.byType(surface), matching: find.text('擦桌子')),
        findsOneWidget,
      );
    }
    expect(find.textContaining('将减少 5'), findsOneWidget);
    expect(find.text('+10'), findsNothing);
    await _tapAndWait(tester, find.text('给家长 记 -5 分'));
    expect(writes, hasLength(2));
    expect(writes.last.data['expected_title'], '擦桌子');
    expect(writes.last.data['expected_points'], -5);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('历史零分和扣分本人提交后只展示任务分值，不庆祝', (tester) async {
    for (final points in [-5, 0]) {
      await _openTasks(
        tester,
        _Api(
          withPet: true,
          points: points,
          onWrite: (request, handler) {
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 201,
                data: _receipt(1, points),
              ),
            );
          },
        ),
      );
      await _tapAndWait(tester, find.text('任务1'));
      await _tapAndWait(tester, find.textContaining('家长（我）'));
      expect(
        find.textContaining(points == 0 ? '积分和经验不变' : '将减少 5'),
        findsOneWidget,
      );
      await _tapAndWait(tester, find.text('给家长 记 $points 分'));
      expect(find.text('+$points'), findsNothing);
      expect(find.byIcon(Icons.check_rounded), findsNothing);
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();
      expect(find.text('已为家长 记录，任务分值 $points 分'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    }
  });

  testWidgets('只改名保留负分、零分和正分，且不覆盖其他设备的改分', (tester) async {
    for (final points in [-5, 0, 5]) {
      final writes = <RequestOptions>[];
      await _openTasks(
        tester,
        _Api(
          points: points,
          onWrite: (request, handler) {
            writes.add(request);
            handler.resolve(Response(requestOptions: request, data: {}));
          },
        ),
      );
      await _tapAndWait(tester, find.bySemanticsLabel('编辑任务，任务1'));
      await _waitUntil(
        tester,
        () => find.byType(TextField).evaluate().isNotEmpty,
      );
      expect(
        tester.widget<TextField>(find.byType(TextField).last).controller!.text,
        '$points',
      );
      await tester.enterText(find.byType(TextField).first, '改名');
      await _tapAndWait(tester, find.text('保存修改'));
      expect(writes.single.data, {'title': '改名'});
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    }
  });
  testWidgets('三键导航和宽屏下家庭入口、任务及宠物均可点到', (tester) async {
    SharedPreferences.setMockInitialValues({
      'home_guide_v4_user_1_family_9_skipped': true,
    });
    final view = tester.view;
    view.devicePixelRatio = 1;
    view.padding = const FakeViewPadding(top: 24, bottom: 48);
    view.viewPadding = view.padding;
    addTearDown(view.reset);
    for (final size in const [
      Size(960, 1280),
      Size(411, 914),
      Size(1280, 960),
      Size(914, 411),
      Size(320, 900),
      Size(280, 432),
    ]) {
      view.physicalSize = size;
      final game = await _mountHome(tester, _Api(withPet: true));
      await _waitUntil(tester, () => game.primaryPetRect() != null);
      final usable = Rect.fromLTRB(0, 24, size.width, size.height - 48);
      final origin = tester.getTopLeft(
        find.byType(RiverpodAwareGameWidget<HomeSceneGame>),
      );
      for (final target in [
        game.taskPanelOriginRect(),
        game.familyPhotoRect(),
        game.primaryPetRect(),
      ]) {
        final rect = target!.shift(origin);
        expect(usable.contains(rect.topLeft), isTrue, reason: '$rect in $size');
        expect(
          usable.contains(rect.bottomRight),
          isTrue,
          reason: '$rect in $size',
        );
      }
      final taskCenter = game.taskPanelOriginRect()!.center + origin;
      expect(
        tester.getRect(find.byType(PersonalModeButton)).contains(taskCenter),
        isFalse,
        reason: '任务入口被个人空间挡住 $size',
      );
      await tester.tapAt(taskCenter);
      await _waitUntil(tester, () => find.text('任务清单').evaluate().isNotEmpty);
      expect(find.text('任务清单'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    }
  });

  testWidgets('唯一宠物加载失败时解除引导遮罩，加载恢复后继续当前步骤', (tester) async {
    const key = 'home_guide_v4_user_1_family_9_current_step';
    SharedPreferences.setMockInitialValues({key: 'pet_area'});
    final messenger = tester.binding.defaultBinaryMessenger;
    final image = Completer<ByteData?>();
    var requested = false;
    messenger.setMockMessageHandler('flutter/assets', (message) {
      final path = utf8.decode(Uint8List.sublistView(message!));
      if (path.contains('/pets/grow/dog/')) {
        requested = true;
        return image.future;
      }
      return messenger.delegate.send('flutter/assets', message)!;
    });
    final game = await _mountHome(tester, _Api(withPet: true));
    final entry = find.byType(PersonalModeButton);
    final overlay = find.byType(HomeGuideOverlay);
    await _waitUntil(tester, () => requested);
    expect(requested, isTrue);
    expect(entry, findsOneWidget);
    expect(find.text('跳过引导').hitTestable(), findsOneWidget);
    image.complete(null);
    await _waitUntil(tester, () => game.allPetImagesFailed);
    expect(game.allPetImagesFailed, isTrue);
    expect(entry, findsOneWidget);
    expect(overlay, findsNothing);
    expect((await SharedPreferences.getInstance()).getString(key), 'pet_area');
    messenger.setMockMessageHandler('flutter/assets', null);
    game.replacePetEntries(const [
      HomeScenePetSeed(petId: 24, petType: 'dog', level: 2),
    ]);
    await _waitUntil(tester, () => overlay.evaluate().isNotEmpty);
    expect(overlay, findsOneWidget);
    expect(game.primaryPetId(), 24);
    expect(entry, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('首页任务面板展开时复用内容，翻页和关闭仍响应点击', (tester) async {
    SharedPreferences.setMockInitialValues({
      'home_guide_v4_user_1_family_9_skipped': true,
    });
    final api = _Api();
    final game = await _mountHome(tester, api);
    game.openTaskPanel();
    final title = find.text('任务清单');
    await _waitUntil(tester, () => title.evaluate().isNotEmpty);
    expect(title, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    final initialTitle = tester.widget<Text>(title);
    final initialWidth = tester.getRect(title).width;
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getRect(title).width, greaterThan(initialWidth));
    expect(tester.widget<Text>(title), same(initialTitle));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(find.text('任务1'), findsOneWidget);
    for (final task in ['任务5', '任务9']) {
      await tester.tap(find.bySemanticsLabel('下一页'));
      await tester.pump();
      expect(find.text(task), findsOneWidget);
    }
    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(title, findsNothing);
    game.openTaskPanel();
    await _waitUntil(tester, () => title.evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    expect(title, findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(title, findsNothing);
    expect(find.byType(HomeSceneScreen), findsOneWidget);
    expect(api.taskReads, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
