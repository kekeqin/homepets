import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flame_riverpod/flame_riverpod.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/core/api_client.dart';
import 'package:pickstarpet/core/auth_session_bus.dart';
import 'package:pickstarpet/core/router.dart';
import 'package:pickstarpet/models/subscription_status.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/providers/subscription_provider.dart';
import 'package:pickstarpet/screens/auth/login_screen.dart';
import 'package:pickstarpet/screens/home/game/home_scene_game.dart';
import 'package:pickstarpet/screens/home/home_scene_screen.dart';
import 'package:pickstarpet/screens/personal/personal_screen.dart';
import 'package:pickstarpet/screens/personal/pig_choice.dart';
import 'package:pickstarpet/services/apple_sign_in_service.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:pickstarpet/services/personal_service.dart';
import 'package:pickstarpet/services/subscription_service.dart';
import 'package:pickstarpet/widgets/pickstarpet_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('resolveAppRedirect', () {
    test('旧家庭链接只定位到我的，未授权的面板名不透传', () {
      const auth = AuthState(isAuthenticated: true, isInitialized: true);
      for (final entry in {
        '/home': '',
        '/home?panel=shop': 'shop',
        '/HOME/?panel=tasks': 'tasks',
        '/Shop/': 'shop',
        '/home?panel=unknown': '',
        '/tasks': 'tasks',
        '/family': 'family',
        '/shop': 'shop',
      }.entries) {
        final uri = Uri.parse(entry.key);
        expect(
          resolveAppRedirect(
            authState: auth,
            subscriptionState: const SubscriptionState(),
            location: uri.path,
            uri: uri,
          ),
          '/personal?family=${entry.value}',
        );
      }
    });

    test('holds on bootstrap until auth is initialized', () {
      expect(
        resolveAppRedirect(
          authState: const AuthState(),
          subscriptionState: const SubscriptionState(),
          location: appBootstrapPath,
          uri: Uri.parse(appBootstrapPath),
        ),
        isNull,
      );
      expect(
        resolveAppRedirect(
          authState: const AuthState(),
          subscriptionState: const SubscriptionState(),
          location: appLoginPath,
          uri: Uri.parse(appLoginPath),
        ),
        appBootstrapPath,
      );
    });

    test('sends signed-out users to login only after auth is ready', () {
      const signedOut = AuthState(isInitialized: true);

      expect(
        resolveAppRedirect(
          authState: signedOut,
          subscriptionState: const SubscriptionState(),
          location: appBootstrapPath,
          uri: Uri.parse(appBootstrapPath),
        ),
        appLoginPath,
      );
      expect(
        resolveAppRedirect(
          authState: signedOut,
          subscriptionState: const SubscriptionState(),
          location: appLoginPath,
          uri: Uri.parse(appLoginPath),
        ),
        isNull,
      );
      expect(
        resolveAppRedirect(
          authState: signedOut,
          subscriptionState: const SubscriptionState(),
          location: '/home',
          uri: Uri.parse('/home'),
        ),
        '/login?family=',
      );
    });

    test('sends restored sessions away from bootstrap without login', () {
      const signedIn = AuthState(isAuthenticated: true, isInitialized: true);

      expect(
        resolveAppRedirect(
          authState: signedIn,
          subscriptionState: const SubscriptionState(),
          location: appBootstrapPath,
          uri: Uri.parse(appBootstrapPath),
        ),
        '/start',
      );
      expect(
        resolveAppRedirect(
          authState: signedIn,
          subscriptionState: const SubscriptionState(isInitialized: true),
          location: appBootstrapPath,
          uri: Uri.parse(appBootstrapPath),
        ),
        '/start',
      );
      expect(
        resolveAppRedirect(
          authState: signedIn,
          subscriptionState: SubscriptionState(
            isInitialized: true,
            status: _blockingStatus(),
          ),
          location: appLoginPath,
          uri: Uri.parse(appLoginPath),
        ),
        '/start',
      );
    });
  });

  testWidgets('已有家庭冷启动进个人，旧商店链接在我的点家庭才打开，返回仍在我的', (tester) async {
    SharedPreferences.setMockInitialValues({'home_space_1': '/home'});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.reset);
    final auth = _HarnessAuthService()
      ..tokenCompleter.complete('token')
      ..getMeCompleter.complete(_user());
    final container = _routerContainer(authService: auth);
    addTearDown(container.dispose);
    await tester.pumpWidget(_routerApp(container));
    final router = container.read(routerProvider);
    await _pumpUntil(
      tester,
      () => find.byType(PersonalScreen).evaluate().isNotEmpty,
    );
    await _transition(tester);
    expect(router.routerDelegate.currentConfiguration.uri.path, '/personal');
    expect(find.text('家庭'), findsNothing);
    expect(find.byType(HomeSceneScreen), findsNothing);
    router.go('/personal/shop');
    await _transition(tester);
    expect(
      tester.widget<PersonalScreen>(find.byType(PersonalScreen)).openShop,
      isTrue,
    );
    router.go('/shop');
    await _transition(tester);
    expect(
      tester.widget<PersonalScreen>(find.byType(PersonalScreen)).familyPanel,
      'shop',
    );
    expect(find.byType(HomeSceneScreen), findsNothing);
    expect(find.text('星愿屋完善中'), findsNothing);
    await tester.ensureVisible(find.text('家庭'));
    await tester.tap(find.text('家庭'));
    await _transition(tester);
    final action = find.widgetWithText(PickStarPetButton, '知道了');
    Future<void> closeNotice() async {
      await _pumpUntil(tester, () => find.text('星愿屋完善中').evaluate().isNotEmpty);
      await tester.pump(const Duration(milliseconds: 400));
      expect(action.hitTestable(), findsOneWidget);
      await tester.tap(action);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(action, findsNothing);
      expect(find.byType(HomeSceneScreen), findsOneWidget);
    }

    await closeNotice();
    final scene = tester.widget<RiverpodAwareGameWidget<HomeSceneGame>>(
      find.byType(RiverpodAwareGameWidget<HomeSceneGame>),
    );
    scene.game!.onOpenShop!();
    await closeNotice();
    router.push('/profile');
    await _transition(tester);
    expect(find.text('成员主页'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await _transition(tester);
    expect(find.byType(HomeSceneScreen), findsOneWidget);
    router.push('/paywall?return=/home');
    await _transition(tester);
    await tester.tap(find.byTooltip('关闭'));
    await _transition(tester);
    expect(find.byType(HomeSceneScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await _transition(tester);
    expect(find.text('家庭'), findsOneWidget);
    expect(
      tester.widget<PersonalScreen>(find.byType(PersonalScreen)).familyPanel,
      isNull,
    );
    expect(find.byType(HomeSceneScreen), findsNothing);
    router.push('/profile');
    await _transition(tester);
    expect(find.text('成员主页'), findsNothing);
    await tester.tap(find.byTooltip('返回'));
    await _transition(tester);
    expect(find.text('家庭'), findsOneWidget);
    container.read(pigChoiceProvider.notifier).state = 'cream';
    await container.read(authProvider.notifier).logout();
    await _transition(tester);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(container.read(pigChoiceProvider), isNull);
    expect(router.canPop(), isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('无家庭旧链接不能创建家庭，取消不写入，确认后刷新成功才进入', (tester) async {
    SharedPreferences.setMockInitialValues({
      'home_guide_v4_user_1_family_8_skipped': true,
    });
    final auth = _HarnessAuthService();
    final api = _PersonalService();
    final container = _routerContainer(authService: auth, api: api);
    addTearDown(container.dispose);
    await tester.pumpWidget(_routerApp(container));
    final router = container.read(routerProvider);
    router.go('/home');
    await tester.pump();
    auth.tokenCompleter.complete('token');
    auth.getMeCompleter.complete(_user(family: null));
    await _pumpUntil(
      tester,
      () => find.byType(PersonalScreen).evaluate().isNotEmpty,
    );
    await _transition(tester);
    expect(find.text('家庭'), findsOneWidget);
    expect(find.text('创建家庭'), findsNothing);
    await tester.tap(find.text('家庭'));
    await _transition(tester);
    await tester.tap(find.text('取消'));
    await _transition(tester);
    expect(api.creates, 0);
    expect(find.byType(HomeSceneScreen), findsNothing);
    await tester.tap(find.text('家庭'));
    await _transition(tester);
    auth.refreshed = _user();
    await tester.tap(find.text('创建家庭'));
    await _transition(tester);
    expect(api.creates, 1);
    expect(find.byType(HomeSceneScreen), findsOneWidget);
    await tester.tap(find.byTooltip('返回我的'));
    await _transition(tester);
    expect(find.text('家庭'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  group('cold start router', () {
    testWidgets('旧通知经登录只保留目标面板，不打开家庭', (tester) async {
      SharedPreferences.setMockInitialValues({'home_space_1': '/home'});
      final auth = _HarnessAuthService()
        ..tokenCompleter.complete(null)
        ..getMeCompleter.complete(_user());
      final container = _routerContainer(authService: auth);
      addTearDown(container.dispose);
      await tester.pumpWidget(_routerApp(container));
      await _transition(tester);
      final router = container.read(routerProvider);
      router.go('/home?panel=tasks');
      await _transition(tester);
      expect(find.byType(LoginScreen), findsOneWidget);
      await container
          .read(authProvider.notifier)
          .login('13800000002', '123456');
      await _transition(tester);
      expect(
        tester.widget<PersonalScreen>(find.byType(PersonalScreen)).familyPanel,
        'tasks',
      );
      expect(find.byType(HomeSceneScreen), findsNothing);
      expect(find.text('家庭'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('does not show login while local auth is still restoring', (
      tester,
    ) async {
      final authService = _HarnessAuthService();
      final container = _routerContainer(authService: authService);
      addTearDown(container.dispose);

      await tester.pumpWidget(_routerApp(container));
      await tester.pump();

      expect(find.byType(AppBootstrapScreen), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);

      authService.tokenCompleter.complete('token');
      await _pumpUntil(
        tester,
        () => container.read(authProvider).isInitialized,
      );
      final router = container.read(routerProvider);
      router.refresh();
      await _pumpUntil(
        tester,
        () =>
            router.routerDelegate.currentConfiguration.uri.path !=
            appBootstrapPath,
      );

      expect(container.read(authProvider).isAuthenticated, isTrue);
      expect(router.routerDelegate.currentConfiguration.uri.path, '/start');
      expect(find.byType(LoginScreen), findsNothing);
      expect(find.text('正在获取账号信息'), findsOneWidget);
      expect(find.text('重新获取账号'), findsOneWidget);
    });

    testWidgets('shows login only after confirming there is no session', (
      tester,
    ) async {
      final authService = _HarnessAuthService();
      final container = _routerContainer(authService: authService);
      addTearDown(container.dispose);

      await tester.pumpWidget(_routerApp(container));
      await tester.pump();

      expect(find.byType(LoginScreen), findsNothing);

      authService.tokenCompleter.complete(null);
      await _pumpUntil(
        tester,
        () => container.read(authProvider).isInitialized,
      );
      final router = container.read(routerProvider);
      router.refresh();
      await _pumpUntil(
        tester,
        () =>
            router.routerDelegate.currentConfiguration.uri.path == appLoginPath,
      );

      expect(container.read(authProvider).isAuthenticated, isFalse);
      expect(find.byType(LoginScreen), findsOneWidget);
    });
  });
}

Future<void> _transition(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 500));
}

User _user({int? family = 8}) => User(
  id: 1,
  publicId: 'AAAA99',
  nickname: '我',
  role: 'admin',
  familyId: family,
);

class _PersonalService extends Fake implements PersonalService {
  int creates = 0;
  @override
  Future<Json> home() async => {'adopted': false, 'enrollment_open': false};
  @override
  Future<Json> post(String path, [Json? data, String? proof]) async {
    if (path == '/family') creates++;
    return {};
  }
}

ProviderContainer _routerContainer({
  required _HarnessAuthService authService,
  _PersonalService? api,
}) {
  return ProviderContainer(
    overrides: [
      authServiceProvider.overrideWithValue(authService),
      apiClientProvider.overrideWithValue(_FakeApiClient()),
      personalServiceProvider.overrideWithValue(api ?? _PersonalService()),
      appleSignInServiceProvider.overrideWithValue(_FakeAppleSignInService()),
      subscriptionServiceProvider.overrideWithValue(
        _HangingSubscriptionService(),
      ),
    ],
  );
}

Widget _routerApp(ProviderContainer container) {
  return UncontrolledProviderScope(
    container: container,
    child: Consumer(
      builder: (context, ref, _) {
        return MaterialApp.router(routerConfig: ref.watch(routerProvider));
      },
    ),
  );
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() condition) async {
  for (var i = 0; i < 20; i++) {
    if (condition()) {
      await tester.pump();
      return;
    }
    await tester.pump();
  }
  fail('timed out waiting for router to settle');
}

SubscriptionStatus _blockingStatus() {
  return const SubscriptionStatus(
    status: 'trial_expired',
    accessAllowed: false,
    paywallRequired: true,
    reason: 'trial_expired',
    scope: 'family',
    trialDaysRemaining: 0,
    isPremiumActive: false,
    entitlementId: 'premium',
    willRenew: false,
    revenueCatAppUserId: 'rc',
  );
}

class _HarnessAuthService extends AuthService {
  _HarnessAuthService() : super(_FakeApiClient());

  final tokenCompleter = Completer<String?>();
  final getMeCompleter = Completer<User>();
  DateTime? expiresAt = DateTime.now().toUtc().add(const Duration(days: 20));

  @override
  Future<String?> getSavedToken() => tokenCompleter.future;

  @override
  Future<DateTime?> getTokenExpiresAt() async => expiresAt;

  @override
  Future<void> refreshAccessTokenIfNeeded({DateTime? now}) async {}

  @override
  Future<String> login({required String phone, required String code}) async =>
      'token';

  User? refreshed;
  @override
  Future<User> getMe() async => refreshed ?? await getMeCompleter.future;

  @override
  Future<void> logout() async {}
}

class _HangingSubscriptionService extends SubscriptionService {
  _HangingSubscriptionService() : super(_FakeApiClient());

  @override
  Future<SubscriptionStatus> fetchStatus() {
    return Completer<SubscriptionStatus>().future;
  }
}

class _FakeAppleSignInService extends AppleSignInService {
  @override
  Future<bool> isAvailable() async => false;
}

class _FakeApiClient extends ApiClient {
  _FakeApiClient() : super(AuthSessionBus()) {
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          handler.resolve(
            Response(
              requestOptions: request,
              data: request.path == '/api/families/8'
                  ? {'name': '家庭', 'members': [], 'pets': []}
                  : [],
            ),
          );
        },
      ),
    );
  }
  final _dio = Dio();
  @override
  Dio get dio => _dio;
}
