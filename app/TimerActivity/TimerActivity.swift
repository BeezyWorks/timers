import ActivityKit
import AlarmKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct TimerActivityBundle: WidgetBundle {
  var body: some Widget { TimerActivity() }
}

struct TimerActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: AlarmAttributes<TimerMeta>.self) { context in
      HStack(spacing: 14) {
        Controls(state: context.state)
        Spacer()
        VStack(alignment: .trailing, spacing: 0) {
          Name(meta: context.attributes.metadata).font(.subheadline)
          Remaining(state: context.state).font(.system(size: 40, weight: .light, design: .rounded))
        }
      }
      .foregroundStyle(.orange).padding()
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) { Controls(state: context.state) }
        DynamicIslandExpandedRegion(.trailing) {
          VStack(alignment: .trailing, spacing: 0) {
            Name(meta: context.attributes.metadata).font(.caption)
            Remaining(state: context.state).font(.system(size: 34, weight: .light, design: .rounded))
          }
          .foregroundStyle(.orange)
        }
      } compactLeading: {
        Image(systemName: "timer").foregroundStyle(.orange)
      } compactTrailing: {
        Remaining(state: context.state).frame(maxWidth: 52).foregroundStyle(.orange)
      } minimal: {
        Image(systemName: "timer").foregroundStyle(.orange)
      }
    }
  }
}

private struct Name: View {
  var meta: TimerMeta?
  var body: some View { Text(meta.map { $0.label.isEmpty ? "Timer" : $0.label } ?? "Timer").lineLimit(1) }
}

private struct Controls: View {
  var state: AlarmPresentationState
  private var paused: Bool { if case .paused = state.mode { true } else { false } }
  var body: some View {
    Button(intent: PauseOrResume(id: state.alarmID.uuidString)) {
      Image(systemName: paused ? "play.fill" : "pause.fill").font(.title3).frame(width: 44, height: 44)
    }
    .buttonStyle(.plain).foregroundStyle(.orange).background(.orange.opacity(0.25), in: .circle)
    .accessibilityLabel(paused ? "Resume" : "Pause")
  }
}

private struct Remaining: View {
  var state: AlarmPresentationState
  var body: some View {
    switch state.mode {
    case .countdown(let c):
      Text(timerInterval: min(c.startDate, c.fireDate)...c.fireDate, countsDown: true)
        .multilineTextAlignment(.trailing).monospacedDigit()
    case .paused(let p):
      Text(Duration.seconds(p.totalCountdownDuration - p.previouslyElapsedDuration), format: .time(pattern: .minuteSecond))
        .monospacedDigit()
    default: Text("0:00").monospacedDigit()
    }
  }
}
