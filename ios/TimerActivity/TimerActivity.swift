import ActivityKit
import AlarmKit
import SwiftUI
import WidgetKit

@main
struct TimerActivityBundle: WidgetBundle {
  var body: some Widget { TimerActivity() }
}

struct TimerActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: AlarmAttributes<TimerMeta>.self) { context in
      HStack {
        Text(context.attributes.metadata?.label ?? "Timer").font(.headline)
        Spacer()
        Remaining(state: context.state).font(.largeTitle.monospacedDigit())
      }
      .padding()
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) { Text(context.attributes.metadata?.label ?? "Timer") }
        DynamicIslandExpandedRegion(.trailing) { Remaining(state: context.state).font(.title2) }
      } compactLeading: {
        Image(systemName: "timer")
      } compactTrailing: {
        Remaining(state: context.state).frame(maxWidth: 48)
      } minimal: {
        Image(systemName: "timer")
      }
    }
  }
}

struct Remaining: View {
  var state: AlarmPresentationState
  var body: some View {
    if case .countdown(let c) = state.mode {
      Text(timerInterval: min(c.startDate, c.fireDate)...c.fireDate, countsDown: true)
        .multilineTextAlignment(.trailing).monospacedDigit()
    } else {
      Text("Done")
    }
  }
}
