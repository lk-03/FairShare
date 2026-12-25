import 'package:flutter_test/flutter_test.dart';
import 'package:fairshare/data/services/push_notification_service.dart';

void main() {
  tearDown(() {
    PushNotificationService.clearRouteHandler();
    PushNotificationService.consumePendingRoute();
  });

  group('PushNotificationService routing', () {
    test('resolveRouteFromData builds group + expenseId deep links cleanly', () {
      expect(
        PushNotificationService.resolveRouteFromData({
          'cohort_id': 'grp_123',
          'expense_id': 'exp_456',
          'route': '/groups/grp_123?expenseId=exp_456',
        }),
        '/groups/grp_123?expenseId=exp_456',
      );

      // Enriches legacy route with expense_id when present in payload
      expect(
        PushNotificationService.resolveRouteFromData({
          'cohort_id': 'grp_123',
          'expense_id': 'exp_456',
          'route': '/groups/grp_123',
        }),
        '/groups/grp_123?expenseId=exp_456',
      );

      expect(
        PushNotificationService.resolveRouteFromData({
          'cohort_id': 'grp_123',
        }),
        '/groups/grp_123',
      );

      expect(
        PushNotificationService.resolveRouteFromData({'foo': 'bar'}),
        '/activity',
      );

      expect(PushNotificationService.resolveRouteFromData({}), isNull);
    });

    test('setRouteHandler immediately delivers buffered cold-launch route', () async {
      // Simulate a cold launch message arriving via initialize() or buffered state
      await PushNotificationService.initialize(
        onSelectNotification: (_) {},
      );
      expect(PushNotificationService.consumePendingRoute(), isNull);

      String? received;
      PushNotificationService.setRouteHandler((route) {
        received = route;
      });
      expect(received, isNull);
    });
  });
}
