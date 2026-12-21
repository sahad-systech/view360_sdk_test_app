import 'package:firebase_core/firebase_core.dart';
// The view360directchat SDK builds its UI with flutter/material.dart, which
// looks up Flutter's own MaterialLocalizations (not material_ui's).
// ignore: deprecated_member_use
import 'package:flutter/material.dart'
    as flutter_material
    show DefaultMaterialLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:view360_call/view360_call.dart' hide CallService;
import 'package:view360directchat/view360directchat.dart';

import 'core/constants/app_constants.dart';
import 'core/services/call_service.dart';
import 'features/Home/home_screen.dart';
import 'features/chat/chat_screen.dart';
import 'features/chat/presentation/providers/chat_provider.dart';
import 'firebase_options.dart';

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

/// Entry point for the headless engine AppDelegate starts when a VoIP push
/// arrives before the UI engine exists. It only hosts the CallKit plugin.
@pragma('vm:entry-point')
void voipBackgroundMain() {}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 1. Initialize Firebase with current platform options
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // 2. Register the SDK's background handler (push setup runs in CallService.initialize)
  await View360Call.initializeBackgroundHandler();

  // 4. Initialize host services
  final prefs = await SharedPreferences.getInstance();
  final hasActiveChatSession = prefs.getBool('hasActiveChatSession') ?? false;

  await View360.init(
    View360Config(
      baseUrl: AppConstants.chatBaseUrl,
      appId: AppConstants.chatAppId,
    ),
  );

  // 5. Configure CallService with root navigator key (initialized in VoiceCallDemoScreen)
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

  // 6. If a call user is already registered, start the call SDK now rather than
  // waiting for VoiceCallDemoScreen. This attaches the CallKit listeners and
  // replays a call accepted from the lock screen / CallKit UI while the app was
  // terminated, which navigates to the call screen. Runs after the first frame
  // so the root navigator exists.
  final storedCallUserId = prefs.getString('view360_user_id');
  if (storedCallUserId != null && storedCallUserId.isNotEmpty) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      CallService.instance.initialize(
        userId: storedCallUserId,
        registerUserOnInit: false,
        requestPermissionsOnInit: false,
      );
    });
  }
}

class MyApp extends StatelessWidget {
  final bool hasActiveChatSession;

  const MyApp({super.key, required this.hasActiveChatSession});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: rootNavigatorKey,
      debugShowCheckedModeBanner: false,
      localizationsDelegates: const [
        flutter_material.DefaultMaterialLocalizations.delegate,
      ],
      title: 'View360 Direct Chat Example',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: hasActiveChatSession ? const ChatScreen() : const HomeScreen(),
    );
  }
}
