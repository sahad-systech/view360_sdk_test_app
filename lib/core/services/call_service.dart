import 'dart:developer';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:view360_call/view360_call.dart';
import '../../../features/call/presentation/screen/active_call_screen.dart';
import '../../../features/call/presentation/screen/incoming_call_screen.dart';
import '../constants/app_constants.dart';

/// Central host-side service managing the [View360Call] SDK lifecycle,
/// event routing, FCM token registration, and navigation for voice calls.
class CallService extends ChangeNotifier {
  static final CallService instance = CallService._internal();
  CallService._internal();

  View360Call? _call;
  IncomingCallEvent? _currentIncomingCall;
  String _currentUserId = 'user-a';

  GlobalKey<NavigatorState>? _navigatorKey;

  bool _isIncomingScreenOpen = false;
  bool _isActiveScreenOpen = false;
  bool _isInitializing = false;

  /// The active SDK instance.
  View360Call? get call => _call;

  /// The currently active incoming-call event, if any.
  IncomingCallEvent? get currentIncomingCall => _currentIncomingCall;

  /// The current user ID registered for calling.
  String get currentUserId => _currentUserId;

  /// Current LiveKit calling state.
  View360CallState get state =>
      _call?.controller.state ?? const View360CallState();

  /// Whether the SDK instance has completed initialization.
  bool get isInitialized => _call?.isInitialized ?? false;

  /// Whether the SDK is currently initializing or registering the user.
  bool get isInitializing => _isInitializing;

  /// The registered/stored user ID from the active SDK instance, if available.
  String? get registeredUserId =>
      (_call?.isInitialized ?? false) ? _call?.userId : null;

  /// Assigns the root [NavigatorState] key for routing call screens.
  void setNavigatorKey(GlobalKey<NavigatorState> key) {
    _navigatorKey = key;
  }

  /// Initializes the View360Call SDK with the host app configuration.
  Future<void> initialize({
    String? userId,
    String? userName,
    String? userEmail,
    bool registerUserOnInit = true,
    bool requestPermissionsOnInit = true,
  }) async {
    if (_isInitializing) return;
    _isInitializing = true;
    notifyListeners();

    final trimmedUserId = userId?.trim();
    final trimmedUserName = userName?.trim();
    final trimmedUserEmail = userEmail?.trim();
    final shouldRegisterUser =
        registerUserOnInit &&
        trimmedUserName != null &&
        trimmedUserName.isNotEmpty &&
        trimmedUserEmail != null &&
        trimmedUserEmail.isNotEmpty;

    if (trimmedUserId != null && trimmedUserId.isNotEmpty) {
      _currentUserId = trimmedUserId;
    }

    try {
      final effectiveExplicitUserId =
          (trimmedUserId != null && trimmedUserId.isNotEmpty)
          ? trimmedUserId
          : (shouldRegisterUser ? null : _currentUserId);

      final config = View360CallConfig(
        serverUrl: AppConstants.defaultLiveKitUrl,
        apiBaseUrl: AppConstants.defaultTokenServerUrl,
        userId: effectiveExplicitUserId,
        userName: trimmedUserName,
        userEmail: trimmedUserEmail,
        autoConnectOnAccept: true,
      );

      // Clean up previous call listeners if re-initializing with new userId
      if (_call != null) {
        _call!.controller.removeListener(_onCallControllerStateChanged);
      }

      _call = View360Call(config: config);

      // Register call lifecycle callbacks
      _registerCallbacks(_call!);

      // Initialize SDK: registers user (if name & email provided) and FCM token with backend server
      await _call!.initialize(
        userId: effectiveExplicitUserId,
        userName: trimmedUserName,
        userEmail: trimmedUserEmail,
        baseUrl: AppConstants.defaultTokenServerUrl,
        registerUserOnInit: registerUserOnInit,
        requestPermissionsOnInit: requestPermissionsOnInit,
      );

      final resolvedUserId = _call!.userId;
      if (resolvedUserId != null && resolvedUserId.isNotEmpty) {
        _currentUserId = resolvedUserId;
      }

      _call!.controller.addListener(_onCallControllerStateChanged);

      log('[CallService] Initialized successfully for user: $_currentUserId');
      notifyListeners();
    } catch (e, stackTrace) {
      log(
        '[CallService] Initialization error: $e',
        error: e,
        stackTrace: stackTrace,
      );
    } finally {
      _isInitializing = false;
      notifyListeners();
    }
  }

  void _registerCallbacks(View360Call call) {
    // 1. Incoming Call received (Foreground FCM)
    call.onIncomingCall = (IncomingCallEvent event) {
      log(
        '[CallService] Incoming call received: ${event.callId} from ${event.callerId}',
      );
      _currentIncomingCall = event;
      notifyListeners();

      _showIncomingCallScreen(event);
    };

    // 2. Call Accepted (via native CallKit / notification action or SDK)
    call.onCallAccepted = (CallActionEvent action) {
      log('[CallService] Call accepted: ${action.callId}');
      _currentIncomingCall = null;
      _dismissIncomingCallScreen();

      final roomName =
          action.roomName ?? action.extra['roomName']?.toString() ?? '';
      final callerName =
          action.callerName ?? action.extra['callerName']?.toString();

      if (roomName.isNotEmpty) {
        _showActiveCallScreen(roomName: roomName, callerName: callerName);
      }
    };

    // 3. Call Rejected (via native CallKit / notification action)
    call.onCallRejected = (CallActionEvent action) {
      log('[CallService] Call rejected: ${action.callId}');
      _currentIncomingCall = null;
      _dismissIncomingCallScreen();
      notifyListeners();
    };

    // 4. Call Cancelled by Remote Caller
    call.onCallCancelled = (String callId) {
      log('[CallService] Call cancelled by caller: $callId');
      if (_currentIncomingCall?.callId == callId) {
        _currentIncomingCall = null;
        _dismissIncomingCallScreen();
        notifyListeners();
      }
    };

    // 5. Call Timeout (no answer)
    call.onCallTimeout = (CallActionEvent action) {
      log('[CallService] Call timeout: ${action.callId}');
      _currentIncomingCall = null;
      _dismissIncomingCallScreen();
      notifyListeners();
    };

    // 6. Call Ended
    call.onCallEnded = (CallActionEvent action) {
      log('[CallService] Call ended: ${action.callId}');
      _currentIncomingCall = null;
      _dismissIncomingCallScreen();
      _dismissActiveCallScreen();
      notifyListeners();
    };
  }

  void _onCallControllerStateChanged() {
    notifyListeners();
  }

  // --- UI Routing Helpers ---

  void _showIncomingCallScreen(IncomingCallEvent event) {
    if (_isIncomingScreenOpen || _isActiveScreenOpen) {
      log('[CallService] Incoming or active screen already open, skipping navigation');
      return;
    }

    final nav = _navigatorKey?.currentState;
    if (nav == null) {
      log('[CallService] Navigator key not available for incoming call screen');
      return;
    }

    _isIncomingScreenOpen = true;
    nav
        .push(
          MaterialPageRoute(
            builder: (context) => IncomingCallScreen(event: event),
          ),
        )
        .then((_) {
          _isIncomingScreenOpen = false;
        });
  }

  void _dismissIncomingCallScreen() {
    if (_isIncomingScreenOpen) {
      final nav = _navigatorKey?.currentState;
      if (nav != null && nav.canPop()) {
        nav.pop();
      }
      _isIncomingScreenOpen = false;
    }
  }

  void _showActiveCallScreen({
    required String roomName,
    String? callerName,
  }) {
    if (_isActiveScreenOpen) return;

    final nav = _navigatorKey?.currentState;
    if (nav == null) {
      log('[CallService] Navigator key not available for active call screen');
      return;
    }

    _isActiveScreenOpen = true;
    nav
        .push(
          MaterialPageRoute(
            builder: (context) => ActiveCallScreen(
              call: _call!,
              participantName: _currentUserId,
              roomName: roomName,
            ),
          ),
        )
        .then((_) {
          _isActiveScreenOpen = false;
        });
  }

  void _dismissActiveCallScreen() {
    if (_isActiveScreenOpen) {
      final nav = _navigatorKey?.currentState;
      if (nav != null && nav.canPop()) {
        nav.pop();
      }
      _isActiveScreenOpen = false;
    }
  }

  // --- Public Call Action Methods ---

  /// Accepts an incoming call from in-app UI.
  Future<void> acceptCall(IncomingCallEvent event) async {
    _dismissIncomingCallScreen();
    _currentIncomingCall = null;

    if (_call == null) return;

    try {
      // SDK dismisses native notification and connects if autoConnectOnAccept is false
      // If autoConnectOnAccept is true, connect() is executed by acceptCall
      await _call!.acceptCall(event);
      _showActiveCallScreen(
        roomName: event.roomName,
        callerName: event.callerName ?? event.callerId,
      );
    } catch (e, stackTrace) {
      log('[CallService] Error accepting call: $e', error: e, stackTrace: stackTrace);
    }
  }

  /// Rejects an incoming call from in-app UI.
  Future<void> rejectCall(IncomingCallEvent event) async {
    _dismissIncomingCallScreen();
    _currentIncomingCall = null;

    if (_call != null) {
      try {
        await _call!.rejectCall(event);
      } catch (e) {
        log('[CallService] Error rejecting call: $e');
      }
    }
    notifyListeners();
  }

  /// Ends the active call and disconnects from LiveKit.
  Future<void> endCall() async {
    _dismissActiveCallScreen();
    if (_call != null) {
      try {
        await _call!.disconnect();
      } catch (e) {
        log('[CallService] Error disconnecting call: $e');
      }
    }
    notifyListeners();
  }

  /// Requests notification and microphone permissions at runtime,
  /// and checks Android 14+ Full-Screen Intent settings.
  Future<bool> requestPermissions({bool includeMicrophone = true}) async {
    try {
      // 1. Request POST_NOTIFICATIONS (Android 13+)
      final notifStatus = await Permission.notification.request();
      log('[CallService] Notification permission status: $notifStatus');

      // 2. Request microphone if needed
      if (includeMicrophone) {
        final micStatus = await Permission.microphone.request();
        log('[CallService] Microphone permission status: $micStatus');
      }

      // 3. Check and request Full-Screen Intent on Android 14+ (API 34+)
      try {
        final canUseFSI = await FlutterCallkitIncoming.canUseFullScreenIntent();
        log('[CallService] canUseFullScreenIntent: $canUseFSI');
        if (canUseFSI == false) {
          log('[CallService] Requesting Full-Screen Intent permission in system settings');
          await FlutterCallkitIncoming.requestFullIntentPermission();
        }
      } catch (e) {
        log('[CallService] Note on full-screen intent check: $e');
      }

      return notifStatus.isGranted;
    } catch (e) {
      log('[CallService] Error requesting permissions: $e');
      return false;
    }
  }

  @override
  void dispose() {
    _call?.controller.removeListener(_onCallControllerStateChanged);
    super.dispose();
  }
}
