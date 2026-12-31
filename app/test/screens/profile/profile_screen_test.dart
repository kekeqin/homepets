import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/core/api_client.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/screens/member/member_home_screen.dart';
import 'package:pickstarpet/screens/profile/profile_screen.dart';
import 'package:pickstarpet/services/auth_service.dart';

class _Accounts extends Fake implements AuthService {
  int current = 1;
  int points = 0;
  @override
  Future<String?> getSavedToken() async => null;
  @override
  Future<String> login({required String phone, required String code}) async =>
      'signed-in';
  @override
  Future<User> getMe() async => User(
    id: current,
    familyId: 10 * current,
    publicId: 'ABC234',
    phone: '13800000001',
    nickname: '成员$current',
    role: 'admin',
    points: points,
  );
}

class _Api extends Fake implements ApiClient {
  @override
  final dio = Dio();
}

void main() {
  testWidgets('从家庭打开记录区，历史加载失败可独立重试，积分和宠物进度分别显示', (tester) async {
    final accounts = _Accounts()..points = 42;
    final api = _Api();
    var fail = true;
    api.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          if (request.path.endsWith('/completions') && fail) {
            handler.reject(
              DioException(
                requestOptions: request,
                type: DioExceptionType.connectionError,
              ),
            );
            return;
          }
          handler.resolve(
            Response(
              requestOptions: request,
              data: request.path.endsWith('/pets')
                  ? [
                      {
                        'id': 3,
                        'name': '小兔',
                        'pet_type': 'rabbit',
                        'owner_id': 1,
                        'family_id': 10,
                        'level': 2,
                        'experience': 35,
                        'level_threshold': 60,
                      },
                    ]
                  : [
                      {
                        'task_title': '自己完成',
                        'member_id': 1,
                        'task_points': 5,
                        'status': 'approved',
                      },
                      {
                        'task_title': '家人完成',
                        'member_id': 2,
                        'task_points': 9,
                        'status': 'approved',
                      },
                    ],
            ),
          );
        },
      ),
    );
    final container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWithValue(accounts),
        apiClientProvider.overrideWithValue(api),
      ],
    );
    addTearDown(container.dispose);
    final auth = container.read(authProvider.notifier);
    await tester.pump();
    await auth.login('13800000001', '123456');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ProfileScreen(fromFamily: true)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('我的记录'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
    expect(find.text('35 / 60'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    fail = false;
    await tester.ensureVisible(find.text('重试'));
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('自己完成'), findsOneWidget);
    expect(find.text('家人完成'), findsNothing);
    expect(find.text('+5'), findsOneWidget);
  });

  testWidgets('旧家庭的待确认和未通过记录保留在最近活动，只展示已确认积分', (tester) async {
    final accounts = _Accounts();
    final api = _Api();
    final history = [
      for (final (title, status, points) in [
        ('已确认奖励', 'approved', 12),
        ('已确认扣分', 'approved', -3),
        ('零分记录', 'approved', 0),
        ('等待家长确认的任务', 'pending', 30),
        ('家长未通过的任务', 'rejected', 45),
      ])
        {
          'member_id': 1,
          'task_title': title,
          'status': status,
          'task_points': points,
        },
    ];
    api.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) => handler.resolve(
          Response(
            requestOptions: request,
            data: request.path.endsWith('/completions') ? history : [],
          ),
        ),
      ),
    );
    final container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWithValue(accounts),
        apiClientProvider.overrideWithValue(api),
      ],
    );
    addTearDown(container.dispose);
    final auth = container.read(authProvider.notifier);
    await tester.pump();
    await auth.login('13800000001', '123456');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: MemberHomeScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('最近活动'), 300);

    expect(find.text('等待家长确认的任务'), findsOneWidget);
    expect(find.text('家长未通过的任务'), findsOneWidget);
    expect(find.text('+12'), findsOneWidget);
    expect(find.text('任务分值 -3 分'), findsOneWidget);
    expect(find.text('-3'), findsNothing);
    expect(find.text('零分记录'), findsOneWidget);
    expect(find.text('+0'), findsNothing);
    expect(find.text('不计分'), findsOneWidget);
    expect(find.text('+30'), findsNothing);
    expect(find.text('+45'), findsNothing);
    expect(find.text('待确认'), findsOneWidget);
    expect(find.text('未通过'), findsOneWidget);
  });

  testWidgets('成员主页显示本人任务状态，慢速换号和重试按当前账号加载', (tester) async {
    final accounts = _Accounts();
    final api = _Api();
    final lateReply = Completer<void>();
    final mineRequests = <String>[];
    var failNew = true;
    api.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          final first = request.path.contains('/10/');
          if (first) await lateReply.future;
          if (!first && failNew && request.path.endsWith('/tasks')) {
            handler.reject(
              DioException(
                requestOptions: request,
                type: DioExceptionType.connectionError,
              ),
            );
            return;
          }
          final tasks = request.path.endsWith('/tasks');
          if (request.queryParameters['mine'] == true) {
            mineRequests.add(request.path);
          }
          handler.resolve(
            Response(
              requestOptions: request,
              data: tasks
                  ? [
                      {
                        'id': 1,
                        'title': first ? '旧家庭任务' : '本人的任务',
                        'points': 12,
                        'status': 'completed',
                        'completed_today': true,
                      },
                    ]
                  : [],
            ),
          );
        },
      ),
    );
    final container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWithValue(accounts),
        apiClientProvider.overrideWithValue(api),
      ],
    );
    addTearDown(container.dispose);
    final auth = container.read(authProvider.notifier);
    await tester.pump();
    await auth.login('13800000001', '123456');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: MemberHomeScreen()),
      ),
    );
    await tester.pump();
    accounts.current = 2;
    await auth.login('13800000002', '123456');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    lateReply.complete();
    await tester.pumpAndSettle();
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('旧家庭任务'), findsNothing);
    failNew = false;
    accounts.points = 42;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(
      mineRequests,
      containsAll(['/api/families/20/tasks', '/api/families/20/completions']),
    );
    expect(find.text('本人的任务'), findsOneWidget);
    expect(find.text('⚡ 42'), findsOneWidget);
    expect(find.text('今日任务'), findsNothing);
    expect(find.text('近 4 小时已记过'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
    expect(find.text('旧家庭任务'), findsNothing);
  });

  testWidgets('成员任务只看本人近四小时次数，到期重读，负分标注为任务分值', (tester) async {
    final api = _Api();
    var reads = 0;
    api.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          final isTasks = request.path.endsWith('/tasks');
          if (isTasks) reads++;
          handler.resolve(
            Response(
              requestOptions: request,
              data: [
                if (isTasks)
                  {
                    'id': 1,
                    'title': '散步',
                    'points': -5,
                    'recent_completions': [
                      for (final id in [2, if (reads == 1) 1])
                        {
                          'member_id': id,
                          'latest_id': id,
                          'count': id + 1,
                          'expires_at': DateTime.now()
                              .add(const Duration(seconds: 10))
                              .toIso8601String(),
                        },
                    ],
                  },
              ],
            ),
          );
        },
      ),
    );
    final container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWithValue(_Accounts()),
        apiClientProvider.overrideWithValue(api),
      ],
    );
    addTearDown(container.dispose);
    final auth = container.read(authProvider.notifier);
    await tester.pump();
    await auth.login('13800000001', '123456');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: MemberHomeScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('任务分值 -5 分'), findsOneWidget);
    expect(find.text('近 4 小时已记 2 次'), findsOneWidget);
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(find.text('近 4 小时未记'), findsOneWidget);
    expect(find.text('近 4 小时已记 3 次'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('资料页在账号恢复后读取本人的宠物，换号后忽略旧经验和完成记录', (tester) async {
    final accounts = _Accounts();
    final api = _Api();
    final started = <String>[];
    final first = Completer<void>();
    api.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          started.add(options.path);
          final isFirst = options.path.contains('/10/');
          if (isFirst) await first.future;
          if (options.path.endsWith('/completions')) {
            handler.resolve(
              Response(
                requestOptions: options,
                data: [
                  {
                    'member_id': isFirst ? 1 : 2,
                    'task_title': isFirst ? '旧记录' : '新记录',
                  },
                ],
              ),
            );
            return;
          }
          handler.resolve(
            Response(
              requestOptions: options,
              data: [
                {
                  'id': 1,
                  'name': '兔子',
                  'pet_type': 'rabbit',
                  'level': 1,
                  'owner_id': isFirst ? 1 : 2,
                  'experience': isFirst ? 879 : 237,
                  'family_id': isFirst ? 10 : 20,
                },
              ],
            ),
          );
        },
      ),
    );
    final container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWithValue(accounts),
        apiClientProvider.overrideWithValue(api),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ProfileScreen(fromFamily: true)),
      ),
    );
    await tester.pump();
    final auth = container.read(authProvider.notifier);
    await auth.login('13800000001', '123456');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(started, contains('/api/families/10/pets'));
    expect(started, contains('/api/families/10/completions'));
    accounts.current = 2;
    await auth.login('13800000002', '123456');
    await tester.pumpAndSettle();
    expect(find.text('237'), findsOneWidget);
    first.complete();
    await tester.pumpAndSettle();
    expect(find.text('237'), findsOneWidget);
    expect(find.text('879'), findsNothing);
    expect(find.text('新记录'), findsOneWidget);
    expect(find.text('旧记录'), findsNothing);
  });
}
