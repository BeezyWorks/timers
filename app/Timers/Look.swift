import SwiftUI
import UIKit

// The few pieces every screen shares.

extension Color {
  private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
    func color(_ hex: UInt32) -> UIColor {
      UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    let (l, d) = (color(light), color(dark))
    return Color(UIColor { $0.userInterfaceStyle == .dark ? d : l })
  }
  /// Orange that stays readable as text: darker on white than on black.
  static let ember = pair(0xB84700, 0xFF9F0A)
  /// The orange of rings and symbols.
  static let flame = pair(0xF07800, 0xFF9F0A)
  /// Solid orange, always with black on it: the main button, and anything ringing.
  static let alarm = Color(red: 1, green: 0.624, blue: 0.04)
}

enum Length {
  /// 4:12 or 1:02:00, reaching 0:00 just as it rings.
  static func clock(_ seconds: TimeInterval) -> String { digits(Int((max(0, seconds) - 0.05).rounded(.up))) }
  /// How long ago it rang.
  static func since(_ end: Date?, at now: Date) -> String { "−" + digits(Int(max(0, now.timeIntervalSince(end ?? now)) + 0.05)) }
  private static func digits(_ s: Int) -> String {
    s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
  }
  /// 18 min
  static func short(_ seconds: TimeInterval) -> String { words(seconds, .abbreviated) }
  /// 18 minutes
  static func spoken(_ seconds: TimeInterval) -> String { words(seconds, .wide) }
  private static func words(_ seconds: TimeInterval, _ width: Duration.UnitsFormatStyle.UnitWidth) -> String {
    Duration.seconds(seconds.rounded()).formatted(.units(allowed: [.hours, .minutes, .seconds], width: width))
  }
}

extension HouseTimer {
  var title: String { label.isEmpty ? Length.short(total / 1000) : label }
  /// Whether this person has been asked and hasn't answered.
  func isAsking(_ person: String) -> Bool { asked?.contains(person) ?? false }
  /// Whether turning it off for me leaves it there for someone. Otherwise that is just cancelling.
  @MainActor func canLeave(_ store: TimerStore) -> Bool { shared || !store.company(self).isEmpty }
}

extension TimerStore {
  /// Everyone else it is still set to ring for.
  func company(_ timer: HouseTimer) -> [HouseTimer.Person] {
    timer.people.filter { person in !person.dismissed && others.contains { $0.id == person.id } }
  }
  func names(_ people: [HouseTimer.Person]) -> String { people.map { name($0.id) }.formatted(.list(type: .and)) }

  /// Where someone's alarm stands, in words.
  func status(_ person: HouseTimer.Person, isMe: Bool) -> String {
    if person.dismissed { return "Stopped it" }
    let set = person.phones.filter(\.isSet).map(\.name), waiting = person.phones.filter { !$0.isSet }.map(\.name)
    if isMe { return alarmsAllowed ? "Set on this \(UIDevice.current.model)" : "Can’t ring on this \(UIDevice.current.model)" }
    if set.isEmpty { return waiting.isEmpty ? "Waiting for a phone" : "Waiting for \(waiting.formatted(.list(type: .and)))" }
    let done = "Set on \(set.formatted(.list(type: .and)))"
    return waiting.isEmpty ? done : "\(done), waiting for \(waiting.formatted(.list(type: .and)))"
  }
}

/// Redraws its content on the timer's own seconds, so the digits change exactly as it counts.
struct Ticking<Content: View>: View {
  var timer: HouseTimer
  @ViewBuilder var content: (Date) -> Content

  var body: some View {
    if let end = timer.endDate {
      TimelineView(.periodic(from: end.addingTimeInterval(-(timer.remaining().rounded(.up) + 1)), by: 1)) { content($0.date) }
    } else {
      content(.now)
    }
  }
}

/// What is left, as an arc that empties clockwise from the top.
struct Ring: View {
  @Environment(\.accessibilityReduceMotion) private var still
  var timer: HouseTimer
  var now: Date
  var width: CGFloat

  var body: some View {
    // A second ahead, because it takes that second to get there.
    let left = timer.isPaused || still ? timer.fraction(at: now) : timer.fraction(at: now.addingTimeInterval(1))
    ZStack {
      Circle().stroke(.primary.opacity(0.13), lineWidth: width)
      Circle().trim(from: 1 - left, to: 1).stroke(timer.isPaused ? Color.secondary : .flame, style: .init(lineWidth: width, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .animation(still ? nil : .linear(duration: timer.isPaused ? 0.2 : 1), value: left)
    }
    .padding(width / 2)
    .accessibilityHidden(true)
  }
}

/// Someone's initial. Filled: it rings for them. Outlined: their phone hasn't said so yet. Dashed: it doesn't.
struct Seat: View {
  enum State { case set, waiting, out, stopped }
  var name: String
  var state: State
  var size: CGFloat = 36

  var body: some View {
    ZStack {
      switch state {
      case .set: Circle().fill(Color.alarm)
      case .waiting: Circle().strokeBorder(Color.flame, lineWidth: 1.5)
      case .stopped: Circle().fill(Color(.systemGray4))
      case .out: Circle().strokeBorder(.secondary, style: .init(lineWidth: 1.5, dash: [3, 3]))
      }
      Text(name.prefix(1)).font(.system(size: size * 0.48, weight: .semibold))
        .foregroundStyle(state == .set ? AnyShapeStyle(.black) : state == .waiting ? AnyShapeStyle(Color.ember) : AnyShapeStyle(.secondary))
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

extension Seat.State {
  init(_ person: HouseTimer.Person?, isMe: Bool) {
    self = switch person {
    case nil: .out
    case let p? where p.dismissed: .stopped
    case let p?: isMe || p.phones.contains(where: \.isSet) ? .set : .waiting
    }
  }
}

/// The initials of everyone else it rings for.
struct Company: View {
  @Environment(TimerStore.self) private var store
  var timer: HouseTimer
  var size: CGFloat = 22
  var body: some View {
    let people = store.company(timer)
    HStack(spacing: 3) {
      ForEach(people.prefix(3)) { p in Seat(name: store.name(p.id), state: .init(p, isMe: false), size: size) }
      if people.count > 3 { Text("+\(people.count - 3)").foregroundStyle(.secondary) }
    }
  }
}

/// The round buttons of Clock.
struct RoundButton: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  /// Nil is the quiet grey one.
  var color: Color?
  var size: CGFloat = 72

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: max(17, size * 0.22), weight: .medium)).lineLimit(1).minimumScaleFactor(0.6).padding(4)
      .foregroundStyle(color ?? .primary)
      .frame(width: size, height: size)
      .background(color.map { AnyShapeStyle($0.opacity(0.2)) } ?? AnyShapeStyle(.primary.opacity(0.11)), in: .circle)
      .contentShape(.circle)
      .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.6 : 1)
      .scaleEffect(configuration.isPressed ? 0.94 : 1)
      .animation(.snappy(duration: 0.15), value: configuration.isPressed)
  }
}

/// A wide button. Orange with black for the one main thing on a screen.
struct WideButton: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  var fill: AnyShapeStyle
  var text: Color
  static var main: WideButton { .init(fill: .init(Color.alarm), text: .black) }
  static var quiet: WideButton { .init(fill: .init(.primary.opacity(0.11)), text: .primary) }

  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.headline).multilineTextAlignment(.center)
      .foregroundStyle(text).padding(.horizontal, 18).padding(.vertical, 8)
      .frame(maxWidth: .infinity, minHeight: 54)
      .background(fill, in: .rect(cornerRadius: 27, style: .continuous))
      .contentShape(.rect(cornerRadius: 27))
      .opacity(!enabled ? 0.35 : configuration.isPressed ? 0.7 : 1)
  }
}

struct CloseButton: ToolbarContent {
  var action: () -> Void
  var body: some ToolbarContent {
    ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark", action: action).tint(.primary) }
  }
}

extension View {
  /// Shows what went wrong. Only the frontmost screen can, so the others stay quiet.
  func showsProblems(_ store: TimerStore, when front: Bool = true) -> some View {
    alert(
      store.problem ?? "", isPresented: Binding { front && store.problem != nil } set: { if !$0 { store.problem = nil } }
    ) { Button("OK") {} }
    .sensoryFeedback(.error, trigger: store.problem) { _, new in front && new != nil }
  }

  func confirmCancel(_ timer: HouseTimer, isPresented: Binding<Bool>) -> some View {
    modifier(ConfirmCancel(timer: timer, isPresented: isPresented))
  }
  func confirmLeaving(_ timer: HouseTimer, isPresented: Binding<Bool>) -> some View {
    modifier(ConfirmLeaving(timer: timer, isPresented: isPresented))
  }
}

extension TimerStore {
  /// Cancels at once if it's mine alone. Returns false if the person should be asked, because it ends for others too.
  func cancelIfAlone(_ timer: HouseTimer) -> Bool {
    guard timer.guests ?? 0 == 0 else { return false }
    guard company(timer).isEmpty, isMine(timer) || timer.linkFrom != nil else { return false }
    cancel(timer.id)
    return true
  }
}

struct CancelButton<Label: View>: View {
  @Environment(TimerStore.self) private var store
  var timer: HouseTimer
  @ViewBuilder var label: Label
  @State private var asking = false

  var body: some View {
    Button { asking = !store.cancelIfAlone(timer) } label: { label }
      .confirmCancel(timer, isPresented: $asking)
  }
}

private struct ConfirmCancel: ViewModifier {
  @Environment(TimerStore.self) private var store
  var timer: HouseTimer
  @Binding var isPresented: Bool

  func body(content: Content) -> some View {
    let company = store.company(timer)
    content.confirmationDialog(timer.pomodoro == nil ? "Cancel \(timer.title)?" : "End the Pomodoro?", isPresented: $isPresented, titleVisibility: .visible) {
      Button(timer.pomodoro != nil ? "End Pomodoro" : company.isEmpty ? "Cancel timer" : "Cancel for everyone", role: .destructive) { store.cancel(timer.id) }
      if timer.rings, !company.isEmpty { Button("Only turn off mine") { store.setRings(timer.id, false) } }
      Button("Keep it", role: .cancel) {}
    } message: {
      let guests = timer.guests ?? 0
      let link = guests == 0 ? "" : guests == 1 ? "1 phone has it by your link." : "\(guests) phones have it by your link."
      Text(!company.isEmpty ? "It’s also set for \(store.names(company)). \(link)" : guests > 0 ? link : "\(store.name(timer.owner)) started it.")
    }
  }
}

private struct ConfirmLeaving: ViewModifier {
  @Environment(TimerStore.self) private var store
  var timer: HouseTimer
  @Binding var isPresented: Bool

  func body(content: Content) -> some View {
    content.confirmationDialog("Turn off yours?", isPresented: $isPresented, titleVisibility: .visible) {
      Button("Turn off mine") { store.setRings(timer.id, false) }
    } message: {
      Text("It will still ring for \(store.names(store.company(timer))). It’s private, so you won’t see it any more.")
    }
  }
}

/// The app's mark, as on its icon: a timer's ring round the two dots of a clock, which are also two people.
struct Mark: View {
  var size: CGFloat
  var body: some View {
    ZStack {
      Circle().stroke(Color.flame.opacity(0.25), lineWidth: size * 0.1)
      Circle().trim(from: 0.25, to: 1).stroke(Color.flame, style: .init(lineWidth: size * 0.1, lineCap: .round)).rotationEffect(.degrees(-90))
      VStack(spacing: size * 0.1) {
        Circle().frame(width: size * 0.16)
        Circle().frame(width: size * 0.16)
      }
      .foregroundStyle(Color.flame)
    }
    .frame(width: size, height: size).padding(size * 0.08)
    .accessibilityHidden(true)
  }
}
