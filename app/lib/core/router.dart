import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/auth_provider.dart';
import '../providers/subscription_provider.dart';
import '../screens/auth/login_screen.dart';
import '../screens/home/home_scene_screen.dart';
import '../screens/paywall/paywall_screen.dart';
import '../screens/profile/legal_info_screen.dart';
import '../screens/profile/profile_screen.dart';

class _RouterRefreshNotifier extends ChangeNotifier {
  void refresh() {
    notifyListeners();
  }
}

final routerRefreshProvider = Provider<_RouterRefreshNotifier>((ref) {
  final notifier = _RouterRefreshNotifier();
  ref.listen<AuthState>(authProvider, (_, _) {
    notifier.refresh();
  });
  ref.listen<SubscriptionState>(subscriptionProvider, (_, _) {
    notifier.refresh();
  });
  ref.onDispose(notifier.dispose);
  return notifier;
});

const appBootstrapPath = '/bootstrap';
const appLoginPath = '/login';

const _entitlementAllowedRoutes = {
  '/paywall',
  '/subscription/loading',
  '/profile',
  '/profile/legal/privacy',
  '/profile/legal/terms',
  '/support',
  '/account/delete',
};

/// Resolves the next route from auth + subscription state.
///
/// Login is only returned after auth has finished and the user is signed out.
String? resolveAppRedirect({
  required AuthState authState,
  required SubscriptionState subscriptionState,
  required String location,
  required Uri uri,
}) {
  if (!authState.isInitialized) {
    return location == appBootstrapPath ? null : appBootstrapPath;
  }

  if (!authState.isAuthenticated) {
    return location == appLoginPath ? null : appLoginPath;
  }

  String blockingPaywallRedirect(String returnRoute) {
    final reason = Uri.encodeComponent(
      subscriptionState.status?.reason ??
          subscriptionState.lastEntitlementReason ??
          'trial_expired',
    );
    return '/paywall?mode=blocking&reason=$reason&return=${Uri.encodeComponent(returnRoute)}';
  }

  if (location == appBootstrapPath || location == appLoginPath) {
    if (!subscriptionState.isInitialized) {
      return '/subscription/loading?return=${Uri.encodeComponent('/home')}';
    }
    if (subscriptionState.shouldBlockCoreAccess && !authState.viewOnly) {
      return blockingPaywallRedirect('/home');
    }
    return '/home';
  }

  if (location == '/subscription/loading' && subscriptionState.isInitialized) {
    final returnRoute = uri.queryParameters['return']?.trim().isNotEmpty == true
        ? uri.queryParameters['return']!
        : '/home';
    if (subscriptionState.shouldBlockCoreAccess && !authState.viewOnly) {
      return blockingPaywallRedirect(returnRoute);
    }
    return returnRoute;
  }

  if (!subscriptionState.isInitialized &&
      !_entitlementAllowedRoutes.contains(location)) {
    return '/subscription/loading?return=${Uri.encodeComponent(uri.toString())}';
  }

  if (subscriptionState.shouldBlockCoreAccess &&
      !authState.viewOnly &&
      !_entitlementAllowedRoutes.contains(location)) {
    return blockingPaywallRedirect(uri.toString());
  }

  return null;
}

final routerProvider = Provider<GoRouter>((ref) {
  final refreshNotifier = ref.watch(routerRefreshProvider);

  return GoRouter(
    initialLocation: appBootstrapPath,
    refreshListenable: refreshNotifier,
    redirect: (context, state) {
      return resolveAppRedirect(
        authState: ref.read(authProvider),
        subscriptionState: ref.read(subscriptionProvider),
        location: state.matchedLocation,
        uri: state.uri,
      );
    },
    routes: [
      GoRoute(
        path: appBootstrapPath,
        builder: (context, state) => const AppBootstrapScreen(),
      ),
      GoRoute(
        path: appLoginPath,
        builder: (context, state) => const LoginScreen(),
      ),
      ShellRoute(
        builder: (context, state, child) => MainShell(child: child),
        routes: [
          GoRoute(
            path: '/home',
            builder: (context, state) => HomeSceneScreen(
              openTasksPanelOnStart:
                  state.uri.queryParameters['panel'] == 'tasks',
              openFamilyPanelOnStart:
                  state.uri.queryParameters['panel'] == 'family',
              openShopPanelOnStart:
                  state.uri.queryParameters['panel'] == 'shop',
            ),
          ),
          GoRoute(
            path: '/tasks',
            redirect: (context, state) => '/home?panel=tasks',
          ),
          GoRoute(
            path: '/family',
            redirect: (context, state) => '/home?panel=family',
          ),
          GoRoute(
            path: '/shop',
            redirect: (context, state) => '/home?panel=shop',
          ),
          GoRoute(
            path: '/paywall',
            builder: (context, state) {
              final subscriptionState = ref.read(subscriptionProvider);
              final mode =
                  state.uri.queryParameters['mode'] == 'blocking' ||
                      subscriptionState.shouldBlockCoreAccess
                  ? PaywallMode.blocking
                  : PaywallMode.optional;
              final returnRoute = state.uri.queryParameters['return'];
              final paywall = PaywallScreen(
                mode: mode,
                reason:
                    state.uri.queryParameters['reason'] ??
                    subscriptionState.status?.reason,
                returnRoute: returnRoute,
              );
              if (_shouldShowHomeBehindPaywall(mode, returnRoute)) {
                return Stack(
                  fit: StackFit.expand,
                  children: [const HomeSceneScreen(), paywall],
                );
              }
              return paywall;
            },
          ),
          GoRoute(
            path: '/subscription/loading',
            builder: (context, state) => const _SubscriptionLoadingScreen(),
          ),
          GoRoute(
            path: '/profile',
            builder: (context, state) => const ProfileScreen(),
          ),
          GoRoute(
            path: '/profile/legal/privacy',
            builder: (context, state) =>
                const LegalInfoScreen(kind: LegalInfoKind.privacy),
          ),
          GoRoute(
            path: '/profile/legal/terms',
            builder: (context, state) =>
                const LegalInfoScreen(kind: LegalInfoKind.terms),
          ),
          GoRoute(
            path: '/support',
            builder: (context, state) =>
                const LegalInfoScreen(kind: LegalInfoKind.support),
          ),
          GoRoute(
            path: '/account/delete',
            builder: (context, state) =>
                const LegalInfoScreen(kind: LegalInfoKind.accountDelete),
          ),
        ],
      ),
    ],
  );
});

bool _shouldShowHomeBehindPaywall(PaywallMode mode, String? returnRoute) {
  if (mode != PaywallMode.blocking) {
    return false;
  }
  final route = returnRoute?.trim();
  return route == null ||
      route.isEmpty ||
      route == '/home' ||
      route.startsWith('/home?');
}

class MainShell extends StatelessWidget {
  const MainShell({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Scaffold(backgroundColor: const Color(0xFFFDF6E3), body: child);
  }
}

/// Neutral hold screen while local auth is restored. Not a login page.
class AppBootstrapScreen extends StatelessWidget {
  const AppBootstrapScreen({super.key});

  static const screenKey = Key('app_bootstrap_screen');

  @override
  Widget build(BuildContext context) {
    return const Scaffold(key: screenKey, backgroundColor: Color(0xFFFDF6E3));
  }
}

class _SubscriptionLoadingScreen extends StatelessWidget {
  const _SubscriptionLoadingScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Color(0xFFFDF6E3),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: Color(0xFF8D6A3E)),
            SizedBox(height: 18),
            Text(
              '正在确认会员状态...',
              style: TextStyle(
                color: Color(0xFF5B4632),
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
