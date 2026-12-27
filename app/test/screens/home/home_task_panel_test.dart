import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flame_riverpod/flame_riverpod.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/core/api_client.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/screens/family/widgets/family_sprite_slice.dart';
import 'package:pickstarpet/screens/home/game/home_scene_game.dart';
import 'package:pickstarpet/screens/home/game/home_scene_layout.dart';
import 'package:pickstarpet/screens/home/guide/home_guide_overlay.dart';
import 'package:pickstarpet/screens/home/home_scene_screen.dart';
import 'package:pickstarpet/screens/home/task_panel_sprite_catalog.dart';
import 'package:pickstarpet/screens/personal/mode_entry.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends Fake implements AuthService {
  @override
  Future<String?> getSavedToken() async => 'token';

  @override
  Future<DateTime?> getTokenExpiresAt() async => null;

  @override
  Future<User> getMe() async => User(
    id: 1,
    publicId: 'ABC234',
    nickname: '家长',
    role: 'admin',
    familyId: 9,
  );
}

class _Api extends Fake implements ApiClient {
  @override
  final dio = Dio();
  int taskReads = 0;

  _Api({bool withPet = false}) {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          if (request.path.endsWith('/tasks')) taskReads++;
          handler.resolve(
            Response(
              requestOptions: request,
              data: switch (request.path) {
                '/api/families/9' => {
                  'name': '家庭',
                  'members': [
                    if (withPet) {'id': 1, 'nickname': '家长', 'pet_id': 24},
                  ],
                  'pets': [
                    if (withPet)
                      {
                        'id': 24,
                        'owner_id': 1,
                        'family_id': 9,
                        'pet_type': 'dog',
                        'name': '团团',
                        'level': 2,
                        'experience': 101,
                      },
                  ],
                },
                '/api/families/9/tasks' => [
                  for (int i = 1; i <= 9; i++)
                    {'id': i, 'title': '任务$i', 'points': i},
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

Future<HomeSceneGame> _mountHome(WidgetTester tester, _Api api) async {
  final container = ProviderContainer(
    overrides: [
      authServiceProvider.overrideWithValue(_Auth()),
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
      child: const MaterialApp(home: Scaffold(body: HomeSceneScreen())),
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

void main() {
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
    expect(entry, findsNothing);
    expect(overlay, findsNothing);
    image.complete(null);
    await _waitUntil(tester, () => entry.evaluate().isNotEmpty);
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
    expect(entry, findsNothing);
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
