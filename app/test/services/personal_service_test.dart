import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/services/personal_service.dart';

DioException _rejection(Object? detail, {int status = 422}) {
  final request = RequestOptions(path: '/api/personal/adopt');
  return DioException(
    requestOptions: request,
    response: Response(
      requestOptions: request,
      statusCode: status,
      data: {'detail': detail},
    ),
  );
}

void main() {
  const family = '👨‍👩‍👧‍👦';
  for (final (field, limit) in [
    (PersonalInput.name, 24),
    (PersonalInput.title, 100),
    (PersonalInput.area, 20),
    (PersonalInput.note, 300),
  ]) {
    test('$field 中文和表情按码点计算，保留组合表情，阻止 NUL', () {
      final exact = '$family🐷${'读' * (limit - 8)}';
      expect(field.maxLength, limit);
      expect(field.error(exact), isNull);
      expect(field.counter(exact), '$limit/$limit');
      expect(field.error('$exact长'), contains('组合表情'));
      expect(field.error('星\u0000芽'), contains('不支持'));
      if (field == PersonalInput.note) {
        expect(field.error(''), isNull);
        expect(field.normalize(' 文字 '), ' 文字 ');
        expect(field.error(' $exact'), isNotNull);
      } else {
        expect(field.error('　\t '), isNotNull);
        expect(field.normalize('\u0085　$exact \t'), exact);
        expect(field.normalize('　\ufeff名字\ufeff '), '\ufeff名字\ufeff');
        expect(field.counter('　$exact '), '$limit/$limit');
        expect(field.error('　$exact '), isNull);
      }
    });
  }
  test('可定位多个字段的错误，忽略无关路径和非 422 状态', () {
    final detail = [
      {
        'loc': ['header', 'name'],
        'type': 'missing',
      },
      {
        'loc': ['body', 'unknown', 'name'],
        'type': 'missing',
      },
      {
        'loc': ['body', 'title'],
        'type': 'string_too_short',
      },
      {
        'loc': ['body', 'note'],
        'type': 'string_pattern_mismatch',
      },
      {
        'loc': ['body', 'area'],
        'type': 'string_too_long',
      },
    ];
    final error = _rejection(detail);
    expect(personalFieldError(error, PersonalInput.name), isNull);
    expect(personalFieldError(error, PersonalInput.title), contains('目标'));
    expect(personalFieldError(error, PersonalInput.note), contains('心情'));
    expect(personalFieldError(error, PersonalInput.area), contains('20'));
    expect(
      personalFieldError(_rejection(detail, status: 409), PersonalInput.note),
      isNull,
    );
  });
  test('422 列表能定位首件小事，不泄露输入内容或返回网络错误', () {
    final error = _rejection([
      {'loc': 'body', 'type': 'missing'},
      {
        'loc': ['body', 'first_goal', 'title'],
        'type': 'string_too_long',
        'input': '私密的内容',
        'msg': 'String should have at most 100 characters',
      },
    ]);
    expect(personalError(error), contains('第一件小事'));
    expect(personalError(error), contains('100'));
    expect(personalError(error), isNot(contains('私密的内容')));
  });

  test('未知 422 给中文填写提示，服务端原有的中文提示和超时提示仍能使用', () {
    for (final detail in [
      null,
      [],
      [null],
      [
        {
          'loc': ['header', 'name'],
        },
      ],
    ]) {
      expect(personalError(_rejection(detail)), contains('检查'));
      expect(personalError(_rejection(detail)), isNot(contains('网络')));
    }
    expect(personalError(_rejection('请检查填写内容')), '请检查填写内容');
    expect(
      personalError(
        DioException(
          requestOptions: RequestOptions(path: '/'),
          type: DioExceptionType.receiveTimeout,
        ),
      ),
      contains('网络'),
    );
    expect(personalError(StateError('本地错误')), '操作未完成，请再试一次。');
  });
}
