import SwiftUI

struct NewTimer: View {
  @Environment(\.dismiss) private var dismiss
  var body: some View { NavigationStack { StartPad { dismiss() } } }
}

/// One-tap starts, like the phone's pad but fewer times, so the presets show too. The main screen when nothing is running.
struct StartPad: View {
  @Environment(WatchModel.self) private var model
  @State private var dial = TimerList.shows("-dial")
  var started: () -> Void = {}

  private static let minutes = [1, 5, 10, 15, 20, 30]

  var body: some View {
    List {
      Grid(horizontalSpacing: 6, verticalSpacing: 6) {
        ForEach(0..<2) { row in
          GridRow { ForEach(Self.minutes[row * 3..<row * 3 + 3], id: \.self) { time($0) } }
        }
      }
      .buttonStyle(.plain).listRowBackground(Color.clear).listRowInsets(.init())
      ForEach(model.board.presets) { preset in
        Button { start(preset.title, preset.seconds) } label: {
          HStack {
            Text(preset.title).lineLimit(1)
            Spacer()
            Text(WatchTime.short(preset.seconds)).foregroundStyle(.alarm)
          }
        }
        .accessibilityHint("Starts it")
      }
      Button("Other…") { dial = true }
    }
    .disabled(model.busy)
    .navigationDestination(isPresented: $dial) { Dial(start: { start("", $0) }) }
  }

  private func time(_ minutes: Int) -> some View {
    Button { start("", Double(minutes) * 60) } label: {
      Color.clear.aspectRatio(1, contentMode: .fit)
        .overlay {
          VStack(spacing: -3) {
            Text("\(minutes)").font(.system(size: 25)).monospacedDigit()
            Text("min").font(.system(size: 12, weight: .medium))
          }
          .foregroundStyle(.alarm)
        }
        .background(.alarm.opacity(0.2), in: .circle).contentShape(.circle)
    }
    .accessibilityLabel("Start \(minutes) \(minutes == 1 ? "minute" : "minutes")")
  }

  private func start(_ title: String, _ seconds: TimeInterval) {
    let id = UUID().uuidString
    WristAlarm.shared.own(id)
    model.ask(.start(title: title, seconds: seconds, id: id)) {
      dial = false
      started()
    }
  }
}

/// Turn the crown for the minutes. Once round is an hour.
struct Dial: View {
  @Environment(WatchModel.self) private var model
  @State private var minutes = 25.0
  var start: (TimeInterval) -> Void

  var body: some View {
    let whole = max(1, Int(minutes.rounded()))
    VStack(spacing: 6) {
      ZStack {
        Circle().stroke(.alarm.opacity(0.2), lineWidth: 10)
        Circle().trim(from: 0, to: whole % 60 == 0 ? 1 : Double(whole % 60) / 60)
          .stroke(.alarm, style: .init(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(-90))
        VStack(spacing: -4) {
          Text(whole < 60 ? "\(whole)" : "\(whole / 60):\(String(format: "%02d", whole % 60))")
            .font(.system(size: 42, weight: .light)).monospacedDigit()
          Text(whole < 60 ? "min" : "hr").font(.caption).foregroundStyle(.secondary)
        }
      }
      .padding(5)
      .focusable()
      .digitalCrownRotation($minutes, from: 1, through: 300, by: 1, sensitivity: .medium, isHapticFeedbackEnabled: true)
      .accessibilityElement().accessibilityLabel("Length").accessibilityValue(WatchTime.short(Double(whole) * 60))
      .accessibilityAdjustableAction { minutes = min(300, max(1, minutes + ($0 == .increment ? 1 : -1))) }
      Button { start(Double(whole) * 60) } label: {
        Text("Start").font(.headline).foregroundStyle(.black).frame(maxWidth: 110, minHeight: 38).background(.alarm, in: .capsule)
      }
      .buttonStyle(.plain).disabled(model.busy)
    }
  }
}
