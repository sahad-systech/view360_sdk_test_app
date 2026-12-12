import 'dart:async';
import 'dart:developer';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:view360_call/view360_call.dart';
import '../../../features/call/presentation/screen/active_call_screen.dart';
import '../../../features/call/presentation/screen/call_connection_screen.dart';
import '../../../features/call/presentation/screen/incoming_call_screen.dart';
import '../constants/app_constants.dart';

/// Central host-side service managing the [View360Call] SDK lifecycle,
/// event routing, FCM token registration, and navigation for voice calls.
class CallService extends ChangeNotifier {
  static final CallService instance = CallService._internal();
  CallService._internal();

  View360Call? _call;
  IncomingCallEvent? _currentIncomingCall;
  String? _activeCallId;
  String _currentUserId = 'user-a';

  GlobalKey<NavigatorState>? _navigatorKey;

  bool _isIncomingScreenOpen = false;
  bool _isConnectionScreenOpen = false;
  bool _isActiveScreenOpen = false;
  bool _isInitializing = false;
  int _connectionRouteToken = 0;
  final Set<String> _suppressedEndedCallIds = {};
  final Set<String> _inFlightAcceptCallIds = {};
  Future<void>? _initFuture;
  StreamSubscription<IncomingCallEvent>? _incomingCallStreamSub;

  /// The active SDK instance.
  View360Call? get call => _call;

  /// The currently active incoming-call event, if any.
  IncomingCallEvent? get currentIncomingCall => _currentIncomingCall;

  /// The active call ID for the ongoing or ringing call, if any.
  String? get activeCallId => _activeCallId;

  /// The current user ID registered for calling.
  String get currentUserId => _currentUserId;

  /// Current LiveKit calling state.
  View360CallState get state =>
      _call?.controller.state ?? const View360CallState();

  /// Whether the SDK instance has completed initialization.
  bool get isInitialized => _call?.isInitialized ?? false;

  /// Whether the SDK is currently initializing or registering the user.
  bool get isInitializing => _isInitializing;

  /// Whether the intermediate connection screen is currently presented.
  bool get isConnectionScreenOpen => _isConnectionScreenOpen;

  /// Whether the active call screen is currently presented.
  bool get isActiveScreenOpen => _isActiveScreenOpen;

  /// The registered/stored user ID from the active SDK instance, if available.
  String? get registeredUserId =>
      (_call?.isInitialized ?? false) ? _call?.userId : null;

  /// Assigns the root [NavigatorState] key for routing call screens.
  void setNavigatorKey(GlobalKey<NavigatorState> key) {
    _navigatorKey = key;
  }

  /// Stores the active call identifier for caller or receiver lifecycle actions.
  void setActiveCallId(String? callId) {
    final trimmed = callId?.trim();
    _activeCallId = (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  /// Clears the stored active call identifier if it matches [callId] (or unconditionally if omitted).
  void clearActiveCallId([String? callId]) {
    if (callId == null || _activeCallId == callId.trim()) {
      _activeCallId = null;
    }
  }

  /// Temporarily suppresses duplicate CallKit `ended` callbacks triggered when
  /// dismissing a call notification programmatically.
  void suppressEndedNotification(String callId) {
    final trimmed = callId.trim();
    if (trimmed.isEmpty) return;
    _suppressedEndedCallIds.add(trimmed);
    Future<void>.delayed(const Duration(seconds: 2), () {
      _suppressedEndedCallIds.remove(trimmed);
    });
  }

  /// Displays a non-blocking error banner/snackbar on the root [ScaffoldMessenger].
  void showErrorFeedback(String message) {
    final trimmed = message.trim();
    if (trimmed.isEmpty) return;
    final context = _navigatorKey?.currentContext;
    if (context == null) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(trimmed),
          backgroundColor: const Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  /// Attaches a [View360Call] instance and registers lifecycle callbacks for testing.
  @visibleForTesting
  void attachCallForTesting(View360Call? call, {String? activeCallId}) {
    _incomingCallStreamSub?.cancel();
    _incomingCallStreamSub = null;
    _call?.controller.removeListener(_onCallControllerStateChanged);
    _call = call;
    _activeCallId = activeCallId;
    _currentIncomingCall = null;
    _isIncomingScreenOpen = false;
    _isConnectionScreenOpen = false;
    _isActiveScreenOpen = false;
    _connectionRouteToken++;
    _inFlightAcceptCallIds.clear();
    _suppressedEndedCallIds.clear();
    if (call != null) {
      _registerCallbacks(call);
      call.controller.addListener(_onCallControllerStateChanged);
    }
  }

  /// Initializes the View360Call SDK with the host app configuration.
  Future<void> initialize({
    String? userId,
    String? userName,
    String? userEmail,
    bool registerUserOnInit = true,
    bool requestPermissionsOnInit = true,
  }) async {
    final trimmedUserId = userId?.trim();
    final trimmedUserName = userName?.trim();
    final trimmedUserEmail = userEmail?.trim();
    final shouldRegisterUser =
        registerUserOnInit &&
        trimmedUserName != null &&
        trimmedUserName.isNotEmpty &&
        trimmedUserEmail != null &&
        trimmedUserEmail.isNotEmpty;

    if (_initFuture != null) {
      await _initFuture;
      if (!shouldRegisterUser &&
          (trimmedUserId == null || trimmedUserId.isEmpty) &&
          isInitialized) {
        return;
      }
    }

    final future = _performInitialize(
      trimmedUserId: trimmedUserId,
      trimmedUserName: trimmedUserName,
      trimmedUserEmail: trimmedUserEmail,
      shouldRegisterUser: shouldRegisterUser,
      registerUserOnInit: registerUserOnInit,
      requestPermissionsOnInit: requestPermissionsOnInit,
    );
    _initFuture = future;
    try {
      await future;
    } finally {
      if (identical(_initFuture, future)) {
        _initFuture = null;
      }
    }
  }

  Future<void> _performInitialize({
    required String? trimmedUserId,
    required String? trimmedUserName,
    required String? trimmedUserEmail,
    required bool shouldRegisterUser,
    required bool registerUserOnInit,
    required bool requestPermissionsOnInit,
  }) async {
    _isInitializing = true;
    notifyListeners();

    if (trimmedUserId != null && trimmedUserId.isNotEmpty) {
      _currentUserId = trimmedUserId;
    }

    try {
      final effectiveExplicitUserId =
          (trimmedUserId != null && trimmedUserId.isNotEmpty)
          ? trimmedUserId
          : null;

      debugPrint(
        '[CallService] Initializing View360Call '
        '(explicitUserId=$effectiveExplicitUserId, '
        'registerUserOnInit=$registerUserOnInit, '
        'shouldRegisterUser=$shouldRegisterUser)',
      );

      final config = View360CallConfig(
        serverUrl: AppConstants.defaultLiveKitUrl,
        apiBaseUrl: AppConstants.defaultTokenServerUrl,
        userId: effectiveExplicitUserId,
        userName: trimmedUserName,
        userEmail: trimmedUserEmail,
        autoConnectOnAccept: false,
      );

      // Clean up previous call instance and listeners if re-initializing
      await _incomingCallStreamSub?.cancel();
      _incomingCallStreamSub = null;
      if (_call != null) {
        _call!.controller.removeListener(_onCallControllerStateChanged);
        _call!.dispose();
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

      debugPrint(
        '[CallService] Initialized successfully for user: $resolvedUserId '
        '(fcmTokenPresent=${_call!.fcmToken != null})',
      );
      log('[CallService] Initialized successfully for user: $_currentUserId');
      notifyListeners();
    } catch (e, stackTrace) {
      debugPrint('[CallService] Initialization error: $e');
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
    _incomingCallStreamSub = call.incomingCallStream.listen(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        debugPrint(
          '[CallInvitation][CallService] Failed to parse/handle incoming call payload: $error',
        );
      },
    );

    // 1. Incoming Call received (Foreground FCM)
    call.onIncomingCall = (IncomingCallEvent event) {
      debugPrint(
        '[CallInvitation][CallService] Incoming call triggered! '
        'callId=${event.callId}, callerId=${event.callerId}, '
        'callerName=${event.callerName}, receiverId=${event.receiverId}, '
        'roomName=${event.roomName}',
      );
      log(
        '[CallService] Incoming call received: ${event.callId} from ${event.callerId}',
      );
      _currentIncomingCall = event;
      notifyListeners();

      _showIncomingCallScreen(event);
    };

    // 2. Call Accepted (via native CallKit / notification action or SDK)
    call.onCallAccepted = (CallActionEvent action) async {
      debugPrint(
        '[CallInvitation][CallService] Call accepted: ${action.callId} '
        '(roomName=${action.roomName ?? action.extra['roomName']})',
      );
      log('[CallService] Call accepted: ${action.callId}');
      if (_inFlightAcceptCallIds.contains(action.callId) ||
          (_activeCallId == action.callId &&
              (_isActiveScreenOpen || _isConnectionScreenOpen))) {
        return;
      }

      _inFlightAcceptCallIds.add(action.callId);
      suppressEndedNotification(action.callId);
      _currentIncomingCall = null;

      try {
        final CallAcceptResponse res = await call.acceptCallById(
          callId: action.callId,
          connectToRoom: false,
        );

        if (!res.success || res.data == null) {
          debugPrint(
            '[CallService] Failed to accept call (${res.statusCode}): ${res.message}',
          );
          log(
            '[CallService] Failed to accept call (${res.statusCode}): ${res.message}',
          );
          _suppressedEndedCallIds.remove(action.callId);
          clearActiveCallId(action.callId);
          _dismissIncomingCallScreen();
          showErrorFeedback(
            res.message.isNotEmpty ? res.message : 'Failed to accept call',
          );
          notifyListeners();
          return;
        }

        final fallbackRoomName =
            action.roomName ?? action.extra['roomName']?.toString() ?? '';
        final callerName =
            action.callerName ??
            action.extra['callerName']?.toString() ??
            action.callerId;

        await _handleAcceptedCallConnection(
          call: call,
          accepted: res.data!,
          fallbackCallId: action.callId,
          fallbackRoomName: fallbackRoomName,
          callerName: callerName,
        );
      } catch (e, stackTrace) {
        _suppressedEndedCallIds.remove(action.callId);
        clearActiveCallId(action.callId);
        _dismissIncomingCallScreen();
        log(
          '[CallService] Error accepting call by ID: $e',
          error: e,
          stackTrace: stackTrace,
        );
        showErrorFeedback(e.toString().replaceFirst('Exception: ', ''));
        notifyListeners();
      } finally {
        _inFlightAcceptCallIds.remove(action.callId);
      }
    };

    // 3. Call Rejected (via native CallKit / notification action)
    call.onCallRejected = (CallActionEvent action) async {
      final trimmedCallId = action.callId.trim();
      if (_inFlightAcceptCallIds.contains(action.callId) ||
          _inFlightAcceptCallIds.contains(trimmedCallId) ||
          _activeCallId == trimmedCallId ||
          _suppressedEndedCallIds.contains(trimmedCallId)) {
        debugPrint(
          '[CallInvitation][CallService] Ignoring suppressed/stale reject for ${action.callId}',
        );
        return;
      }
      debugPrint(
        '[CallInvitation][CallService] Call rejected: ${action.callId}',
      );
      log('[CallService] Call rejected: ${action.callId}');
      suppressEndedNotification(action.callId);
      _currentIncomingCall = null;
      clearActiveCallId(action.callId);
      _dismissIncomingCallScreen();

      try {
        final CallRejectResponse res = await call.rejectCallById(
          callId: action.callId,
        );
        if (res.success) {
          debugPrint('Call rejected at ${res.data?.endedAt}');
        } else {
          debugPrint('Reject failed (${res.statusCode}): ${res.message}');
          if (res.message.isNotEmpty) {
            showErrorFeedback(res.message);
          }
        }
      } catch (e, stackTrace) {
        log(
          '[CallService] Error rejecting call by ID: $e',
          error: e,
          stackTrace: stackTrace,
        );
        showErrorFeedback(e.toString().replaceFirst('Exception: ', ''));
      }
      notifyListeners();
    };

    // 4. Call Cancelled by Remote Caller
    call.onCallCancelled = (String callId) {
      debugPrint(
        '[CallInvitation][CallService] Call cancelled by caller: $callId',
      );
      log('[CallService] Call cancelled by caller: $callId');
      if (_currentIncomingCall?.callId == callId || _activeCallId == callId) {
        _currentIncomingCall = null;
        clearActiveCallId(callId);
        _dismissIncomingCallScreen();
        _dismissConnectionScreen();
        notifyListeners();
      }
    };

    // 5. Call Timeout (no answer)
    call.onCallTimeout = (CallActionEvent action) {
      debugPrint(
        '[CallInvitation][CallService] Call timeout: ${action.callId}',
      );
      log('[CallService] Call timeout: ${action.callId}');
      _currentIncomingCall = null;
      clearActiveCallId(action.callId);
      _dismissIncomingCallScreen();
      _dismissConnectionScreen();
      notifyListeners();
    };

    // 6. Call Ended
    call.onCallEnded = (CallActionEvent action) async {
      debugPrint('[CallInvitation][CallService] Call ended: ${action.callId}');
      log('[CallService] Call ended: ${action.callId}');
      if (_suppressedEndedCallIds.remove(action.callId)) {
        return;
      }
      final wasActiveCall = _activeCallId == action.callId;
      _currentIncomingCall = null;
      clearActiveCallId(action.callId);
      _dismissIncomingCallScreen();
      _dismissConnectionScreen();
      _dismissActiveCallScreen();
      if (wasActiveCall) {
        suppressEndedNotification(action.callId);
        try {
          final res = await call.endCall(callId: action.callId);
          if (res.success && res.data != null) {
            debugPrint(
              'Call ended (${res.data!.status}), duration: ${res.data!.duration}s',
            );
          } else {
            debugPrint('End call failed (${res.statusCode}): ${res.message}');
          }
        } catch (e) {
          log('[CallService] Error ending call on call ended: $e');
        }
      } else {
        try {
          await call.disconnect();
        } catch (e) {
          log('[CallService] Error disconnecting on call ended: $e');
        }
      }
      notifyListeners();
    };
  }

  void _onCallControllerStateChanged() {
    notifyListeners();
  }

  // --- UI Routing Helpers ---

  void _showIncomingCallScreen(IncomingCallEvent event) {
    if (_isIncomingScreenOpen ||
        _isConnectionScreenOpen ||
        _isActiveScreenOpen) {
      debugPrint(
        '[CallInvitation][CallService] Incoming or active screen already open, skipping navigation',
      );
      log(
        '[CallService] Incoming or active screen already open, skipping navigation',
      );
      return;
    }

    final nav = _navigatorKey?.currentState;
    if (nav == null) {
      debugPrint(
        '[CallInvitation][CallService] Navigator key not available for incoming call screen',
      );
      log('[CallService] Navigator key not available for incoming call screen');
      return;
    }

    debugPrint(
      '[CallInvitation][CallService] Presenting IncomingCallScreen for callId=${event.callId}',
    );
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

  void _showConnectionScreen({
    required String callId,
    required String roomName,
    String? callerName,
  }) {
    if (_isConnectionScreenOpen || _isActiveScreenOpen) return;

    final nav = _navigatorKey?.currentState;
    if (nav == null) {
      log('[CallService] Navigator key not available for connection screen');
      return;
    }

    final displayName = (callerName != null && callerName.trim().isNotEmpty)
        ? callerName.trim()
        : 'Caller';
    final token = ++_connectionRouteToken;
    _isConnectionScreenOpen = true;
    nav
        .push(
          MaterialPageRoute(
            builder: (context) => CallConnectionScreen(
              call: _call!,
              isCaller: false,
              callId: callId,
              participantName: _currentUserId,
              remoteDisplayName: displayName,
              roomName: roomName,
            ),
          ),
        )
        .then((_) {
          if (_connectionRouteToken == token) {
            _isConnectionScreenOpen = false;
          }
        });
  }

  /// Opens [CallConnectionScreen] for an outgoing call and waits until it closes
  /// or transitions to [ActiveCallScreen].
  Future<void> openOutgoingConnectionScreen({
    required BuildContext context,
    required View360Call call,
    required String targetUserId,
    required String participantName,
  }) async {
    if (_isConnectionScreenOpen || _isActiveScreenOpen) return;

    final nav = _navigatorKey?.currentState ?? Navigator.of(context);
    final token = ++_connectionRouteToken;
    _isConnectionScreenOpen = true;
    try {
      await nav.push(
        MaterialPageRoute(
          builder: (context) => CallConnectionScreen(
            call: call,
            isCaller: true,
            participantName: participantName,
            remoteDisplayName: targetUserId,
            targetUserId: targetUserId,
          ),
        ),
      );
    } finally {
      if (_connectionRouteToken == token) {
        _isConnectionScreenOpen = false;
      }
    }
  }

  /// Replaces [CallConnectionScreen] with [ActiveCallScreen] once the call is connected.
  void transitionConnectionToActiveCall({
    BuildContext? context,
    required View360Call call,
    required String callId,
    required String participantName,
    required String roomName,
  }) {
    if (_isActiveScreenOpen) return;

    final nav =
        _navigatorKey?.currentState ??
        (context != null ? Navigator.of(context) : null);
    if (nav == null) {
      log('[CallService] Navigator key not available for active call screen');
      return;
    }

    _connectionRouteToken++;
    _isConnectionScreenOpen = false;
    _isActiveScreenOpen = true;
    nav
        .pushReplacement(
          MaterialPageRoute(
            builder: (context) => ActiveCallScreen(
              call: call,
              callId: callId,
              participantName: participantName,
              roomName: roomName,
            ),
          ),
        )
        .then((_) {
          _isActiveScreenOpen = false;
        });
  }

  void _dismissConnectionScreen() {
    if (_isConnectionScreenOpen) {
      final nav = _navigatorKey?.currentState;
      if (nav != null && nav.canPop()) {
        nav.pop();
      }
      _connectionRouteToken++;
      _isConnectionScreenOpen = false;
    }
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

  /// Navigates to [CallConnectionScreen] immediately after a call is accepted on
  /// the backend, connects to the LiveKit room, and transitions to
  /// [ActiveCallScreen] only after the connection succeeds.
  Future<void> _handleAcceptedCallConnection({
    required View360Call call,
    required AcceptedCall accepted,
    required String fallbackCallId,
    required String fallbackRoomName,
    String? callerName,
  }) async {
    final activeCallId = accepted.callId.isNotEmpty
        ? accepted.callId
        : fallbackCallId;
    _activeCallId = activeCallId;
    debugPrint(
      'Accepted call $activeCallId, connecting to room: ${accepted.roomName}',
    );
    _dismissIncomingCallScreen();

    final roomName = accepted.roomName.isNotEmpty
        ? accepted.roomName
        : fallbackRoomName;

    if (roomName.isNotEmpty) {
      _showConnectionScreen(
        callId: activeCallId,
        roomName: roomName,
        callerName: callerName,
      );
    }
    notifyListeners();

    try {
      await call.connectToAcceptedCall(
        accepted,
        fallbackRoomName: roomName,
      );

      if (_activeCallId == activeCallId &&
          _isConnectionScreenOpen &&
          call.controller.state.status == View360CallStatus.connected &&
          roomName.isNotEmpty) {
        transitionConnectionToActiveCall(
          call: call,
          callId: activeCallId,
          participantName: _currentUserId,
          roomName: roomName,
        );
      }
      notifyListeners();
    } catch (e, stackTrace) {
      log(
        '[CallService] Error connecting to accepted call room: $e',
        error: e,
        stackTrace: stackTrace,
      );
      if (_activeCallId == activeCallId && !_isConnectionScreenOpen) {
        showErrorFeedback(e.toString().replaceFirst('Exception: ', ''));
      }
      notifyListeners();
    }
  }

  // --- Public Call Action Methods ---

  /// Accepts an incoming call from in-app UI via `POST /api/calls/accept`.
  Future<CallAcceptResponse> acceptCall(IncomingCallEvent event) async {
    if (_call == null) {
      _dismissIncomingCallScreen();
      _currentIncomingCall = null;
      const err = CallAcceptResponse(
        success: false,
        message: 'Call service is not initialized.',
      );
      showErrorFeedback(err.message);
      notifyListeners();
      return err;
    }

    if (_inFlightAcceptCallIds.contains(event.callId)) {
      return const CallAcceptResponse(
        success: false,
        message: 'Call accept already in progress.',
      );
    }

    _inFlightAcceptCallIds.add(event.callId);
    suppressEndedNotification(event.callId);

    try {
      // SDK dismisses native notification and calls POST /api/calls/accept first,
      // then connects to LiveKit once ActiveCallScreen is presented.
      final CallAcceptResponse res = await _call!.acceptCall(
        event,
        connectToRoom: false,
      );
      _currentIncomingCall = null;

      if (res.success && res.data != null) {
        await _handleAcceptedCallConnection(
          call: _call!,
          accepted: res.data!,
          fallbackCallId: event.callId,
          fallbackRoomName: event.roomName,
          callerName: event.callerName ?? event.callerId,
        );
        return res;
      }

      debugPrint('Accept failed (${res.statusCode}): ${res.message}');
      _suppressedEndedCallIds.remove(event.callId);
      clearActiveCallId(event.callId);
      _dismissIncomingCallScreen();
      showErrorFeedback(
        res.message.isNotEmpty ? res.message : 'Failed to accept call',
      );
      notifyListeners();
      return res;
    } catch (e, stackTrace) {
      _suppressedEndedCallIds.remove(event.callId);
      _currentIncomingCall = null;
      clearActiveCallId(event.callId);
      _dismissIncomingCallScreen();
      log(
        '[CallService] Error accepting call: $e',
        error: e,
        stackTrace: stackTrace,
      );
      final message = e.toString().replaceFirst('Exception: ', '');
      showErrorFeedback(message);
      notifyListeners();
      return CallAcceptResponse(success: false, message: message);
    } finally {
      _inFlightAcceptCallIds.remove(event.callId);
    }
  }

  /// Rejects an incoming call from in-app UI via `POST /api/calls/reject`.
  Future<CallRejectResponse> rejectCall(IncomingCallEvent event) async {
    _currentIncomingCall = null;
    clearActiveCallId(event.callId);
    _dismissIncomingCallScreen();

    if (_call == null) {
      notifyListeners();
      return const CallRejectResponse(
        success: false,
        message: 'Call service is not initialized.',
      );
    }

    suppressEndedNotification(event.callId);

    try {
      final CallRejectResponse res = await _call!.rejectCall(event);
      if (res.success) {
        debugPrint('Call rejected at ${res.data?.endedAt}');
      } else {
        debugPrint('Reject failed (${res.statusCode}): ${res.message}');
        if (res.message.isNotEmpty) {
          showErrorFeedback(res.message);
        }
      }
      notifyListeners();
      return res;
    } catch (e) {
      log('[CallService] Error rejecting call: $e');
      final message = e.toString().replaceFirst('Exception: ', '');
      showErrorFeedback(message);
      notifyListeners();
      return CallRejectResponse(success: false, message: message);
    }
  }

  /// Ends the active call via `POST /api/calls/end` and disconnects from LiveKit.
  Future<CallEndResponse?> endCall({
    String? callId,
    bool dismissScreens = true,
  }) async {
    final effectiveCallId = (callId != null && callId.trim().isNotEmpty)
        ? callId.trim()
        : _activeCallId;
    _activeCallId = null;
    if (dismissScreens) {
      _dismissConnectionScreen();
      _dismissActiveCallScreen();
    }

    CallEndResponse? res;
    if (_call != null) {
      if (effectiveCallId != null && effectiveCallId.isNotEmpty) {
        suppressEndedNotification(effectiveCallId);
        try {
          res = await _call!.endCall(callId: effectiveCallId);
          if (res.success && res.data != null) {
            debugPrint(
              'Call ended (${res.data!.status}), duration: ${res.data!.duration}s',
            );
          } else {
            debugPrint('End call failed (${res.statusCode}): ${res.message}');
            if (res.message.isNotEmpty) {
              showErrorFeedback(res.message);
            }
          }
        } catch (e) {
          log('[CallService] Error ending call: $e');
          showErrorFeedback(e.toString().replaceFirst('Exception: ', ''));
        }
      } else {
        try {
          await _call!.disconnect();
        } catch (e) {
          log('[CallService] Error disconnecting call: $e');
        }
      }
    }
    notifyListeners();
    return res;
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
          log(
            '[CallService] Requesting Full-Screen Intent permission in system settings',
          );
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
    _incomingCallStreamSub?.cancel();
    _call?.controller.removeListener(_onCallControllerStateChanged);
    _call?.dispose();
    super.dispose();
  }
}
