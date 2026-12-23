import SwiftUI

/// One timer: change it, see who it rings for, push it.
struct ManageView: View {
  @Environment(TimerStore.self) private var store
  @Environment(Account.self) private var account
  @Environment(\.dynamicTypeSize) private var type
  var id: String
  /// Off where the timer itself is already big on screen, as on iPad.
  var showsRing = true
  var close: () -> Void
  @State private var name = ""
  @State private var leaving = false
  @State private var sharingLink = false
  @FocusState private var naming: Bool

  var body: some View {
    NavigationStack {
      Group {
        if let timer = store.timer(id) { form(timer) } else { ContentUnavailableView("This timer is over", systemImage: "checkmark") }
      }
      .navigationTitle(showsRing ? "" : store.timer(id)?.title ?? "").navigationBarTitleDisplayMode(.inline)
      .toolbar { CloseButton(action: close) }
    }
  }

  private func form(_ timer: HouseTimer) -> some View {
    List {
      if showsRing {
        Section {
          VStack(spacing: 24) {
            BigRing(timer: timer).frame(maxWidth: 290)
            if timer.isOver() { StopButtons(timer: timer) } else if timer.linkFrom == nil { controls(timer) }
          }
          .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.clear).listRowInsets(.init(top: 4, leading: 4, bottom: 8, trailing: 4))
      } else if !timer.isOver(), timer.linkFrom == nil {
        Section { HStack(spacing: 14) { nudges(timer) }.frame(maxWidth: .infinity) }.listRowBackground(Color.clear)
      }

      if let from = timer.linkFrom { visiting(timer, from) } else { own(timer) }
    }
    .tint(.flame)
    .listSectionSpacing(.compact)
    .confirmLeaving(timer, isPresented: $leaving)
    .sheet(isPresented: $sharingLink) { ShareTimerView(id: timer.id).tint(.ember) }
  }

  /// It came by a link, so all there is to do is stop having it.
  private func visiting(_ timer: HouseTimer, _ from: String) -> some View {
    Section {
      LabeledContent("Shared by", value: from)
      Button("Remove from this \(UIDevice.current.model)", role: .destructive) { store.cancel(timer.id) }
    } footer: {
      Text("Only \(from) can change it. If they pause it, add time or cancel, it changes here too.")
    }
  }

  @ViewBuilder private func own(_ timer: HouseTimer) -> some View {
    // A Pomodoro is named after its round.
    if timer.pomodoro == nil { naming(timer) } else if !timer.isOver() {
      Button("Skip to the next round", systemImage: "forward.end.fill") { store.next(timer.id) }.foregroundStyle(Color.ember)
    }

    if !store.others.isEmpty { sharing(timer) }
    if store.isMine(timer), !timer.isOver() { byLink(timer) }
    if let source = timer.source { LabeledContent("Made in", value: source) }

    Section {
      if timer.pomodoro == nil, !timer.label.isEmpty, !store.settings.presets.contains(where: { $0.label == timer.label && $0.total == timer.total }) {
        Button("Save as a preset") {
          var settings = store.settings
          settings.presets.append(.init(label: timer.label, total: timer.total))
          store.save(settings)
        }
      }
      if !showsRing || (timer.pomodoro != nil && timer.isOver()) {
        CancelButton(timer: timer) { Text(timer.pomodoro == nil ? "Cancel timer" : "End Pomodoro").foregroundStyle(.red) }
      }
    }
    .foregroundStyle(Color.ember)
  }

  private func naming(_ timer: HouseTimer) -> some View {
    Section {
      TextField("Name", text: $name, prompt: Text("Name")).focused($naming).submitLabel(.done).onSubmit { rename(timer) }
    }
    .onAppear { name = timer.label }
    .onDisappear { rename(timer) }
    .onChange(of: naming) { if !naming { rename(timer) } }
    .onChange(of: timer.label) { if !naming { name = timer.label } }
  }

  private func byLink(_ timer: HouseTimer) -> some View {
    Section {
      Button("Share with someone else", systemImage: "qrcode") { sharingLink = true }.foregroundStyle(Color.ember)
    } footer: {
      let guests = timer.guests ?? 0
      Text(guests == 0 ? "With a link or QR code, for people outside your household." : guests == 1 ? "1 phone has it by your link." : "\(guests) phones have it by your link.")
    }
  }

  @ViewBuilder private func sharing(_ timer: HouseTimer) -> some View {
    Section("Rings for") {
      ForEach(account.me?.household.members ?? []) { row($0, timer) }
    }
    Section {
      if store.isMine(timer) {
        Toggle("Show to the household", isOn: Binding { timer.shared } set: { store.setShared(timer.id, $0) })
      } else {
        LabeledContent("Started by", value: store.name(timer.owner))
      }
    } footer: {
      Text(timer.shared ? "Everyone at home can see it, change it or cancel it." : "Private: only the people it rings for can see it.")
    }
  }

  private func controls(_ timer: HouseTimer) -> some View {
    HStack(spacing: 0) {
      CancelButton(timer: timer) { Text(timer.pomodoro == nil ? "Cancel" : "End") }.buttonStyle(RoundButton(size: 80))
      Spacer(minLength: 6)
      HStack(spacing: 8) { nudges(timer) }
      Spacer(minLength: 6)
      Button(timer.isReady ? "Start" : timer.isPaused ? "Resume" : "Pause") { timer.isPaused ? store.resume(timer.id) : store.pause(timer.id) }
        .buttonStyle(RoundButton(color: .ember, size: 80))
        .sensoryFeedback(.impact(weight: .medium), trigger: timer.isPaused)
    }
  }

  private func nudges(_ timer: HouseTimer) -> some View {
    ForEach([-1, 1, 5], id: \.self) { n in
      Button(n < 0 ? "−1" : "+\(n)") { store.add(Double(n) * 60, to: timer.id) }
        .buttonStyle(RoundButton(size: 50))
        .disabled(n < 0 && timer.remaining() <= 60)
        .accessibilityLabel(n < 0 ? "Take off a minute" : n == 1 ? "Add a minute" : "Add 5 minutes")
    }
    .sensoryFeedback(.selection, trigger: timer.total)
  }

  @ViewBuilder private func row(_ member: Me.Member, _ timer: HouseTimer) -> some View {
    let isMe = member.id == account.me?.user.id
    let person = timer.people.first { $0.id == member.id }
    let who = HStack(spacing: 12) {
      if !type.isAccessibilitySize { Seat(name: member.name, state: .init(person, isMe: isMe)) }
      VStack(alignment: .leading, spacing: 1) {
        Text(isMe ? "You" : member.name)
        Text(timer.isAsking(member.id) ? "Asked, no answer yet" : person.map { store.status($0, isMe: isMe) } ?? "Doesn’t ring").font(.subheadline).foregroundStyle(.secondary)
      }
    }
    .accessibilityElement(children: .combine)
    if isMe {
      // Alone on a private one, turning it off would just be cancelling.
      if timer.isOver() || (timer.rings && !timer.canLeave(store)) { who } else {
        Toggle(isOn: Binding { timer.rings } set: { on in
          // Off for a private one also hides it, so that needs a yes.
          if on || timer.shared { store.setRings(timer.id, on) } else { leaving = true }
        }) { who }
      }
    } else {
      HStack {
        who
        Spacer()
        if !timer.isAsking(member.id), person == nil || person?.dismissed == true {
          Button("Push") { store.push(timer.id, to: member.id) }
            .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.ember).frame(minHeight: 44).accessibilityLabel("Push to \(member.name)")
        }
      }
      .sensoryFeedback(.success, trigger: person == nil) { $0 && !$1 }
    }
  }

  private func rename(_ timer: HouseTimer) {
    let new = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
    if new != timer.label, store.timer(timer.id) != nil { store.rename(timer.id, to: new) }
  }
}

/// A timer on its own, as Clock shows one: the ring, the digits, and when it rings.
struct BigRing: View {
  @Environment(TimerStore.self) private var store
  var timer: HouseTimer
  var showsPeople = false

  var body: some View {
    GeometryReader { space in
      let size = min(space.size.width, space.size.height)
      Ticking(timer: timer) { now in
        let over = timer.isOver(at: now)
        ZStack {
          if over { Circle().fill(Color.alarm) } else { Ring(timer: timer, now: now, width: max(5, size * 0.028)) }
          VStack(spacing: size * 0.012) {
            Text(timer.title).font(.system(size: max(16, size * 0.075), weight: .medium)).lineLimit(1)
            Text(over ? Length.since(timer.endDate, at: now) : Length.clock(timer.remaining(at: now)))
              .font(.system(size: size * 0.25, weight: .light)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
              .opacity(timer.isPaused ? 0.55 : 1)
            Group {
              if over { Text("Time’s up") } else if timer.isPaused { Text(timer.isReady ? "Ready" : "Paused") } else if let end = timer.endDate {
                HStack(spacing: 4) {
                  Image(systemName: timer.rings ? "bell.fill" : "bell.slash.fill").imageScale(.small)
                  Text(end, style: .time)
                }
              }
            }
            .font(.system(size: max(14, size * 0.06))).foregroundStyle(over ? AnyShapeStyle(.black) : AnyShapeStyle(.secondary))
          }
          .foregroundStyle(over ? AnyShapeStyle(.black) : AnyShapeStyle(.primary))
          .padding(.horizontal, size * 0.12)
          .overlay(alignment: .bottom) {
            if showsPeople { Company(timer: timer, size: max(24, size * 0.09)).offset(y: size * 0.14) }
          }
        }
      }
      .frame(width: size, height: size).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .aspectRatio(1, contentMode: .fit)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(timer.spoken(store))
  }
}
