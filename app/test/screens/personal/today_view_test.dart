import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/companion_scene.dart';
import 'package:pickstarpet/screens/personal/personal_navigation.dart';
import 'package:pickstarpet/screens/personal/personal_screen.dart';
import 'package:pickstarpet/screens/personal/today_journey.dart';
import 'package:pickstarpet/screens/personal/today_view.dart';
import 'package:pickstarpet/services/personal_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Home extends Fake implements PersonalService {
  String date = '2026-11-24';
  int total = 1;
  bool paused = false;
  bool backfilled = false;
  bool egg = false;
  bool changedToOnce = false;
  int reads = 0;
  Completer<void>? holdRead;
  bool pausedGoal = false;
  String companion = 'pig';
  Json? trip;
  final done = <int>{};
  final writes = <(String?, String)>[];

  @override
  Future<Json> home() async {
    reads++;
    if (holdRead case final pending?) await pending.future;
    return {
      'adopted': true,
      'companion_id': companion,
      'coat': 'rose',
      'day': date,
      'name': '小满',
      'stars': 12345,
      if (egg) 'egg': {'goal_id': 1, 'count': 3, 'target': 7},
      'paused': paused,
      'needed': 1,
      'energy': done.isEmpty ? 0 : 1,
      'journeys': [if (trip != null) trip],
      'goals': [
        for (var id = 1; id <= total; id++)
          {
            'id': id,
            'title': id == 1 ? '在窗边深呼吸，放松肩膀' : '小事 $id',
            'visible': !pausedGoal,
            if (egg) 'weekdays': changedToOnce ? '' : '1234567',
            if (pausedGoal) 'paused': true,
            'done': done.contains(id),
            'can_undo': done.contains(id),
            if (backfilled && id == 1) ...{
              'backfilled': true,
              'recorded_title': '看一看天空',
              'recorded_area': '休息',
            },
          },
      ],
    };
  }

  @override
  Future<Json> readInSpace(
    String companionId,
    String path, {
    required String day,
    Json? query,
  }) async {
    expect(path, '/history');
    return {
      'day': query!['day'],
      'goals': <Json>[],
      'journeys': <Json>[],
      'practices': <String>[],
    };
  }

  @override
  Future<Json> postInSpace(
    String companionId,
    String path, {
    Json? data,
    String? day,
  }) async {
    writes.add((day, path));
    final parts = path.split('/');
    if (parts[1] == 'goals' && parts.length > 2) {
      final id = int.parse(parts[2]);
      if (parts.last == 'complete') done.add(id);
      if (parts.last == 'undo') done.remove(id);
      if (parts.last == 'resume') pausedGoal = false;
    }
    return {};
  }

  @override
  Future<Json> putInSpace(
    String companionId,
    String path, {
    required String day,
    required Json data,
  }) async {
    writes.add((day, path));
    if (path == '/pause') paused = data['paused'] as bool;
    return {};
  }
}

Future<void> _open(
  WidgetTester tester,
  _Home api,
  Size size, {
  double scale = 1,
  DateTime Function() now = DateTime.now,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  const padding = EdgeInsets.only(top: 24, bottom: 16);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [personalServiceProvider.overrideWithValue(api)],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: true,
            textScaler: TextScaler.linear(scale),
            padding: padding,
            viewPadding: padding,
          ),
          child: child!,
        ),
        home: PersonalScreen(now: now),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

// Scroll by touch so the pinned journey and bottom tabs can block a bad layout.
Future<void> _reveal(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 16 && target.hitTestable().evaluate().isEmpty; i++) {
    await tester.drag(find.byType(TodayView), const Offset(0, -130));
    await tester.pumpAndSettle();
  }
  expect(target.hitTestable(), findsOneWidget);
}

Future<void> _refresh(WidgetTester tester) async {
  final refresh = tester.widget<RefreshIndicator>(
    find.byType(RefreshIndicator),
  );
  await refresh.onRefresh();
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final (size, scale) in [
    (const Size(320, 568), 2.0),
    (const Size(390, 844), 1.0),
    (const Size(540, 1200), 1.0),
  ]) {
    testWidgets('$size 字号 $scale 的首屏可操作，完成最后一件后能出发', (tester) async {
      final api = _Home();
      await _open(tester, api, size, scale: scale);
      expect(find.byTooltip('自我照顾').hitTestable(), findsOneWidget);
      expect(find.byType(StarBalance).hitTestable(), findsOneWidget);
      expect(find.text('0 / 1').hitTestable(), findsOneWidget);
      expect(find.text('今天的小事').hitTestable(), findsOneWidget);
      for (final tab in PersonalTab.values) {
        final item = find.byKey(ValueKey('tab-${tab.name}'));
        if (tab == PersonalTab.friends) {
          expect(item, findsNothing);
          continue;
        }
        expect(item.hitTestable(), findsOneWidget);
        expect(
          tester.getBottomRight(item).dy,
          lessThanOrEqualTo(size.height - 16),
        );
      }
      final check = find.byKey(const Key('check-1'));
      if (scale == 1) expect(check.hitTestable(), findsOneWidget);
      await _reveal(tester, check);
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(api.writes, [(api.date, '/goals/1/complete')]);
      expect(find.text('一起出发').hitTestable(), findsOneWidget);
      expect(check, findsNothing);
      await tester.tap(find.text('一起出发'));
      // The host keeps its progress indicator running until the sheet closes.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('雨后庭院').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('长列表末项可以打卡和撤销，滚动时行程和导航不被盖住', (tester) async {
    final api = _Home()..total = 10;
    await _open(tester, api, const Size(320, 568));
    final check = find.byKey(const Key('check-10'));
    expect(check.hitTestable(), findsNothing);
    await _reveal(tester, check);
    expect(
      tester.getTopLeft(find.byType(TodayJourney)).dy,
      greaterThanOrEqualTo(24),
    );
    expect(find.text('0 / 1').hitTestable(), findsOneWidget);
    expect(find.text('我的').hitTestable(), findsOneWidget);
    await tester.tap(check);
    await tester.pumpAndSettle();
    final completed = find.text('已完成 1 件');
    await _reveal(tester, completed);
    await tester.tap(completed);
    await tester.pumpAndSettle();
    await _reveal(tester, check);
    expect(find.byIcon(Icons.undo_rounded).hitTestable(), findsOneWidget);
    await tester.tap(check);
    await tester.pumpAndSettle();
    expect(api.writes, [
      (api.date, '/goals/10/complete'),
      (api.date, '/goals/10/undo'),
    ]);
    expect(completed, findsNothing);
  });

  testWidgets('滚动中切换横屏，固定行程下方仍能操作目标', (tester) async {
    final api = _Home()..total = 6;
    await _open(tester, api, const Size(320, 568));
    await _reveal(tester, find.byKey(const Key('check-4')));
    tester.view.physicalSize = const Size(568, 320);
    await tester.pumpAndSettle();
    final check = find.byKey(const Key('check-6'));
    await _reveal(tester, check);
    expect(find.text('0 / 1').hitTestable(), findsOneWidget);
    expect(find.text('奖励').hitTestable(), findsOneWidget);
    await tester.tap(check);
    await tester.pumpAndSettle();
    expect(api.writes, [(api.date, '/goals/6/complete')]);
    expect(find.text('一起出发').hitTestable(), findsOneWidget);
  });

  testWidgets('换日重置滚动和已完成折叠状态，新打卡使用新日期', (tester) async {
    final api = _Home()
      ..total = 9
      ..done.add(9);
    await _open(tester, api, const Size(390, 844));
    final completed = find.text('已完成 1 件');
    await _reveal(tester, completed);
    await tester.tap(completed);
    await tester.pumpAndSettle();
    await _reveal(tester, find.text('小事 9'));
    expect(find.byTooltip('自我照顾').hitTestable(), findsNothing);

    api.date = '2026-11-25';
    await _refresh(tester);
    expect(find.byTooltip('自我照顾').hitTestable(), findsOneWidget);
    expect(find.text('小事 9'), findsNothing);
    await tester.tap(find.byKey(const Key('check-1')));
    await tester.pumpAndSettle();
    expect(api.writes, [('2026-11-25', '/goals/1/complete')]);
  });

  testWidgets('首页停在跨年零点立即读取新日期，不等下一分钟', (tester) async {
    var now = DateTime(2026, 12, 31, 23, 59, 54);
    final api = _Home()
      ..date = '2026-12-31'
      ..done.add(1);
    await _open(tester, api, const Size(390, 844), now: () => now);
    expect(find.text('已完成 1 件'), findsOneWidget);
    final reads = api.reads;
    now = DateTime(2027, 1, 1);
    api.date = '2027-01-01';
    api.done.clear();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(api.reads, reads + 1);
    expect(find.text('打卡'), findsOneWidget);
    await tester.tap(find.text('打卡'));
    await tester.pumpAndSettle();
    expect(api.writes, contains(('2027-01-01', '/goals/1/complete')));
  });

  for (final early in [false, true]) {
    testWidgets('跨年查看历史，返回首页只核对一次当天进度，读取中返回 $early', (tester) async {
      var now = DateTime(2026, 12, 31, 23, 59, 48);
      final api = _Home()
        ..date = '2026-12-31'
        ..done.add(1);
      await _open(tester, api, const Size(390, 844), now: () => now);
      await tester.tap(find.byTooltip('自我照顾'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('历史与回顾'));
      await tester.pumpAndSettle();
      expect(find.text('2026年12月31日'), findsOneWidget);
      final before = api.reads;
      now = DateTime(2027, 1, 1);
      api
        ..date = '2027-01-01'
        ..done.clear();
      if (early) api.holdRead = Completer<void>();
      await tester.pump(const Duration(seconds: 12));
      await tester.pump();
      expect(api.reads, before + 1);
      if (!early) await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      api.holdRead?.complete();
      await tester.pumpAndSettle();
      expect(find.text('打卡'), findsOneWidget);
      expect(api.reads, before + 1);
      expect(tester.takeException(), isNull);
    });
  }

  for (final resume in [false, true]) {
    testWidgets('全部目标停留过夜后自动校准，再次编辑和添加都属于新日期，回前台 $resume', (tester) async {
      var now = DateTime(2026, 12, 31, 23, 59, 50);
      final api = _Home()..date = '2026-12-31';
      await _open(tester, api, const Size(390, 844), now: () => now);
      await tester.tap(find.byKey(const ValueKey('tab-me')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('管理目标'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('管理目标'));
      await tester.pumpAndSettle();
      final before = api.reads;
      if (resume) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      }
      now = DateTime(2027, 1, 1);
      api.date = '2027-01-01';
      api.holdRead = Completer<void>();
      await tester.pump(const Duration(seconds: 10));
      if (resume) {
        expect(api.reads, before);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      await tester.pump();
      await tester.pump();
      expect(api.reads, before + 1);
      final add = find.ancestor(
        of: find.byTooltip('添加目标'),
        matching: find.byType(IconButton),
      );
      expect(tester.widget<IconButton>(add).onPressed, isNull);
      api.holdRead!.complete();
      await tester.pumpAndSettle();
      await tester.tap(find.text('在窗边深呼吸，放松肩膀'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑目标'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('保存修改'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存修改'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('添加目标'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '今天看看天空');
      await tester.pump();
      await tester.ensureVisible(find.text('加入目标'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('加入目标'));
      await tester.pumpAndSettle();
      expect(api.writes, [
        ('2027-01-01', '/goals/1'),
        ('2027-01-01', '/goals'),
      ]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('全部目标下拉刷新后，添加使用新日期，伙伴更换后旧页不得新建', (tester) async {
    final api = _Home();
    await _open(tester, api, const Size(390, 844));
    await tester.tap(find.byTooltip('自我照顾'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部目标'));
    await tester.pumpAndSettle();
    api.date = '2026-11-25';
    await _refresh(tester);
    await tester.tap(find.byTooltip('添加目标'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '看看天空');
    await tester.pump();
    await tester.ensureVisible(find.text('加入目标'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入目标'));
    await tester.pumpAndSettle();
    expect(api.writes, contains(('2026-11-25', '/goals')));
    api.companion = 'another';
    await _refresh(tester);
    expect(find.byTooltip('添加目标'), findsNothing);
    expect(find.text('重新加载'), findsOneWidget);
  });

  for (final mine in [false, true]) {
    testWidgets('两个入口都能编辑、归档和恢复暂停的小事，来自我的 $mine', (tester) async {
      final api = _Home()..pausedGoal = true;
      await _open(tester, api, const Size(390, 844));
      if (mine) {
        await tester.tap(find.byKey(const ValueKey('tab-me')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('管理目标'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('管理目标'));
      } else {
        await tester.tap(find.byTooltip('自我照顾'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('全部目标'));
      }
      await tester.pumpAndSettle();
      expect(find.text('全部目标'), findsOneWidget);
      await tester.tap(find.text('在窗边深呼吸，放松肩膀'));
      await tester.pumpAndSettle();
      expect(find.text('编辑目标'), findsOneWidget);
      expect(find.text('归档目标'), findsOneWidget);
      expect(find.text('完成目标'), findsNothing);
      await tester.ensureVisible(find.text('恢复目标'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('恢复目标'));
      await tester.pumpAndSettle();
      expect(api.writes, contains(('2026-11-24', '/goals/1/resume')));
      expect(find.text('每天 · 已暂停'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('已改成单次的小事只显示保留的进度', (tester) async {
    final api = _Home()
      ..egg = true
      ..changedToOnce = true;
    await _open(tester, api, const Size(390, 844));
    await tester.tap(find.text('在窗边深呼吸，放松肩膀'));
    await tester.pumpAndSettle();
    expect(find.textContaining('正在孵蛋'), findsNothing);
    expect(find.textContaining('孵化进度已保留'), findsOneWidget);
  });

  testWidgets('暂停和归档前说明绑定的蛋能保留进度，取消无副作用', (tester) async {
    final api = _Home()..egg = true;
    await _open(tester, api, const Size(390, 844));
    await tester.tap(find.text('在窗边深呼吸，放松肩膀'));
    await tester.pumpAndSettle();
    expect(find.textContaining('孵化进度'), findsOneWidget);
    await tester.ensureVisible(find.text('归档目标'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('归档目标'));
    await tester.pumpAndSettle();
    expect(find.textContaining('换一件小事'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.writes, isEmpty);
  });

  testWidgets('旧服务返回已补记仍可见时，提示归属，不再提供打卡和奖励', (tester) async {
    final api = _Home()..backfilled = true;
    await _open(tester, api, const Size(320, 568), scale: 1.6);
    expect(find.text('打卡'), findsNothing);
    final note = find.textContaining('已补记');
    await _reveal(tester, note);
    await tester.tap(note);
    await tester.pumpAndSettle();
    expect(find.textContaining('补记只更新历史'), findsOneWidget);
    expect(find.textContaining('「看一看天空」· 休息'), findsOneWidget);
    expect(find.text('完成目标'), findsNothing);
    expect(find.text('推迟到明天'), findsNothing);
    expect(api.writes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('暂停时仍能看到隔夜旅行，返回后恢复暂停入口', (tester) async {
    final api = _Home()
      ..paused = true
      ..trip = {
        'id': 7,
        'day': '2026-11-23',
        'place': '潮汐书屋',
        'ready': false,
        'returns_at': DateTime.now()
            .add(const Duration(minutes: 10))
            .toIso8601String(),
      };
    await _open(tester, api, const Size(320, 568), scale: 2);
    expect(find.text('正在去潮汐书屋').hitTestable(), findsOneWidget);
    expect(
      tester.widget<CompanionScene>(find.byType(CompanionScene)).away,
      isTrue,
    );
    expect(find.byKey(const Key('add-goal')), findsNothing);
    await _reveal(tester, find.text('做个放松练习'));
    await _reveal(tester, find.text('结束暂停'));
    api.trip = {...api.trip!, 'ready': true};
    await _refresh(tester);
    expect(find.text('正在去潮汐书屋'), findsNothing);
    expect(find.text('结束暂停').hitTestable(), findsOneWidget);
    expect(find.text('一起出发'), findsNothing);
    await tester.tap(find.text('结束暂停'));
    await tester.pumpAndSettle();
    expect(api.writes, [(api.date, '/pause')]);
    expect(find.text('0 / 1').hitTestable(), findsOneWidget);
    expect(find.text('结束暂停'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
