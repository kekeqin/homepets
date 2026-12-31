import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/companion_day.dart';
import 'package:pickstarpet/screens/personal/goal_detail.dart';
import 'package:pickstarpet/screens/personal/journey_destination.dart';
import 'package:pickstarpet/screens/personal/journey_story.dart';
import 'package:pickstarpet/screens/personal/personal_appearance.dart';
import 'package:pickstarpet/screens/personal/personal_navigation.dart';
import 'package:pickstarpet/screens/personal/personal_theme.dart';
import 'package:pickstarpet/screens/personal/personal_wardrobe.dart';
import 'package:pickstarpet/screens/personal/piglet.dart';
import 'package:pickstarpet/screens/personal/story_illustration.dart';
import 'package:pickstarpet/services/companion_routine.dart';
import 'package:pickstarpet/services/personal_service.dart';

void main() {
  group('跨作息时已打开的弹层', () {
    late DateTime now;

    Future<void> mount(WidgetTester tester, {Widget? body}) async {
      now = DateTime(2026, 12, 31, 21, 59);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            // PersonalAppearance sits above the navigator that owns the sheet.
            builder: (_, child) => PersonalAppearance(
              now: () => now,
              routine: const CompanionRoutine(softNight: true),
              child: child!,
            ),
            home: Scaffold(body: body),
          ),
        ),
      );
    }

    Future<void> overnight(WidgetTester tester, {bool surface = false}) async {
      await tester.pumpAndSettle();
      final sheet = find.byType(BottomSheet);
      final route = ModalRoute.of(tester.element(sheet));
      final background = find
          .descendant(of: sheet, matching: find.byType(Material))
          .first;
      void check(bool night) {
        final context = tester.element(sheet);
        expect(ModalRoute.of(context), same(route));
        final tones = PersonalSurfaces.of(context);
        expect(tones.softNight, night);
        expect(
          tester.widget<Material>(background).color,
          surface ? tones.surface : tones.paper,
        );
      }

      check(false);
      now = DateTime(2026, 12, 31, 22);
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      check(true);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = DateTime(2027, 1, 1, 7);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      check(false);
    }

    testWidgets('旅行地点随主题换色且仍能选中', (tester) async {
      await mount(tester);
      final result = chooseDestination(
        tester.element(find.byType(Scaffold)),
        const CompanionDay({}),
      );
      await overnight(tester);
      await tester.tap(find.text('雨后庭院'));
      await tester.pumpAndSettle();
      expect(await result, 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('目标详情保留卡片底色和打卡操作', (tester) async {
      await mount(tester);
      final result = showGoalDetail(
        tester.element(find.byType(Scaffold)),
        {'title': '喝水', 'target': 2, 'count': 1},
        extended: true,
        canMoveUp: false,
        canMoveDown: false,
      );
      await overnight(tester, surface: true);
      expect(
        tester.widget<BottomSheet>(find.byType(BottomSheet)).showDragHandle,
        isTrue,
      );
      await tester.tap(find.text('打卡一次'));
      await tester.pumpAndSettle();
      expect(await result, 'complete');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('试穿保留当前物品，直到确认才穿戴', (tester) async {
      final home = Provider<AsyncValue<Json>>(
        (_) => const AsyncData({
          'companion_id': 'pig',
          'shop': [
            {
              'id': 'cap',
              'slot': 'head',
              'title': '旅行软帽',
              'price': 8,
              'premium': false,
            },
          ],
          'owned': ['cap'],
          'equipped': [],
          'stars': 2,
        }),
      );
      final equipped = <String>[];
      await mount(
        tester,
        body: SingleChildScrollView(
          child: PersonalWardrobe(
            homeProvider: home,
            shop: false,
            shelf: WardrobeShelf.owned,
            onShelf: (_) {},
            scene: (_, _) => const SizedBox(height: 60),
            onEquip: (item, wear, id) async =>
                equipped.add('$id/${item['id']}/$wear'),
            onRedeem: (_, _, _) async => fail('预览不应兑换'),
            onPay: () async => fail('预览不应打开会员'),
            onStory: (_) async {},
          ),
        ),
      );
      await tester.tap(find.text('旅行软帽'));
      await overnight(tester);
      expect(equipped, isEmpty);
      await tester.tap(find.text('穿戴'));
      await tester.pumpAndSettle();
      expect(equipped, ['pig/cap/true']);
      await tester.pumpWidget(const SizedBox());
    });
  });

  for (final softNight in [false, true]) {
    testWidgets('柔光 $softNight 时底栏与旅行手记的配色和交互', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(320, 568);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      PersonalTab? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: personalTheme(ThemeData(), softNight: softNight),
          home: Scaffold(
            bottomNavigationBar: PersonalNavigation(
              active: PersonalTab.today,
              adopted: true,
              hasFriends: true,
              onChanged: (tab) => selected = tab,
              avatar: const Piglet(size: 30, animate: false, faceOnly: true),
            ),
          ),
        ),
      );
      final context = tester.element(find.byType(Scaffold));
      final colors = PersonalSurfaces(softNight: softNight);
      final bar = find.descendant(
        of: find.byType(PersonalNavigation),
        matching: find.byType(Material),
      );
      expect(
        tester.widget<Material>(bar.first).color,
        softNight ? colors.surface : const Color(0xfffcfffd),
      );
      expect(tester.widget<Text>(find.text('今天')).style!.color, colors.pine);
      await tester.tap(find.byKey(const ValueKey('tab-shop')).hitTestable());
      expect(selected, PersonalTab.shop);

      const day = CompanionDay({'name': '星芽', 'coat': 'peach'});
      final destination = chooseDestination(context, day);
      await tester.pumpAndSettle();
      expect(
        tester.widget<BottomSheet>(find.byType(BottomSheet)).backgroundColor,
        colors.paper,
      );
      await tester.ensureVisible(find.text('雨后庭院'));
      await tester.tap(find.text('雨后庭院'));
      await tester.pumpAndSettle();
      expect(await destination, 0);

      final story = showJourneyStory(
        context,
        {
          'day': '2026-12-31',
          'place': '雨后庭院',
          'title': '透明的叶子',
          'text': '找到了透明的叶子。',
          'keepsake': 'find_0',
          'answers': ['真漂亮', '带回家吧'],
        },
        day: day,
        onRespond: (index) async => {'companion_reply': '好呀！'},
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<Dialog>(find.byType(Dialog)).backgroundColor,
        colors.surface,
      );
      expect(find.byType(StoryIllustration), findsOneWidget);
      final style = tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '带回家吧'))
          .style!;
      expect(style.backgroundColor!.resolve({}), colors.paper);
      expect(style.foregroundColor!.resolve({}), colors.pine);
      final contrast =
          (colors.paper.computeLuminance() + .05) /
          (colors.pine.computeLuminance() + .05);
      expect(contrast, greaterThanOrEqualTo(4.5));
      await tester.ensureVisible(find.text('带回家吧'));
      await tester.tap(find.text('带回家吧'));
      await tester.pumpAndSettle();
      expect(find.text('你说：带回家吧'), findsOneWidget);
      expect(find.text('好呀！'), findsOneWidget);
      await tester.ensureVisible(find.text('合上手记'));
      await tester.tap(find.text('合上手记'));
      await tester.pumpAndSettle();
      await story;
      expect(tester.takeException(), isNull);
    });
  }
}
