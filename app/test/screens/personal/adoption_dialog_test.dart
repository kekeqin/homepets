import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/adoption_dialog.dart';
import 'package:pickstarpet/screens/personal/personal_theme.dart';
import 'package:pickstarpet/screens/personal/piglet.dart';

Future<void> _open(
  WidgetTester tester,
  Future<void> Function(AdoptionChoice) onAdopt, {
  List<String> goals = const ['喝几口水', '让肩膀放松下来', '站起来伸个懒腰'],
  double scale = 1,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: personalTheme(ThemeData()),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: true,
        ),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () => chooseAdoption(
                context,
                goals,
                coat: 'peach',
                onAdopt: onAdopt,
              ),
              child: const Text('开始领养'),
            ),
          ),
        ),
      ),
    ),
  );
  await _tap(tester, '开始领养');
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  const family = '👨‍👩‍👧‍👦';
  testWidgets('领养时完整保留超限输入，小屏大字可修正名字和第一件小事', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final saved = <AdoptionChoice>[];
    await _open(tester, (value) async => saved.add(value), scale: 2);
    final confirm = find.widgetWithText(FilledButton, '确定');
    final name = find.byType(TextFormField).first;
    await tester.enterText(name, family * 4);
    await tester.pumpAndSettle();
    expect(find.text('28/24'), findsOneWidget);
    expect(find.textContaining('组合表情'), findsOneWidget);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    final validName = '星' * 24;
    await tester.enterText(name, '　$validName ');
    await tester.pumpAndSettle();
    expect(find.text('　$validName '), findsOneWidget);
    await _tap(tester, '自己写一件');
    final goal = find.byType(TextFormField).last;
    await tester.enterText(goal, family * 15);
    await tester.pumpAndSettle();
    expect(find.text('105/100'), findsOneWidget);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.enterText(goal, '读\u0000书');
    await tester.pumpAndSettle();
    expect(find.textContaining('不支持'), findsOneWidget);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    final validGoal = family * 14 + '读书';
    await tester.enterText(goal, ' $validGoal ');
    await tester.pumpAndSettle();
    expect(find.text('100/100'), findsOneWidget);
    await _tap(tester, '确定');
    expect(saved.single, (
      name: validName,
      goal: validGoal,
      repeatDaily: false,
    ));
    expect(tester.takeException(), isNull);
  });

  testWidgets('服务端拒绝第一件小事后，保留名字、输入和每天重复，可修改再领养', (tester) async {
    final saved = <AdoptionChoice>[];
    await _open(tester, (value) async {
      saved.add(value);
      if (saved.length != 1) return;
      final request = RequestOptions(path: '/adopt');
      throw DioException(
        requestOptions: request,
        response: Response(
          requestOptions: request,
          statusCode: 422,
          data: {
            'detail': [
              {
                'loc': ['body', 'first_goal', 'title'],
                'type': 'string_too_long',
              },
            ],
          },
        ),
      );
    });
    await tester.enterText(find.byType(TextFormField), ' 团团 ');
    await _tap(tester, '自己写一件');
    await tester.enterText(find.byType(TextFormField).last, '读书');
    await _tap(tester, '每天重复');
    await _tap(tester, '确定');
    expect(find.textContaining('第一件小事最多'), findsOneWidget);
    expect(find.text(' 团团 '), findsOneWidget);
    expect(find.text('读书'), findsOneWidget);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
    await tester.enterText(find.byType(TextFormField).last, '读');
    await tester.pumpAndSettle();
    expect(find.textContaining('第一件小事最多'), findsNothing);
    await _tap(tester, '确定');
    expect(saved.last, (name: '团团', goal: '读', repeatDaily: true));
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('沿用小猪颜色与服务端建议，首件小事可选且默认只做一次', (tester) async {
    final saved = <AdoptionChoice>[];
    await _open(
      tester,
      (value) async => saved.add(value),
      goals: const ['买一枝花', '望向窗外', '读一页书', '走走'],
    );
    expect(tester.widget<Piglet>(find.byType(Piglet)).coat, 'peach');
    expect(find.byType(TextFormField), findsOneWidget);
    expect(find.text('伙伴名字'), findsOneWidget);
    expect(find.text('走走'), findsNothing);
    expect(find.text('每天重复'), findsNothing);
    await _tap(tester, '买一枝花');
    await _tap(tester, '每天重复');
    await _tap(tester, '望向窗外');
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
    expect(saved, isEmpty);
    await _tap(tester, '确定');
    expect(saved.single, (name: '星芽', goal: '望向窗外', repeatDaily: false));
  });

  testWidgets('小屏大字能在键盘上方自写，超时重试保持名字、小事与频率', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final saved = <AdoptionChoice>[];
    await _open(tester, (value) async {
      saved.add(value);
      if (saved.length == 1) {
        throw DioException(
          requestOptions: RequestOptions(path: '/adopt'),
          type: DioExceptionType.receiveTimeout,
        );
      }
    }, scale: 2);
    await tester.enterText(find.byType(TextFormField), '  糯米  ');
    await tester.pumpAndSettle();
    await _tap(tester, '自己写一件');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '确定'))
          .onPressed,
      isNull,
    );
    final custom = find.byType(TextFormField).last;
    await tester.ensureVisible(custom);
    await tester.enterText(custom, ' 和自己说早安 ');
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('确定')).bottom, lessThanOrEqualTo(268));
    await _tap(tester, '每天重复');
    await _tap(tester, '确定');
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(saved.single, (name: '糯米', goal: '和自己说早安', repeatDaily: true));
    expect(find.text('返回首页'), findsOneWidget);
    await _tap(tester, '重试领养');
    expect(saved, hasLength(2));
    expect(saved.last, saved.first);
    expect(tester.takeException(), isNull);
  });

  testWidgets('没有建议也可不设小事，提交期间返回和连点不重复领养', (tester) async {
    final pending = Completer<void>();
    final saved = <AdoptionChoice>[];
    await _open(tester, (value) async {
      saved.add(value);
      await pending.future;
    }, goals: const []);
    await _tap(tester, '自己写一件');
    await tester.enterText(find.byType(TextFormField).last, '读两页书');
    await _tap(tester, '自己写一件');
    await tester.tap(find.text('确定'));
    await tester.tap(find.text('确定'));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(saved.single, (name: '星芽', goal: null, repeatDaily: false));
    expect(find.text('领养中…'), findsOneWidget);
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
  });
}
