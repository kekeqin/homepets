import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/companion_day.dart';
import 'package:pickstarpet/screens/personal/my_companion.dart';

void main() {
  testWidgets('成长页按发现次数说明偏好，不把回答的占比画成能力进度', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Future<void> render(int times) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              textScaler: TextScaler.linear(2),
              disableAnimations: true,
            ),
            child: GrowthOverview(
              day: CompanionDay({
                'name': '星芽',
                'traits': {'细心': 1, if (times > 1) '好奇': times - 1},
                'preferences': [
                  for (var index = 1; index <= times; index++) '第 $index 次旅行',
                ],
                'shop': [],
                'places': [],
              }),
              onStory: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('细心'));
      await tester.pumpAndSettle();
      expect(find.textContaining('共 $times 次发现'), findsOneWidget);
      expect(find.text('1 次'), findsNWidgets(times));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);
    }

    await render(1);
    await render(2);
  });
}
