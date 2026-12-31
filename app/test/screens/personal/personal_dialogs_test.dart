import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/personal_dialogs.dart';
import 'package:pickstarpet/services/personal_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MoodService extends PersonalService {
  _MoodService() : super(Dio());
  final saved = <Json>[];

  @override
  Future<JournalSnapshot> moods(
    String proof, {
    String? journalKey,
    String? companionId,
  }) async => (entries: <Json>[], key: 'space');

  @override
  Future<void> saveMood(String proof, String companionId, Json entry) async {
    saved.add(entry);
    if (saved.length > 1) return;
    final request = RequestOptions(path: '/moods');
    throw DioException(
      requestOptions: request,
      response: Response(
        requestOptions: request,
        statusCode: 422,
        data: {
          'detail': [
            {
              'loc': ['body', 'note'],
              'type': 'string_too_long',
            },
          ],
        },
      ),
    );
  }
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
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final otp in [false, true]) {
    testWidgets(otp ? '验证码保留数字键盘、自动填写和原先的截断规则' : '自建领域的按钮和键盘都校验长度，允许修正', (
      tester,
    ) async {
      String? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  saved = otp
                      ? await askText(context, '验证码', max: 8, oneTimeCode: true)
                      : await askText(
                          context,
                          '自建领域',
                          field: PersonalInput.area,
                        );
                },
                child: const Text('填写'),
              ),
            ),
          ),
        ),
      );
      await _tap(tester, '填写');
      final field = find.byType(TextField);
      if (otp) {
        final text = tester.widget<TextField>(field);
        expect(text.autofillHints, [AutofillHints.oneTimeCode]);
        expect(text.keyboardType, TextInputType.number);
        await tester.enterText(field, '012345678');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(saved, '01234567');
        return;
      }
      for (final invalid in ['  ', '读\u0000书', '字' * 21, family * 3]) {
        await tester.enterText(field, invalid);
        await tester.pumpAndSettle();
        expect(find.text(invalid), findsOneWidget);
        expect(
          tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNull,
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(saved, isNull);
      }
      expect(find.text('21/20'), findsOneWidget);
      final exact = family * 2 + '阅读' * 3;
      await tester.enterText(field, ' $exact ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(saved, exact);
    });
  }
  testWidgets('小屏大字写心情，保留首尾空白，超限不发请求，422 后继续编辑', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = _MoodService();
    addTearDown(service.dio.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(service)],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: const PrivateJournal(proof: 'owner-proof', companionId: 'pig'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, '记心情');
    await _tap(tester, '期待');
    final field = find.byType(TextFormField);
    final save = find.widgetWithText(FilledButton, '保存');
    for (final invalid in ['星\u0000星', '字' * 301, family * 43]) {
      await tester.enterText(field, invalid);
      await tester.pumpAndSettle();
      expect(find.text(invalid), findsOneWidget);
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
    }
    expect(find.text('301/300'), findsOneWidget);
    expect(find.textContaining('组合表情'), findsOneWidget);
    expect(service.saved, isEmpty);
    final exact = '  ${family * 42}真好  ';
    await tester.enterText(field, exact);
    await tester.pumpAndSettle();
    expect(find.text('300/300'), findsOneWidget);
    await _tap(tester, '保存');
    expect(service.saved.single['note'], exact);
    expect(find.textContaining('心情留言最多'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await _tap(tester, '继续写心情');
    expect(find.text(exact), findsOneWidget);
    expect(find.textContaining('心情留言最多'), findsOneWidget);
    await tester.enterText(field, '  好  ');
    await tester.pumpAndSettle();
    expect(find.textContaining('心情留言最多'), findsNothing);
    await _tap(tester, '保存');
    expect(service.saved.last['note'], '  好  ');
    expect(service.saved.last['mood'], '期待');
    expect(
      service.saved.last['submission_id'],
      isNot(service.saved.first['submission_id']),
    );
    expect(tester.takeException(), isNull);
  });
}
