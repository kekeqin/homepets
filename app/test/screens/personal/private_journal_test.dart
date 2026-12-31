import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/personal_dialogs.dart';
import 'package:pickstarpet/services/personal_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _JournalServer {
  String? companion = 'original';
  String? key = 'space';
  bool rejectWrite = false;
  final requests = <RequestOptions>[];

  Future<void> open(WidgetTester tester, {String? from = 'original'}) async {
    final dio = Dio();
    addTearDown(dio.close);
    dio.interceptors.add(InterceptorsWrapper(onRequest: respond));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          personalServiceProvider.overrideWithValue(PersonalService(dio)),
        ],
        child: MaterialApp(
          home: PrivateJournal(proof: 'proof', companionId: from),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void respond(RequestOptions request, RequestInterceptorHandler handler) {
    requests.add(request);
    if (request.method == 'GET') {
      handler.resolve(
        Response(
          requestOptions: request,
          statusCode: 200,
          headers: Headers.fromMap({
            if (companion != null) 'X-Companion-Id': [companion!],
            if (key != null) 'X-Journal-Space': [key!],
          }),
          data: <Json>[],
        ),
      );
    } else if (rejectWrite) {
      handler.reject(
        DioException.badResponse(
          requestOptions: request,
          statusCode: 403,
          response: Response(
            requestOptions: request,
            statusCode: 403,
            headers: Headers.fromMap({
              'X-Journal-Conflict': ['companion'],
            }),
          ),
        ),
      );
    } else {
      handler.resolve(
        Response(requestOptions: request, statusCode: 200, data: {'ok': true}),
      );
    }
  }
}

void _expectLocked() {
  expect(find.text('伙伴已更新，请重新打开手记'), findsOneWidget);
  expect(find.byTooltip('清空心情'), findsNothing);
  expect(find.byType(FloatingActionButton), findsNothing);
  expect(find.text('从今天的一次心情开始'), findsNothing);
}

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.text('记心情'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('开心'));
  await tester.pump();
  await tester.tap(find.text('保存'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('原页面没有伙伴标识时，不向服务器读取其他伙伴的手记', (tester) async {
    final server = _JournalServer();
    await server.open(tester, from: null);
    _expectLocked();
    expect(server.requests, isEmpty);
  });

  for (final (companion, key) in <(String?, String?)>[
    ('original', null),
    ('original', '  '),
    (null, 'space'),
    ('replacement', 'space'),
  ]) {
    testWidgets('返回伙伴 $companion 和手记标识 $key 时，无法确认归属就锁住空页', (tester) async {
      final server = _JournalServer()
        ..companion = companion
        ..key = key;
      await server.open(tester);
      _expectLocked();
      expect(server.requests.single.headers['X-Companion-Id'], 'original');
    });
  }

  testWidgets('新空手记可保存，刷新时不能改绑另一本手记', (tester) async {
    final server = _JournalServer();
    await server.open(tester);
    expect(find.text('从今天的一次心情开始'), findsOneWidget);
    server.key = 'replacement';
    await _save(tester);
    _expectLocked();
    expect(server.requests.map((r) => r.method), ['GET', 'POST', 'GET']);
    final sent = server.requests[1].data as Json;
    expect(sent['journal_key'], 'space');
    expect(sent['submission_id'], matches(r'^[0-9a-f]{32}$'));
    expect(server.requests.last.headers['X-Journal-Space'], 'space');
    for (final request in server.requests) {
      expect(request.headers['X-Companion-Id'], 'original');
      expect(request.headers['X-Journal-Proof'], 'proof');
    }
  });

  for (final save in [true, false]) {
    testWidgets('${save ? '保存' : '清空'}时伙伴已更换，锁住原页并提示重新打开', (tester) async {
      final server = _JournalServer();
      await server.open(tester);
      server.rejectWrite = true;
      if (save) {
        await _save(tester);
      } else {
        await tester.tap(find.byTooltip('清空心情'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('确定'));
        await tester.pumpAndSettle();
        expect(server.requests.last.headers['X-Journal-Space'], 'space');
      }
      _expectLocked();
      expect(server.requests, hasLength(2));
      expect(server.requests.last.headers['X-Companion-Id'], 'original');
      expect(server.requests.last.headers['X-Journal-Proof'], 'proof');
    });
  }
}
