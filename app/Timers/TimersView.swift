import SwiftUI

/// A bare working screen. The real design replaces this.
struct TimersView: View {
  @Environment(TimerStore.self) private var store
  @State private var showHousehold = false

  var body: some View {
    NavigationStack {
      List {
        ForEach(store.timers) { t in
          HStack {
            TimelineView(.periodic(from: .now, by: 1)) { now in
              Text("\(t.label.isEmpty ? "Timer" : t.label) \(Int(t.remaining(at: now.date)))s")
            }
            Spacer()
            if t.isOver() {
              Button("Dismiss") { store.dismiss(t.id) }
            } else {
              Button(t.isPaused ? "Resume" : "Pause") { t.isPaused ? store.resume(t.id) : store.pause(t.id) }
              Button("+1") { store.add(60, to: t.id) }
              Button("Cancel") { store.cancel(t.id) }
            }
          }
          .buttonStyle(.borderless)
        }
        Button("Start 1 minute") { store.start(seconds: 60) }
        ForEach(store.settings.presets) { p in Button(p.label) { store.start(p) } }
        if let problem = store.problem { Text(problem) }
      }
      .toolbar { Button("Household", systemImage: "person.2") { showHousehold = true } }
      .sheet(isPresented: $showHousehold) { HouseholdView() }
    }
  }
}
