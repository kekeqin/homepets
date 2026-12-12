import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/auth_provider.dart';
import '../providers/subscription_provider.dart';
import '../screens/auth/login_screen.dart';
import '../screens/personal/personal_screen.dart';
import '../screens/personal/mode_entry.dart';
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
  ref.listen(
    authProvider.select(
      (state) => (state.isInitialized, state.isAuthenticated),
    ),
    (_, _) => notifier.refresh(),
  );
  ref.onDispose(notifier.dispose);
  return notifier;
});

const appBootstrapPath = '/bootstrap';
const appLoginPath = '/login';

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

  if (location == appBootstrapPath ||
      location == appLoginPath ||
      location == '/subscription/loading') {
    return '/start';
  }
  return null;
}

final routerProvider = Provider<GoRouter>((ref) {
  final refreshNotifier = ref.watch(routerRefreshProvider);

  final router = GoRouter(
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
      GoRoute(path: '/start', builder: (context, state) => const ModeEntry()),
      GoRoute(
        path: '/personal',
        builder: (context, state) => const PersonalScreen(),
        routes: [
          GoRoute(
            path: 'privacy',
            builder: (context, state) => const LegalInfoScreen(
              kind: LegalInfoKind.privacy,
              personal: true,
            ),
          ),
          GoRoute(
            path: 'account-delete',
            builder: (context, state) => const LegalInfoScreen(
              kind: LegalInfoKind.accountDelete,
              personal: true,
            ),
          ),
        ],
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
              return PaywallScreen(
                returnRoute: state.uri.queryParameters['return'],
              );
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
  ref.onDispose(router.dispose);
  return router;
});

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
