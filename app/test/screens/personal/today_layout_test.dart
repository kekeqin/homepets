import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/companion_backdrop.dart';
import 'package:pickstarpet/screens/personal/companion_day.dart';
import 'package:pickstarpet/screens/personal/personal_theme.dart';
import 'package:pickstarpet/screens/personal/piglet.dart';
import 'package:pickstarpet/screens/personal/today_view.dart';
import 'package:pickstarpet/services/companion_routine.dart';

const _title = '去窗边伸个懒腰';
const _check = ValueKey('check-1');

class _FixedRoutine extends CompanionRoutine {
  const _FixedRoutine(this.night, {super.softNight});
  final bool night;

  @override
  bool restingAt(DateTime now) => night;
}

CompanionDay _day({
  int count = 0,
  int target = 1,
  int total = 10,
  int energy = 1,
}) => CompanionDay({
  'companion_id': 'pig',
  'day': '2026-12-31',
  'name': '星芽',
  'coat': 'rose',
  'energy': energy,
  'needed': 3,
  'stars': 18,
  'templates': ['多读一页书'],
  'goals': [
    for (var i = 1; i <= total; i++)
      {
        'id': i,
        'title': i == 1 ? _title : '喝水 $i',
        'visible': true,
        'count': count,
        'target': target,
        'done': count == target,
        'can_undo': count > 0,
      },
  ],
});

Future<void> _open(
  WidgetTester tester,
  CompanionDay day, {
  Size size = const Size(390, 844),
  double scale = 1,
  bool night = false,
  bool softNight = false,
  VoidCallback? onCheck,
  VoidCallback? onRelax,
  VoidCallback? onDepart,
  ValueChanged<String>? onAdd,
  ValueChanged<int>? onStory,
  EdgeInsets padding = const EdgeInsets.only(top: 35),
  GoalFeedback? feedback,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final routine = _FixedRoutine(night, softNight: softNight);
  await tester.pumpWidget(
    MaterialApp(
      theme: personalTheme(
        ThemeData(),
        softNight: routine.softNightAt(DateTime.now()),
      ),
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          disableAnimations: true,
          textScaler: TextScaler.linear(scale),
          padding: padding,
          viewPadding: padding,
        ),
        child: Scaffold(
          body: TodayView(
            day: day,
            routine: routine,
            feedback: feedback,
            reaction: '',
            onRefresh: () async {},
            onMenu: () {},
            onPet: () {},
            onShop: () {},
            onDepart: onDepart ?? () {},
            onRead: (story) => onStory?.call(story['id'] as int),
            onRelax: onRelax ?? () {},
            onResume: () {},
            onPractice: () {},
            onAdd: (_, period) => onAdd?.call(period),
            onComplete: (_) => onCheck?.call(),
            onDetails: (_, _) {},
            onArrange: (_, _, _) {},
          ),
          bottomNavigationBar: const SizedBox(height: 92),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('横屏大字下柔光只调暗卡片，场景、进度和打卡仍可用', (tester) async {
    var checks = 0;
    for (final (night, softNight) in [
      (false, false),
      (true, false),
      (true, true),
      (false, true),
    ]) {
      await _open(
        tester,
        _day(),
        night: night,
        softNight: softNight,
        size: const Size(844, 390),
        scale: 1.6,
        onCheck: () => checks++,
      );
      final backdrop = tester.widget<CompanionBackdrop>(
        find.byType(CompanionBackdrop),
      );
      expect(backdrop.night, night);
      expect(tester.widget<Piglet>(find.byType(Piglet)).coat, 'rose');
      final card = find.ancestor(
        of: find.text(_title),
        matching: find.byType(Material),
      );
      expect(
        tester.widget<Material>(card.first).color,
        night && softNight ? const Color(0xffe5dfd5) : Colors.white,
      );
      final meter = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      final contrast =
          (meter.backgroundColor!.computeLuminance() + .05) /
          (meter.color!.computeLuminance() + .05);
      expect(contrast, greaterThanOrEqualTo(3));
      await tester.tap(find.byKey(_check).hitTestable());
      expect(tester.takeException(), isNull);
    }
    expect(checks, 4);
  });

  testWidgets('小屏庭院的太阳不被余额和房间按钮挡住', (tester) async {
    await _open(tester, _day(), size: const Size(320, 568), scale: 1.6);
    final sky = tester.getRect(find.byType(CompanionBackdrop));
    RenderObject? cursor = tester.renderObject(find.byType(TodayView));
    while (cursor != null && cursor is! RenderRepaintBoundary) {
      cursor = cursor.parent;
    }
    final backdrop = cursor! as RenderRepaintBoundary;
    final data = (await tester.runAsync(() async {
      final image = await backdrop.toImage();
      try {
        return await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      } finally {
        image.dispose();
      }
    }))!;
    var disc = 0;
    for (var y = 0; y < sky.height; y++) {
      for (var x = 0; x < sky.width; x++) {
        if (data.getUint32((y * 320 + x) * 4) == 0xffdf71ff) disc++;
      }
    }
    // The 16px-radius sun has about 790 fully covered pixels before AA.
    expect(disc, greaterThan(700));
  });

  testWidgets('每次新打卡与摸摸独立触发动作，刷新和旋转不会重放', (tester) async {
    final day = _day(total: 1);
    GoalFeedback receipt(int id) => (
      id: id,
      count: 1,
      revision: 1,
      status: ['已完成', '经验 +1'],
      credited: true,
      duration: const Duration(seconds: 4),
    );
    Piglet pet() => tester.widget<Piglet>(find.byType(Piglet));
    await _open(tester, day);
    expect(pet().actionId, isNull);
    final first = receipt(1);
    await _open(tester, day, feedback: first);
    expect(pet().action, PigletAction.celebrate);
    final celebration = pet().actionId;
    expect(celebration, isNotNull);
    await _open(tester, day, feedback: first);
    expect(pet().actionId, celebration);
    await tester.tap(find.byType(Piglet));
    await tester.pump();
    final touch = pet().actionId;
    expect(pet().action, PigletAction.pet);
    expect(touch, isNot(celebration));
    await tester.tap(find.byType(Piglet));
    await tester.pump();
    expect(pet().actionId, isNot(touch));
    await tester.pump(const Duration(seconds: 2));
    expect(pet().actionId, isNull);
    await _open(tester, day, feedback: first);
    expect(pet().actionId, isNull);
    await _open(tester, day, feedback: receipt(1));
    expect(pet().actionId, isNull);
    await _open(tester, day, feedback: first, size: const Size(844, 390));
    expect(pet().actionId, isNull);
    await _open(tester, day, feedback: receipt(2), size: const Size(844, 390));
    expect(pet().action, PigletAction.celebrate);
    expect(pet().actionId, isNot(celebration));
    await _open(tester, day, size: const Size(844, 390));
    expect(pet().actionId, isNull);
  });

  for (final (size, scale) in [
    (const Size(844, 390), 1.0),
    (const Size(844, 390), 1.6),
    (const Size(320, 568), 1.6),
    (const Size(390, 844), 1.0),
  ]) {
    testWidgets('$size 字号 $scale 首屏能做第一件事，也能选轻松日', (tester) async {
      var checks = 0, relax = 0;
      await _open(
        tester,
        _day(),
        size: size,
        scale: scale,
        onCheck: () => checks++,
        onRelax: () => relax++,
      );
      expect(find.byType(Piglet).hitTestable(), findsOneWidget);
      final check = find.byKey(_check);
      expect(check.hitTestable(), findsOneWidget);
      expect(find.text(_title).hitTestable(), findsOneWidget);
      expect(find.text('1 / 3').hitTestable(), findsOneWidget);
      final relaxButton = find.bySemanticsLabel('今天轻松一点');
      expect(relaxButton.hitTestable(), findsOneWidget);
      await tester.tap(check);
      await tester.tap(relaxButton);
      expect((checks, relax), (1, 1));
      final meter = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      final contrast =
          (meter.backgroundColor!.computeLuminance() + .05) /
          (meter.color!.computeLuminance() + .05);
      expect(contrast, greaterThanOrEqualTo(3));
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in const [Size(844, 390), Size(568, 320)]) {
    testWidgets('$size 侧边刘海不挤压星星余额、添加或打卡', (tester) async {
      final day = _day();
      day.home['stars'] = 12345;
      await _open(
        tester,
        day,
        size: size,
        scale: 1.6,
        padding: const EdgeInsets.symmetric(horizontal: 44),
      );
      for (final item in [
        find.byTooltip('自我照顾'),
        find.byType(StarBalance),
        find.byKey(const Key('add-goal')),
        find.byKey(_check),
      ]) {
        expect(tester.getTopLeft(item).dx, greaterThanOrEqualTo(44));
        expect(
          tester.getBottomRight(item).dx,
          lessThanOrEqualTo(size.width - 44),
        );
        expect(item.hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('未完成没有对勾，分次记录的按钮说明还差几次', (tester) async {
    await _open(tester, _day(total: 1));
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    expect(find.text('打卡').hitTestable(), findsOneWidget);
    await _open(tester, _day(total: 1, count: 1, target: 3));
    expect(find.text('1 / 3 次'), findsOneWidget);
    expect(find.text('记 1 次').hitTestable(), findsOneWidget);
    expect(find.bySemanticsLabel('记 1 次，$_title，还差 2 次'), findsOneWidget);
  });

  testWidgets('超窄横屏双倍字号时仍能点击首件多次目标与成长后的出发按钮', (tester) async {
    const size = Size(568, 320);
    final day = _day(count: 1, target: 3);
    day.goals.first['period'] = 'morning';
    await _open(tester, day, size: size, scale: 2);
    expect(find.byKey(_check).hitTestable(), findsOneWidget);
    final grown = _day(count: 1, energy: 3);
    grown.goals.first['revision'] = 2;
    await _open(
      tester,
      grown,
      size: size,
      scale: 2,
      feedback: (
        id: 1,
        count: 1,
        revision: 2,
        status: ['进入成长期', '小伙伴破壳啦', '经验 +1'],
        credited: true,
        duration: const Duration(seconds: 7),
      ),
    );
    expect(find.text('一起出发').hitTestable(), findsOneWidget);
    expect(find.text('撤销').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(844, 390), Size(568, 320), Size(320, 568)]) {
    testWidgets('$size 昨天的故事不挤掉今天上午的小事，仍能分时段添加', (tester) async {
      final day = _day(count: 1, target: 3);
      day.goals.first['period'] = 'morning';
      day.home['journeys'] = [
        {'id': 7, 'day': '2026-12-30', 'ready': true, 'place': '雨后庭院'},
      ];
      final added = <String>[];
      final opened = <int>[];
      await _open(
        tester,
        day,
        size: size,
        scale: 1.6,
        onAdd: added.add,
        onStory: opened.add,
      );
      expect(find.byKey(_check).hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(const Key('add-goal')));
      await tester.tap(find.byTooltip('添加上午的小事'));
      await tester.tap(find.bySemanticsLabel(RegExp('昨天的故事回来了')));
      expect(added, ['anytime', 'morning']);
      expect(opened, [7]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('够能量后出发优先，再做一点由用户自己展开', (tester) async {
    var departures = 0;
    await _open(
      tester,
      _day(total: 1, count: 1, energy: 3),
      onDepart: () => departures++,
    );
    expect(find.text('今天就到这里也很好。'), findsOneWidget);
    expect(find.text('多读一页书'), findsNothing);
    expect(find.byKey(const Key('add-goal')), findsNothing);
    final depart = find.widgetWithText(FilledButton, '一起出发');
    final style = tester.widget<FilledButton>(depart).style!;
    expect(style.backgroundColor!.resolve({}), PersonalPalette.pine);
    await tester.tap(depart);
    expect(departures, 1);
    await tester.tap(find.text('想再做一点'));
    await tester.pumpAndSettle();
    expect(find.text('多读一页书'), findsOneWidget);
    expect(find.byKey(const Key('add-goal')), findsOneWidget);
    await tester.tap(find.text('已完成 1 件'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.undo_rounded), findsOneWidget);
  });
}
