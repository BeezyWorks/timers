import SwiftUI
import UIKit

/// The main screen: what's ringing, what's running, and one-tap starts. A list on iPhone, big rings on iPad.
struct TimersView: View {
  enum Sheet: Identifiable, Hashable {
    case new, household, presets, manage(String), link(String), share(String)
    var id: Self { self }
  }

  @Environment(TimerStore.self) private var store
  @Environment(Account.self) private var account
  @Environment(\.horizontalSizeClass) private var width
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.accessibilityReduceMotion) private var still
  @State private var sheet: Sheet?
  /// The timer that is open: a sheet on iPhone, a column on iPad.
  @State private var selected: String?
  /// Goes up when a timer ends, to move it to the ringing ones.
  @State private var ends = 0

  /// The biggest text needs the plain list even on an iPad.
  private var roomy: Bool { width == .regular && !type.isAccessibilitySize }
  private var ringing: [HouseTimer] { store.mine.filter { $0.isOver() } }
  private var running: [HouseTimer] { store.mine.filter { !$0.isOver() } }

  var body: some View {
    let _ = ends
    main
    .animation(still ? nil : .snappy, value: store.timers.map { "\($0.id)\($0.rings)" } + ["\(ends)"])
    .sheet(item: shown) { screen($0).tint(.ember) }
    .showsProblems(store, when: sheet == nil && (roomy || selected == nil))
    .tint(.ember)
    .sensoryFeedback(.warning, trigger: ringing.count) { $1 > $0 }
    .onChange(of: store.timers) { if let id = selected, store.timer(id) == nil { selected = nil } }
    // An invite link opens the household screen, which asks about joining.
    .onChange(of: account.invite, initial: true) { if account.invite != nil { sheet = .household } }
    .onChange(of: store.openedLink, initial: true) {
      guard let code = store.openedLink else { return }
      store.openedLink = nil
      sheet = .link(code)
    }
    .task(id: store.timers) {
      ends += 1
      while let next = store.timers.compactMap(\.endDate).filter({ $0 > .now }).min() {
        guard (try? await Task.sleep(for: .seconds(next.timeIntervalSinceNow + 0.02))) != nil else { return }
        ends += 1
      }
    }
    #if DEBUG
      .onAppear(perform: openForScreenshot)
    #endif
  }

  private var shown: Binding<Sheet?> {
    Binding { sheet ?? (roomy ? nil : selected.map(Sheet.manage)) } set: {
      guard $0 == nil else { return }
      sheet = nil
      if !roomy { selected = nil }
    }
  }

  private var main: some View {
    GeometryReader { space in
      NavigationStack {
        Group {
          if roomy {
            BoardView(ringing: ringing, running: running, hasRail: space.size.width >= 900, selected: $selected) { sheet = $0 }
          } else { list }
        }
        .navigationTitle("Timers").toolbarTitleDisplayMode(roomy ? .inline : .large)
        .toolbar {
          ToolbarItem(placement: .topBarLeading) {
            Button(account.me == nil ? "Settings and sign-in" : "Household and settings", systemImage: "person.2.fill") { sheet = .household }.tint(.primary)
          }
          ToolbarItem(placement: .topBarTrailing) {
            Button { sheet = .new } label: {
              Image(systemName: "plus").font(.system(size: 21, weight: .semibold)).foregroundStyle(.black)
                .frame(width: 44, height: 44).background(Color.alarm, in: .circle).contentShape(.circle)
            }
            .buttonStyle(.plain).accessibilityLabel("New timer")
          }
          .sharedBackgroundVisibility(.hidden)
        }
      }
      .inspector(isPresented: Binding { roomy && selected != nil } set: { if !$0, roomy { selected = nil } }) {
        if let selected, roomy { ManageView(id: selected, showsRing: false) { self.selected = nil }.id(selected).inspectorColumnWidth(340) }
      }
    }
  }

  @ViewBuilder private func screen(_ which: Sheet) -> some View {
    switch which {
    case .new: NewTimerView()
    case .household: HouseholdView()
    case .presets: Closable { PresetsView() }
    case .link(let code): OpenedLinkView(code: code)
    case .share(let id): ShareTimerView(id: id)
    case .manage(let id): ManageView(id: id) { selected = nil }.showsProblems(store)
    }
  }

  private var list: some View {
    // The strip needs the room more than the biggest text does, so there it scrolls with the rest.
    let strip = !store.timers.isEmpty && !type.isAccessibilitySize
    return List {
      ForEach(ringing) { t in RingingCard(timer: t) { selected = t.id } }
        .listRowSeparator(.hidden).listRowInsets(.init(top: 6, leading: 16, bottom: 6, trailing: 16))
      ForEach(store.offers) { t in OfferCard(timer: t) }
        .listRowSeparator(.hidden).listRowInsets(.init(top: 6, leading: 16, bottom: 6, trailing: 16))
      Notices().listRowSeparator(.hidden).listRowInsets(.init(top: 5, leading: 16, bottom: 5, trailing: 16))
      Group {
        ForEach(running) { t in TimerRow(timer: t) { selected = t.id } }
        ForEach(store.household) { t in HouseholdRow(timer: t) { selected = t.id } }
      }
      .listRowSeparator(.hidden, edges: .top).listRowSeparator(.visible, edges: .bottom)
      .listRowInsets(.init(top: 3, leading: 16, bottom: 7, trailing: 16))
      .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
      if !strip {
        StartPad(shape: .pad) { sheet = .presets }.frame(maxWidth: .infinity).padding(.vertical, 16).listRowSeparator(.hidden)
      }
    }
    .listStyle(.plain)
    .refreshable { await store.refresh() }
    .safeAreaInset(edge: .bottom, spacing: 0) { if strip { StartStrip { sheet = .presets } } }
  }

  #if DEBUG
    /// `-show new`, `household`, `presets`, `manage` or `share` opens that screen at launch, and `link` with `-code` a link.
    /// `-crowd 1` adds many timers with long names, some of them ringing.
    private func openForScreenshot() {
      if UserDefaults.standard.bool(forKey: "crowd") {
        store.start(label: "Soup", seconds: 1)
        store.start(label: "Chicken with roasted potatoes, onions and carrots", seconds: 1.2, people: store.others.map(\.id))
        for i in 1...6 { store.start(label: i % 2 == 0 ? "Overnight potato kugel in the bottom oven" : "Eggs", seconds: Double(i) * 1700, people: store.others.map(\.id)) }
      }
      switch UserDefaults.standard.string(forKey: "show") {
      case "new": sheet = .new
      case "household": sheet = .household
      case "presets": sheet = .presets
      case "link": sheet = UserDefaults.standard.string(forKey: "code").map(Sheet.link)
      case "share": sheet = store.mine.first { store.isMine($0) }.map { .share($0.id) }
      case "manage": selected = (store.mine.first { !store.company($0).isEmpty } ?? store.mine.first)?.id
      default: break
      }
    }
  #endif
}

/// Things a person should know about, each on one line.
struct Notices: View {
  @Environment(TimerStore.self) private var store

  var body: some View {
    if !store.alarmsAllowed || Self.pretend("alarms") {
      Notice(symbol: "bell.slash.fill", text: "Timers can’t ring on this \(UIDevice.current.model).", action: "Open Settings") {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
      }
    }
    if !store.pushesAllowed || Self.pretend("pushes") {
      Notice(
        symbol: "bell.badge.slash.fill",
        text: "Notifications are off, so timers started or stopped elsewhere may not start or stop on this \(UIDevice.current.model).",
        action: "Open Settings"
      ) {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
      }
    }
    if store.isOffline || Self.pretend("offline") {
      Notice(symbol: "wifi.slash", text: "No signal. Timers still ring here. Others will get your changes once you’re back.")
    }
  }

  /// For screenshots: `-notice offline`, `alarms`, `pushes` or `all`.
  private static func pretend(_ notice: String) -> Bool {
    #if DEBUG
      [notice, "all"].contains(UserDefaults.standard.string(forKey: "notice"))
    #else
      false
    #endif
  }
}

/// The starts, on solid ground under the list.
struct StartStrip: View {
  var edit: () -> Void
  var body: some View {
    StartPad(shape: .strip, edit: edit)
      .background { Rectangle().fill(.background).ignoresSafeArea() }
      .overlay(alignment: .top) {
        LinearGradient(colors: [.clear, Color(.systemBackground)], startPoint: .top, endPoint: .bottom).frame(height: 20).offset(y: -20).allowsHitTesting(false)
      }
  }
}

private struct Notice: View {
  var symbol: String
  var text: String
  var action: String?
  var act: () -> Void = {}

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: symbol).foregroundStyle(Color.flame).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 0) {
        Text(text).fixedSize(horizontal: false, vertical: true)
        if let action {
          Button(action, action: act).fontWeight(.semibold).foregroundStyle(Color.ember).frame(minHeight: 44).buttonStyle(.borderless)
        }
      }
      Spacer(minLength: 0)
    }
    .font(.subheadline)
    .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, action == nil ? 14 : 2)
    .background(.primary.opacity(0.08), in: .rect(cornerRadius: 22, style: .continuous))
  }
}

/// A page that is usually pushed, shown as a sheet.
private struct Closable<Content: View>: View {
  @Environment(\.dismiss) private var dismiss
  @ViewBuilder var content: Content
  var body: some View { NavigationStack { content.toolbar { CloseButton { dismiss() } } } }
}
