import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/companion_day.dart';
import 'package:pickstarpet/screens/personal/monthly_postcard.dart';
import 'package:pickstarpet/screens/personal/personal_rewards.dart';
import 'package:pickstarpet/services/personal_service.dart';

class _Board extends Fake implements PersonalService {
  int requests = 0;
  @override
  Future<Json> readInSpace(
    String companionId,
    String path, {
    required String day,
    Json? query,
  }) async {
    expect(path, '/rewards');
    expect(companionId, 'sample');
    expect(day, '2026-12-28');
    return {
      'day': day,
      'enabled': true,
      'months': [],
      'weekly': [],
      'daily': [
        {
          'id': 'goal',
          'title': '完成一件小事',
          'state': requests > 0 ? 'claimed' : 'ready',
          'stars': 1,
          'target': 1,
          'count': 1,
        },
        {
          'id': 'practice',
          'title': '做一次照顾练习',
          'state': 'locked',
          'stars': 1,
          'target': 1,
          'count': 0,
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
    expect(path, '/rewards/claim');
    expect(companionId, 'sample');
    expect(day, '2026-12-28');
    expect(data, {'id': 'goal'});
    requests++;
    return {'ok': true, 'credited': true};
  }
}

class _Seasons extends _Board {
  bool enabled = true;
  int claims = 0;
  Completer<void>? waiting;
  final String date;
  _Seasons(this.date);
  Json month(String key, String name) {
    return {
      'month': key,
      'title': name,
      'days': 14,
      'end': '$key-31',
      'claim_until': '2027-02-14',
      'rewards': [
        for (final i in [1, 7, 14, 21, 28])
          {
            'id': 'month/$key/$i/free',
            'title': '$name第$i天',
            'count': 14,
            'target': i,
            'stars': 1,
            'state': i > 14
                ? 'locked'
                : i == 14
                ? 'ready'
                : 'claimed',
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
  }) async => {
    'day': day,
    'enabled': enabled,
    'months': [month(date.substring(0, 7), '雪夜明信片'), month('2026-12', '冬日暖炉')],
    'weekly': [
      for (final area in ['日常', '学习'])
        {
          'id': 'week/$area',
          'title': area,
          'goals': ['$area的小事'],
          'count': 1,
          'target': 3,
          'stars': 2,
          'state': 'locked',
        },
    ],
    'daily': [
      {
        'id': 'practice',
        'title': '呼吸',
        'count': 0,
        'target': 1,
        'stars': 1,
        'state': 'locked',
      },
    ],
  };
  @override
  Future<Json> putInSpace(
    String companionId,
    String path, {
    required String day,
    required Json data,
  }) async {
    expect(path, '/rewards');
    enabled = data['enabled'] as bool;
    return {};
  }

  @override
  Future<Json> postInSpace(
    String companionId,
    String path, {
    String? day,
    Json? data,
  }) async {
    expect(path, '/rewards/claim');
    expect(data?['id'], 'month/2027-01/14/free');
    claims++;
    await waiting?.future;
    // Simulate a stale board after successful settlement.
    return {'credited': true};
  }
}

void main() {
  Future<void> render(
    WidgetTester tester,
    _Seasons api, {
    double scale = 1,
    ValueChanged<String>? action,
    List<Json>? goals,
    Future<void> Function()? onRefresh,
  }) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              textScaler: TextScaler.linear(scale),
              disableAnimations: scale > 1,
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                key: const PageStorageKey('rewards'),
                padding: const EdgeInsets.all(16),
                child: PersonalRewards(
                  day: CompanionDay({
                    'companion_id': 'sample',
                    'day': api.date,
                    'coat': 'cream',
                    'egg': {'count': 3, 'target': 7, 'goal_id': 1},
                    'goals': ?goals,
                  }),
                  onAction: action ?? (_) {},
                  onRefresh: onRefresh ?? () async {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  for (final (state, change) in <(String, Json?)>[
    ('已归档', null),
    ('已结束', {'finished': true}),
    ('暂停', {'paused': true}),
    ('改成一次', {'weekdays': ''}),
    ('已在新日期归档', {'can_bind_egg': false}),
  ]) {
    testWidgets('孵化目标$state后从奖励直接换一件，显示保留的进度', (tester) async {
      final actions = <String>[];
      await render(
        tester,
        _Seasons('2027-01-09'),
        scale: 2,
        action: actions.add,
        goals: [
          if (change != null)
            {'id': 1, 'title': '喝几口水', 'weekdays': '26', ...change},
          {'id': 2, 'title': '浇花', 'weekdays': '1234567'},
        ],
      );
      expect(find.textContaining('已保留 3 / 7'), findsOneWidget);
      await tap(tester, find.text('换一件小事'));
      expect(actions, ['egg']);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('没有可换绑的小事，直接到全部目标添加或恢复', (tester) async {
    final actions = <String>[];
    await render(
      tester,
      _Seasons('2027-01-09'),
      goals: [],
      action: actions.add,
    );
    expect(find.textContaining('已保留 3 / 7'), findsOneWidget);
    await tap(tester, find.text('添加或恢复重复小事'));
    expect(actions, ['goals']);
  });

  testWidgets('绑定的小事今天没排到但仍有效，无需换绑', (tester) async {
    await render(
      tester,
      _Seasons('2027-01-09'),
      goals: [
        {'id': 1, 'title': '喝几口水', 'weekdays': '2', 'visible': false},
      ],
    );
    expect(find.text('孵化进度 3 / 7'), findsOneWidget);
    expect(find.text('换一件小事'), findsNothing);
  });

  testWidgets('领取请求尚未返回就离开奖励页，结算后仍通知父页同步钱包', (tester) async {
    final api = _Seasons('2027-01-09')..waiting = Completer<void>();
    var refreshes = 0;
    await render(
      tester,
      api,
      onRefresh: () async {
        refreshes++;
      },
    );
    await tap(tester, find.text('雪夜明信片'));
    await tester.tap(find.text('领取'));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(api.claims, 1);
    expect(refreshes, 0);
    api.waiting!.complete();
    await tester.pumpAndSettle();
    expect(refreshes, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('横幅直达本月可领奖励，连点和过时的刷新都不能再领一次', (tester) async {
    final api = _Seasons('2027-01-09');
    await render(tester, api);
    expect(find.text('雪夜明信片第14天'), findsNothing);
    await tap(tester, find.text('雪夜明信片'));
    expect(find.text('领取').hitTestable(), findsOneWidget);
    await tester.tap(find.text('领取'));
    await tester.tap(find.text('领取'));
    await tester.pumpAndSettle();
    expect(api.claims, 1);
    expect(find.text('领取'), findsNothing);
    expect(find.text('雪夜明信片第14天'), findsOneWidget);
    await tap(tester, find.text('雪夜明信片'));
    expect(find.text('雪夜明信片 · 14 天').hitTestable(), findsOneWidget);
  });

  testWidgets('大字可分别跳到上月补领和本月奖励，月活动可关闭再开启', (tester) async {
    final api = _Seasons('2027-01-09');
    await render(tester, api, scale: 2);
    await tap(tester, find.textContaining('上月还有'));
    expect(find.text('冬日暖炉第14天').hitTestable(), findsOneWidget);
    expect(find.text('上月未达成'), findsNWidgets(2));
    expect(find.text('雪夜明信片第14天'), findsNothing);
    await tap(tester, find.text('1 份礼物可领'));
    expect(find.text('雪夜明信片第14天').hitTestable(), findsOneWidget);
    expect(api.claims, 0);
    await tap(tester, find.text('每月活动'));
    expect(api.enabled, isFalse);
    expect(find.text('雪夜明信片'), findsNothing);
    expect(find.textContaining('关闭期间不累计'), findsOneWidget);
    expect(find.textContaining('下月 14 日'), findsOneWidget);
    expect(find.textContaining('已领的礼物保留'), findsOneWidget);
    expect(find.textContaining('上月还有'), findsNothing);
    await tap(tester, find.text('每月活动'));
    expect(api.enabled, isTrue);
    expect(find.text('雪夜明信片'), findsOneWidget);
    expect(find.text('本月已攒满 14 天能量'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('月活动和每周的展开状态与页面滚动位置相互独立，原入口仍可用', (tester) async {
    final actions = <String>[];
    await render(tester, _Seasons('2027-01-09'), action: actions.add);
    await tap(tester, find.text('去做'));
    await tap(tester, find.text('查看').first);
    await tap(tester, find.text('照顾一枚蛋'));
    expect(actions, ['practice', 'weekly', 'egg']);
    await tap(tester, find.text('看看这一周').first);
    expect(find.text('日常的小事'), findsOneWidget);
    expect(find.text('学习的小事'), findsNothing);
    await tap(tester, find.text('雪夜明信片'));
    expect(find.text('日常的小事'), findsOneWidget);
    expect(find.text('学习的小事'), findsNothing);
    expect(find.text('冬日暖炉第14天'), findsNothing);
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scroll.position.pixels, greaterThan(0));
    final saved = PageStorage.of(scroll.context).readState(scroll.context);
    expect(saved, scroll.position.pixels);
    final expansions = tester.widgetList<ExpansionTile>(
      find.byType(ExpansionTile),
    );
    expect(expansions.map((item) => item.key).toSet().length, 4);
    expect(expansions.every((item) => item.key is PageStorageKey), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('月份插画在普通宽度、临界宽度与大字下完整显示', (tester) async {
    for (final (width, scale) in [(358.0, 1.0), (328.0, 1.25), (288.0, 2.0)]) {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: MonthlyPostcard(
                    month: _Seasons('2027-01-09').month('2027-01', '雪夜明信片'),
                    day: const CompanionDay({'coat': 'rose'}),
                    ready: 0,
                    onOpen: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('查看活动奖励'), findsOneWidget);
      expect(find.text('本月已攒满 14 天能量'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('领取后立即同步余额和状态，未完成的探索可以跳到练习', (tester) async {
    final api = _Board();
    var refresh = 0;
    String? action;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PersonalRewards(
                day: const CompanionDay({
                  'companion_id': 'sample',
                  'day': '2026-12-28',
                  'coat': 'rose',
                }),
                onAction: (value) => action = value,
                onRefresh: () async {
                  refresh++;
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('领取'));
    await tester.tap(find.text('领取'));
    await tester.pumpAndSettle();
    expect(api.requests, 1);
    expect(refresh, 1);
    expect(find.text('已领取'), findsOneWidget);
    await tester.tap(find.text('去做'));
    expect(action, 'practice');
  });
}
