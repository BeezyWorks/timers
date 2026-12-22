import SwiftUI
import UIKit

@main
struct TimersApp: App {
  @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
  @State private var account = Account.shared

  var body: some Scene {
    WindowGroup {
      Group {
        if account.me == nil { SignInView() } else { HouseholdView() }
      }
      .environment(account)
      .tint(.orange)
      .onOpenURL { account.open($0) }
    }
  }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
  func application(
    _ app: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    app.registerForRemoteNotifications()
    return true
  }

  func application(_ app: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
    Task { await Account.shared.gotPushToken(token) }
  }
}
