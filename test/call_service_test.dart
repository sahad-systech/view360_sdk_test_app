import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:view360_call/view360_call.dart' as sdk;
import 'package:view360_direct_chat_example/core/services/call_service.dart';
import 'package:view360_direct_chat_example/features/call/presentation/screen/active_call_screen.dart';
import 'package:view360_direct_chat_example/features/call/presentation/screen/call_connection_screen.dart';
import 'package:view360_direct_chat_example/features/call/presentation/screen/incoming_call_screen.dart';

class _FakeLiveKitService extends sdk.LiveKitService {
  final List<({String serverUrl, String token})> connectCalls = [];
  int disconnectCount = 0;
  Object? nextConnectError;
  Completer<void>? nextConnectCompleter;

  @override
  Future<sdk.LiveKitTokenResponse> genLiveKitToken({
    required String roomName,
    required String participantName,
    String? baseUrl,
  }) async {
    return sdk.LiveKitTokenResponse(
      serverUrl: 'wss://livekit.example.com',
      participantName: participantName,
      roomName: roomName,
      token: 'caller-jwt',
      statusCode: 200,
    );
  }

  @override
  Future<void> connect({
    required String serverUrl,
    required String token,
  }) async {
    connectCalls.add((serverUrl: serverUrl, token: token));
    if (nextConnectCompleter != null) {
      await nextConnectCompleter!.future;
    }
    if (nextConnectError != null) {
      throw nextConnectError!;
    }
  }

  @override
  Future<void> disconnect() async {
    disconnectCount++;
  }
}

class _FakeSdkCallService extends sdk.CallService {
  final List<String> initiatedReceiverIds = [];
  final List<String> acceptedCallIds = [];
  final List<String> rejectedCallIds = [];
  final List<String> endedCallIds = [];
  final List<String> cancelledCallIds = [];

  sdk.CallInitiationResponse nextInitiateResponse =
      const sdk.CallInitiationResponse(
        success: true,
        message: 'Initiated',
        data: sdk.InitiatedCall(
          callId: 'call-123',
          callerId: 'caller-1',
          receiverId: 'receiver-1',
          roomName: 'room-123',
          status: 'ringing',
        ),
        statusCode: 200,
      );

  sdk.CallAcceptResponse nextAcceptResponse = const sdk.CallAcceptResponse(
    success: true,
    message: 'Accepted',
    data: sdk.AcceptedCall(
      callId: 'call-123',
      roomName: 'room-123',
      serverUrl: 'wss://livekit.example.com',
      receiver: sdk.CallParticipantToken(
        participantName: 'receiver-1',
        token: 'receiver-jwt',
      ),
      status: 'accepted',
    ),
    statusCode: 200,
  );

  sdk.CallRejectResponse nextRejectResponse = sdk.CallRejectResponse(
    success: true,
    message: 'Rejected',
    data: sdk.RejectedCall(
      callId: 'call-123',
      status: 'rejected',
      endedAt: DateTime.utc(2026, 12, 10),
    ),
    statusCode: 200,
  );

  sdk.CallEndResponse nextEndResponse = const sdk.CallEndResponse(
    success: true,
    message: 'Ended',
    data: sdk.EndedCall(
      callId: 'call-123',
      callerId: 'caller-1',
      receiverId: 'receiver-1',
      roomName: 'room-123',
      status: 'ended',
      duration: 42,
    ),
    statusCode: 200,
  );

  sdk.CallCancelResponse nextCancelResponse = sdk.CallCancelResponse(
    success: true,
    message: 'Cancelled',
    data: sdk.CancelledCall(
      callId: 'call-123',
      status: 'cancelled',
      endedAt: DateTime.utc(2026, 12, 10),
    ),
    statusCode: 200,
  );

  @override
  Future<sdk.CallInitiationResponse> initiateCall({
    required String receiverId,
    String? bearerToken,
    String? userId,
    String? baseUrl,
    String? roomName,
    String? participantName,
    bool forceRefreshToken = false,
    bool throwOnError = false,
  }) async {
    initiatedReceiverIds.add(receiverId);
    return nextInitiateResponse;
  }

  @override
  Future<sdk.CallAcceptResponse> acceptCall({
    required String callId,
    String? bearerToken,
    String? userId,
    String? baseUrl,
    bool throwOnError = false,
  }) async {
    acceptedCallIds.add(callId);
    return nextAcceptResponse;
  }

  @override
  Future<sdk.CallRejectResponse> rejectCall({
    required String callId,
    String? bearerToken,
    String? userId,
    String? baseUrl,
    bool throwOnError = false,
  }) async {
    rejectedCallIds.add(callId);
    return nextRejectResponse;
  }

  @override
  Future<sdk.CallEndResponse> endCall({
    required String callId,
    String? bearerToken,
    String? userId,
    String? baseUrl,
    bool throwOnError = false,
  }) async {
    endedCallIds.add(callId);
    return nextEndResponse;
  }

  @override
  Future<sdk.CallCancelResponse> cancelCall({
    required String callId,
    String? bearerToken,
    String? userId,
    String? baseUrl,
    bool throwOnError = false,
  }) async {
    cancelledCallIds.add(callId);
    return nextCancelResponse;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  const callKitChannel = MethodChannel('flutter_callkit_incoming');
  const callKitEventChannel = EventChannel('flutter_callkit_incoming_events');

  group('CallService Host Integration', () {
    late _FakeLiveKitService fakeLiveKit;
    late _FakeSdkCallService fakeSdkCallService;
    late sdk.View360Call fakeCall;
    MockStreamHandlerEventSink? callKitEventSink;

    setUp(() {
      sdk.CallNotificationService.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(
            callKitEventChannel,
            MockStreamHandler.inline(
              onListen: (arguments, events) {
                callKitEventSink = events;
              },
              onCancel: (arguments) {
                callKitEventSink = null;
              },
            ),
          );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(callKitChannel, (call) async {
            if (call.method == 'endCall') {
              final args = Map<String, dynamic>.from(call.arguments as Map);
              final callId = args['id']?.toString() ?? '';
              callKitEventSink?.success({
                'event': 'com.hiennv.flutter_callkit_incoming.ACTION_CALL_DECLINE',
                'body': {'id': callId},
              });
            }
            return null;
          });
      fakeLiveKit = _FakeLiveKitService();
      fakeSdkCallService = _FakeSdkCallService();
      fakeCall = sdk.View360Call(
        config: const sdk.View360CallConfig(
          serverUrl: 'wss://livekit.example.com',
          apiBaseUrl: 'https://api.example.com',
          userId: 'receiver-1',
          autoConnectOnAccept: false,
        ),
        liveKitService: fakeLiveKit,
        callService: fakeSdkCallService,
      );
      CallService.instance.attachCallForTesting(fakeCall);
    });

    tearDown(() {
      CallService.instance.attachCallForTesting(null);
      fakeCall.dispose();
      sdk.CallNotificationService.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(callKitChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(callKitEventChannel, null);
      callKitEventSink = null;
    });

    test('singleton instance is persistent', () {
      final s1 = CallService.instance;
      final s2 = CallService.instance;
      expect(identical(s1, s2), isTrue);
    });

    test('initial state is disconnected', () {
      final service = CallService.instance;
      expect(service.state.status.name, 'disconnected');
      expect(service.currentIncomingCall, isNull);
    });

    test('default user is user-a and can be updated', () {
      final service = CallService.instance;
      expect(service.currentUserId, 'user-a');
    });

    testWidgets(
      'acceptCall stores activeCallId and opens ActiveCallScreen on success',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        CallService.instance.setNavigatorKey(navKey);

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Home')),
          ),
        );

        final event = sdk.IncomingCallEvent(
          callId: 'call-123',
          callerId: 'caller-1',
          receiverId: 'receiver-1',
          roomName: 'room-123',
          timestamp: DateTime.utc(2026, 12, 10),
          callerName: 'Alice',
        );

        final res = await CallService.instance.acceptCall(event);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(res.success, isTrue);
        expect(fakeSdkCallService.acceptedCallIds, ['call-123']);
        expect(fakeLiveKit.connectCalls.length, 1);
        expect(fakeLiveKit.connectCalls.first.token, 'receiver-jwt');
        expect(CallService.instance.activeCallId, 'call-123');
        expect(find.byType(ActiveCallScreen), findsOneWidget);

        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets(
      'acceptCall closes IncomingCallScreen and shows error on failure',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        CallService.instance.setNavigatorKey(navKey);
        fakeSdkCallService.nextAcceptResponse = const sdk.CallAcceptResponse(
          success: false,
          message: 'Call has expired',
          statusCode: 400,
        );

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Home')),
          ),
        );

        final event = sdk.IncomingCallEvent(
          callId: 'call-expired',
          callerId: 'caller-1',
          receiverId: 'receiver-1',
          roomName: 'room-123',
          timestamp: DateTime.utc(2026, 12, 10),
        );

        fakeCall.onIncomingCall?.call(event);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(IncomingCallScreen), findsOneWidget);

        await tester.tap(find.byIcon(Icons.call_rounded));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 350));

        expect(fakeSdkCallService.acceptedCallIds, ['call-expired']);
        expect(fakeLiveKit.connectCalls, isEmpty);
        expect(CallService.instance.activeCallId, isNull);
        expect(find.byType(IncomingCallScreen), findsNothing);
        expect(find.byType(ActiveCallScreen), findsNothing);
        expect(find.text('Call has expired'), findsOneWidget);

        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets(
      'onCallAccepted wires to acceptCallById with connectToRoom: true',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        CallService.instance.setNavigatorKey(navKey);

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Home')),
          ),
        );

        fakeCall.onCallAccepted?.call(
          const sdk.CallActionEvent(
            callId: 'call-123',
            actionType: sdk.CallActionType.accept,
            callerName: 'Alice',
            extra: {'roomName': 'room-123', 'callerId': 'caller-1'},
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(fakeSdkCallService.acceptedCallIds, ['call-123']);
        expect(fakeLiveKit.connectCalls.length, 1);
        expect(CallService.instance.activeCallId, 'call-123');
        expect(find.byType(ActiveCallScreen), findsOneWidget);

        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets(
      'onCallRejected wires to rejectCallById and surfaces failure message',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        CallService.instance.setNavigatorKey(navKey);
        fakeSdkCallService.nextRejectResponse = const sdk.CallRejectResponse(
          success: false,
          message: 'Call already cancelled',
          statusCode: 409,
        );

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Home')),
          ),
        );

        fakeCall.onCallRejected?.call(
          const sdk.CallActionEvent(
            callId: 'call-rejected',
            actionType: sdk.CallActionType.decline,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(fakeSdkCallService.rejectedCallIds, ['call-rejected']);
        expect(find.text('Call already cancelled'), findsOneWidget);

        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets(
      'ActiveCallScreen End Call invokes endCall with callId and pops',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        CallService.instance.setNavigatorKey(navKey);
        CallService.instance.setActiveCallId('call-123');

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => ActiveCallScreen(
                          call: fakeCall,
                          callId: 'call-123',
                          participantName: 'caller-1',
                          roomName: 'room-123',
                        ),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(ActiveCallScreen), findsOneWidget);

        await tester.tap(find.byIcon(Icons.call_end_rounded));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 350));

        expect(fakeSdkCallService.endedCallIds, ['call-123']);
        expect(CallService.instance.activeCallId, isNull);
        expect(find.byType(ActiveCallScreen), findsNothing);

        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets(
      'accepting from IncomingCallScreen ignores synthetic CallKit decline from endCall',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        CallService.instance.setNavigatorKey(navKey);
        sdk.CallNotificationService.initializeActionListeners(
          onAction: (action) {
            if (action.actionType == sdk.CallActionType.decline) {
              fakeCall.onCallRejected?.call(action);
            }
          },
        );

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Home')),
          ),
        );

        final event = sdk.IncomingCallEvent(
          callId: 'call-123',
          callerId: 'caller-1',
          receiverId: 'receiver-1',
          roomName: 'room-123',
          timestamp: DateTime.utc(2026, 12, 10),
          callerName: 'Alice',
        );

        fakeCall.onIncomingCall?.call(event);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(IncomingCallScreen), findsOneWidget);

        await tester.tap(find.byIcon(Icons.call_rounded));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 350));

        expect(fakeSdkCallService.acceptedCallIds, ['call-123']);
        expect(fakeSdkCallService.rejectedCallIds, isEmpty);
        expect(CallService.instance.activeCallId, 'call-123');
        expect(find.byType(IncomingCallScreen), findsNothing);
        expect(find.byType(ActiveCallScreen), findsOneWidget);

        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets(
      'onCallRejected is ignored when callId is already active',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        CallService.instance.setNavigatorKey(navKey);
        CallService.instance.setActiveCallId('call-123');

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Home')),
          ),
        );

        fakeCall.onCallRejected?.call(
          const sdk.CallActionEvent(
            callId: 'call-123',
            actionType: sdk.CallActionType.decline,
          ),
        );
        await tester.pump();

        expect(fakeSdkCallService.rejectedCallIds, isEmpty);
        expect(CallService.instance.activeCallId, 'call-123');

        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets(
      'onCallAccepted stays on CallConnectionScreen if room.connect times out',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        CallService.instance.setNavigatorKey(navKey);
        fakeLiveKit.nextConnectError = const sdk.View360CallException(
          'Failed during room.connect(): TimeoutException after 0:00:10.000000: Future not completed',
        );

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Home')),
          ),
        );

        fakeCall.onCallAccepted?.call(
          const sdk.CallActionEvent(
            callId: 'call-123',
            actionType: sdk.CallActionType.accept,
            callerName: 'Alice',
            extra: {'roomName': 'room-123', 'callerId': 'caller-1'},
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(fakeSdkCallService.acceptedCallIds, ['call-123']);
        expect(fakeLiveKit.connectCalls.length, 1);
        expect(CallService.instance.activeCallId, 'call-123');
        expect(find.byType(CallConnectionScreen), findsOneWidget);
        expect(find.byType(ActiveCallScreen), findsNothing);
        expect(find.text('Connection Failed'), findsNWidgets(2));

        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets(
      'acceptCall from IncomingCallScreen stays on CallConnectionScreen if room.connect fails',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        CallService.instance.setNavigatorKey(navKey);
        fakeLiveKit.nextConnectError = const sdk.View360CallException(
          'Failed during room.connect(): TimeoutException after 0:00:10.000000: Future not completed',
        );

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Home')),
          ),
        );

        final event = sdk.IncomingCallEvent(
          callId: 'call-123',
          callerId: 'caller-1',
          receiverId: 'receiver-1',
          roomName: 'room-123',
          timestamp: DateTime.utc(2026, 12, 10),
          callerName: 'Alice',
        );

        fakeCall.onIncomingCall?.call(event);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(IncomingCallScreen), findsOneWidget);

        await tester.tap(find.byIcon(Icons.call_rounded));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 350));

        expect(fakeSdkCallService.acceptedCallIds, ['call-123']);
        expect(fakeLiveKit.connectCalls.length, 1);
        expect(CallService.instance.activeCallId, 'call-123');
        expect(find.byType(IncomingCallScreen), findsNothing);
        expect(find.byType(CallConnectionScreen), findsOneWidget);
        expect(find.byType(ActiveCallScreen), findsNothing);
        expect(find.text('Connection Failed'), findsNWidgets(2));

        // Tapping Close ends the failed call and pops CallConnectionScreen
        await tester.tap(find.text('Close'));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(fakeSdkCallService.endedCallIds, ['call-123']);
        expect(find.byType(CallConnectionScreen), findsNothing);

        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets(
      'receiver shows CallConnectionScreen while connecting and navigates to ActiveCallScreen after connected',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        CallService.instance.setNavigatorKey(navKey);
        final connectCompleter = Completer<void>();
        fakeLiveKit.nextConnectCompleter = connectCompleter;

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Home')),
          ),
        );

        final event = sdk.IncomingCallEvent(
          callId: 'call-123',
          callerId: 'caller-1',
          receiverId: 'receiver-1',
          roomName: 'room-123',
          timestamp: DateTime.utc(2026, 12, 10),
          callerName: 'Alice',
        );

        final acceptFuture = CallService.instance.acceptCall(event);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // While LiveKit connection is still in progress, stay on CallConnectionScreen
        expect(find.byType(CallConnectionScreen), findsOneWidget);
        expect(find.byType(ActiveCallScreen), findsNothing);
        expect(find.text('Connecting...'), findsOneWidget);

        // Complete the LiveKit connection -> transitions to ActiveCallScreen
        connectCompleter.complete();
        await acceptFuture;
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        expect(find.byType(CallConnectionScreen), findsNothing);
        expect(find.byType(ActiveCallScreen), findsOneWidget);

        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets(
      'caller stays on CallConnectionScreen until receiver accepts and connects, then navigates to ActiveCallScreen',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        CallService.instance.setNavigatorKey(navKey);
        final remoteJoined = ValueNotifier<bool>(false);

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => CallConnectionScreen(
                          call: fakeCall,
                          isCaller: true,
                          participantName: 'caller-1',
                          remoteDisplayName: 'receiver-1',
                          targetUserId: 'receiver-1',
                          remoteParticipantListenable: remoteJoined,
                          hasRemoteParticipantOverride: () =>
                              remoteJoined.value,
                        ),
                      ),
                    );
                  },
                  child: const Text('Call'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Call'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Caller connected to room, waiting for receiver -> stays on CallConnectionScreen
        expect(fakeSdkCallService.initiatedReceiverIds, ['receiver-1']);
        expect(fakeLiveKit.connectCalls.length, 1);
        expect(find.byType(CallConnectionScreen), findsOneWidget);
        expect(find.byType(ActiveCallScreen), findsNothing);
        expect(find.text('Ringing...'), findsOneWidget);

        // Receiver accepts and connects -> caller transitions to ActiveCallScreen
        remoteJoined.value = true;
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        expect(find.byType(CallConnectionScreen), findsNothing);
        expect(find.byType(ActiveCallScreen), findsOneWidget);

        remoteJoined.dispose();
        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets(
      'caller stays on CallConnectionScreen when call fails or times out',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        CallService.instance.setNavigatorKey(navKey);
        final remoteJoined = ValueNotifier<bool>(false);

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => CallConnectionScreen(
                          call: fakeCall,
                          isCaller: true,
                          participantName: 'caller-1',
                          remoteDisplayName: 'receiver-1',
                          targetUserId: 'receiver-1',
                          ringTimeout: const Duration(milliseconds: 100),
                          remoteParticipantListenable: remoteJoined,
                          hasRemoteParticipantOverride: () =>
                              remoteJoined.value,
                        ),
                      ),
                    );
                  },
                  child: const Text('Call'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Call'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byType(CallConnectionScreen), findsOneWidget);
        expect(find.byType(ActiveCallScreen), findsNothing);

        // Trigger ring timeout
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pump(const Duration(milliseconds: 100));

        expect(fakeSdkCallService.cancelledCallIds, ['call-123']);
        expect(find.byType(CallConnectionScreen), findsOneWidget);
        expect(find.byType(ActiveCallScreen), findsNothing);
        expect(find.text('No Answer'), findsNWidgets(2));

        await tester.tap(find.text('Close'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump();
        expect(find.byType(CallConnectionScreen), findsNothing);

        remoteJoined.dispose();
        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets(
      'caller Cancel Call on CallConnectionScreen cancels call and pops',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        CallService.instance.setNavigatorKey(navKey);
        final remoteJoined = ValueNotifier<bool>(false);

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => CallConnectionScreen(
                          call: fakeCall,
                          isCaller: true,
                          participantName: 'caller-1',
                          remoteDisplayName: 'receiver-1',
                          targetUserId: 'receiver-1',
                          remoteParticipantListenable: remoteJoined,
                          hasRemoteParticipantOverride: () =>
                              remoteJoined.value,
                        ),
                      ),
                    );
                  },
                  child: const Text('Call'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Call'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(CallConnectionScreen), findsOneWidget);
        expect(find.text('Ringing...'), findsOneWidget);

        await tester.tap(find.text('Cancel Call'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump();

        expect(fakeSdkCallService.cancelledCallIds, ['call-123']);
        expect(CallService.instance.activeCallId, isNull);
        expect(find.byType(CallConnectionScreen), findsNothing);
        expect(find.byType(ActiveCallScreen), findsNothing);

        remoteJoined.dispose();
        await tester.pump(const Duration(seconds: 3));
      },
    );
  });
}
