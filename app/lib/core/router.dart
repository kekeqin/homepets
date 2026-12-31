import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/auth_provider.dart';
import '../providers/subscription_provider.dart';
import '../services/companion_reminders.dart';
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
const _familyPaths = {'/home', '/tasks', '/family', '/shop'};

// Match GoRouter's case-insensitive paths, including old notification URLs.
String _path(String value) =>
    value.toLowerCase().replaceFirst(RegExp(r'/+$'), '');

String? _familyPanel(Uri uri) {
  final path = _path(uri.path);
  final panel = switch (path) {
    '/home' => uri.queryParameters['panel'] ?? '',
    '/family' || '/shop' || '/tasks' => path.substring(1),
    '/personal' ||
    '/start' ||
    appBootstrapPath ||
    appLoginPath => uri.queryParameters['family'],
    _ => null,
  };
  return switch (panel) {
    null || 'tasks' || 'family' || 'shop' => panel,
    _ => '',
  };
}

String _withDestination(String path, Uri uri) {
  final panel = _familyPanel(uri);
  if (panel != null) return '$path?family=$panel';
  if (_path(uri.path) == '/personal/shop' ||
      uri.queryParameters['tab'] == 'shop') {
    return path == '/personal' ? '/personal/shop' : '$path?tab=shop';
  }
  return path;
}

/// Resolves the next route from auth + subscription state.
///
/// Login is only returned after auth has finished and the user is signed out.
String? resolveAppRedirect({
  required AuthState authState,
  required SubscriptionState subscriptionState,
  required String location,
  required Uri uri,
  Object? extra,
}) {
  location = _path(location);
  if (!authState.isInitialized) {
    return location == appBootstrapPath
        ? null
        : _withDestination(appBootstrapPath, uri);
  }

  if (!authState.isAuthenticated) {
    if (location == appLoginPath) return null;
    return location == appBootstrapPath ||
            (_familyPaths.contains(location) && extra is! FamilyVisit)
        ? _withDestination(appLoginPath, uri)
        : appLoginPath;
  }

  if (location == appBootstrapPath ||
      location == appLoginPath ||
      location == '/subscription/loading') {
    return _withDestination(
      authState.user == null ? '/start' : '/personal',
      uri,
    );
  }
  if (location == '/home' &&
      extra is FamilyVisit &&
      extra.account == authState.user?.id &&
      extra.family == authState.user?.familyId) {
    return null;
  }
  if (_familyPaths.contains(location)) {
    return _withDestination('/personal', uri);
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
        extra: state.extra,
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
      GoRoute(
        path: '/start',
        builder: (context, state) =>
            ModeEntry(destination: _withDestination('/personal', state.uri)),
      ),
      GoRoute(
        path: '/personal/shop',
        builder: (context, state) => const PersonalScreen(openShop: true),
      ),
      GoRoute(
        path: '/personal',
        builder: (context, state) {
          final panel = _familyPanel(state.uri);
          final mine = state.uri.queryParameters['tab'] == 'me';
          return PersonalScreen(
            key: ValueKey((panel, mine)),
            familyPanel: panel,
            openMine: mine,
          );
        },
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
      // The task overlay uses PopScope, so put the family page on the same
      // Navigator that receives Android back presses.
      GoRoute(
        path: '/home',
        builder: (context, state) {
          final visit = state.extra as FamilyVisit;
          return MainShell(
            child: HomeSceneScreen(
              openTasksPanelOnStart: visit.panel == 'tasks',
              openFamilyPanelOnStart: visit.panel == 'family',
              openShopPanelOnStart: visit.panel == 'shop',
            ),
          );
        },
      ),
      ShellRoute(
        builder: (context, state, child) => MainShell(child: child),
        routes: [
          for (final path in ['/tasks', '/family', '/shop'])
            GoRoute(
              path: path,
              redirect: (_, state) => _withDestination('/personal', state.uri),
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
            builder: (context, state) {
              final stack = GoRouter.of(
                context,
              ).routerDelegate.currentConfiguration;
              return ProfileScreen(
                fromFamily: stack.matches.any(
                  (match) =>
                      match is ImperativeRouteMatch &&
                      match.matches.extra is FamilyVisit,
                ),
              );
            },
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
  ref.listen(authProvider.select((s) => s.user?.id), (previous, next) {
    if (previous != null && previous != next) {
      router.go(next == null ? '/start' : '/personal');
    }
  });
  // On a warm notification tap the family route may still cover the personal
  // navigator. The destination itself is resolved against a fresh home below.
  CompanionReminders.setArrivalListener(() {
    final account = ref.read(authProvider).user?.id;
    if (account == null) return;
    if (router.state.matchedLocation != '/personal') router.go('/personal');
    ref.read(arrivalRequestProvider(account).notifier).state++;
  });
  ref.onDispose(() {
    CompanionReminders.setArrivalListener(null);
    router.dispose();
  });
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
