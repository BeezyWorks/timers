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
          model.ask(.look)
          WristAlarm.shared.arrange()
        }
    }
  }
}

final class WatchDelegate: NSObject, WKApplicationDelegate {
  /// watchOS started the app because its alarm is due.
  func handle(_ session: WKExtendedRuntimeSession) { WristAlarm.shared.resume(session) }
}

extension Color {
  static let alarm = Color(red: 1, green: 0.624, blue: 0.04)
}
