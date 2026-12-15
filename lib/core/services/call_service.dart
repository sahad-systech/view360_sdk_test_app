import 'package:material_ui/material_ui.dart';
import 'package:view360_call/view360_call.dart' hide CallService;

import '../../features/call/presentation/screen/active_call_screen.dart';
import '../../features/call/presentation/screen/call_connection_screen.dart';
import '../../features/call/presentation/screen/incoming_call_screen.dart';
import '../constants/app_constants.dart';

/// Host-side presentation for [View360CallManager]: maps each call step to
/// this app's screens. All call logic lives in the SDK.
class _HostCallUi implements View360CallUi {
  GlobalKey<NavigatorState>? navigatorKey;

  NavigatorState? get _nav => navigatorKey?.currentState;

  void _pop() {
    final nav = _nav;
    if (nav != null && nav.canPop()) nav.pop();
  }

  @override
  Future<void>? showIncoming(IncomingCallEvent event) => _nav?.push(
    MaterialPageRoute(builder: (_) => IncomingCallScreen(event: event)),
  );

  @override
  void dismissIncoming() => _pop();

  @override
  Future<void>? showConnection({
    required View360Call call,
    required bool isCaller,
    required String participantName,
    required String remoteDisplayName,
    String? callId,
    String? roomName,
    String? targetUserId,
  }) => _nav?.push(
    MaterialPageRoute(
      builder: (_) => CallConnectionScreen(
        call: call,
        isCaller: isCaller,
        callId: callId,
        participantName: participantName,
        remoteDisplayName: remoteDisplayName,
        roomName: roomName,
        targetUserId: targetUserId,
      ),
    ),
  );

  @override
  void dismissConnection() => _pop();

  @override
  Future<void>? showActive({
    required View360Call call,
    required String callId,
    required String participantName,
    required String roomName,
  }) => _nav?.pushReplacement(
    MaterialPageRoute(
      builder: (_) => ActiveCallScreen(
        call: call,
        callId: callId,
        participantName: participantName,
        roomName: roomName,
      ),
    ),
  );

  @override
  void dismissActive() => _pop();

  @override
  void showError(String message) {
    final context = navigatorKey?.currentContext;
    if (context == null) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: const Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }
}

/// Host singleton around the SDK's [View360CallManager].
class CallService extends View360CallManager {
  CallService._internal(_HostCallUi ui)
    : _hostUi = ui,
      super(
        ui: ui,
        serverUrl: AppConstants.defaultLiveKitUrl,
        apiBaseUrl: AppConstants.defaultTokenServerUrl,
        fallbackUserId: 'user-a',
      );

  static final CallService instance = CallService._internal(_HostCallUi());

  final _HostCallUi _hostUi;

  /// Assigns the root navigator used to present call screens.
  void setNavigatorKey(GlobalKey<NavigatorState> key) {
    _hostUi.navigatorKey = key;
  }
}
