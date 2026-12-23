import SwiftUI

/// One-tap starts: the presets, and round times. A strip under the list, or a pad where there is room.
struct StartPad: View {
  enum Shape { case strip, pad }
  @Environment(TimerStore.self) private var store
  @Environment(\.verticalSizeClass) private var height
  var shape: Shape
  var edit: () -> Void
  @State private var started = 0

  private static let strip = [1, 2, 3, 5, 10, 15, 20, 30, 45, 60]
  private static let pad = [1, 2, 3, 5, 10, 15, 20, 30, 45]

  var body: some View {
    Group {
      if shape == .pad { pad } else if height == .compact {
        ScrollView(.horizontal) { HStack(spacing: 10) { presets; times(size: 52) }.padding(.horizontal, 16) }
      } else {
        VStack(alignment: .leading, spacing: 12) {
          ScrollView(.horizontal) { HStack(spacing: 8) { presets }.padding(.horizontal, 16) }
          ScrollView(.horizontal) { HStack(spacing: 10) { times(size: 66) }.padding(.horizontal, 16) }
        }
      }
    }
    .scrollIndicators(.hidden)
    .padding(.vertical, shape == .strip ? 10 : 0)
    // It is a row of buttons, so it stops growing before it takes over the screen.
    .dynamicTypeSize(...(shape == .strip ? .xxLarge : .accessibility5))
    .sensoryFeedback(.success, trigger: started)
  }

  private var pad: some View {
    VStack(spacing: 24) {
      Grid(horizontalSpacing: 16, verticalSpacing: 16) {
        ForEach(0..<3) { row in
          GridRow { ForEach(Self.pad[row * 3..<row * 3 + 3], id: \.self) { TimeButton(minutes: $0, start: start) } }
        }
      }
      VStack(spacing: 0) {
        ForEach(store.settings.presets) { p in
          Button { start(p) } label: {
            HStack {
              Text(p.label).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
              Text(Length.short(p.total / 1000)).foregroundStyle(Color.ember).monospacedDigit()
            }
            .font(.title3).frame(minHeight: 54).contentShape(.rect)
          }
          .accessibilityHint("Starts it")
          .contextMenu { StartMenu(label: p.label, seconds: p.total / 1000) }
          Divider()
        }
        Button(action: startPomodoro) {
          HStack {
            Text("Pomodoro").frame(maxWidth: .infinity, alignment: .leading)
            Text(store.settings.pomodoro.lengths).foregroundStyle(Color.ember).monospacedDigit()
          }
          .font(.title3).frame(minHeight: 54).contentShape(.rect)
        }
        .accessibilityHint("Starts it")
        .contextMenu { PomodoroMenu() }
        Divider()
        Button(action: edit) { Text("Edit presets").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(.rect) }
      }
      .buttonStyle(.plain)
    }
    .frame(maxWidth: 320)
  }

  @ViewBuilder private var presets: some View {
    ForEach(store.settings.presets) { p in
      Button { start(p) } label: { chip(p.label, Length.short(p.total / 1000)) }
      .buttonStyle(.plain).accessibilityHint("Starts it")
      .contextMenu {
        StartMenu(label: p.label, seconds: p.total / 1000)
        Button("Edit presets", systemImage: "pencil", action: edit)
      }
    }
    Button(action: startPomodoro) { chip("Pomodoro", store.settings.pomodoro.lengths) }
      .buttonStyle(.plain).accessibilityHint("Starts it")
      .contextMenu {
        PomodoroMenu()
        Button("Change lengths", systemImage: "pencil", action: edit)
      }
  }

  private func chip(_ name: String, _ length: String) -> some View {
    HStack(spacing: 7) {
      Text(name).fontWeight(.medium).lineLimit(1).frame(maxWidth: 180).fixedSize()
      Text(length).foregroundStyle(.secondary).monospacedDigit()
    }
    .padding(.horizontal, 17).frame(minHeight: 46).background(.primary.opacity(0.11), in: .capsule).contentShape(.capsule)
  }

  private func times(size: CGFloat) -> some View {
    ForEach(Self.strip, id: \.self) { TimeButton(minutes: $0, size: size, start: start) }
  }

  private func start(_ p: TimerStore.Preset) { began(store.start(label: p.label, seconds: p.total / 1000)) }
  private func start(_ minutes: Int) { began(store.start(seconds: Double(minutes) * 60)) }
  private func startPomodoro() { began(store.startPomodoro()) }
  private func began(_ id: String?) { if id != nil { started += 1 } }
}

private struct TimeButton: View {
  var minutes: Int
  /// Nil fills the space it is given.
  var size: CGFloat?
  var start: (Int) -> Void

  var body: some View {
    let type = size ?? 88
    Button { start(minutes) } label: {
      Color.clear.aspectRatio(1, contentMode: .fit).frame(width: size, height: size)
        .overlay {
          VStack(spacing: -1) {
            Text("\(minutes == 60 ? 1 : minutes)").font(.system(size: type * 0.38)).monospacedDigit()
            Text(minutes == 60 ? "hr" : "min").font(.system(size: max(12, type * 0.17), weight: .medium))
          }
          .foregroundStyle(Color.ember)
        }
        .background(Color.flame.opacity(0.2), in: .circle).contentShape(.circle)
    }
    .buttonStyle(Press())
    .accessibilityLabel("Start \(Length.spoken(Double(minutes) * 60))")
    .contextMenu { StartMenu(label: "", seconds: Double(minutes) * 60) }
  }

  private struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
      configuration.label.scaleEffect(configuration.isPressed ? 0.93 : 1).opacity(configuration.isPressed ? 0.7 : 1)
        .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
  }
}

/// A long press on Pomodoro. It starts private, so this is how to share one.
private struct PomodoroMenu: View {
  @Environment(TimerStore.self) private var store

  var body: some View {
    ForEach(store.others) { p in
      Button("Start and push to \(p.name)", systemImage: "arrow.up.forward") { store.startPomodoro(people: [p.id]) }
    }
    if !store.others.isEmpty { Button("Start and show the household", systemImage: "eye") { store.startPomodoro(shared: true) } }
  }
}

/// A long press on any start: for someone else too, or the other way from the default.
private struct StartMenu: View {
  @Environment(TimerStore.self) private var store
  var label: String
  var seconds: TimeInterval

  var body: some View {
    ForEach(store.others) { p in
      Button("Start and push to \(p.name)", systemImage: "arrow.up.forward") { store.start(label: label, seconds: seconds, people: [p.id]) }
    }
    if !store.others.isEmpty {
      let shared = !store.settings.sharedByDefault
      Button(shared ? "Start and show the household" : "Start private", systemImage: shared ? "eye" : "eye.slash") {
        store.start(label: label, seconds: seconds, shared: shared)
      }
    }
  }
}
