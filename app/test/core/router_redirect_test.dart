import 'dart:async';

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
import 'package:pickstarpet/services/apple_sign_in_service.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:pickstarpet/services/subscription_service.dart';

void main() {
  group('resolveAppRedirect', () {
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
        appLoginPath,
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
        '/subscription/loading?return=${Uri.encodeComponent('/home')}',
      );
      expect(
        resolveAppRedirect(
          authState: signedIn,
          subscriptionState: const SubscriptionState(isInitialized: true),
          location: appBootstrapPath,
          uri: Uri.parse(appBootstrapPath),
        ),
        '/home',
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
        '/paywall?mode=blocking&reason=trial_expired&return=${Uri.encodeComponent('/home')}',
      );
    });
  });

  group('cold start router', () {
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
      expect(
        router.routerDelegate.currentConfiguration.uri.path,
        '/subscription/loading',
      );
      expect(find.byType(LoginScreen), findsNothing);
      expect(find.text('正在确认会员状态...'), findsOneWidget);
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

ProviderContainer _routerContainer({required _HarnessAuthService authService}) {
  return ProviderContainer(
    overrides: [
      authServiceProvider.overrideWithValue(authService),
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
  Future<User> getMe() => getMeCompleter.future;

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
  _FakeApiClient() : super(AuthSessionBus());
}
