import Flutter
import UIKit
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    // Background isolate (workmanager) needs the plugins registered too.
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    // Periodic Press-notification poll — identifier must match
    // BGTaskSchedulerPermittedIdentifiers and kNotifPollTask in Dart.
    // iOS treats the frequency as a hint; delivery is opportunistic.
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: "com.thetinyappcompany.presspilot.notifpoll",
      frequency: NSNumber(value: 15 * 60)
    )

    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
