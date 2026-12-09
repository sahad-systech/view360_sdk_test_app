import 'dart:async';
import 'dart:convert';
import 'dart:developer';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:view360_call/view360_call.dart' hide CallService;

import '../core/services/call_service.dart';

class AppNotificationService {
  AppNotificationService._internal();
  static final AppNotificationService instance =
      AppNotificationService._internal();
  factory AppNotificationService() => instance;

  static const String _channelId = 'high_importance_channel';
  static const String _channelName = 'High Importance Notifications';
  static const String _channelDescription =
      'This channel is used for important notifications.';

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  bool _isInitialized = false;
  StreamSubscription<RemoteMessage>? _onMessageSubscription;

  Future<void> initialize() async {
    if (_isInitialized) return;
    _isInitialized = true;

    final settings = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );

    log('Notification permission: ${settings.authorizationStatus}');

    // Enable system banner, badge, and sound for foreground FCM notifications on iOS/macOS.
    await _messaging.setForegroundNotificationPresentationOptions(
      alert: true,
      badge: true,
      sound: true,
    );

    await _initializeLocalNotifications();

    // Listen for foreground FCM messages and display local notifications where needed.
    _onMessageSubscription = FirebaseMessaging.onMessage.listen(
      _handleForegroundMessage,
    );
  }

  Future<void> _initializeLocalNotifications() async {
    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );
    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
    );

    await _localNotifications.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: (NotificationResponse response) {
        log('Notification tapped: payload=${response.payload}');
      },
    );

    final androidPlugin = _localNotifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: _channelDescription,
        importance: Importance.high,
      ),
    );
  }

  /// Extracts display fields for a foreground FCM [message], returning `null`
  /// when the message is a call lifecycle event or already presented by iOS.
  @visibleForTesting
  static ({String? title, String? body, String? payload})?
  extractForegroundNotification(
    RemoteMessage message, {
    TargetPlatform? platform,
  }) {
    // Keep incoming call handling in CallService / IncomingCallScreen without duplicate banners.
    if (IncomingCallParser.isIncomingCall(message.data) ||
        IncomingCallParser.isCancelCall(message.data)) {
      return null;
    }

    // On iOS, setForegroundNotificationPresentationOptions already presents messages
    // that include a `notification` payload; only display local notifications for data-only messages.
    if ((platform ?? defaultTargetPlatform) == TargetPlatform.iOS &&
        message.notification != null) {
      return null;
    }

    final title =
        message.notification?.title ?? message.data['title']?.toString();
    final body =
        message.notification?.body ??
        message.data['body']?.toString() ??
        message.data['message']?.toString();

    if ((title == null || title.trim().isEmpty) &&
        (body == null || body.trim().isEmpty)) {
      return null;
    }

    return (
      title: title,
      body: body,
      payload: message.data.isNotEmpty ? jsonEncode(message.data) : null,
    );
  }

  Future<void> _handleForegroundMessage(RemoteMessage message) async {
    debugPrint(
      '[FCM][Foreground] Message received: messageId=${message.messageId}, '
      'title="${message.notification?.title}", '
      'body="${message.notification?.body}", '
      'data=${message.data}',
    );
    log('FCM foreground message received:');
    log(
      ' - notification: title="${message.notification?.title}", body="${message.notification?.body}"',
    );
    log(' - data: ${message.data}');

    if (IncomingCallParser.isIncomingCall(message.data)) {
      debugPrint(
        '[CallInvitation][Foreground] Call invitation payload detected! '
        'callServiceInitialized=${CallService.instance.isInitialized}, '
        'registeredUserId=${CallService.instance.registeredUserId}, '
        'data=${message.data}',
      );
      return;
    }

    if (IncomingCallParser.isCancelCall(message.data)) {
      debugPrint(
        '[CallInvitation][Foreground] Call cancel payload detected! data=${message.data}',
      );
      return;
    }

    final hasCallLikeKeys =
        message.data.containsKey('callId') ||
        message.data.containsKey('call_id') ||
        message.data.containsKey('roomName') ||
        message.data.containsKey('room_name') ||
        message.data.containsKey('callerId') ||
        message.data.containsKey('caller_id');
    if (hasCallLikeKeys) {
      debugPrint(
        '[CallInvitation][Foreground] Warning: payload has call keys but type='
        '"${message.data['type'] ?? message.data['notification_type']}" '
        'did not match incoming_call/cancel_call',
      );
    }

    final display = extractForegroundNotification(message);
    if (display == null) return;

    await showForegroundNotification(
      id: _notificationIdFor(message),
      title: display.title,
      body: display.body,
      payload: display.payload,
    );
  }

  Future<void> showForegroundNotification({
    required int id,
    String? title,
    String? body,
    String? payload,
  }) async {
    const androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDescription,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
    );
    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      presentBanner: true,
      presentList: true,
    );
    const details = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
    );

    await _localNotifications.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: details,
      payload: payload,
    );
  }

  int _notificationIdFor(RemoteMessage message) {
    final seed = message.messageId ?? '${DateTime.now().microsecondsSinceEpoch}';
    return seed.hashCode & 0x7fffffff;
  }

  Future<void> dispose() async {
    await _onMessageSubscription?.cancel();
    _onMessageSubscription = null;
    _isInitialized = false;
  }
}
