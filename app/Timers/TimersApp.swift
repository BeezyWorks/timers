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
      TimersView()
      .environment(account)
      .environment(store)
      .task(id: [phase == .active, account.token != nil]) {
        if phase == .active { await store.keepFresh() }
      }
      .tint(.orange)
      .onOpenURL { url in
        if let code = GuestLink.code(in: url) { store.openedLink = code } else { account.open(url) }
      }
    }
  }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
  func application(
    _ app: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    let center = UNUserNotificationCenter.current()
    center.delegate = self
    center.setNotificationCategories([
      .init(
        identifier: PushedOffer.category,
        actions: [
          .init(identifier: PushedOffer.accept, title: "Accept"), .init(identifier: PushedOffer.decline, title: "No thanks"),
        ], intentIdentifiers: [])
    ])
    app.registerForRemoteNotifications()
    WatchLink.shared.begin()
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
      await WatchLink.shared.updateBeforeSleep()
      done(.newData)
    }
  }

  /// With the app open the timer is already on screen, so only being handed or offered one is worth a banner.
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let info = notification.request.content.userInfo
    // One with no push behind it is this app saying an answer didn't work.
    let mine = info.isEmpty
    done(mine || PushedOffer(info) != nil || PushedTimer(info)?.kind == "handed" ? [.banner, .sound] : [])
  }

  /// Accept and No thanks, on an offer. Tapping the notification itself opens the app, which asks again.
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void
  ) {
    let action = response.actionIdentifier
    guard let offer = PushedOffer(response.notification.request.content.userInfo), offer.isForMe,
      [PushedOffer.accept, PushedOffer.decline].contains(action)
    else { return done() }
    nonisolated(unsafe) let done = done
    Task { @MainActor in
      await TimerStore.shared.answerFromNotification(offer.id, action == PushedOffer.accept)
      done()
    }
  }
}
