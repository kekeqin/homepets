import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/goal_detail.dart';

void main() {
  testWidgets('详情支持进度、撤销、排序，归档必须确认', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => result = await showGoalDetail(
                context,
                {
                  'title': '喝几口水',
                  'weekdays': '135',
                  'count': 1,
                  'target': 3,
                  'can_undo': true,
                  'area': '饮食',
                  'recorded_title': '接一杯水',
                  'recorded_area': '日常',
                  'period': 'morning',
                },
                extended: true,
                canMoveUp: false,
                canMoveDown: true,
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    Future<void> press(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await press('打开');
    expect(find.textContaining('1 / 3'), findsOneWidget);
    expect(find.textContaining('「接一杯水」'), findsOneWidget);
    expect(find.textContaining('日常'), findsOneWidget);
    expect(find.text('下移'), findsOneWidget);
    expect(find.text('跳过今天'), findsOneWidget);
    await press('撤销上一次');
    expect(result, 'undo');
    await press('打开');
    await press('归档目标');
    await press('取消');
    expect(result, 'undo');
    await press('归档目标');
    await press('确定');
    expect(result, 'retire');
    expect(tester.takeException(), isNull);
  });
}
