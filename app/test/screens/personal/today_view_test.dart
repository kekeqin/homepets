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
  Json? trip;
  final done = <int>{};
  final writes = <(String?, String)>[];

  @override
  Future<Json> home() async => {
    'adopted': true,
    'companion_id': 'pig',
    'coat': 'rose',
    'day': date,
    'name': '小满',
    'stars': 12345,
    'paused': paused,
    'needed': 1,
    'energy': done.isEmpty ? 0 : 1,
    'journeys': [if (trip != null) trip],
    'goals': [
      for (var id = 1; id <= total; id++)
        {
          'id': id,
          'title': id == 1 ? '在窗边深呼吸，放松肩膀' : '小事 $id',
          'visible': true,
          'done': done.contains(id),
          'can_undo': done.contains(id),
        },
    ],
  };

  @override
  Future<Json> postInSpace(
    String companionId,
    String path, {
    Json? data,
    String? day,
  }) async {
    writes.add((day, path));
    final parts = path.split('/');
    if (parts[1] == 'goals') {
      final id = int.parse(parts[2]);
      if (parts.last == 'complete') done.add(id);
      if (parts.last == 'undo') done.remove(id);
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
        home: const PersonalScreen(),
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
