import StoreKit
import SwiftUI
import UIKit
import UserNotifications

/// What someone without the app gets from a timer's link: the timer, already counting down. An App Clip can't run a push
/// extension, so it couldn't move an alarm when the timer changes. Instead the server says when to ring, and
/// the app, which can set a real alarm, picks the timer up when it is installed.
@main
struct ClipApp: App {
  @UIApplicationDelegateAdaptor(ClipDelegate.self) private var delegate
  @State private var model = ClipModel.shared
  @Environment(\.scenePhase) private var phase

  var body: some Scene {
    WindowGroup {
      ClipView().environment(model)
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { if let url = $0.webpageURL { model.open(url) } }
        .onOpenURL { model.open($0) }
        .task(id: phase == .active) { if phase == .active { await model.keepFresh() } }
        // On its own, so the timer never waits for it.
        .task(id: phase == .active) { if phase == .active { await model.checkNotifications() } }
    }
  }
}

final class ClipDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
  func application(_ app: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    app.registerForRemoteNotifications()
    return true
  }

  func application(_ app: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
    Task { await ClipModel.shared.gotPushToken(token.map { String(format: "%02x", $0) }.joined()) }
  }

  /// On screen, changes show by themselves. Only the ring is worth hearing.
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let kind = (notification.request.content.userInfo["timer"] as? [String: Any])?["kind"] as? String
    done(kind == "ring" ? [.banner, .sound] : [])
    Task { await ClipModel.shared.refresh() }
  }
}

@MainActor @Observable
final class ClipModel {
  static let shared = ClipModel()

  private(set) var timer: SharedTimer?
  private(set) var problem: String?
  private(set) var notifies = true
  private var code: String?
  private var token: String?
  private var joined = false

  /// Opened again from a notification there is no link, so go back to the last one.
  private init() {
    code = GuestLink.fromClip.last
    #if DEBUG
      // Xcode turns this into a link. `simctl launch` doesn't.
      if let link = ProcessInfo.processInfo.environment["_XCAppClipURL"].flatMap(URL.init) { open(link) }
    #endif
  }

  func open(_ url: URL) {
    guard let new = GuestLink.code(in: url) else { return }
    if new != code { (timer, problem, joined) = (nil, nil, false) }
    code = new
    GuestLink.fromClip = GuestLink.fromClip.filter { $0 != new }.suffix(9) + [new]
    Task { await refresh() }
  }

  func gotPushToken(_ token: String) async {
    self.token = token
    joined = false
    await refresh()
  }

  func keepFresh() async {
    while !Task.isCancelled {
      await refresh()
      try? await Task.sleep(for: .seconds(10))
    }
  }

  func checkNotifications() async {
    let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    notifies = [.authorized, .ephemeral, .provisional].contains(status)
  }

  func refresh() async {
    guard let code else { return problem = "Open a timer’s link to see it here." }
    do {
      let fresh = joined ? try await GuestLink.refresh(code) : try await GuestLink.join(code, pushToken: token, clip: true)
      guard code == self.code else { return }
      joined = true
      problem = nil
      // Answers can arrive out of order.
      if fresh.seq >= timer?.seq ?? 0 { timer = fresh }
    } catch {
      guard code == self.code else { return }
      switch error {
      case GuestLink.Failure.rang: break
      case GuestLink.Failure.over:
        // Nothing left for the app to pick up.
        GuestLink.fromClip.removeAll { $0 == code }
        (timer, problem) = (nil, error.localizedDescription)
      default: if timer == nil { problem = error.localizedDescription }
      }
    }
  }
}

struct ClipView: View {
  @Environment(ClipModel.self) private var model
  @Environment(\.dynamicTypeSize) private var type
  @State private var offer = true
  private let flame = Color(red: 1, green: 0.624, blue: 0.04)

  var body: some View {
    ScrollView {
      VStack(spacing: 28) {
        if let shared = model.timer {
          Text("\(shared.from) shared a timer").foregroundStyle(.secondary)
          TimelineView(.periodic(from: .now, by: 0.25)) { ring(shared.timer, now: $0.date) }
          note(shared.timer).foregroundStyle(.secondary)
        } else if let problem = model.problem {
          ContentUnavailableView(problem, systemImage: "timer")
        } else {
          ProgressView().controlSize(.large).padding(.top, 160)
        }
      }
      .multilineTextAlignment(.center).padding(28).frame(maxWidth: 480).frame(maxWidth: .infinity)
    }
    // Clear of the App Store's card.
    .safeAreaPadding(.bottom, 110)
    .appStoreOverlay(isPresented: $offer) { SKOverlay.AppClipConfiguration(position: .bottom) }
  }

  private func left(_ t: SharedTimer.Details, _ now: Date) -> Double {
    max(0, t.endsAt.map { $0 / 1000 - now.timeIntervalSince1970 } ?? (t.left ?? 0) / 1000)
  }

  private func ring(_ t: SharedTimer.Details, now: Date) -> some View {
    let left = left(t, now), over = t.endsAt != nil && left <= 0
    let s = Int(left.rounded(.up))
    let digits = s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    return ZStack {
      if over { Circle().fill(flame) } else {
        Circle().stroke(.primary.opacity(0.13), lineWidth: 8)
        Circle().trim(from: 1 - min(1, left * 1000 / max(1, t.total)), to: 1)
          .stroke(t.endsAt == nil ? .gray : flame, style: .init(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
      }
      VStack(spacing: 4) {
        Text(t.label.isEmpty ? "Timer" : t.label).font(.title2.weight(.medium)).lineLimit(2)
        Text(digits).font(.system(size: 72, weight: .light)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
        if over { Text("Time’s up") } else if let end = t.endsAt {
          Text(Date(timeIntervalSince1970: end / 1000), style: .time)
        } else { Text("Paused") }
      }
      .foregroundStyle(over ? AnyShapeStyle(.black) : AnyShapeStyle(.primary)).padding(36)
    }
    .frame(maxWidth: 320).aspectRatio(1, contentMode: .fit)
    .accessibilityElement(children: .combine)
  }

  /// iOS lets an App Clip notify for eight hours.
  private func note(_ t: SharedTimer.Details) -> Text {
    if t.endsAt != nil, left(t, .now) <= 0 { return Text("Get the app to start timers of your own.") }
    if !model.notifies { return Text("Notifications are off, so it won’t ring here. Get the app and it will ring as an alarm.") }
    if left(t, .now) > 8 * 3600 { return Text("It won’t ring here, because it’s more than 8 hours away. Get the app and it will ring as an alarm.") }
    return Text("You’ll get a notification when it’s done. Get the app and it will ring as an alarm, even on silent.")
  }
}
