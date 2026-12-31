import SwiftUI

/// Any length first, then what was started here lately, then one-tap times and the presets. The main screen when nothing
/// is running.
struct StartPad: View {
  @Environment(WatchModel.self) private var model
  var custom: () -> Void

  private static let minutes = [1, 5, 10, 15, 20, 30]

  var body: some View {
    List {
      Button(action: custom) {
        Label("Custom time", systemImage: "timer").font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity)
      }
      .listRowBackground(Capsule().fill(.alarm))
      if !model.recents.isEmpty {
        Section("Recent") { ForEach(model.recents) { row($0) } }
      }
      Section {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
          ForEach(0..<2) { row in
            GridRow { ForEach(Self.minutes[row * 3..<row * 3 + 3], id: \.self) { time($0) } }
          }
        }
        .buttonStyle(.plain).listRowBackground(Color.clear).listRowInsets(.init())
        ForEach(model.board.presets) { row($0) }
      }
    }
    .disabled(model.busy)
  }

  private func row(_ preset: WatchBoard.Preset) -> some View {
    Button { model.start(preset.title, preset.seconds) } label: {
      HStack {
        Text(preset.title.isEmpty ? WatchTime.short(preset.seconds) : preset.title).lineLimit(1)
        Spacer()
        if preset.title.isEmpty {
          Image(systemName: "play.fill").font(.footnote).foregroundStyle(.alarm)
        } else {
          Text(WatchTime.short(preset.seconds)).foregroundStyle(.alarm)
        }
      }
    }
    .accessibilityHint("Starts it")
  }

  private func time(_ minutes: Int) -> some View {
    Button { model.start("", Double(minutes) * 60) } label: {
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
}

/// Hours, minutes and seconds. The crown turns the minutes until another column is tapped.
struct CustomTime: View {
  private enum Column { case hours, minutes, seconds }
  @Environment(WatchModel.self) private var model
  @State private var hours = 0
  @State private var minutes = 5
  @State private var seconds = 0
  @FocusState private var turning: Column?

  var body: some View {
    let length = TimeInterval(hours * 3600 + minutes * 60 + seconds)
    VStack(spacing: 8) {
      HStack(spacing: 4) {
        wheel("hr", "Hours", $hours, 0..<24, .hours)
        wheel("min", "Minutes", $minutes, 0..<60, .minutes)
        wheel("sec", "Seconds", $seconds, 0..<60, .seconds)
      }
      Button { model.start("", length) } label: {
        Text("Start").font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 40).background(.alarm, in: .capsule)
      }
      .buttonStyle(.plain).disabled(model.busy || length == 0).opacity(length == 0 ? 0.4 : 1)
    }
    .defaultFocus($turning, .minutes)
    .onAppear { turning = .minutes }
  }

  private func wheel(_ unit: String, _ name: String, _ value: Binding<Int>, _ range: Range<Int>, _ column: Column) -> some View {
    VStack(spacing: 1) {
      Text(unit).font(.system(size: 13, weight: .medium)).foregroundStyle(turning == column ? Color.alarm : .secondary)
      Picker(name, selection: value) {
        ForEach(range, id: \.self) { n in
          Text(column == .hours ? "\(n)" : String(format: "%02d", n)).font(.system(size: 28)).monospacedDigit()
        }
      }
      .pickerStyle(.wheel).labelsHidden().focused($turning, equals: column)
    }
    .opacity(turning == column || value.wrappedValue > 0 ? 1 : 0.6)
  }
}

/// Covers the screen from the tap until the phone has set the timer, which can take seconds, and then says it has.
struct Starting: View {
  var start: WatchModel.Start

  var body: some View {
    VStack(spacing: 6) {
      if start.begun {
        Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(.alarm)
      } else {
        ProgressView().tint(.alarm).frame(height: 44)
      }
      Text(WatchTime.clock(start.seconds)).font(.system(size: 40, weight: .light)).monospacedDigit().minimumScaleFactor(0.6)
      if !start.title.isEmpty { Text(start.title) }
      Text(start.begun ? "Started" : "Starting…").font(.headline).foregroundStyle(start.begun ? Color.alarm : .secondary)
    }
    .lineLimit(1).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black).ignoresSafeArea()
    .accessibilityElement(children: .combine)
  }
}
