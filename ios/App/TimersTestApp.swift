import AlarmKit
import SwiftUI
import UIKit
import UserNotifications

@main
struct TimersTestApp: App {
  @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
  var body: some Scene { WindowGroup { ContentView() } }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
  func application(
    _ app: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    app.registerForRemoteNotifications()
    return true
  }

  func application(_ app: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
    UserDefaults.standard.set(token.map { String(format: "%02x", $0) }.joined(), forKey: "pushToken")
    Task { await Setup.register() }
  }

  func application(_ app: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    UserDefaults.standard.set("Push registration failed: \(error.localizedDescription)", forKey: "pushError")
  }

  func application(
    _ app: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]
  ) async -> UIBackgroundFetchResult {
    await PushedTimer.handle(userInfo, by: "app") == nil ? .noData : .newData
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions { [.banner, .sound] }
}

enum Setup {
  static func register() async {
    let d = UserDefaults.standard
    guard let person = d.string(forKey: "person"), !person.isEmpty else { return }
    var body: [String: Any] = [
      "id": API.deviceID, "person": person,
      "name": "\(person)’s \(await UIDevice.current.model)",
    ]
    body["token"] = d.string(forKey: "pushToken")
    _ = try? await API.call("devices", body)
  }

  static func permissions() async -> String {
    let alarms = (try? await AlarmManager.shared.requestAuthorization()) == .authorized
    let pushes =
      (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    return "Alarms \(alarms ? "allowed" : "NOT allowed") · notifications \(pushes ? "allowed" : "NOT allowed")"
  }
}
