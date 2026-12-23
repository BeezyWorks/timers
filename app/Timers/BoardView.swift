import SwiftUI

/// The iPad's timers: rings big enough to read across a kitchen, with the starts always beside them.
struct BoardView: View {
  @Environment(TimerStore.self) private var store
  var ringing: [HouseTimer]
  var running: [HouseTimer]
  /// Wide enough for the starts to stand beside the timers. Otherwise they sit below, as on iPhone.
  var hasRail: Bool
  @Binding var selected: String?
  var open: (TimersView.Sheet) -> Void

  var body: some View {
    HStack(spacing: 0) {
      if hasRail {
        ScrollView { StartPad(shape: .pad) { open(.presets) }.padding(.horizontal, 24).padding(.vertical, 12) }
          .scrollIndicators(.hidden).frame(width: 312)
        Divider().ignoresSafeArea()
      }
      GeometryReader { space in
        ScrollView { timers(width: space.size.width - 56).padding(.horizontal, 28).padding(.vertical, 12) }
          .refreshable { await store.refresh() }
      }
      .safeAreaInset(edge: .bottom, spacing: 0) { if !hasRail, !store.timers.isEmpty { StartStrip { open(.presets) } } }
    }
  }

  @ViewBuilder private func timers(width: CGFloat) -> some View {
    VStack(spacing: 28) {
      VStack(spacing: 10) { Notices() }
      if !ringing.isEmpty {
        LazyVGrid(columns: columns(ringing.count, in: width, atLeast: 320, atMost: 620), spacing: 16) {
          ForEach(ringing) { t in RingingCard(timer: t) { toggle(t) } }
        }
      }
      if !store.offers.isEmpty {
        LazyVGrid(columns: columns(store.offers.count, in: width, atLeast: 320, atMost: 620), spacing: 16) {
          ForEach(store.offers) { t in OfferCard(timer: t) }
        }
      }
      if !running.isEmpty {
        // A few timers get big rings. More make them smaller, but never too small to read from the stove.
        LazyVGrid(columns: columns(running.count, in: width, atLeast: 230, atMost: 400), spacing: 36) {
          ForEach(running) { t in RingCard(timer: t, isSelected: selected == t.id) { toggle(t) } }
        }
      }
      if store.mine.isEmpty {
        if hasRail {
          ContentUnavailableView("No timers", systemImage: "timer", description: Text("Tap a time to start one.")).containerRelativeFrame(.vertical) { h, _ in h * 0.7 }
        } else if store.timers.isEmpty {
          StartPad(shape: .pad) { open(.presets) }.padding(.top, 24)
        }
      }
      if !store.household.isEmpty {
        VStack(alignment: .leading, spacing: 10) {
          Text("Silent for you").font(.headline).accessibilityAddTraits(.isHeader)
          ForEach(store.household) { t in
            HouseholdRow(timer: t) { toggle(t) }
            Divider()
          }
        }
      }
    }
    .frame(maxWidth: .infinity)
  }

  private func toggle(_ t: HouseTimer) { selected = selected == t.id ? nil : t.id }

  private func columns(_ count: Int, in width: CGFloat, atLeast least: CGFloat, atMost most: CGFloat) -> [GridItem] {
    let fit = max(1, Int((width + 24) / (least + 24)))
    return Array(repeating: GridItem(.flexible(maximum: most), spacing: 24, alignment: .top), count: min(count, fit))
  }
}

private struct RingCard: View {
  @Environment(TimerStore.self) private var store
  var timer: HouseTimer
  var isSelected: Bool
  var open: () -> Void
  @State private var cancelling = false

  var body: some View {
    VStack(spacing: 16) {
      Button(action: open) {
        BigRing(timer: timer, showsPeople: true)
          .background { if isSelected { Circle().fill(.primary.opacity(0.07)) } }
          .contentShape(.circle)
      }
      .buttonStyle(.plain).accessibilityHint("Opens the timer").accessibilityAddTraits(isSelected ? .isSelected : [])
      .contextMenu { TimerMenu(timer: timer, open: open) { cancelling = !store.cancelIfAlone(timer) } }
      HStack(spacing: 14) {
        CancelButton(timer: timer) { Image(systemName: "xmark") }.buttonStyle(RoundButton(size: 58)).accessibilityLabel("\(timer.linkFrom == nil ? "Cancel" : "Remove") \(timer.title)")
        if timer.linkFrom == nil {
          Button("+1") { store.add(60, to: timer.id) }.buttonStyle(RoundButton(size: 58)).accessibilityLabel("Add a minute to \(timer.title)")
          Button { timer.isPaused ? store.resume(timer.id) : store.pause(timer.id) } label: {
            Image(systemName: timer.isPaused ? "play.fill" : "pause.fill").contentTransition(.symbolEffect(.replace))
          }
          .buttonStyle(RoundButton(color: .ember, size: 58)).accessibilityLabel(timer.isPaused ? "Resume \(timer.title)" : "Pause \(timer.title)")
          .sensoryFeedback(.impact(weight: .medium), trigger: timer.isPaused)
        }
      }
    }
    .confirmCancel(timer, isPresented: $cancelling)
  }
}
