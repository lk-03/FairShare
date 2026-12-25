import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'config/routes/app_router.dart';
import 'config/theme/theme_provider.dart';
import 'core/config/app_config.dart';
import 'core/services/update_check_service.dart';
import 'core/widgets/update_available_dialog.dart';
import 'data/providers/auth_provider.dart';
import 'data/providers/friends_provider.dart';
import 'data/providers/groups_provider.dart';
import 'data/providers/sync_status_provider.dart';
import 'data/services/push_notification_service.dart';
import 'data/services/supabase_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppConfig.initialize();
  final prefs = await SharedPreferences.getInstance();
  await SupabaseService.initialize();
  await PushNotificationService.initialize();

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
      child: const FairShareApp(),
    ),
  );
}

class FairShareApp extends ConsumerStatefulWidget {
  const FairShareApp({super.key});

  @override
  ConsumerState<FairShareApp> createState() => _FairShareAppState();
}

class _FairShareAppState extends ConsumerState<FairShareApp>
    with WidgetsBindingObserver {
  Timer? _offlineRetryTimer;
  AppLifecycleState _lifecycleState = AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkForUpdatesSilently();
      _setupNotificationRouting();
    });
  }

  void _setupNotificationRouting() {
    if (!mounted) return;
    PushNotificationService.setRouteHandler((route) {
      if (!mounted) return;
      ref.read(pendingNotificationRouteProvider.notifier).setRoute(route);
    });
    final pending = PushNotificationService.consumePendingRoute();
    if (pending != null && pending.isNotEmpty) {
      ref.read(pendingNotificationRouteProvider.notifier).setRoute(pending);
    }
  }

  void _navigatePendingNotificationRoute(String route) {
    final onboarding = ref.read(onboardingProvider);
    final isLocalGroup = route.startsWith('/groups/local_');
    if (!onboarding.hasCompletedOnboarding && !isLocalGroup) {
      return;
    }

    ref.read(pendingNotificationRouteProvider.notifier).clear();
    final router = ref.read(appRouterProvider);
    const shellRoutes = {'/home', '/groups', '/hub', '/activity', '/profile'};
    if (shellRoutes.contains(route)) {
      router.go(route);
    } else {
      router.go('/home');
      router.push(route);
    }
  }

  @override
  void dispose() {
    PushNotificationService.clearRouteHandler();
    _stopOfflineRetryTimer();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool get _hasActiveCloudSession {
    final supabase = ref.read(supabaseServiceProvider);
    final user = ref.read(currentUserProvider);
    return supabase.isConfigured && user != null && isUuid(user.id);
  }

  void _startOfflineRetryTimer() {
    if (_offlineRetryTimer != null ||
        !_hasActiveCloudSession ||
        _lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    _offlineRetryTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!mounted ||
          !_hasActiveCloudSession ||
          !ref.read(syncStatusProvider).isOffline) {
        _stopOfflineRetryTimer();
        return;
      }
      ref.read(groupsProvider.notifier).loadUserGroups();
    });
  }

  void _stopOfflineRetryTimer() {
    _offlineRetryTimer?.cancel();
    _offlineRetryTimer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycleState = state;
    if (state == AppLifecycleState.resumed) {
      if (_hasActiveCloudSession) {
        ref.read(syncStatusProvider.notifier).triggerReconnectResync();
        ref.read(groupsProvider.notifier).loadUserGroups();
        ref.read(friendsProvider.notifier).refresh();
        if (ref.read(syncStatusProvider).isOffline) {
          _startOfflineRetryTimer();
        }
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _stopOfflineRetryTimer();
    }
  }

  Future<void> _checkForUpdatesSilently() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final service = ref.read(updateCheckServiceProvider);
      final update = await service.checkForUpdate();
      if (update != null && update.hasUpdate) {
        final navContext = rootNavigatorKey.currentContext;
        if (navContext != null && navContext.mounted) {
          UpdateAvailableDialog.show(navContext, update);
        }
      }
    } catch (_) {
      // Non-blocking background check
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(
      syncStatusProvider.select((s) => s.isOffline),
      (prev, isOffline) {
        if (isOffline) {
          _startOfflineRetryTimer();
        } else {
          _stopOfflineRetryTimer();
        }
      },
    );

    final pendingRoute = ref.watch(pendingNotificationRouteProvider);
    ref.watch(onboardingProvider);
    if (pendingRoute != null && pendingRoute.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _navigatePendingNotificationRoute(pendingRoute);
        }
      });
    }

    final themeMode = ref.watch(themeModeProvider);
    ref.watch(themeStyleProvider);
    final themeNotifier = ref.watch(themeModeProvider.notifier);
    final router = ref.watch(appRouterProvider);

    return MaterialApp.router(
      title: 'FairShare',
      debugShowCheckedModeBanner: false,
      theme: themeNotifier.lightTheme,
      darkTheme: themeNotifier.darkTheme,
      themeMode: themeMode,
      routerConfig: router,
      builder: (context, child) {
        if (child == null) return const SizedBox.shrink();
        return Container(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: child,
        );
      },
    );
  }
}
