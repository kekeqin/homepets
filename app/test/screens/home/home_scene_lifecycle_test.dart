import 'dart:async';
import 'dart:ui';

import 'package:flame/cache.dart';
import 'package:flame/components.dart'
    show PositionComponent, TextComponent, Vector2;
import 'package:flame/events.dart' show TapCallbacks;
import 'package:flame_riverpod/flame_riverpod.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart'
    show ByteData, CachingAssetBundle, rootBundle;
import 'package:flutter/widgets.dart'
    show Directionality, GlobalKey, SizedBox, Stack;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/screens/home/game/home_scene_game.dart';
import 'package:pickstarpet/screens/home/game/home_scene_layout.dart';
import 'package:pickstarpet/screens/home/game/pet_image_cache.dart';
import 'package:pickstarpet/screens/home/guide/home_guide_controller.dart';
import 'package:pickstarpet/screens/home/home_scene_semantics.dart';
import 'package:pickstarpet/screens/home/task_panel_sprite_catalog.dart';
import 'package:pickstarpet/services/auth_service.dart';

class _NoSession extends Fake implements AuthService {
  @override
  Future<String?> getSavedToken() async => null;
}

class _CountingBundle extends CachingAssetBundle {
  int reads = 0;
  bool failNext = false;
  Completer<ByteData>? pending;

  @override
  Future<ByteData> load(String key) async {
    reads++;
    if (failNext) {
      failNext = false;
      throw StateError('read failed');
    }
    return pending?.future ?? rootBundle.load(key);
  }
}

class _SceneImages extends Images implements PetImageCache {
  _SceneImages() {
    final recorder = PictureRecorder();
    Canvas(recorder).drawColor(const Color(0xFFFFFFFF), BlendMode.src);
    final picture = recorder.endRecording();
    pixel = picture.toImageSync(1, 1);
    picture.dispose();
    addTearDown(pixel.dispose);
  }

  late final Image pixel;
  final poses = <String>[];
  int sceneLoads = 0;
  Completer<void>? pauseDog;
  Completer<void>? pausePortrait;
  bool failDog = false;

  HomeSceneGame game({VoidCallback? onTaskTap}) => HomeSceneGame(
    device: HomeSceneDevice.mobile,
    petImages: this,
    onTaskTap: onTaskTap,
  )..images = this;

  @override
  Future<Image> loadPetImage(String path, Size displayPixels) async {
    if (path.contains('/grow/')) poses.add(path);
    if (path.contains('/dog/')) {
      if (failDog) throw StateError('missing dog image');
      await pauseDog?.future;
    }
    return pixel;
  }

  @override
  Future<Image> load(String fileName, {String? key, String? package}) async {
    sceneLoads++;
    if (fileName == 'scenes/home_wide_tall.webp') await pausePortrait?.future;
    return pixel;
  }

  @override
  void dispose() {}
}

Future<void> _mount(
  WidgetTester tester,
  HomeSceneGame game, {
  int attempts = 24,
  bool showSemantics = false,
}) async {
  await tester.runAsync(() async {
    await HomeSceneLayout.load();
    await HomePetPositions.load();
  });
  final scene = RiverpodAwareGameWidget<HomeSceneGame>(
    key: GlobalKey<RiverpodAwareGameWidgetState<HomeSceneGame>>(),
    game: game,
  );
  final overrides = [authServiceProvider.overrideWithValue(_NoSession())];
  await tester.pumpWidget(ProviderScope(overrides: overrides, child: scene));
  for (var i = 0; i < attempts && game.taskPanelOriginRect() == null; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(game.taskPanelOriginRect(), isNotNull);
  await tester.pump(const Duration(seconds: 2));
  if (showSemantics) {
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(
            children: [
              scene,
              HomeSceneSemantics(game: game),
            ],
          ),
        ),
      ),
    );
  }
}

class _SceneCanvas extends TestRecordingCanvas {
  final clips = <Path>[];
  final paragraphs = <Paragraph>[];

  @override
  void clipPath(Path path, {bool doAntiAlias = true}) => clips.add(path);

  @override
  void drawParagraph(Paragraph paragraph, Offset offset) {
    paragraphs.add(paragraph);
  }
}

// Optional CPU comparison. The test images are one pixel and no frames are
// rasterized, so these are not device frame rates or GPU measurements.
void _benchmark(HomeSceneGame game) {
  final lookups = <int>[];
  final guide = <int>[];
  final reward = <int>[];
  int recordFrames() {
    final timer = Stopwatch()..start();
    for (var frame = 0; frame < 240; frame++) {
      final recorder = PictureRecorder();
      game.update(1 / 60);
      game.render(Canvas(recorder));
      recorder.endRecording().dispose();
    }
    return timer.elapsedMicroseconds;
  }

  for (var round = 0; round < 9; round++) {
    var hits = 0;
    final timer = Stopwatch()..start();
    for (var n = 0; n < 80000; n++) {
      if (game.isHomeGuidePetPulseTarget(1 + n % 8)) hits++;
    }
    lookups.add(timer.elapsedMicroseconds);
    expect(hits, 10000);
    guide.add(recordFrames());
    game.setHomeGuideStep(HomeGuideStep.done);
    game.setHomeGuidePetFrozen(false);
    game.playPetCompletionReaction(message: '谢谢你！', points: 20);
    reward.add(recordFrames());
    game.setHomeGuideStep(HomeGuideStep.petArea);
    game.setHomeGuidePetFrozen(true);
  }
  debugPrint('guide 80000 lookups, microseconds: $lookups');
  debugPrint('guide 240 updates and renders, microseconds: $guide');
  debugPrint('reward 240 updates and renders, microseconds: $reward');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('合并解码前的尺寸变更，复用实际解码高度', () async {
    final bundle = _CountingBundle();
    final cache = PetImageCache(bundle: bundle);
    addTearDown(cache.dispose);
    const path = 'images/pets/grow/cat/baby/sitting.webp';
    final small = cache.loadPetImage(path, const Size(50, 50));
    final wide = cache.loadPetImage(path, const Size(400, 100));
    expect(wide, same(small));
    final image = (await wide)!;
    expect(image.width, greaterThanOrEqualTo(400));
    expect(image.height, greaterThanOrEqualTo(250));
    expect(await cache.loadPetImage(path, const Size(400, 250)), same(image));
    expect(bundle.reads, 1);
  });

  test('高清图片解码失败仍可复用旧图，放大时可重试', () async {
    final bundle = _CountingBundle();
    final cache = PetImageCache(bundle: bundle);
    addTearDown(cache.dispose);
    const path = 'images/pets/grow/cat/baby/sitting.webp';
    const small = Size(100, 100);
    const large = Size(700, 500);
    final initial = cache.loadPetImage(path, small);
    final first = await initial;
    bundle.pending = Completer<ByteData>();
    final upgrade = cache.loadPetImage(path, large);
    final restored = cache.loadPetImage(path, small);
    bundle.pending!.completeError(StateError('upgrade failed'));
    await expectLater(upgrade, throwsStateError);
    expect(restored, same(initial));
    expect(await cache.loadPetImage(path, small), same(first));
    bundle.pending = null;
    final larger = await cache.loadPetImage(path, large);
    expect(larger!.width, greaterThanOrEqualTo(700));
    expect(bundle.reads, 3);
  });

  testWidgets('文件读取超时后新请求不再等待上次读取', (tester) async {
    final bundle = _CountingBundle()..pending = Completer<ByteData>();
    final cache = PetImageCache(bundle: bundle);
    addTearDown(cache.dispose);
    const path = 'images/pets/grow/cat/baby/sitting.webp';
    const size = Size(50, 50);
    final first = cache.loadPetImage(path, size);
    final timeout = expectLater(first, throwsA(isA<TimeoutException>()));
    await tester.pump(const Duration(seconds: 6));
    bundle.failNext = true;
    final second = cache.loadPetImage(path, size);
    bundle.pending!.completeError(StateError('late failure'));
    await expectLater(second, throwsStateError);
    await timeout;
    expect(bundle.reads, 2);
  });

  testWidgets('退出场景会结束读图等待，忽略稍后返回的文件', (tester) async {
    final bundle = _CountingBundle()..pending = Completer<ByteData>();
    final cache = PetImageCache(bundle: bundle);
    const path = 'images/pets/grow/cat/baby/sitting.webp';
    var finished = false;
    final result = cache
        .loadPetImage(path, const Size(50, 50))
        .whenComplete(() => finished = true);
    cache.dispose();
    await tester.pump();
    expect(finished, isTrue);
    bundle.pending!.complete(ByteData(0));
    expect(await result, isNull);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  test('拒绝无法放置宠物的布局', () {
    for (final candidates in [
      [],
      [
        {'centerX': .3, 'centerY': .5, 'placementEnabled': false},
      ],
      [
        {'centerX': .3, 'centerY': .5, 'widthScale': 0},
      ],
      [
        {'centerX': double.infinity, 'centerY': .5},
      ],
    ]) {
      expect(
        () => HomePetPositions.fromJson({'candidates': candidates}),
        throwsFormatException,
      );
    }
  });

  testWidgets('引导期间立即离开，晚到的房间背景不会重新挂载已销毁的页面', (tester) async {
    await tester.runAsync(() async {
      await HomeSceneLayout.load();
      await HomePetPositions.load();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 800);
    addTearDown(tester.view.reset);
    final images = _SceneImages()..pausePortrait = Completer<void>();
    final game = images.game();
    await tester.pumpWidget(
      ProviderScope(
        child: RiverpodAwareGameWidget<HomeSceneGame>(
          key: GlobalKey<RiverpodAwareGameWidgetState<HomeSceneGame>>(),
          game: game,
        ),
      ),
    );
    for (var i = 0; i < 24 && images.sceneLoads == 0; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(images.sceneLoads, 1);
    game.startExitAnimation();
    await tester.pumpWidget(const SizedBox());
    images.pausePortrait!.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(game.taskPanelOriginRect(), isNull);
  });

  testWidgets('场景启动前打开任务面板也只调用一次外部入口', (tester) async {
    var opened = 0;
    final game = _SceneImages().game(onTaskTap: () => opened++)
      ..openTaskPanel()
      ..openTaskPanel();
    await _mount(tester, game);
    expect(opened, 1);
    game.openTaskPanel();
    expect(opened, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('内置面板加载时也能修改任务，能翻到第 3 页并返回', (tester) async {
    await tester.runAsync(() => TaskPanelSpriteCatalog.atlasAsset.load());
    final game = _SceneImages().game()
      ..replaceTaskEntries([
        for (var n = 1; n <= 12; n++)
          HomeSceneTaskSeed(title: '任务$n', points: 10),
      ]);
    await _mount(tester, game);
    game.openTaskPanel();
    game.updateTaskItem(oldTaskLabel: '任务1', newTaskLabel: '改名', points: 99);
    game.removeTaskItem('任务4');
    game.addTaskItem('任务13');
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 150));
    }

    Iterable<TextComponent> labels() =>
        game.world.descendants().whereType<TextComponent>();
    Future<void> turnPage() async {
      final button = labels().singleWhere((label) => label.text.contains('页'));
      final center = button.absoluteCenter;
      await tester.tapAt(Offset(center.x, center.y));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(game.taskPointsOf('改名'), 99);
    expect(labels().map((label) => label.text), containsAll(['改名', '任务5']));
    await turnPage();
    expect(labels().map((label) => label.text), contains('任务6'));
    await turnPage();
    expect(labels().map((label) => label.text), contains('任务13'));
    await turnPage();
    expect(labels().map((label) => label.text), contains('改名'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('内置面板加载中可调整窗口大小和退出场景', (tester) async {
    await tester.runAsync(() => TaskPanelSpriteCatalog.atlasAsset.load());
    final game = _SceneImages().game();
    await _mount(tester, game);
    game.openTaskPanel();
    game.onGameResize(Vector2(410, 830));
    game.startExitAnimation();
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('旧成员的图片最后加载完成时不会覆盖新成员', (tester) async {
    final images = _SceneImages()..pauseDog = Completer<void>();
    final game = images.game();
    await _mount(tester, game);
    game.replacePetEntries(const [HomeScenePetSeed(petId: 1, petType: 'dog')]);
    await tester.pump();
    expect(images.poses, [contains('/dog/')]);
    game.replacePetEntries(const [HomeScenePetSeed(petId: 2, petType: 'cat')]);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(game.primaryPetId(), 2);
    images.pauseDog!.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(game.primaryPetId(), 2);
    expect(game.primaryPetDetailAvatarAssetPath(), contains('/cat/'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('一只宠物图片失败不影响其他入口，下次刷新可补回', (tester) async {
    const pets = [
      HomeScenePetSeed(petId: 1, petType: 'dog'),
      HomeScenePetSeed(petId: 2, petType: 'cat'),
    ];
    final images = _SceneImages()..failDog = true;
    final game = images.game()..replacePetEntries(pets);
    await _mount(tester, game);
    expect(game.primaryPetId(), 2);
    expect(game.allPetImagesFailed, isFalse);
    expect(game.familyPhotoRect(), isNotNull);
    images.failDog = false;
    game.replacePetEntries(pets);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(images.poses.where((p) => p.contains('/dog/')), hasLength(2));
    expect(images.poses.where((p) => p.contains('/cat/')), hasLength(1));
    game.playPetCompletionReaction(petId: 1, message: '重新见面啦');
    await tester.pump(const Duration(seconds: 1));
    final canvas = _SceneCanvas();
    game.render(canvas);
    expect(canvas.paragraphs, hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('宠物图片一直未返回也能打开任务，恢复后可以重试', (tester) async {
    const pets = [HomeScenePetSeed(petId: 1, petType: 'dog')];
    final delayed = Completer<ByteData>();
    final bundle = _CountingBundle()..pending = delayed;
    var opened = 0;
    final game =
        HomeSceneGame(
            device: HomeSceneDevice.mobile,
            petImages: PetImageCache(bundle: bundle),
            onTaskTap: () => opened++,
          )
          ..images = _SceneImages()
          ..replacePetEntries(pets);
    await _mount(tester, game, attempts: 90);
    expect(game.allPetImagesFailed, isTrue);
    await tester.tapAt(game.taskPanelOriginRect()!.center);
    await tester.pump(const Duration(milliseconds: 300));
    expect(opened, 1);

    bundle.pending = null;
    game.replacePetEntries(pets);
    for (var i = 0; i < 60 && game.primaryPetId() == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 50));
    }
    delayed.complete(ByteData(0));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(game.primaryPetId(), 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('新增成员不打断其他宠物正在播放的奖励', (tester) async {
    const dog = HomeScenePetSeed(petId: 1, petType: 'dog');
    final images = _SceneImages();
    final game = images.game()..replacePetEntries(const [dog]);
    await _mount(tester, game);
    game.playPetCompletionReaction(petId: 1, message: '完成了');
    await tester.pump(const Duration(seconds: 1));
    game.replacePetEntries(const [
      dog,
      HomeScenePetSeed(petId: 2, petType: 'cat'),
    ]);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final canvas = _SceneCanvas();
    game.render(canvas);
    expect(canvas.paragraphs, hasLength(2));
    expect(images.poses.where((p) => p.contains('/dog/')), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('长帧越过整个进场时间仍会显示宠物并允许遮罩停帧', (tester) async {
    final game = _SceneImages().game()
      ..replacePetEntries(const [HomeScenePetSeed(petId: 1, petType: 'dog')]);
    await _mount(tester, game);
    game.setSceneCovered(true);
    await tester.pump(const Duration(milliseconds: 50));
    expect(game.primaryPetRect(), isNotNull);
    expect(game.paused, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('宽窄窗口均可点击五个房间入口和八只宠物', (tester) async {
    final view = tester.view;
    view.devicePixelRatio = 1;
    addTearDown(view.reset);
    for (final size in const [
      Size(411, 1000),
      Size(390, 844),
      Size(414, 888),
      Size(924, 2000),
      Size(940, 2000),
      Size(960, 1232),
      Size(914, 363),
    ]) {
      view.physicalSize = size;
      final images = _SceneImages();
      final taps = <String>[];
      final game = HomeSceneGame(
        device: size.width >= 900
            ? HomeSceneDevice.tablet
            : HomeSceneDevice.mobile,
        petImages: images,
        onTaskTap: () => taps.add('任务'),
        onOpenFamily: () => taps.add('家庭'),
        onOpenShop: () => taps.add('商店'),
        onOpenPaywall: () => taps.add('会员'),
        onOpenSettings: () => taps.add('设置'),
        onOpenPetDetail: (id, _) => taps.add('宠物$id'),
      )..images = images;
      game.replacePetEntries([
        for (var id = 1; id <= 8; id++)
          HomeScenePetSeed(petId: id, petType: 'cat', level: 4),
      ]);
      await _mount(tester, game);
      expect(game.primaryPetRect(), isNotNull, reason: '$size');
      for (final object in game.world.children.whereType<PositionComponent>()) {
        if (object is! TapCallbacks ||
            !object.containsLocalPoint(object.size / 2)) {
          continue;
        }
        final bounds = object.toRect();
        final visible = Offset.zero & size;
        expect(
          visible.contains(bounds.topLeft),
          isTrue,
          reason: '$size $bounds',
        );
        expect(
          visible.contains(bounds.bottomRight),
          isTrue,
          reason: '$size $bounds',
        );
        await tester.tapAt(bounds.center);
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(
        taps,
        unorderedEquals([
          '任务',
          '家庭',
          '商店',
          '会员',
          '设置',
          for (var id = 1; id <= 8; id++) '宠物$id',
        ]),
        reason: '$size',
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('快速放大再还原窗口不会应用迟到的放大布局', (tester) async {
    final images = _SceneImages();
    var taps = 0;
    final game = images.game(onTaskTap: () => taps++)
      ..replacePetEntries(const [HomeScenePetSeed(petId: 1, petType: 'dog')]);
    await _mount(tester, game);
    final size = game.size.clone();
    final anchor = game.taskPanelOriginRect()!;
    final visibleCount = game.world.children.length;
    images.pauseDog = Completer<void>();
    game.onGameResize(size * 2);
    await tester.pump();
    expect(images.poses, hasLength(2));
    game.onGameResize(size);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.tapAt(anchor.center * 2);
    await tester.pump(const Duration(milliseconds: 250));
    expect(taps, 0);
    expect(game.world.children, hasLength(visibleCount));
    images.pauseDog!.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(game.taskPanelOriginRect(), anchor);
    await tester.tapAt(anchor.center);
    await tester.pump(const Duration(milliseconds: 250));
    expect(taps, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('转回横屏后迟到的竖屏房间不会改变任务入口', (tester) async {
    final images = _SceneImages();
    final game = images.game();
    await _mount(tester, game);
    final initial = game.size.clone();
    final anchor = game.taskPanelOriginRect();
    images.pausePortrait = Completer<void>();
    game.onGameResize(Vector2(600, 800));
    await tester.pump();
    game.onGameResize(initial);
    await tester.pump();
    images.pausePortrait!.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(game.taskPanelOriginRect(), anchor);
    game.onGameResize(Vector2(600, 800));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(
      game.taskPanelOriginRect(),
      rectMoreOrLessEquals(
        game.debugTaskNoteHomeRect(const Size(600, 800))!,
        epsilon: 0.01,
      ),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('同一只宠物只绘制一次，跨成长阶段才重新加载姿势', (tester) async {
    final images = _SceneImages();
    const cat = HomeScenePetSeed(petId: 1, petType: 'cat', level: 2);
    final game = images.game()..replacePetEntries(const [cat, cat]);
    await _mount(tester, game);
    expect(images.poses, [contains('/cat/growing/')]);
    final sceneLoads = images.sceneLoads;

    game.replacePetEntries(const [
      HomeScenePetSeed(petId: 1, petType: 'cat', level: 3),
    ]);
    await tester.pump();
    expect(images.poses, hasLength(1));
    expect(images.sceneLoads, sceneLoads);

    game.replacePetEntries(const [
      HomeScenePetSeed(petId: 1, petType: 'cat', level: 4),
    ]);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(images.poses.last, contains('/cat/companion/'));
    expect(images.poses, hasLength(2));
    expect(images.sceneLoads, sceneLoads);
    expect(game.primaryPetId(), 1);
    game.replacePetEntries(const []);
    await tester.pump();
    await tester.pump();
    expect(game.primaryPetId(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('宠物引导只突出一只，变更成员后目标同步切换', (tester) async {
    final game = _SceneImages().game()
      ..replacePetEntries([
        for (var id = 1; id <= 8; id++)
          HomeScenePetSeed(petId: id, petType: 'cat', level: 2),
      ])
      ..setHomeGuideStep(HomeGuideStep.petArea)
      ..setHomeGuidePetFrozen(true);
    await _mount(tester, game);
    final targets = [
      for (var id = 1; id <= 8; id++)
        if (game.isHomeGuidePetPulseTarget(id)) id,
    ];
    expect(targets, [game.primaryPetId()]);

    if (const bool.fromEnvironment('BENCH_SCENE')) _benchmark(game);
    game.replacePetEntries(const [HomeScenePetSeed(petId: 9, petType: 'dog')]);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(game.isHomeGuidePetPulseTarget(targets.single), isFalse);
    expect(game.isHomeGuidePetPulseTarget(9), isTrue);
    game.setHomeGuideStep(HomeGuideStep.done);
    expect(game.isHomeGuidePetPulseTarget(9), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('房间里的可点物件各有独立读屏动作，普通点击仍由画布处理', (tester) async {
    final tapped = <String>[];
    final images = _SceneImages();
    final game =
        HomeSceneGame(
            device: HomeSceneDevice.mobile,
            petImages: images,
            onTaskTap: () => tapped.add('任务'),
            onOpenFamily: () => tapped.add('相框'),
            onOpenShop: () => tapped.add('商店'),
            onOpenPaywall: () => tapped.add('会员'),
            onOpenSettings: () => tapped.add('设置'),
            onOpenPetDetail: (id, _) => tapped.add('宠物$id'),
          )
          ..images = images
          ..replacePetEntries(const [
            HomeScenePetSeed(petId: 5, petType: 'cat'),
          ]);
    await _mount(tester, game, showSemantics: true);
    for (final label in [
      '打开任务面板',
      '打开家庭相框',
      '打开星愿屋',
      '查看会员',
      '打开设置',
      '查看宠物，5',
    ]) {
      tester.semantics.tap(find.semantics.byLabel(label));
    }
    expect(tapped, ['任务', '相框', '商店', '会员', '设置', '宠物5']);
    expect(
      tester.getRect(find.bySemanticsLabel('打开家庭相框')),
      game.familyPhotoRect(),
    );
    await tester.tapAt(game.taskPanelOriginRect()!.center);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tapped.last, '任务');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('零分和扣分任务不会在宠物上画出奖励', (tester) async {
    final game = _SceneImages().game()
      ..replacePetEntries(const [HomeScenePetSeed(petId: 1, petType: 'dog')]);
    await _mount(tester, game);
    for (final points in [5, 0, -5]) {
      game.playPetCompletionReaction(message: '已记录', points: points);
      await tester.pump(const Duration(seconds: 1));
      final canvas = _SceneCanvas();
      game.render(canvas);
      expect(canvas.paragraphs, hasLength(points > 0 ? 2 : 0));
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('连续帧复用家具裁剪与不透明奖励文字，替换奖励后文字更新', (tester) async {
    final game = _SceneImages().game()
      ..replacePetEntries(const [HomeScenePetSeed(petId: 1, petType: 'dog')]);
    await _mount(tester, game);
    game.playPetCompletionReaction(message: '完成了');
    await tester.pump(const Duration(seconds: 1));
    final first = _SceneCanvas();
    game.render(first);
    expect(first.clips, isNotEmpty);
    expect(first.paragraphs, hasLength(2));
    await tester.pump(const Duration(milliseconds: 100));
    final next = _SceneCanvas();
    game.render(next);
    expect(next.clips, first.clips);
    expect(next.paragraphs, first.paragraphs);
    game.playPetCompletionReaction(message: '升级啦', leveledUp: true, level: 3);
    await tester.pump(const Duration(seconds: 1));
    final replaced = _SceneCanvas();
    game.render(replaced);
    expect(replaced.paragraphs, hasLength(2));
    expect(replaced.paragraphs, isNot(first.paragraphs));
    await tester.pump(const Duration(seconds: 5));
    final expired = _SceneCanvas();
    game.render(expired);
    expect(expired.paragraphs, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
