import 'dart:async';
import 'dart:developer';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:view360_call/view360_call.dart';
import 'package:view360directchat/view360directchat.dart';

import 'core/constants/app_constants.dart';
import 'core/services/call_service.dart';
import 'features/Home/home_screen.dart';
import 'features/chat/chat_screen.dart';
import 'features/chat/presentation/providers/chat_provider.dart';
import 'firebase_options.dart';
import 'services/fcm_service.dart';

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  }
  log(
    '[CallInvitation][Background] FCM received: messageId=${message.messageId}, '
    'isIncomingCall=${IncomingCallParser.isIncomingCall(message.data)}, '
    'isCancelCall=${IncomingCallParser.isCancelCall(message.data)}, '
    'data=${message.data}',
  );
  await View360Call.backgroundMessageHandler(message);
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 1. Initialize Firebase with current platform options
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // 2. Register View360Call SDK background handler with trigger logging
  FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

  // 3. Initialize foreground & push notification presentation
  await AppNotificationService.instance.initialize();

  // 4. Initialize host services
  final prefs = await SharedPreferences.getInstance();
  final hasActiveChatSession = prefs.getBool('hasActiveChatSession') ?? false;

  await View360.init(
    View360Config(
      baseUrl: AppConstants.chatBaseUrl,
      appId: AppConstants.chatAppId,
    ),
  );

  // 5. Configure CallService with root navigator key and attach call listeners
  CallService.instance.setNavigatorKey(rootNavigatorKey);
  unawaited(
    CallService.instance.initialize(
      registerUserOnInit: false,
      requestPermissionsOnInit: false,
    ),
  );
  CallService.instance.setNavigatorKey(rootNavigatorKey);

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: CallService.instance),
        ChangeNotifierProvider(
          create: (_) => ChatProvider(
            chatService: View360.chat,
            socketManager: View360.socket,
          ),
        ),
      ],
      child: MyApp(hasActiveChatSession: hasActiveChatSession),
    ),
  );
}

class MyApp extends StatelessWidget {
  final bool hasActiveChatSession;

  const MyApp({super.key, required this.hasActiveChatSession});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: rootNavigatorKey,
      debugShowCheckedModeBanner: false,
      title: 'View360 Direct Chat Example',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: hasActiveChatSession ? const ChatScreen() : const HomeScreen(),
    );
  }
}
