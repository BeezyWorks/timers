import SwiftUI

/// A running or paused timer, like a row in Clock, plus who else it rings for.
struct TimerRow: View {
  @Environment(TimerStore.self) private var store
  @Environment(\.dynamicTypeSize) private var type
  @ScaledMetric(relativeTo: .largeTitle) private var digits = 56.0
  var timer: HouseTimer
  var open: () -> Void
  @State private var cancelling = false

  var body: some View {
    let big = type.isAccessibilitySize
    let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
    layout {
      Button(action: open) {
        VStack(alignment: .leading, spacing: 0) {
          Ticking(timer: timer) { now in
            Text(Length.clock(timer.remaining(at: now))).font(.system(size: min(digits, 84), weight: .light)).monospacedDigit()
              .lineLimit(1).minimumScaleFactor(0.5)
              .foregroundStyle(timer.isPaused ? .secondary : .primary)
          }
          Caption(timer: timer)
        }
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(timer.spoken(store))
      .accessibilityAddTraits(.isButton)
      .accessibilityHint("Opens the timer")

      HStack(spacing: 12) {
        if timer.linkFrom == nil {
          MinuteOrSkip(timer: timer, size: 50)
          PauseRing(timer: timer, size: 60)
        } else { Ticking(timer: timer) { now in Ring(timer: timer, now: now, width: 4) }.frame(width: 60, height: 60) }
      }
    }
    .padding(.vertical, 2)
    .swipeActions(edge: .trailing) {
      Button(timer.linkFrom == nil ? "Cancel" : "Remove", systemImage: "xmark") { cancelling = !store.cancelIfAlone(timer) }.tint(.red)
    }
    .swipeActions(edge: .leading) { if timer.linkFrom == nil { Button("+5 min") { store.add(300, to: timer.id) }.tint(Color.flame) } }
    .contextMenu { TimerMenu(timer: timer, open: open) { cancelling = !store.cancelIfAlone(timer) } }
    .confirmCancel(timer, isPresented: $cancelling)
  }
}

extension HouseTimer {
  @MainActor func spoken(_ store: TimerStore) -> String {
    var parts = [title, isOver() ? "time’s up" : Length.spoken(remaining()) + " left"]
    if isPaused { parts.append(isReady ? "ready to start" : "paused") }
    let company = store.company(self)
    if !company.isEmpty { parts.append("also for \(store.names(company))") }
    if shared { parts.append("shown to the household") }
    if let from = linkFrom ?? source { parts.append("from \(from)") }
    return parts.joined(separator: ", ")
  }
}

/// One more minute or, for a Pomodoro, on to the next round.
struct MinuteOrSkip: View {
  @Environment(TimerStore.self) private var store
  var timer: HouseTimer
  var size: CGFloat

  var body: some View {
    if timer.pomodoro == nil {
      Button("+1") { store.add(60, to: timer.id) }.buttonStyle(RoundButton(size: size)).accessibilityLabel("Add a minute to \(timer.title)")
    } else {
      Button { store.next(timer.id) } label: { Image(systemName: "forward.end.fill") }.buttonStyle(RoundButton(size: size))
        .accessibilityLabel("Skip \(timer.title)")
    }
  }
}

/// Clock's pause button, with the time left as its rim.
struct PauseRing: View {
  @Environment(TimerStore.self) private var store
  var timer: HouseTimer
  var size: CGFloat

  var body: some View {
    Button { timer.isPaused ? store.resume(timer.id) : store.pause(timer.id) } label: {
      Ticking(timer: timer) { now in Ring(timer: timer, now: now, width: size / 15) }
        .overlay {
          Image(systemName: timer.isPaused ? "play.fill" : "pause.fill").font(.system(size: size * 0.33)).foregroundStyle(Color.flame)
            .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: size, height: size).contentShape(.circle)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(timer.isReady ? "Start \(timer.title)" : timer.isPaused ? "Resume \(timer.title)" : "Pause \(timer.title)")
    .sensoryFeedback(.impact(weight: .medium), trigger: timer.isPaused)
  }
}

/// The name, and whatever else is worth knowing at a glance.
private struct Caption: View {
  var timer: HouseTimer

  var body: some View {
    HStack(spacing: 7) {
      Text(timer.title).lineLimit(1)
      Company(timer: timer).fixedSize()
      if timer.isPaused { Text(timer.isReady ? "ready" : "paused").foregroundStyle(.secondary).fixedSize() }
      if let source = timer.linkFrom ?? timer.source { Text("from \(source)").foregroundStyle(.secondary).lineLimit(1) }
      if timer.shared { Image(systemName: "eye").foregroundStyle(.secondary).imageScale(.small) }
    }
  }
}

/// Time's up: the only big orange thing in the app.
struct RingingCard: View {
  @Environment(TimerStore.self) private var store
  @Environment(\.dynamicTypeSize) private var type
  @ScaledMetric(relativeTo: .largeTitle) private var digits = 44.0
  var timer: HouseTimer
  var open: () -> Void

  var body: some View {
    let company = store.company(timer)
    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
    VStack(alignment: .leading, spacing: 18) {
      Button(action: open) {
        layout {
          VStack(alignment: .leading, spacing: 2) {
            Text(timer.title).font(.title.bold()).lineLimit(2)
            Text(company.isEmpty ? "Time’s up" : "Also ringing for \(store.names(company))")
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          Ticking(timer: timer) { now in
            Text(Length.since(timer.endDate, at: now)).font(.system(size: min(digits, 60), weight: .light)).monospacedDigit().lineLimit(1)
          }
          .fixedSize()
        }
        .multilineTextAlignment(.leading).contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(timer.spoken(store))
      .accessibilityAddTraits(.isButton)
      StopButtons(timer: timer, onOrange: true)
    }
    .foregroundStyle(.black)
    .padding(20)
    .background(Color.alarm, in: .rect(cornerRadius: 30, style: .continuous))
  }
}

/// A timer someone wants to share. It rings here only after a yes.
struct OfferCard: View {
  @Environment(TimerStore.self) private var store
  @Environment(\.dynamicTypeSize) private var type
  @ScaledMetric(relativeTo: .largeTitle) private var digits = 38.0
  var timer: HouseTimer

  var body: some View {
    let big = type.isAccessibilitySize
    let about = big ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
    let answers = big ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
    let line = "\(store.name(timer.offeredBy ?? "")) would like to share this timer with you"
    VStack(alignment: .leading, spacing: 18) {
      about {
        VStack(alignment: .leading, spacing: 2) {
          Text(timer.title).font(.title2.bold()).lineLimit(2)
          Text(line).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        Ticking(timer: timer) { now in
          Text(Length.clock(timer.remaining(at: now))).font(.system(size: min(digits, 60), weight: .light)).monospacedDigit().lineLimit(1)
        }
        .fixedSize()
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("\(timer.title), \(Length.spoken(timer.remaining())) left. \(line)")
      answers {
        Button("Accept") { store.answer(timer.id, true) }.buttonStyle(WideButton.main)
        Button("No thanks") { store.answer(timer.id, false) }.buttonStyle(WideButton.quiet)
      }
    }
    .padding(20)
    .background(.primary.opacity(0.08), in: .rect(cornerRadius: 30, style: .continuous))
  }
}

/// Alone there is one Stop. With others still ringing there are two, in the words the alarm itself uses.
struct StopButtons: View {
  @Environment(TimerStore.self) private var store
  @Environment(\.dynamicTypeSize) private var type
  var timer: HouseTimer
  /// On the orange card the colours turn over.
  var onOrange = false

  var body: some View { if let round = timer.pomodoro { rounds(round) } else { plain } }

  /// Stopping a Pomodoro's ring leaves the next round ready, so it can wait.
  private func rounds(_ round: Pomodoro) -> some View {
    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
    return VStack(spacing: 6) {
      layout {
        Button(round.startNext) { store.next(timer.id) }.buttonStyle(onOrange ? WideButton(fill: .init(.black), text: .alarm) : .main)
        Button("Stop") { store.dismiss(timer.id) }
          .buttonStyle(onOrange ? WideButton(fill: .init(.black.opacity(0.13)), text: .black) : .quiet)
          .frame(maxWidth: type.isAccessibilitySize ? nil : 130)
          .accessibilityHint(round.isLast ? "Ends the Pomodoro" : "The next round waits until you start it")
      }
      more.font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect).buttonStyle(.plain)
    }
    .padding(.bottom, onOrange ? -12 : 0)
  }

  private var plain: some View {
    let alone = store.company(timer).isEmpty
    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
    return VStack(spacing: 6) {
      layout {
        Button(alone ? "Stop" : "Stop mine") { store.dismiss(timer.id) }
          .buttonStyle(onOrange ? WideButton(fill: .init(.black), text: .alarm) : .main)
          .accessibilityHint(alone ? "" : "Keeps ringing for \(store.names(store.company(timer)))")
        if timer.linkFrom != nil {} else if alone {
          more.buttonStyle(onOrange ? WideButton(fill: .init(.black.opacity(0.13)), text: .black) : .quiet)
            .frame(maxWidth: type.isAccessibilitySize ? nil : 130)
        } else {
          Button("Stop all") { store.cancel(timer.id) }
            .buttonStyle(WideButton(fill: .init(onOrange ? Color.white : .primary), text: onOrange ? .black : Color(.systemBackground)))
        }
      }
      if !alone { more.font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect).buttonStyle(.plain) }
    }
    .padding(.bottom, alone || !onOrange ? 0 : -12)
  }

  private var more: some View {
    Button { store.add(60, to: timer.id) } label: { Text("+1 min").frame(maxWidth: .infinity, minHeight: 30).contentShape(.rect) }
      .accessibilityLabel("Add a minute")
  }
}

/// Someone else's shared timer, or mine that I turned off for me. Silent here until asked.
struct HouseholdRow: View {
  @Environment(TimerStore.self) private var store
  @Environment(\.dynamicTypeSize) private var type
  @ScaledMetric(relativeTo: .title) private var digits = 34.0
  var timer: HouseTimer
  var open: () -> Void
  @State private var cancelling = false

  var body: some View {
    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
    layout {
      Button(action: open) {
        VStack(alignment: .leading, spacing: 0) {
          Ticking(timer: timer) { now in
            Text(Length.clock(timer.remaining(at: now))).font(.system(size: min(digits, 60), weight: .light)).monospacedDigit()
          }
          Text(line).lineLimit(2)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("\(line), \(Length.spoken(timer.remaining())) left")
      .accessibilityAddTraits(.isButton)
      Button { store.setRings(timer.id, true) } label: {
        // Not a Label: a list would line its icon up with other rows.
        HStack(spacing: 6) {
          Image(systemName: "bell").accessibilityHidden(true)
          Text("Ring for me")
        }
        .font(.subheadline.weight(.medium))
        .padding(.horizontal, 15).frame(minHeight: 44).background(.primary.opacity(0.11), in: .capsule).contentShape(.capsule)
      }
      .buttonStyle(.plain).fixedSize()
    }
    .padding(.vertical, 2)
    .contextMenu { TimerMenu(timer: timer, open: open) { cancelling = !store.cancelIfAlone(timer) } }
    .confirmCancel(timer, isPresented: $cancelling)
  }

  private var line: String {
    "\(timer.title), \(store.isMine(timer) ? "yours" : "\(store.name(timer.owner))’s")" + (timer.isPaused ? ", paused" : "")
  }
}

/// Everything about a timer, on a long press.
struct TimerMenu: View {
  @Environment(TimerStore.self) private var store
  var timer: HouseTimer
  var open: () -> Void
  var cancel: () -> Void

  var body: some View {
    if timer.linkFrom != nil {
      Button("Remove from this \(UIDevice.current.model)", systemImage: "xmark", role: .destructive, action: cancel)
    } else { all }
  }

  @ViewBuilder private var all: some View {
    Button(timer.isReady ? "Start" : timer.isPaused ? "Resume" : "Pause", systemImage: timer.isPaused ? "play" : "pause") {
      timer.isPaused ? store.resume(timer.id) : store.pause(timer.id)
    }
    if timer.pomodoro != nil { Button("Skip to the next round", systemImage: "forward.end") { store.next(timer.id) } }
    Button("Add 1 minute", systemImage: "plus") { store.add(60, to: timer.id) }
    Button("Add 5 minutes", systemImage: "plus") { store.add(300, to: timer.id) }
    Section {
      ForEach(store.others.filter { o in !timer.isAsking(o.id) && !timer.people.contains { $0.id == o.id && !$0.dismissed } }) { p in
        Button("Push to \(p.name)", systemImage: "arrow.up.forward") { store.push(timer.id, to: p.id) }
      }
    }
    Section {
      Button(timer.pomodoro != nil ? "Open" : store.others.isEmpty ? "Name and more" : "Name, people and more", systemImage: "slider.horizontal.3", action: open)
      Button(timer.pomodoro == nil ? "Cancel timer" : "End Pomodoro", systemImage: "xmark", role: .destructive, action: cancel)
    }
  }
}
