import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../theme/app_colors.dart';
import '../../core/models/profile.dart';
import '../../core/widgets/fairshare_bottom_nav.dart';
import '../../core/widgets/fairshare_desktop_sidebar.dart';
import '../../data/providers/auth_provider.dart';
import '../../features/auth/presentation/screens/auth_screen.dart';
import '../../features/friends/presentation/screens/friend_detail_screen.dart';
import '../../features/friends/presentation/screens/friends_activity_hub_screen.dart';
import '../../features/groups/presentation/screens/group_detail_screen.dart';
import '../../features/groups/presentation/screens/group_settings_screen.dart';
import '../../features/groups/presentation/screens/groups_screen.dart';
import '../../features/groups/presentation/screens/qr_scan_screen.dart';
import '../../features/home/presentation/screens/home_screen.dart';
import '../../features/onboarding/presentation/screens/welcome_screen.dart';
import '../../features/profile/presentation/screens/profile_screen.dart';

/// RouterNotifier bridges Riverpod state changes to GoRouter's refreshListenable.
class RouterNotifier extends ChangeNotifier {
  final Ref _ref;

  RouterNotifier(this._ref) {
    _ref.listen<({bool hasCompletedOnboarding, bool hasSeenAppTour})>(
      onboardingProvider,
      (_, _) => notifyListeners(),
    );
    _ref.listen<UserProfile?>(
      currentUserProvider,
      (_, _) => notifyListeners(),
    );
  }
}

final routerNotifierProvider = Provider<RouterNotifier>((ref) {
  return RouterNotifier(ref);
});

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

final appRouterProvider = Provider<GoRouter>((ref) {
  final notifier = ref.watch(routerNotifierProvider);

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/welcome',
    refreshListenable: notifier,
    redirect: (context, state) {
      final onboarding = ref.read(onboardingProvider);
      final hasCompleted = onboarding.hasCompletedOnboarding;
      final location = state.matchedLocation;
      final isTour = state.uri.queryParameters['mode'] == 'tour';

      final isAuthRoute =
          location == '/welcome' || location == '/login' || location == '/signup';
      final isLocalGroupRoute = location.startsWith('/groups/local_');

      if (!hasCompleted) {
        // User hasn't finished onboarding: allow offline local groups, otherwise keep on auth routes
        if (isLocalGroupRoute) return null;
        if (!isAuthRoute) return '/welcome';
        return null;
      }

      // User has completed onboarding: redirect root '/' or auth routes (unless tour mode) to /home
      if (location == '/' || (isAuthRoute && !isTour)) {
        return '/home';
      }

      return null;
    },
    routes: [
      GoRoute(
        path: '/',
        redirect: (_, _) => ref.read(onboardingProvider).hasCompletedOnboarding
            ? '/home'
            : '/welcome',
      ),
      GoRoute(
        path: '/welcome',
        name: 'welcome',
        builder: (context, state) {
          final mode = state.uri.queryParameters['mode'];
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: WelcomeScreen(mode: mode),
            ),
          );
        },
      ),
      GoRoute(
        path: '/login',
        name: 'login',
        builder: (context, state) => AuthScreen(
          initialMode: AuthMode.emailSignIn,
          onAuthenticated: (data) async {
            await ref.read(onboardingProvider.notifier).completeOnboarding();
            if (context.mounted) context.go('/home');
          },
          onBack: () => context.go('/welcome'),
        ),
      ),
      GoRoute(
        path: '/signup',
        name: 'signup',
        builder: (context, state) => AuthScreen(
          initialMode: AuthMode.emailSignUp,
          onAuthenticated: (data) async {
            if (data.isNewUser) {
              context.go('/welcome');
            } else {
              await ref.read(onboardingProvider.notifier).completeOnboarding();
              if (context.mounted) context.go('/home');
            }
          },
          onBack: () => context.go('/welcome'),
        ),
      ),
      GoRoute(
        path: '/groups/:id',
        name: 'group-detail',
        builder: (context, state) {
          final id = state.pathParameters['id'] ?? '';
          final expenseId = state.uri.queryParameters['expenseId'];
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: GroupDetailScreen(
                groupId: id,
                initialExpenseId: expenseId,
              ),
            ),
          );
        },
      ),
      GoRoute(
        path: '/groups/:id/settings',
        name: 'group-settings',
        builder: (context, state) {
          final id = state.pathParameters['id'] ?? '';
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: GroupSettingsScreen(groupId: id),
            ),
          );
        },
      ),
      GoRoute(
        path: '/friends/:id',
        name: 'friend-detail',
        builder: (context, state) {
          final id = state.pathParameters['id'] ?? '';
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: FriendDetailScreen(friendId: id),
            ),
          );
        },
      ),
      GoRoute(
        path: '/scan',
        name: 'scan',
        builder: (context, state) => const QrScanScreen(),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          final isDesktop = MediaQuery.of(context).size.width > 800;

          if (isDesktop) {
            final colors = context.colors;
            return Scaffold(
              backgroundColor: colors.screen,
              body: Row(
                children: [
                  FairShareDesktopSidebar(
                    currentIndex: navigationShell.currentIndex,
                    onTabSelected: (index) {
                      navigationShell.goBranch(
                        index,
                        initialLocation: index == navigationShell.currentIndex,
                      );
                    },
                  ),
                  Expanded(
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1100),
                        child: navigationShell,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }

          return Scaffold(
            body: navigationShell,
            bottomNavigationBar: FairShareBottomNav(
              currentIndex: navigationShell.currentIndex,
              onTabSelected: (index) {
                navigationShell.goBranch(
                  index,
                  initialLocation: index == navigationShell.currentIndex,
                );
              },
            ),
          );
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/home',
                name: 'home',
                builder: (context, state) => const HomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/groups',
                name: 'groups',
                builder: (context, state) =>
                    const GroupsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/hub',
                name: 'hub',
                builder: (context, state) {
                  final tab = state.uri.queryParameters['tab'];
                  final initialTab = tab == 'activity' ? 1 : 0;
                  return FriendsActivityHubScreen(initialTab: initialTab);
                },
              ),
              GoRoute(
                path: '/activity',
                name: 'activity',
                builder: (context, state) =>
                    const FriendsActivityHubScreen(initialTab: 1),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/profile',
                name: 'profile',
                builder: (context, state) =>
                    const ProfileScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});
