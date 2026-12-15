import AVFoundation
import CallKit
import Flutter
import UIKit
import UserNotifications
import flutter_callkit_incoming

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate,
  CallkitIncomingAppDelegate
{
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }

  // MARK: - CallkitIncomingAppDelegate
  //
  // When a call is answered through CallKit, CallKit (not WebRTC) activates the
  // AVAudioSession. WebRTC's RTCAudioSession must be told about that activation,
  // otherwise its audio unit never starts and neither side hears anything.
  // RTCAudioSession is reached through the Objective-C runtime so this works
  // whether WebRTC is linked via CocoaPods or Swift Package Manager.

  func onAccept(_ call: Call, _ action: CXAnswerCallAction) {
    action.fulfill()
  }

  func onDecline(_ call: Call, _ action: CXEndCallAction) {
    action.fulfill()
  }

  func onEnd(_ call: Call, _ action: CXEndCallAction) {
    action.fulfill()
  }

  func onTimeOut(_ call: Call) {}

  func didActivateAudioSession(_ audioSession: AVAudioSession) {
    guard let rtc = Self.rtcAudioSession() else { return }
    _ = rtc.perform(NSSelectorFromString("audioSessionDidActivate:"), with: audioSession)
    rtc.setValue(true, forKey: "isAudioEnabled")
  }

  func didDeactivateAudioSession(_ audioSession: AVAudioSession) {
    guard let rtc = Self.rtcAudioSession() else { return }
    _ = rtc.perform(NSSelectorFromString("audioSessionDidDeactivate:"), with: audioSession)
  }

  private static func rtcAudioSession() -> NSObject? {
    guard let cls = NSClassFromString("RTCAudioSession") as? NSObject.Type else { return nil }
    return cls.perform(NSSelectorFromString("sharedInstance"))?
      .takeUnretainedValue() as? NSObject
  }
}
