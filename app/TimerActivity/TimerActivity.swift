import ActivityKit
import AlarmKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct TimerActivityBundle: WidgetBundle {
  var body: some Widget { TimerActivity() }
}

private let flame = Color(red: 1, green: 0.624, blue: 0.04)

/// The lock screen countdown and the Dynamic Island: the app's row, with the same ring and thin digits.
struct TimerActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: AlarmAttributes<TimerMeta>.self) { context in
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 0) {
          Remaining(state: context.state, meta: context.attributes.metadata).font(.system(size: 50, weight: .light)).minimumScaleFactor(0.6)
          Name(meta: context.attributes.metadata)
        }
        Spacer(minLength: 0)
        if context.attributes.metadata?.guest != true { More(state: context.state, meta: context.attributes.metadata, size: 50) }
        PauseRing(state: context.state, meta: context.attributes.metadata, size: 58)
      }
      .padding(.horizontal, 18).padding(.vertical, 14)
      .foregroundStyle(.white).activityBackgroundTint(.black).activitySystemActionForegroundColor(flame)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          VStack(alignment: .leading, spacing: 0) {
            Remaining(state: context.state, meta: context.attributes.metadata).font(.system(size: 42, weight: .light)).minimumScaleFactor(0.6)
            Name(meta: context.attributes.metadata).font(.subheadline)
          }
          .padding(.leading, 6)
        }
        DynamicIslandExpandedRegion(.trailing) {
          HStack(spacing: 10) {
            if context.attributes.metadata?.guest != true { More(state: context.state, meta: context.attributes.metadata, size: 46) }
            PauseRing(state: context.state, meta: context.attributes.metadata, size: 54)
          }
          .padding(.top, 6).padding(.trailing, 4)
        }
      } compactLeading: {
        Rim(state: context.state, meta: context.attributes.metadata, width: 3).frame(width: 20, height: 20)
      } compactTrailing: {
        Remaining(state: context.state, meta: context.attributes.metadata).frame(maxWidth: 56).foregroundStyle(flame)
      } minimal: {
        Rim(state: context.state, meta: context.attributes.metadata, width: 3).frame(width: 20, height: 20)
      }
      .keylineTint(flame)
    }
  }
}

private struct Name: View {
  var meta: TimerMeta?
  var body: some View { Text(meta.map { $0.label.isEmpty ? "Timer" : $0.label } ?? "Timer").lineLimit(1) }
}

private extension AlarmPresentationState {
  var isPaused: Bool { if case .paused = mode { true } else { false } }
  /// When the timer ends. The phone's alarm is later than that if the watch rings first.
  func end(_ c: Mode.Countdown, _ meta: TimerMeta?) -> Date { max(c.startDate, c.fireDate.addingTimeInterval(-(meta?.late ?? 0))) }
  func left(_ p: Mode.Paused, _ meta: TimerMeta?) -> TimeInterval {
    max(0, p.totalCountdownDuration - p.previouslyElapsedDuration - (meta?.late ?? 0))
  }
}

/// What is left, as a ring that empties.
private struct Rim: View {
  var state: AlarmPresentationState
  var meta: TimerMeta?
  var width: CGFloat

  var body: some View {
    switch state.mode {
    case .countdown(let c):
      let total = max(1, (meta?.total ?? 0) / 1000)
      let end = state.end(c, meta)
      ProgressView(timerInterval: min(c.startDate, end.addingTimeInterval(-total))...end, countsDown: true) {} currentValueLabel: {}
        .progressViewStyle(.circular).tint(flame)
    case .paused(let p):
      let left = state.left(p, meta)
      let total = max(left, (meta?.total ?? 0) / 1000, 1)
      ZStack {
        Circle().stroke(.white.opacity(0.18), lineWidth: width)
        Circle().trim(from: 1 - left / total, to: 1).stroke(.gray, style: .init(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(-90))
      }
      .padding(width / 2)
    default: Circle().fill(flame)
    }
  }
}

private struct PauseRing: View {
  var state: AlarmPresentationState
  var meta: TimerMeta?
  var size: CGFloat
  var body: some View {
    if meta?.guest == true { Rim(state: state, meta: meta, width: 4).frame(width: size, height: size) } else { button }
  }

  private var button: some View {
    Button(intent: PauseOrResume(id: state.alarmID.uuidString)) {
      Rim(state: state, meta: meta, width: 4)
        .overlay { Image(systemName: state.isPaused ? "play.fill" : "pause.fill").font(.system(size: size * 0.33)).foregroundStyle(flame) }
        .frame(width: size, height: size).contentShape(.circle)
    }
    .buttonStyle(.plain).accessibilityLabel(state.isPaused ? "Resume" : "Pause")
  }
}

/// One more minute or, for a Pomodoro, the end of it all and the end of this round.
private struct More: View {
  var state: AlarmPresentationState
  var meta: TimerMeta?
  var size: CGFloat
  private var id: String { state.alarmID.uuidString }

  var body: some View {
    Group {
      if let round = meta?.pomodoro {
        Button(intent: StopForAll(id: id)) { circle(Image(systemName: "xmark")) }.accessibilityLabel("End Pomodoro")
        Button(intent: NextRound(id: id, step: round.step)) { circle(Image(systemName: "forward.end.fill")) }.accessibilityLabel("Skip to the next round")
      } else {
        Button(intent: AddMinute(id: id)) { circle(Text("+1")) }.accessibilityLabel("Add a minute")
      }
    }
    .buttonStyle(.plain)
  }

  private func circle(_ label: some View) -> some View {
    label.font(.headline).frame(width: size, height: size).background(.white.opacity(0.14), in: .circle).contentShape(.circle)
  }
}

private struct Remaining: View {
  var state: AlarmPresentationState
  var meta: TimerMeta?
  var body: some View {
    switch state.mode {
    case .countdown(let c):
      Text(timerInterval: c.startDate...state.end(c, meta), countsDown: true).monospacedDigit().lineLimit(1)
    case .paused(let p):
      let left = state.left(p, meta)
      Text(Duration.seconds(left), format: .time(pattern: left >= 3600 ? .hourMinuteSecond : .minuteSecond))
        .monospacedDigit().lineLimit(1).foregroundStyle(.secondary)
    default: Text("0:00").monospacedDigit()
    }
  }
}
