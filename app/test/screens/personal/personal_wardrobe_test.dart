import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/outfit_art.dart';
import 'package:pickstarpet/screens/personal/personal_wardrobe.dart';
import 'package:pickstarpet/screens/personal/room_object_art.dart';
import 'package:pickstarpet/services/personal_service.dart';

void main() {
  const items = [
    {
      'id': 'cap',
      'title': '旅行软帽',
      'slot': 'head',
      'price': 8,
      'premium': false,
    },
    {
      'id': 'sea_head',
      'title': '水手帽',
      'slot': 'head',
      'price': 12,
      'premium': true,
    },
    {
      'id': 'cup',
      'title': '陶土茶杯',
      'slot': 'desk',
      'price': 6,
      'premium': false,
    },
    {
      'id': 'find_0',
      'title': '透明的叶子',
      'slot': 'keepsake',
      'price': 0,
      'premium': false,
    },
  ];
  late List<String> actions;
  late List<String?> writeSpaces;
  late void Function(Map<String, dynamic> change) refreshHome;

  Future<void> render(
    WidgetTester tester, {
    int stars = 2,
    bool member = false,
    List<String> owned = const [],
    List<String> equipped = const [],
    String? companionId,
    double scale = 1,
    bool? shop,
  }) async {
    tester.view.physicalSize = const Size(320, 570);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    actions = [];
    writeSpaces = [];
    var shelf = WardrobeShelf.owned;
    final home = <String, dynamic>{
      'shop': items,
      'coat': 'rose',
      'name': '桃桃',
      'day': '2026-12-28',
      'egg': {'count': 0, 'target': 7},
      'goals': [
        {'id': 1, 'title': '喝水', 'weekdays': '1234567'},
        {'id': 2, 'title': '做一次', 'weekdays': ''},
        {'id': 3, 'title': '暂停的目标', 'weekdays': '12', 'paused': true},
        {'id': 4, 'title': '散步', 'weekdays': '12'},
      ],
      'owned': owned,
      'equipped': equipped,
      'premium': member,
      'stars': stars,
      'journeys': <Json>[],
      'companion_id': ?companionId,
    };
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final provider = StateProvider<AsyncValue<Json>>((_) => AsyncData(home));
    refreshHome = (change) => container
        .read(provider.notifier)
        .update((previous) => AsyncData({...previous.requireValue, ...change}));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: StatefulBuilder(
                builder: (context, update) => PersonalWardrobe(
                  homeProvider: provider,
                  shelf: shelf,
                  shop: shop,
                  onCoat: (h, coat) async =>
                      actions.add('${h['companion_id']}/$coat'),
                  onEgg: (h, selection) async =>
                      actions.add('${h['companion_id']}/$selection'),
                  onTravel: () => actions.add('travel'),
                  onShop: () => actions.add('shop'),
                  onShelf: (next) => update(() => shelf = next),
                  scene: (_, _) => const SizedBox(height: 250),
                  onEquip: (item, wear, space) async {
                    actions.add('equip/${item['id']}/$wear');
                    writeSpaces.add(space);
                  },
                  onRedeem: (item, wear, space) async {
                    actions.add('redeem/${item['id']}/$wear');
                    writeSpaces.add(space);
                  },
                  onPay: () async => actions.add('member'),
                  onStory: (_) async => actions.add('story'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> tapLabel(WidgetTester tester, String label) async {
    final result = find.text(label).last;
    await tester.ensureVisible(result);
    await tester.tap(result);
    await tester.pumpAndSettle();
  }

  testWidgets('窄屏大字可从空衣柜进入免费小铺，预览显示还差的星星', (tester) async {
    await render(tester, scale: 2);
    await tapLabel(tester, '逛逛免费小铺');
    await tapLabel(tester, '旅行软帽');
    final short = find.widgetWithText(FilledButton, '还差 6 颗星星');
    await tester.ensureVisible(short);
    expect(tester.widget<FilledButton>(short).onPressed, isNull);
    expect(actions, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('试穿能看清会换下哪件，也可以一次兑换并应用', (tester) async {
    await render(
      tester,
      member: true,
      stars: 12,
      owned: ['cap'],
      equipped: ['cap'],
      companionId: 'first',
    );
    await tapLabel(tester, '主题商店');
    await tapLabel(tester, '水手帽');
    expect(find.text('穿戴后将换下「旅行软帽」，它会留在收藏中。'), findsOneWidget);
    expect(find.text('仅兑换到收藏'), findsOneWidget);
    await tapLabel(tester, '用 12 颗星星兑换并穿戴');
    expect(actions, ['redeem/sea_head/true']);
    expect(writeSpaces, ['first']);
  });

  testWidgets('摆放或仅收藏由本人决定，伙伴更换时关闭旧货架操作', (tester) async {
    await render(tester, stars: 12, companionId: 'first');
    await tapLabel(tester, '逛逛免费小铺');
    await tapLabel(tester, '陶土茶杯');
    expect(find.text('用 6 颗星星兑换并摆放'), findsOneWidget);
    await tapLabel(tester, '仅兑换到收藏');
    expect(actions, ['redeem/cup/false']);
    await tapLabel(tester, '陶土茶杯');
    refreshHome({'companion_id': 'second'});
    await tester.pumpAndSettle();
    expect(find.text('伙伴已更换，请重新选择物品。'), findsOneWidget);
    expect(find.text('用 6 颗星星兑换并摆放'), findsNothing);
    await tapLabel(tester, '返回衣橱');
    expect(writeSpaces, ['first']);
  });

  testWidgets('两地的纪念品在房间尺寸下都有独立图案', (tester) async {
    final drawings = <String>{};
    const size = Size.square(33);
    for (var index = 0; index < 28; index++) {
      final art = RoomObjectArt(id: 'find_$index', size: size.width);
      await tester.pumpWidget(Center(child: art));
      final paint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byWidget(art),
          matching: find.byType(CustomPaint),
        ),
      );
      await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        paint.painter!.paint(Canvas(recorder), size);
        final picture = recorder.endRecording();
        final image = await picture.toImage(33, 33);
        final data = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        final pixels = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        final visible = [
          for (var i = 3; i < pixels.length; i += 4)
            if (pixels[i] > 127) pixels[i],
        ];
        expect(visible.length, greaterThan(65), reason: art.id);
        expect(
          drawings.add(String.fromCharCodes(pixels)),
          isTrue,
          reason: art.id,
        );
        image.dispose();
        picture.dispose();
      });
    }
  });

  test('颈饰在试穿和商品图中具有各自的轮廓', () async {
    Future<Set<int>> silhouette(String item) async {
      const size = Size(82, 52);
      final recorder = ui.PictureRecorder();
      OutfitSwatch(item, 'neck').paint(Canvas(recorder), size);
      final picture = recorder.endRecording();
      final img = await picture.toImage(
        size.width.toInt(),
        size.height.toInt(),
      );
      final bytes = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      final pixels = {
        for (var i = 3; i < bytes.lengthInBytes; i += 4)
          if (bytes.getUint8(i) > 127) i,
      };
      img.dispose();
      picture.dispose();
      return pixels;
    }

    final shapes = <Set<int>>[];
    for (final id in ['scarf', 'rain_neck', 'sea_neck', 'night_neck']) {
      final pixels = await silhouette(id);
      for (final other in shapes) {
        expect(
          pixels.difference(other).length + other.difference(pixels).length,
          greaterThan(70),
          reason: id,
        );
      }
      shapes.add(pixels);
    }
  });

  testWidgets('商店可免费预览配色、查看会员旅程，未确认前不消耗星星', (tester) async {
    await render(tester, shop: true, scale: 2, companionId: 'one', stars: 12);
    expect(find.text('今日推荐'), findsOneWidget);
    expect(find.text('旅行软帽'), findsOneWidget);
    expect(find.text('水手帽'), findsOneWidget);
    expect(find.text('透明的叶子'), findsNothing);
    await tapLabel(tester, '家具');
    expect(find.text('陶土茶杯'), findsOneWidget);
    expect(find.text('旅行软帽'), findsNothing);
    await tapLabel(tester, '配色');
    await tapLabel(tester, '奶油白');
    expect(actions, isEmpty);
    await tapLabel(tester, '使用奶油白');
    expect(actions, ['one/cream']);
    await tapLabel(tester, '旅行');
    await tapLabel(tester, '潮汐书屋');
    await tapLabel(tester, '查看会员');
    expect(actions.last, 'member');
    await tapLabel(tester, '雨后庭院');
    await tapLabel(tester, '去今天攒能量');
    expect(actions.last, 'travel');
    expect(tester.takeException(), isNull);
  });

  testWidgets('背包只显示已拥有物品，保留换绑进度，孵出后可随行或休息', (tester) async {
    await render(
      tester,
      shop: false,
      scale: 2,
      owned: ['cap', 'find_0'],
      companionId: 'first',
    );
    expect(find.text('水手帽'), findsNothing);
    expect(find.text('旅行软帽'), findsOneWidget);
    await tapLabel(tester, '纪念品');
    expect(find.text('透明的叶子'), findsOneWidget);
    await tapLabel(tester, '小伙伴');
    expect(find.text('喝水'), findsOneWidget);
    expect(find.text('做一次'), findsNothing);
    expect(find.text('暂停的目标'), findsNothing);
    await tapLabel(tester, '喝水');
    expect(actions, ['first/{goal_id: 1}']);
    refreshHome({
      'egg': {'goal_id': 1, 'count': 3, 'target': 7},
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('3 / 7'), findsOneWidget);
    await tapLabel(tester, '散步');
    expect(actions.last, 'first/{goal_id: 4}');
    refreshHome({
      'egg': {'pet': '团子猫', 'following': false, 'count': 7, 'target': 7},
    });
    await tester.pumpAndSettle();
    expect(find.text('团子猫'), findsOneWidget);
    expect(find.text('喝水'), findsNothing);
    await tapLabel(tester, '一起出发');
    expect(actions.last, 'first/{following: true}');
    refreshHome({
      'egg': {'pet': '团子猫', 'following': true, 'count': 7, 'target': 7},
    });
    await tester.pumpAndSettle();
    await tapLabel(tester, '收起');
    expect(actions.last, 'first/{following: false}');
    expect(tester.takeException(), isNull);
  });

  testWidgets('换号后重置配色预览，不将旧选择保存给新伙伴', (tester) async {
    await render(tester, shop: false, companionId: 'first');
    await tapLabel(tester, '配色');
    await tapLabel(tester, '蜜桃橘');
    expect(find.text('使用蜜桃橘'), findsOneWidget);
    refreshHome({'companion_id': 'second'});
    await tester.pumpAndSettle();
    expect(find.text('使用蜜桃橘'), findsNothing);
    await tapLabel(tester, '逛逛商店');
    expect(actions, ['shop']);
  });

  testWidgets('预览打开期间兑换到账、星星和会员变更时更新操作', (tester) async {
    await render(tester, member: true, stars: 12);
    await tapLabel(tester, '主题商店');
    await tapLabel(tester, '水手帽');
    expect(find.text('用 12 颗星星兑换'), findsOneWidget);
    refreshHome({'stars': 3});
    await tester.pumpAndSettle();
    expect(find.text('还差 9 颗星星'), findsOneWidget);
    refreshHome({'premium': false});
    await tester.pumpAndSettle();
    expect(find.text('查看会员'), findsOneWidget);
    refreshHome({
      'owned': ['sea_head'],
      'equipped': ['sea_head'],
    });
    await tester.pumpAndSettle();
    await tapLabel(tester, '收起');
    expect(actions, ['equip/sea_head/false']);
  });

  testWidgets('主题商店分别处理未开通、已开通、到期仍拥有三种状态', (tester) async {
    await render(tester, stars: 12);
    await tapLabel(tester, '主题商店');
    await tapLabel(tester, '水手帽');
    await tapLabel(tester, '查看会员');
    expect(actions, ['member']);

    await render(tester, member: true, stars: 12);
    await tapLabel(tester, '主题商店');
    await tapLabel(tester, '水手帽');
    await tapLabel(tester, '用 12 颗星星兑换');
    expect(actions, ['redeem/sea_head/false']);

    await render(tester, owned: ['sea_head'], equipped: ['sea_head']);
    expect(find.text('已穿戴'), findsOneWidget);
    await tapLabel(tester, '水手帽');
    await tapLabel(tester, '收起');
    expect(actions, ['equip/sea_head/false']);
  });

  testWidgets('收藏按衣物、家具和纪念品筛选，换一家小铺时重新展示全部货品', (tester) async {
    await render(tester, scale: 2, owned: ['sea_head', 'cup', 'find_0']);
    refreshHome({
      'discoveries': {
        'find_0': {'day': '2026-11-24', 'place': '雨后庭院', 'answer': 1},
      },
    });
    await tester.pumpAndSettle();
    await tapLabel(tester, '全部物品');
    await tapLabel(tester, '衣物');
    expect(find.text('水手帽'), findsOneWidget);
    expect(find.text('陶土茶杯'), findsNothing);
    expect(find.text('透明的叶子'), findsNothing);
    await tapLabel(tester, '水手帽');
    await tapLabel(tester, '穿戴');
    expect(actions, ['equip/sea_head/true']);
    await tapLabel(tester, '衣物');
    await tapLabel(tester, '旅行纪念品');
    await tapLabel(tester, '透明的叶子');
    await tapLabel(tester, '重温发现它的故事');
    expect(actions.last, 'story');
    await tapLabel(tester, '免费小铺');
    expect(find.text('旅行软帽'), findsOneWidget);
    expect(find.text('陶土茶杯'), findsOneWidget);
    expect(find.text('透明的叶子'), findsNothing);
    await tapLabel(tester, '全部物品');
    expect(find.text('旅行纪念品'), findsNothing);
    await tapLabel(tester, '家具');
    await tapLabel(tester, '陶土茶杯');
    await tapLabel(tester, '摆放');
    expect(actions.last, 'equip/cup/true');
    expect(tester.takeException(), isNull);
  });
}
