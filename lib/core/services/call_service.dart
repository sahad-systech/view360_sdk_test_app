import 'package:flutter/widgets.dart';
import 'package:view360_call/view360_call.dart' hide CallService;

import '../constants/app_constants.dart';

/// Host singleton around the SDK's [View360CallManager]. All call logic and
/// the call screens (incoming, connecting, in-call) live in the SDK.
class CallService extends View360CallManager {
  CallService._internal(View360DefaultCallUi ui)
    : _ui = ui,
      super(
        ui: ui,
        serverUrl: AppConstants.defaultLiveKitUrl,
        apiBaseUrl: AppConstants.defaultTokenServerUrl,
        fallbackUserId: 'user-a',
      );

  static final CallService instance = CallService._internal(
    View360DefaultCallUi(),
  );

  final View360DefaultCallUi _ui;

  /// Assigns the root navigator used to present call screens.
  void setNavigatorKey(GlobalKey<NavigatorState> key) {
    _ui.navigatorKey = key;
  }
}
