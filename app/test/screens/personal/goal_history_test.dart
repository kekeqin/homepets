import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/companion_day.dart';
import 'package:pickstarpet/screens/personal/goal_history.dart';
import 'package:pickstarpet/services/personal_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _day = CompanionDay({
  'day': '2026-12-23',
  'companion_id': 'pet',
  'coat': 'rose',
});

class _History extends Fake implements PersonalService {
  final reads = <String>[];
  final writes = <String>[];
  @override
  Future<Json> readInSpace(
    String companionId,
    String path, {
    required String day,
    Json? query,
  }) async {
    final selected = query!['day'];
    reads.add('$companionId $day $path $selected');
    return {
      'day': selected,
      'goals': [
        {
          'id': 1,
          'title': '喝水',
          'area': '饮食',
          'target': 2,
          'count': 1,
          'done': writes.isNotEmpty,
          'backfilled': writes.isNotEmpty,
        },
        if (selected == '2026-12-23')
          {'id': 2, 'title': '读书', 'area': '阅读', 'done': true},
      ],
      'practices': ['breathing'],
      'journeys': [
        {'id': 1, 'title': '落叶', 'ready': true, 'place': '小院', 'day': selected},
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
    writes.add('$companionId $day $path ${data!['day']}');
    return {'ok': true};
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final areas in [false, true]) {
    testWidgets(areas ? '领域汇总只读取本周已过去的日期' : '补记只写过去当天，不触发今天的奖励与旅行', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _History();
      var refreshed = 0;
      int? story;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [personalServiceProvider.overrideWithValue(api)],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.8)),
              child: child!,
            ),
            home: GoalHistory(
              day: _day,
              areasOnly: areas,
              onRefresh: () async => refreshed++,
              onStory: (trip) async => story = trip['id'],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> press(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      if (areas) {
        expect(api.reads, hasLength(3));
        expect(api.reads.first, 'pet 2026-12-23 /history 2026-12-21');
        expect(find.textContaining('阅读'), findsWidgets);
      } else {
        expect(api.reads, ['pet 2026-12-23 /history 2026-12-23']);
        expect(find.text('补记'), findsNothing);
        expect(find.text('呼吸练习'), findsOneWidget);
        await press('落叶');
        expect(story, 1);
        await press('前一天');
        await press('补记');
        expect(api.writes, isEmpty);
        await press('确定');
        expect(api.writes, ['pet 2026-12-23 /goals/1/backfill 2026-12-22']);
        expect(refreshed, greaterThanOrEqualTo(1));
        expect(find.textContaining('已补记'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
