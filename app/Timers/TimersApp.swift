import SwiftUI
import UIKit
import UserNotifications

@main
struct TimersApp: App {
  @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
  @State private var account = Account.shared

  @State private var store = TimerStore.shared
  @Environment(\.scenePhase) private var phase

  init() {
    #if DEBUG
      if ProcessInfo.processInfo.arguments.contains("-demo") {
        Account.shared.loadDemo()
        TimerStore.shared.loadDemo()
      }
    #endif
  }

  var body: some Scene {
    WindowGroup {
      Group {
        if account.me == nil { SignInView() } else { TimersView() }
      }
      .environment(account)
      .environment(store)
      .task(id: [phase == .active, account.token != nil]) {
        if phase == .active, account.token != nil { await store.keepFresh() }
      }
      .tint(.orange)
      .onOpenURL { account.open($0) }
    }
  }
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
    Task { await Account.shared.gotPushToken(token) }
  }

  func application(
    _ app: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler done: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    let push = PushedTimer(userInfo)
    Task {
      try? await push?.act()
      await TimerStore.shared.refresh()
      done(.newData)
    }
  }

  /// With the app open the timer is already on screen, so only being handed one is worth a banner.
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    done(PushedTimer(notification.request.content.userInfo)?.kind == "handed" ? [.banner, .sound] : [])
  }
}
