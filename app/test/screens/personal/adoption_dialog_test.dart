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
