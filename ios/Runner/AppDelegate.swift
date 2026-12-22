import Flutter
import UIKit
import view360_call

// PushKit/CallKit handling, the headless engine and the WebRTC audio-session
// bridge all live in the SDK's View360CallAppDelegate.
@main
@objc class AppDelegate: View360CallAppDelegate, FlutterImplicitEngineDelegate {
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}
