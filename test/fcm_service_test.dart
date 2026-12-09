import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:view360_direct_chat_example/services/fcm_service.dart';

void main() {
  group('AppNotificationService.extractForegroundNotification', () {
    test('skips incoming call payloads', () {
      const message = RemoteMessage(
        notification: RemoteNotification(
          title: 'Incoming Call',
          body: 'Alice is calling',
        ),
        data: {'type': 'incoming_call', 'callId': 'call-1'},
      );

      final result = AppNotificationService.extractForegroundNotification(
        message,
        platform: TargetPlatform.android,
      );

      expect(result, isNull);
    });

    test('skips cancel call payloads', () {
      const message = RemoteMessage(
        data: {'type': 'cancel_call', 'callId': 'call-1'},
      );

      final result = AppNotificationService.extractForegroundNotification(
        message,
        platform: TargetPlatform.android,
      );

      expect(result, isNull);
    });

    test('extracts notification payload on Android', () {
      const message = RemoteMessage(
        notification: RemoteNotification(
          title: 'New message',
          body: 'Hello from support',
        ),
        data: {'chatId': '123'},
      );

      final result = AppNotificationService.extractForegroundNotification(
        message,
        platform: TargetPlatform.android,
      );

      expect(result, isNotNull);
      expect(result!.title, 'New message');
      expect(result.body, 'Hello from support');
      expect(result.payload, '{"chatId":"123"}');
    });

    test('skips notification payload on iOS to avoid duplicate banners', () {
      const message = RemoteMessage(
        notification: RemoteNotification(
          title: 'New message',
          body: 'Hello from support',
        ),
      );

      final result = AppNotificationService.extractForegroundNotification(
        message,
        platform: TargetPlatform.iOS,
      );

      expect(result, isNull);
    });

    test('extracts data-only payload on iOS and Android', () {
      const message = RemoteMessage(
        data: {'title': 'Chat update', 'message': 'Agent joined'},
      );

      final iosResult = AppNotificationService.extractForegroundNotification(
        message,
        platform: TargetPlatform.iOS,
      );
      final androidResult =
          AppNotificationService.extractForegroundNotification(
            message,
            platform: TargetPlatform.android,
          );

      expect(iosResult, isNotNull);
      expect(iosResult!.title, 'Chat update');
      expect(iosResult.body, 'Agent joined');

      expect(androidResult, isNotNull);
      expect(androidResult!.title, 'Chat update');
      expect(androidResult.body, 'Agent joined');
    });

    test('skips empty payload without title or body', () {
      const message = RemoteMessage(data: {'silent': 'true'});

      final result = AppNotificationService.extractForegroundNotification(
        message,
        platform: TargetPlatform.android,
      );

      expect(result, isNull);
    });
  });
}
