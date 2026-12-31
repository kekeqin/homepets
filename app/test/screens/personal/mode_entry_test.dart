import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pickstarpet/core/router.dart';
import 'package:pickstarpet/models/subscription_status.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/providers/subscription_provider.dart';
import 'package:pickstarpet/screens/auth/login_screen.dart';
import 'package:pickstarpet/screens/personal/mode_entry.dart';
import 'package:pickstarpet/screens/personal/practice_library.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:pickstarpet/services/personal_service.dart';
import 'package:pickstarpet/services/subscription_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

User _user(int id) =>
    User(id: id, publicId: 'TEST$id', nickname: '账号$id', role: 'admin');

class _Account extends Fake implements AuthService {
  int reads = 0, logouts = 0;
  Future<User>? profile;
  bool failLogout = false;
  Completer<void>? clearing;

  @override
  Future<String?> getSavedToken() async => 'saved';

  @override
  Future<DateTime?> getTokenExpiresAt() async => null;

  @override
  Future<User> getMe() async {
    reads++;
    return profile ?? (throw TimeoutException('offline'));
  }

  @override
  Future<String> login({required String phone, required String code}) async =>
      'fresh';

  @override
  Future<void> logout() async {
    logouts++;
    await clearing?.future;
    if (failLogout) throw StateError('清理失败');
  }
}

class _Subscription extends Fake implements SubscriptionService {
  @override
  Future<SubscriptionStatus> fetchStatus() async =>
      SubscriptionStatus.fromJson({'access_allowed': true});
}

class _Personal extends Fake implements PersonalService {
  int reads = 0;
  bool offline = false;
  bool adopted = false;

  @override
  Future<Json> home() async {
    reads++;
    if (offline) {
      throw DioException(
        requestOptions: RequestOptions(path: '/api/personal'),
        type: DioExceptionType.connectionError,
      );
    }
    return {
      'adopted': adopted,
      'enrollment_open': false,
      if (adopted) ...{
        'name': '星芽',
        'day': '2026-12-31',
        'companion_id': 'original',
        'coat': 'cream',
      },
    };
  }

  @override
  Future<Json> post(String path, [Json? data, String? proof]) async {
    expect(path, '/visits');
    return {};
  }
}

Future<ProviderContainer> _start(
  WidgetTester tester,
  _Account api,
  _Personal personal,
) async {
  final container = ProviderContainer(
    overrides: [
      authServiceProvider.overrideWithValue(api),
      personalServiceProvider.overrideWithValue(personal),
      subscriptionServiceProvider.overrideWithValue(_Subscription()),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: container.read(routerProvider)),
    ),
  );
  if (personal.adopted) {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
  } else {
    await tester.pumpAndSettle();
  }
  return container;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final compact in [false, true]) {
    testWidgets('返回我的有独立的无障碍按钮，紧凑模式 $compact', (tester) async {
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const Text('个人页')),
          GoRoute(
            path: '/family',
            builder: (_, _) =>
                Scaffold(body: PersonalModeButton(compact: compact)),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      router.push<void>('/family');
      await tester.pumpAndSettle();
      final back = find.bySemanticsLabel('返回我的');
      expect(
        tester.getSemantics(back),
        matchesSemantics(label: '返回我的', isButton: true, hasTapAction: true),
      );
      if (compact) {
        tester.semantics.tap(find.semantics.byLabel('返回我的'));
      } else {
        await tester.tap(back);
      }
      await tester.pumpAndSettle();
      expect(find.text('个人页'), findsOneWidget);
    });
  }

  testWidgets('断网冷启动可做公开练习，恢复网络后重试才进入个人空间', (tester) async {
    final account = _Account();
    final personal = _Personal();
    final scope = await _start(tester, account, personal);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('切换账号'), findsOneWidget);
    await tester.tap(find.text('先做个练习'));
    await tester.pumpAndSettle();
    final preview = tester.widget<PracticeLibrary>(
      find.byType(PracticeLibrary),
    );
    expect(preview.day.id, isNull);
    expect(preview.day.supportsProgress, isFalse);
    expect(preview.day.goals, isEmpty);
    expect(find.text('我的心情'), findsNothing);
    await tester.tap(find.text('呼吸练习'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始练习'));
    await tester.pump();
    await tester.ensureVisible(find.text('结束练习'));
    await tester.tap(find.text('结束练习'));
    await tester.pumpAndSettle();
    expect(find.text('给自己一点掌声'), findsOneWidget);
    expect(find.text('记录这次练习'), findsNothing);
    await tester.tap(find.text('返回练习库'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(account.reads, 1);
    expect(personal.reads, 0);
    expect(scope.read(authProvider).user, isNull);
    account.profile = Future.value(_user(1));
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(account.reads, 2);
    expect(scope.read(authProvider).user?.id, 1);
    expect(personal.reads, 1);
    expect(account.logouts, 0);
  });

  testWidgets('重试读取时可切换账号，迟到的旧资料不能写回新账号', (tester) async {
    final account = _Account();
    final personal = _Personal();
    final scope = await _start(tester, account, personal);
    final delayed = Completer<User>();
    account.profile = delayed.future;
    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.tap(find.text('切换账号'));
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(account.logouts, 1);
    expect(personal.reads, 0);
    account.profile = Future.value(_user(2));
    await scope.read(authProvider.notifier).login('13800000002', '123456');
    await tester.pumpAndSettle();
    delayed.complete(_user(1));
    await tester.pumpAndSettle();
    expect(scope.read(authProvider).user?.id, 2);
    expect(personal.reads, 1);
  });

  testWidgets('冷启动换号时清理失败，欢迎页仍能直接重试退出', (tester) async {
    final account = _Account()..failLogout = true;
    final personal = _Personal();
    final scope = await _start(tester, account, personal);
    await tester.tap(find.text('切换账号'));
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.text('本机退出未完成，请重试'), findsOneWidget);
    expect(scope.read(authProvider).user, isNull);
    expect(personal.reads, 0);
    account.failLogout = false;
    await tester.tap(find.text('重试退出'));
    await tester.pumpAndSettle();
    expect(account.logouts, 2);
    expect(find.text('本机退出未完成，请重试'), findsNothing);
    expect(find.text('已有账号，登录'), findsOneWidget);
  });

  testWidgets('首次读取首页断网时可以练习或换号，不使用任何个人内容', (tester) async {
    final account = _Account()..profile = Future.value(_user(1));
    final personal = _Personal()..offline = true;
    final scope = await _start(tester, account, personal);
    expect(find.text('重新加载'), findsOneWidget);
    final loads = personal.reads;
    await tester.tap(find.text('先做个放松练习'));
    await tester.pumpAndSettle();
    final library = tester.widget<PracticeLibrary>(
      find.byType(PracticeLibrary),
    );
    expect(library.day.goals, isEmpty);
    expect(library.day.id, isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(personal.reads, loads);
    await tester.tap(find.text('切换账号'));
    await tester.pumpAndSettle();
    expect(account.logouts, 1);
    expect(scope.read(authProvider).user, isNull);
    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('账号已读取后断网，保留当前伙伴预览和放松入口', (tester) async {
    final account = _Account()..profile = Future.value(_user(1));
    final personal = _Personal()..adopted = true;
    final scope = await _start(tester, account, personal);
    expect(find.bySemanticsLabel('摸摸星芽'), findsOneWidget);
    personal.offline = true;
    scope.invalidate(personalHomeProvider(1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.bySemanticsLabel('摸摸星芽'), findsOneWidget);
    expect(find.text('先做个放松练习'), findsOneWidget);
    expect(find.text('我的心情'), findsNothing);
    expect(scope.read(authProvider).user?.id, 1);
    expect(account.logouts, 0);
  });

  testWidgets('自动退出仍在等待本机结果时，不提前显示可重新登录的欢迎页', (tester) async {
    final account = _Account()
      ..clearing = Completer<void>()
      ..failLogout = true;
    final scope = await _start(tester, account, _Personal());
    scope.read(authSessionBusProvider).notifyUnauthorized();
    await tester.pumpAndSettle();
    expect(find.text('正在确认本机退出…'), findsOneWidget);
    expect(find.text('已有账号，登录'), findsNothing);
    account.clearing!.complete();
    await tester.pumpAndSettle();
    expect(find.text('本机退出未完成，请重试'), findsOneWidget);
    expect(find.text('重试退出'), findsOneWidget);
  });
}
