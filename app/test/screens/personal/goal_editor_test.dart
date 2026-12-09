import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/goal_editor.dart';
import 'package:pickstarpet/screens/personal/personal_theme.dart';
import 'package:pickstarpet/services/personal_service.dart';

void main() {
  testWidgets('窄屏大字下直接切换重复频率，选择星期后保存', (tester) async {
    tester.view.physicalSize = const Size(320, 528);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Json? saved;
    await tester.pumpWidget(
      MaterialApp(
        theme: personalTheme(ThemeData(useMaterial3: true)),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.6)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => GoalEditor(
                  title: '喝几口水',
                  weekdays: '2',
                  editing: true,
                  supportsRetry: true,
                  onSave: (value) async => saved = value,
                ),
              ),
              child: const Text('打开目标'),
            ),
          ),
        ),
      ),
    );
    Future<void> press(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await press(find.text('打开目标'));
    final once = find.widgetWithText(ChoiceChip, '做一次');
    final daily = find.widgetWithText(ChoiceChip, '每天');
    final weekly = find.widgetWithText(ChoiceChip, '选择星期');
    expect(once, findsOneWidget);
    expect(daily, findsOneWidget);
    expect(tester.widget<ChoiceChip>(weekly).selected, isTrue);
    await press(daily);
    expect(find.byType(FilterChip), findsNothing);
    await press(weekly);
    await press(find.widgetWithText(FilterChip, '四'));
    await press(find.text('保存修改'));
    expect(saved, {'title': '喝几口水', 'weekdays': '24'});
    expect(tester.takeException(), isNull);
  });
}
