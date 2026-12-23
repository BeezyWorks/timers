import SwiftUI

@main
struct WatchApp: App {
  @State private var model = WatchModel.shared
  @Environment(\.scenePhase) private var phase

  var body: some Scene {
    WindowGroup {
      TimerList()
        .environment(model)
        .tint(.alarm)
        .onChange(of: phase, initial: true) { if phase == .active { model.ask(.look) } }
    }
  }
}

extension Color {
  static let alarm = Color(red: 1, green: 0.624, blue: 0.04)
}
