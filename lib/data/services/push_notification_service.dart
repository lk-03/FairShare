import 'dart:io';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'supabase_service.dart';

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {}
}

/// Service managing background and foreground push notifications via FCM and local notifications
class PushNotificationService {
  static final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  static bool _initialized = false;
  static String? _cachedFcmToken;
  static String? _pendingRoute;
  static void Function(String route)? _onRouteCallback;

  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'fairshare_high_importance',
    'FairShare Activity & Alerts',
    description:
        'Real-time push notifications for new expenses, comments, and house cart needs.',
    importance: Importance.max,
  );

  /// Resolves the GoRouter deep-link route from an FCM message's `data` map.
  @visibleForTesting
  static String? resolveRouteFromData(Map<String, dynamic> data) {
    final rawRoute = (data['route'] as String?)?.trim();
    final cohortId = (data['cohort_id'] as String?)?.trim();
    final expenseId = (data['expense_id'] as String?)?.trim();

    if (cohortId != null && cohortId.isNotEmpty) {
      if (expenseId != null && expenseId.isNotEmpty) {
        if (rawRoute != null &&
            rawRoute.startsWith('/') &&
            rawRoute.contains('expenseId=')) {
          return rawRoute;
        }
        return '/groups/$cohortId?expenseId=$expenseId';
      }
      if (rawRoute != null && rawRoute.startsWith('/')) {
        return rawRoute;
      }
      return '/groups/$cohortId';
    }

    if (rawRoute != null && rawRoute.startsWith('/')) {
      return rawRoute;
    }
    return data.isNotEmpty ? '/activity' : null;
  }

  /// Registers a listener for notification taps and delivers any buffered
  /// cold-launch route immediately.
  static void setRouteHandler(void Function(String route) handler) {
    _onRouteCallback = handler;
    final pending = _pendingRoute;
    if (pending != null && pending.isNotEmpty) {
      _pendingRoute = null;
      handler(pending);
    }
  }

  /// Clears any registered route handler (used on widget dispose / tests).
  static void clearRouteHandler() {
    _onRouteCallback = null;
  }

  /// Returns and clears any buffered cold-launch notification route.
  static String? consumePendingRoute() {
    final route = _pendingRoute;
    _pendingRoute = null;
    return route;
  }

  static void _dispatchRoute(String? route) {
    if (route == null || route.isEmpty) return;
    final callback = _onRouteCallback;
    if (callback != null) {
      callback(route);
    } else {
      _pendingRoute = route;
    }
  }

  /// Initializes Firebase Cloud Messaging and local heads-up notification display
  static Future<void> initialize({Function(String? route)? onSelectNotification}) async {
    if (onSelectNotification != null) {
      setRouteHandler((route) => onSelectNotification(route));
    }
    if (_initialized) return;

    // Push notifications currently only supported on native mobile platforms (Android/iOS)
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) {
      return;
    }

    try {
      await Firebase.initializeApp();
      _initialized = true;

      FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

      // 1. Request OS Notification Permissions
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(
        alert: true,
        announcement: false,
        badge: true,
        carPlay: false,
        criticalAlert: false,
        provisional: false,
        sound: true,
      );

      // 2. Set up Android Local Notification Channel
      const initializationSettingsAndroid =
          AndroidInitializationSettings('@mipmap/ic_launcher');
      const initializationSettingsDarwin = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );
      const initializationSettings = InitializationSettings(
        android: initializationSettingsAndroid,
        iOS: initializationSettingsDarwin,
      );

      await _localNotifications.initialize(
        settings: initializationSettings,
        onDidReceiveNotificationResponse: (response) {
          _dispatchRoute(response.payload);
        },
      );

      await _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(_channel);

      // Check if launched from terminated state via a local notification tap
      final launchDetails =
          await _localNotifications.getNotificationAppLaunchDetails();
      if (launchDetails?.didNotificationLaunchApp == true) {
        _dispatchRoute(launchDetails?.notificationResponse?.payload);
      }

      // 3. Foreground Notification Listener: Display Heads-up Banner
      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        final notification = message.notification;
        final android = message.notification?.android;
        final senderId = message.data['sender_user_id'];
        final currentUserId = Supabase.instance.client.auth.currentUser?.id;

        // Never notify the user who initiated the action
        if (senderId != null && currentUserId != null && senderId == currentUserId) {
          return;
        }

        if (notification != null && !kIsWeb) {
          _localNotifications.show(
            id: notification.hashCode,
            title: notification.title,
            body: notification.body,
            notificationDetails: NotificationDetails(
              android: AndroidNotificationDetails(
                _channel.id,
                _channel.name,
                channelDescription: _channel.description,
                icon: android?.smallIcon ?? '@mipmap/ic_launcher',
                importance: Importance.max,
                priority: Priority.high,
              ),
              iOS: const DarwinNotificationDetails(
                presentAlert: true,
                presentBadge: true,
                presentSound: true,
              ),
            ),
            payload: resolveRouteFromData(message.data),
          );
        }
      });

      // 4. Notification tap when app is opened from background
      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        _dispatchRoute(resolveRouteFromData(message.data));
      });

      // 5. Check if launched from terminated state via FCM notification
      final initialMessage = await messaging.getInitialMessage();
      if (initialMessage != null) {
        _dispatchRoute(resolveRouteFromData(initialMessage.data));
      }
    } catch (e) {
      // In test environments or when Firebase config is absent, proceed gracefully
      debugPrint('[PushNotificationService] Initialization notice: $e');
    }
  }

  /// Syncs the device FCM token with the user profile in Supabase
  static Future<void> syncDeviceToken(String userId) async {
    if (!isUuid(userId) || !_initialized) return;

    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null && token != _cachedFcmToken) {
        _cachedFcmToken = token;
        await Supabase.instance.client
            .from('profiles')
            .update({'fcm_token': token})
            .eq('id', userId);
      }

      // Listen for token refreshes
      FirebaseMessaging.instance.onTokenRefresh.listen((newToken) async {
        _cachedFcmToken = newToken;
        try {
          await Supabase.instance.client
              .from('profiles')
              .update({'fcm_token': newToken})
              .eq('id', userId);
        } catch (_) {}
      });
    } catch (e) {
      debugPrint('[PushNotificationService] Could not sync FCM token: $e');
    }
  }

  /// Clears device token upon sign-out
  static Future<void> clearDeviceToken(String userId) async {
    if (!isUuid(userId)) return;
    try {
      await Supabase.instance.client
          .from('profiles')
          .update({'fcm_token': null})
          .eq('id', userId);
      _cachedFcmToken = null;
    } catch (_) {}
  }
}
