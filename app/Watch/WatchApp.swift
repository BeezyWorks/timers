import SwiftUI

@main
struct WatchApp: App {
  @WKApplicationDelegateAdaptor(WatchDelegate.self) private var delegate
  @State private var model = WatchModel.shared
  @Environment(\.scenePhase) private var phase

  var body: some Scene {
    WindowGroup {
      TimerList()
        .environment(model)
        .tint(.alarm)
        .onChange(of: phase, initial: true) {
          guard phase == .active else { return }
          WristAlarm.shared.arrange()
        }
        .task(id: phase == .active) { if phase == .active { await model.keepFresh() } }
    }
  }
}

final class WatchDelegate: NSObject, WKApplicationDelegate {
  /// watchOS started the app because its alarm is due.
  func handle(_ session: WKExtendedRuntimeSession) { WristAlarm.shared.resume(session) }

  /// The phone sent the timers while the app was closed. Stays awake until they are saved and the complication is told.
  func handle(_ tasks: Set<WKRefreshBackgroundTask>) {
    for task in tasks {
      guard let task = task as? WKWatchConnectivityRefreshBackgroundTask else {
        task.setTaskCompletedWithSnapshot(task is WKSnapshotRefreshBackgroundTask)
        continue
      }
      Task {
        await WatchModel.shared.received()
        task.setTaskCompletedWithSnapshot(false)
      }
    }
  }
}

extension Color {
  static let alarm = Color(red: 1, green: 0.624, blue: 0.04)
}
