import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/companion_profile.dart';

void main() {
  testWidgets('改名保留超长输入，服务端拒绝也能修改后再保存', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final saved = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (dialog) => CompanionProfile(
                  name: '星芽',
                  growth: '长大了',
                  portrait: const SizedBox.shrink(),
                  onRename: (name) async {
                    saved.add(name);
                    if (saved.length > 1) return;
                    final request = RequestOptions(path: '/companion/name');
                    throw DioException(
                      requestOptions: request,
                      response: Response(
                        requestOptions: request,
                        statusCode: 422,
                        data: {
                          'detail': [
                            {
                              'loc': ['body', 'name'],
                              'type': 'string_too_long',
                            },
                          ],
                        },
                      ),
                    );
                  },
                ),
              ),
              child: const Text('成长'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('成长');
    await tap('修改名字');
    final field = find.byType(TextFormField);
    final save = find.widgetWithText(FilledButton, '保存名字');
    for (final invalid in ['   ', '名字\u0000', '星' * 25, '👨‍👩‍👧‍👦' * 4]) {
      await tester.enterText(field, invalid);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      expect(find.text(invalid), findsOneWidget);
    }
    expect(find.text('28/24'), findsOneWidget);
    final exact = '🐷' * 24;
    await tester.enterText(field, '　$exact  ');
    await tester.pumpAndSettle();
    await tap('保存名字');
    expect(saved.single, exact);
    expect(find.text('　$exact  '), findsOneWidget);
    expect(find.textContaining('伙伴名字最多'), findsOneWidget);
    await tester.enterText(field, ' 新星 ');
    await tester.pumpAndSettle();
    expect(find.textContaining('伙伴名字最多'), findsNothing);
    await tap('保存名字');
    expect(saved.last, '新星');
    expect(find.byType(CompanionProfile), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
