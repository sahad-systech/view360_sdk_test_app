import 'dart:async';
import 'dart:developer';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:view360_call/view360_call.dart' hide CallService;
import '../../../../core/services/call_service.dart';
import 'active_call_screen.dart';

enum _WaitForReceiverResult { accepted, cancelled, timedOut, disconnected }

class VoiceCallDemoScreen extends StatefulWidget {
  final String userName;
  final String userEmail;
  const VoiceCallDemoScreen({
    super.key,
    required this.userName,
    required this.userEmail,
  });

  @override
  State<VoiceCallDemoScreen> createState() => _VoiceCallDemoScreenState();
}

class _VoiceCallDemoScreenState extends State<VoiceCallDemoScreen> {
  final TextEditingController _targetUserIdController = TextEditingController();

  final _formKey = GlobalKey<FormState>();

  static const Duration _ringTimeout = Duration(seconds: 45);

  bool _isConnecting = false;
  bool _isRinging = false;
  bool _isRegisteringUser = false;
  String? _registeredUserId;
  String? _activeCallId;
  View360CallStatus _connectionStatus = View360CallStatus.disconnected;
  String? _errorMessage;

  Completer<_WaitForReceiverResult>? _waitForReceiverCompleter;
  Timer? _ringTimeoutTimer;
  VoidCallback? _roomListenerCleanup;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initCallService();
    });
  }

  Future<void> _initCallService() async {
    if (mounted) {
      setState(() {
        _isRegisteringUser = true;
      });
    }

    await CallService.instance.initialize(
      registerUserOnInit: true,
      requestPermissionsOnInit: true,
      userName: widget.userName,
      userEmail: widget.userEmail,
    );

    final call = CallService.instance.call;
    final String? userId = call?.userId;

    if (mounted) {
      setState(() {
        _registeredUserId = userId;
        _isRegisteringUser = false;
      });
    }
  }

  void _copyUserId(String userId) {
    Clipboard.setData(ClipboardData(text: userId));
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'User ID copied to clipboard',
          style: GoogleFonts.inter(fontSize: 13),
        ),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  void dispose() {
    _completeWaiter(_WaitForReceiverResult.cancelled);
    _cleanupWaitListeners();
    final callId = _activeCallId;
    _activeCallId = null;
    CallService.instance.clearActiveCallId(callId);
    if (_isConnecting || _isRinging) {
      if (_isRinging && callId != null && callId.isNotEmpty) {
        CallService.instance.call
            ?.cancelCall(callId)
            .then<void>((_) {}, onError: (_) {});
      }
      CallService.instance.call?.disconnect().catchError((_) {});
    }
    _targetUserIdController.dispose();
    super.dispose();
  }

  void _completeWaiter(_WaitForReceiverResult result) {
    final completer = _waitForReceiverCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete(result);
    }
  }

  void _cleanupWaitListeners() {
    _ringTimeoutTimer?.cancel();
    _ringTimeoutTimer = null;
    _roomListenerCleanup?.call();
    _roomListenerCleanup = null;
  }

  Future<_WaitForReceiverResult> _waitForReceiverToAccept(
    View360Call call,
  ) async {
    final room = call.liveKitService.room;
    if (room == null) {
      return _WaitForReceiverResult.disconnected;
    }

    if (room.remoteParticipants.isNotEmpty) {
      return _WaitForReceiverResult.accepted;
    }

    final completer = Completer<_WaitForReceiverResult>();
    _waitForReceiverCompleter = completer;

    void onRoomChanged() {
      if (room.remoteParticipants.isNotEmpty) {
        _completeWaiter(_WaitForReceiverResult.accepted);
      } else if (call.liveKitService.room == null) {
        _completeWaiter(_WaitForReceiverResult.disconnected);
      }
    }

    void onControllerChanged() {
      final status = call.controller.state.status;
      if (status == View360CallStatus.disconnected ||
          status == View360CallStatus.failed) {
        _completeWaiter(_WaitForReceiverResult.disconnected);
      }
    }

    room.addListener(onRoomChanged);
    call.controller.addListener(onControllerChanged);

    _roomListenerCleanup = () {
      room.removeListener(onRoomChanged);
      call.controller.removeListener(onControllerChanged);
    };

    _ringTimeoutTimer = Timer(_ringTimeout, () {
      _completeWaiter(_WaitForReceiverResult.timedOut);
    });

    try {
      return await completer.future;
    } finally {
      _cleanupWaitListeners();
      if (identical(_waitForReceiverCompleter, completer)) {
        _waitForReceiverCompleter = null;
      }
    }
  }

  Future<void> _cancelOutgoingCall() async {
    _completeWaiter(_WaitForReceiverResult.cancelled);
    _cleanupWaitListeners();

    final call = CallService.instance.call;
    final callId = _activeCallId;
    _activeCallId = null;
    CallService.instance.clearActiveCallId(callId);

    if (mounted) {
      setState(() {
        _isConnecting = false;
        _isRinging = false;
        _connectionStatus = View360CallStatus.disconnected;
        _errorMessage = null;
      });
    }

    if (call != null) {
      if (callId != null && callId.isNotEmpty) {
        try {
          final CallCancelResponse res = await call.cancelCall(callId);
          if (res.success) {
            debugPrint('Call cancelled at ${res.data?.endedAt}');
          } else {
            debugPrint('Cancel failed (${res.statusCode}): ${res.message}');
            if (mounted && res.message.isNotEmpty) {
              setState(() {
                _errorMessage = res.message;
              });
            }
          }
        } catch (e) {
          debugPrint('Cancel failed: $e');
          if (mounted) {
            setState(() {
              _errorMessage = e.toString().replaceFirst('Exception: ', '');
            });
          }
        }
      }
      try {
        await call.disconnect();
      } catch (_) {}
    }
  }

  Future<void> _connectAndJoinRoom() async {
    if (_isConnecting) return;

    // 1. Validate target user ID
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    // 2. Set connecting and loading state
    setState(() {
      _isConnecting = true;
      _isRinging = false;
      _connectionStatus = View360CallStatus.connecting;
      _errorMessage = null;
    });

    final targetUserId = _targetUserIdController.text.trim();

    try {
      // Ensure required calling and notification permissions are granted
      await CallService.instance.requestPermissions();

      // 3. Ensure user & SDK are initialized
      if (_registeredUserId == null || !CallService.instance.isInitialized) {
        await _initCallService();
      }
      final call = CallService.instance.call;
      if (call == null) {
        throw Exception('Call service is not initialized');
      }

      final String? userId = call.userId;
      final participantName =
          userId ?? _registeredUserId ?? CallService.instance.currentUserId;

      // 4. Initiate the call via POST /api/calls/initiate and join the returned room
      final res = await call.initiateCall(receiverId: targetUserId);
      if (!res.success || res.data == null) {
        final errorMsg = res.message.isNotEmpty
            ? res.message
            : 'Failed to initiate call';
        debugPrint('Failed to initiate call: $errorMsg');
        throw Exception(errorMsg);
      }

      final initiated = res.data!;
      _activeCallId = initiated.callId;
      CallService.instance.setActiveCallId(initiated.callId);
      debugPrint('Call ID: ${initiated.callId}, status: ${initiated.status}');

      final roomName = initiated.roomName.trim();
      if (roomName.isEmpty) {
        throw Exception('Call initiated without a valid room name');
      }

      // Join the LiveKit room created by /api/calls/initiate and wait for receiver to accept
      await call.connect(
        roomName: roomName,
        participantName: call.userId ?? participantName,
      );

      if (!mounted) {
        await call.disconnect();
        return;
      }

      if (call.controller.state.status != View360CallStatus.connected) {
        throw Exception(call.controller.state.error ?? 'Connection failed');
      }

      // 5. Wait until the receiver accepts (joins the room) before entering ActiveCallScreen
      setState(() {
        _isRinging = true;
      });

      final waitResult = await _waitForReceiverToAccept(call);

      if (!mounted) {
        try {
          await call.disconnect();
        } catch (_) {}
        return;
      }

      switch (waitResult) {
        case _WaitForReceiverResult.accepted:
          setState(() {
            _connectionStatus = View360CallStatus.connected;
            _isConnecting = false;
            _isRinging = false;
          });

          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => ActiveCallScreen(
                call: call,
                callId: initiated.callId,
                participantName: call.userId ?? participantName,
                roomName: roomName,
              ),
            ),
          );

          // Reset state after returning from call screen
          _activeCallId = null;
          CallService.instance.clearActiveCallId(initiated.callId);
          if (mounted) {
            setState(() {
              _connectionStatus = View360CallStatus.disconnected;
            });
          }
          break;

        case _WaitForReceiverResult.cancelled:
          _activeCallId = null;
          CallService.instance.clearActiveCallId(initiated.callId);
          setState(() {
            _isConnecting = false;
            _isRinging = false;
            _connectionStatus = View360CallStatus.disconnected;
          });
          break;

        case _WaitForReceiverResult.timedOut:
          _activeCallId = null;
          CallService.instance.clearActiveCallId(initiated.callId);
          String timeoutMessage =
              'No answer. The receiver did not accept the call.';
          try {
            final CallCancelResponse cancelRes =
                await call.cancelCall(initiated.callId);
            if (cancelRes.success) {
              debugPrint('Call cancelled at ${cancelRes.data?.endedAt}');
            } else {
              debugPrint(
                'Cancel failed (${cancelRes.statusCode}): ${cancelRes.message}',
              );
              if (cancelRes.message.isNotEmpty) {
                timeoutMessage = cancelRes.message;
              }
            }
          } catch (_) {}
          try {
            await call.disconnect();
          } catch (_) {}
          if (!mounted) return;
          setState(() {
            _isConnecting = false;
            _isRinging = false;
            _connectionStatus = View360CallStatus.disconnected;
            _errorMessage = timeoutMessage;
          });
          break;

        case _WaitForReceiverResult.disconnected:
          throw Exception(
            call.controller.state.error ??
                'Call disconnected before receiver accepted',
          );
      }
    } catch (e) {
      log(e.toString());
      _cleanupWaitListeners();
      CallService.instance.clearActiveCallId(_activeCallId);
      _activeCallId = null;
      try {
        await CallService.instance.call?.disconnect();
      } catch (_) {}
      if (!mounted) return;

      // Extract clear, informative error message
      String message = e.toString().replaceFirst('Exception: ', '');
      if (message.startsWith('View360CallException: ')) {
        message = message.replaceFirst('View360CallException: ', '');
      }

      setState(() {
        _isConnecting = false;
        _isRinging = false;
        _connectionStatus = View360CallStatus.failed;
        _errorMessage = message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final screenWidth = mediaQuery.size.width;
    final screenHeight = mediaQuery.size.height;

    // Responsive horizontal padding based on screen width
    final double horizontalPadding = screenWidth > 600
        ? (screenWidth - 480) / 2
        : (screenWidth * 0.05).clamp(16.0, 24.0);

    // Responsive font sizes and element scaling
    final double titleFontSize = (screenWidth * 0.058).clamp(20.0, 24.0);
    final double subtitleFontSize = (screenWidth * 0.038).clamp(13.0, 15.0);
    final double sectionFontSize = (screenWidth * 0.042).clamp(15.0, 17.0);
    final double labelFontSize = (screenWidth * 0.036).clamp(13.0, 14.5);
    final double buttonHeight = (screenHeight * 0.065).clamp(48.0, 54.0);

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        child: GestureDetector(
          onTap: () => FocusScope.of(context).unfocus(),
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                padding: EdgeInsets.symmetric(
                  horizontal: horizontalPadding,
                  vertical: 20.0,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: constraints.maxHeight - 40,
                  ),
                  child: IntrinsicHeight(
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Top Navigation Bar
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              if (Navigator.canPop(context))
                                InkWell(
                                  onTap: () => Navigator.pop(context),
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: const Color(0xFFE2E8F0),
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                            alpha: 0.03,
                                          ),
                                          blurRadius: 6,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                    child: const Icon(
                                      Icons.arrow_back_ios_new_rounded,
                                      size: 16,
                                      color: Color(0xFF334155),
                                    ),
                                  ),
                                )
                              else
                                const SizedBox.shrink(),

                              // Connection status indicator
                              _buildConnectionStatusBadge(_connectionStatus),
                            ],
                          ),
                          const SizedBox(height: 20),

                          // App Title
                          Text(
                            'View360 Call SDK Demo',
                            style: GoogleFonts.inter(
                              fontSize: titleFontSize,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF0F172A),
                              letterSpacing: -0.5,
                            ),
                          ),
                          const SizedBox(height: 8),

                          // Subtitle
                          Text(
                            'Share your registered User ID or enter another user\'s ID to place a call.',
                            style: GoogleFonts.inter(
                              fontSize: subtitleFontSize,
                              fontWeight: FontWeight.w400,
                              color: const Color(0xFF64748B),
                              height: 1.3,
                            ),
                          ),
                          SizedBox(
                            height: (screenHeight * 0.03).clamp(18.0, 28.0),
                          ),

                          // Registered User ID Card
                          _buildRegisteredUserCard(
                            labelFontSize: labelFontSize,
                          ),
                          const SizedBox(height: 22),

                          // Section Title: Make a Call
                          Text(
                            'Make a Call',
                            style: GoogleFonts.inter(
                              fontSize: sectionFontSize,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFF1E293B),
                            ),
                          ),
                          const SizedBox(height: 14),

                          // Target User ID Field
                          _buildInputField(
                            label: 'User ID',
                            controller: _targetUserIdController,
                            labelFontSize: labelFontSize,
                            hintText: 'Enter user ID to call',
                            enabled: !_isConnecting,
                            validator: (val) {
                              final text = val?.trim() ?? '';
                              if (text.isEmpty) {
                                return 'User ID is required';
                              }
                              return null;
                            },
                            onFieldSubmitted: (_) => _connectAndJoinRoom(),
                          ),

                          // Display Ringing Status while waiting for receiver to accept
                          if (_isRinging) ...[
                            const SizedBox(height: 18),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEFF6FF),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: const Color(0xFFBFDBFE),
                                ),
                              ),
                              child: Row(
                                children: [
                                  const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Color(0xFF2563EB),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Ringing...',
                                          style: GoogleFonts.inter(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            color: const Color(0xFF1E3A8A),
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          'Waiting for ${_targetUserIdController.text.trim()} to accept the call.',
                                          style: GoogleFonts.inter(
                                            fontSize: 12,
                                            color: const Color(0xFF1D4ED8),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],

                          // Display Useful Error Messages
                          if (_errorMessage != null) ...[
                            const SizedBox(height: 18),
                            _buildErrorBanner(_errorMessage!),
                          ],

                          const Spacer(),
                          const SizedBox(height: 24),

                          // Call / Cancel Button
                          SizedBox(
                            width: double.infinity,
                            height: buttonHeight,
                            child: ElevatedButton(
                              onPressed: _isRinging
                                  ? _cancelOutgoingCall
                                  : (_isConnecting
                                        ? null
                                        : _connectAndJoinRoom),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _isRinging
                                    ? const Color(0xFFDC2626)
                                    : const Color(0xFF2563EB),
                                disabledBackgroundColor: const Color(
                                  0xFF93C5FD,
                                ),
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shadowColor:
                                    (_isRinging
                                            ? const Color(0xFFDC2626)
                                            : const Color(0xFF2563EB))
                                        .withValues(alpha: 0.3),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              child: _isRinging
                                  ? Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        const Icon(
                                          Icons.call_end_rounded,
                                          size: 20,
                                          color: Colors.white,
                                        ),
                                        const SizedBox(width: 10),
                                        Text(
                                          'Cancel Call',
                                          style: GoogleFonts.inter(
                                            fontSize: (screenWidth * 0.042)
                                                .clamp(15.0, 16.5),
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: -0.2,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ],
                                    )
                                  : (_isConnecting
                                        ? Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              const SizedBox(
                                                width: 18,
                                                height: 18,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2.2,
                                                      color: Colors.white,
                                                    ),
                                              ),
                                              const SizedBox(width: 12),
                                              Text(
                                                'Calling...',
                                                style: GoogleFonts.inter(
                                                  fontSize:
                                                      (screenWidth * 0.042)
                                                          .clamp(15.0, 16.5),
                                                  fontWeight: FontWeight.w600,
                                                  letterSpacing: -0.2,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ],
                                          )
                                        : Text(
                                            'Call User',
                                            style: GoogleFonts.inter(
                                              fontSize: (screenWidth * 0.042)
                                                  .clamp(15.0, 16.5),
                                              fontWeight: FontWeight.w600,
                                              letterSpacing: -0.2,
                                            ),
                                          )),
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildConnectionStatusBadge(View360CallStatus status) {
    Color bg;
    Color border;
    Color text;
    String label;
    Widget? leading;

    switch (status) {
      case View360CallStatus.connected:
        bg = const Color(0xFFDCFCE7);
        border = const Color(0xFFBBF7D0);
        text = const Color(0xFF15803D);
        label = 'Connected';
        leading = Container(
          width: 7,
          height: 7,
          decoration: const BoxDecoration(
            color: Color(0xFF16A34A),
            shape: BoxShape.circle,
          ),
        );
        break;
      case View360CallStatus.connecting:
      case View360CallStatus.reconnecting:
        bg = const Color(0xFFFEF3C7);
        border = const Color(0xFFFDE68A);
        text = const Color(0xFFD97706);
        label = _isRinging ? 'Ringing...' : 'Connecting...';
        leading = const SizedBox(
          width: 9,
          height: 9,
          child: CircularProgressIndicator(
            strokeWidth: 1.8,
            color: Color(0xFFD97706),
          ),
        );
        break;
      case View360CallStatus.failed:
        bg = const Color(0xFFFEE2E2);
        border = const Color(0xFFFECACA);
        text = const Color(0xFFDC2626);
        label = 'Failed';
        leading = const Icon(
          Icons.error_outline_rounded,
          size: 13,
          color: Color(0xFFDC2626),
        );
        break;
      case View360CallStatus.disconnecting:
        bg = const Color(0xFFF1F5F9);
        border = const Color(0xFFE2E8F0);
        text = const Color(0xFF64748B);
        label = 'Disconnecting...';
        break;
      case View360CallStatus.disconnected:
        bg = const Color(0xFFF1F5F9);
        border = const Color(0xFFCBD5E1);
        text = const Color(0xFF64748B);
        label = 'Disconnected';
        leading = Container(
          width: 7,
          height: 7,
          decoration: const BoxDecoration(
            color: Color(0xFF94A3B8),
            shape: BoxShape.circle,
          ),
        );
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[leading, const SizedBox(width: 6)],
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: text,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRegisteredUserCard({required double labelFontSize}) {
    final isRegistering = _isRegisteringUser;
    final userId = _registeredUserId;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Your Registered User ID',
                style: GoogleFonts.inter(
                  fontSize: labelFontSize,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFF334155),
                ),
              ),
              if (userId != null && userId.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDCFCE7),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'Registered',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF15803D),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (isRegistering)
            Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Color(0xFF2563EB),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'Registering user...',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: const Color(0xFF64748B),
                  ),
                ),
              ],
            )
          else if (userId != null && userId.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      userId,
                      style: GoogleFonts.robotoMono(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: const Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: () => _copyUserId(userId),
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.copy_rounded,
                            size: 14,
                            color: Color(0xFF2563EB),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Copy',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFF2563EB),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Not registered',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: const Color(0xFF64748B),
                  ),
                ),
                TextButton(
                  onPressed: _initCallService,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'Retry',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF2563EB),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(String message) {
    log("Error Message: $message");
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFECACA)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: Color(0xFFDC2626),
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Connection Error',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF991B1B),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  message,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                    color: const Color(0xFFB91C1C),
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInputField({
    required String label,
    TextEditingController? controller,
    required double labelFontSize,
    required String hintText,
    String? helperText,
    TextInputType? keyboardType,
    bool enabled = true,
    String? Function(String?)? validator,
    void Function(String)? onFieldSubmitted,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: labelFontSize,
            fontWeight: FontWeight.w500,
            color: const Color(0xFF334155),
          ),
        ),
        const SizedBox(height: 6),
        TextFormField(
          controller: controller,
          keyboardType: keyboardType,
          enabled: enabled,
          validator: validator,
          onFieldSubmitted: onFieldSubmitted,
          style: GoogleFonts.inter(
            fontSize: (labelFontSize + 1).clamp(14.0, 15.5),
            fontWeight: FontWeight.w500,
            color: enabled ? const Color(0xFF0F172A) : const Color(0xFF94A3B8),
          ),
          cursorColor: const Color(0xFF2563EB),
          decoration: InputDecoration(
            isDense: true,
            hintText: hintText,
            helperText: helperText,
            helperMaxLines: 2,
            helperStyle: GoogleFonts.inter(
              fontSize: 11.5,
              color: const Color(0xFF64748B),
            ),
            hintStyle: GoogleFonts.inter(
              fontSize: (labelFontSize + 1).clamp(14.0, 15.5),
              color: const Color(0xFF94A3B8),
            ),
            filled: true,
            fillColor: enabled ? Colors.white : const Color(0xFFF1F5F9),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 13,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0), width: 1),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0), width: 1),
            ),
            disabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0), width: 1),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(
                color: Color(0xFF2563EB),
                width: 1.5,
              ),
            ),
            errorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFEF4444), width: 1),
            ),
            focusedErrorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(
                color: Color(0xFFEF4444),
                width: 1.5,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
