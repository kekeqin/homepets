import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/companion_backdrop.dart';
import 'package:pickstarpet/screens/personal/companion_day.dart';
import 'package:pickstarpet/screens/personal/journey_destination.dart';
import 'package:pickstarpet/screens/personal/piglet.dart';

void main() {
  for (final member in [false, true]) {
    testWidgets('目的地在窄屏大字可滚动，选择结果交给首页处理会员资格（会员 $member）', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final day = CompanionDay({
        'premium': member,
        'coat': 'cream',
        'journeys': member
            ? [
                {'id': 1},
              ]
            : [],
      });
      final results = <int?>[];
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: true,
              textScaler: const TextScaler.linear(2),
            ),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async =>
                    results.add(await chooseDestination(context, day)),
                child: const Text('出发'),
              ),
            ),
          ),
        ),
      );
      for (final label in ['取消', '雨后庭院', '潮汐书屋']) {
        await tester.tap(find.text('出发'));
        await tester.pumpAndSettle();
        expect(find.text('今天去哪里？'), findsOneWidget);
        expect(find.textContaining(member ? '30 分钟' : '马上回来'), findsOneWidget);
        expect(find.text('主题会员'), findsOneWidget);
        expect(
          find.byIcon(Icons.lock_outline_rounded),
          member ? findsNothing : findsOneWidget,
        );
        expect(tester.widget<Piglet>(find.byType(Piglet)).coat, 'cream');
        expect(
          tester
              .widgetList<CompanionBackdrop>(find.byType(CompanionBackdrop))
              .map((scene) => scene.place),
          ['courtyard', 'bookshop'],
        );
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      expect(results, [null, 0, 1]);
    });
  }
}
