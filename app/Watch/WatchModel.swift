import Foundation
@preconcurrency import WatchConnectivity
import WatchKit
import WidgetKit

/// The timers as the phone last described them. The phone makes every change; `WristAlarm` rings the timers
/// started here.
@MainActor @Observable
final class WatchModel: NSObject {
  static let shared = WatchModel()

  private(set) var board = WatchBoard.saved
  /// The phone is being asked for something.
  private(set) var busy = false
  var problem: String? { didSet { if problem != nil { starting = nil } } }

  struct Start { var title: String; var seconds: TimeInterval; var begun = false }
  /// The timer being started, until the person has seen that it was.
  private(set) var starting: Start?
  /// What was started on this watch lately, newest first.
  private(set) var recents: [WatchBoard.Preset] =
    UserDefaults.standard.data(forKey: "recents").flatMap { try? JSONDecoder().decode([WatchBoard.Preset].self, from: $0) } ?? []

  private var demo = false

  private override init() {
    super.init()
    #if DEBUG
      if ProcessInfo.processInfo.arguments.contains("-demo") {
        loadDemo()
        return
      }
    #endif
    WCSession.default.delegate = self
    WCSession.default.activate()
  }

  func start(_ title: String, _ seconds: TimeInterval) {
    guard starting == nil else { return }
    let id = UUID().uuidString
    WristAlarm.shared.own(id)
    starting = Start(title: title, seconds: seconds)
    ask(.start(title: title, seconds: seconds, id: id)) {
      self.starting?.begun = true
      self.remember(title, seconds)
      Task {
        try? await Task.sleep(for: .seconds(1.2))
        self.starting = nil
      }
    }
  }

  private func remember(_ title: String, _ seconds: TimeInterval) {
    let new = WatchBoard.Preset(id: "\(seconds) \(title)", title: title, seconds: seconds)
    recents = Array(([new] + recents.filter { $0.id != new.id }).prefix(3))
    if !demo { UserDefaults.standard.set(try? JSONEncoder().encode(recents), forKey: "recents") }
  }

  /// `done` runs once the phone has done it.
  func ask(_ ask: WatchAsk, done: @escaping @MainActor () -> Void = {}) {
    #if DEBUG
      if demo { return pretend(ask, done) }
    #endif
    WristAlarm.shared.hush(ask)
    let looking = if case .look = ask { true } else { false }
    let session = WCSession.default
    guard session.activationState == .activated, let data = try? JSONEncoder().encode(WatchNote(ask: ask)) else {
      return looking ? () : fail()
    }
    if looking {
      session.sendMessageData(data) { @Sendable data in
        guard let answer = try? JSONDecoder().decode(WatchAnswer.self, from: data) else { return }
        Task { @MainActor in self.hear(answer) }
      }
      return
    }
    let number = asked + 1
    (asked, busy) = (number, true)
    // Both of these run on another thread. Only the first news about an ask counts.
    session.sendMessageData(data) { @Sendable data in
      let answer = try? JSONDecoder().decode(WatchAnswer.self, from: data)
      Task { @MainActor in
        if let answer { self.hear(answer) }
        guard self.finish(number) else { return }
        guard let answer else { return self.fail() }
        self.problem = answer.problem
        WKInterfaceDevice.current().play(answer.problem != nil ? .failure : self.starting != nil ? .start : .click)
        if answer.problem == nil { done() }
      }
    } errorHandler: { @Sendable _ in
      Task { @MainActor in if self.finish(number) { self.fail() } }
    }
    Task {
      // A little longer than the phone's limit, so it can't act after this gives up.
      try? await Task.sleep(for: .seconds(WatchNote.patience + 2))
      if finish(number) { fail() }
    }
  }

  /// Asks without holding up the screen. Nil if the phone didn't answer.
  @discardableResult
  func tell(_ ask: WatchAsk) async -> WatchAnswer? {
    let session = WCSession.default
    // The app may have only just been started.
    for _ in 0..<30 where session.activationState != .activated { try? await Task.sleep(for: .milliseconds(100)) }
    guard session.activationState == .activated, let data = try? JSONEncoder().encode(WatchNote(ask: ask)) else { return nil }
    let answer: WatchAnswer? = await withCheckedContinuation { go in
      session.sendMessageData(data) { @Sendable data in
        go.resume(returning: try? JSONDecoder().decode(WatchAnswer.self, from: data))
      } errorHandler: { @Sendable _ in go.resume(returning: nil) }
    }
    if let answer { hear(answer) }
    return answer
  }

  /// Keeps the timers right while the app is open. The phone knows best, since it has changes the server hasn't heard yet;
  /// the server answers when the phone doesn't.
  func keepFresh() async {
    guard !demo else { return }
    while !Task.isCancelled {
      if !busy {
        let before = heard
        Task { await tell(.look) }
        // The phone takes up to three seconds to ask the server.
        for _ in 0..<50 where heard == before && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
        if heard == before, !Task.isCancelled, let fresh = await WatchServer.items(), heard == before, !busy {
          var new = board
          // One started here may not have reached the server, and its alarm must not be dropped for that.
          let own = board.items.filter { item in
            WristAlarm.shared.owns(item.id) && !item.isOver(at: .now) && !fresh.contains { $0.id == item.id }
          }
          new.items = (fresh.map { item in
            var item = item
            item.others = board.items.first { $0.id == item.id }?.others ?? []
            return item
          } + own).sorted { ($0.end ?? .distantFuture, $0.id) < ($1.end ?? .distantFuture, $1.id) }
          take(new)
        }
      }
      try? await Task.sleep(for: .seconds(10))
    }
  }
  /// How many times the phone has told us the timers.
  private var heard = 0

  /// Waits, a few seconds at most, for what the phone sent while the app was closed.
  func received() async {
    let session = WCSession.default
    for _ in 0..<50 where session.activationState != .activated || session.hasContentPending {
      try? await Task.sleep(for: .milliseconds(100))
    }
    // What came last is still on its way to `take`.
    try? await Task.sleep(for: .milliseconds(300))
  }

  /// Stops the ring everywhere this person has it. The phone and the server are both told, since either may be out of
  /// reach; the server then tells the phone.
  func stop(_ item: WatchBoard.Item) {
    WristAlarm.shared.hush(.dismiss(item.id))
    guard !demo else { return }
    busy = true
    // Keeps the app awake if it is in the background.
    let awake = DispatchSemaphore(value: 0)
    ProcessInfo.processInfo.performExpiringActivity(withReason: "Stopping a timer") { expired in
      if !expired { _ = awake.wait(timeout: .now() + 20) }
    }
    Task {
      async let phone = tell(.dismiss(item.id))
      async let server = WatchServer.dismiss(item)
      let (heard, sent) = await (phone != nil, server)
      awake.signal()
      busy = false
      if heard || sent {
        var new = board
        new.items.removeAll { $0.id == item.id && $0.isOver(at: .now) }
        take(new)
      } else {
        problem = "This watch couldn’t reach your iPhone or the internet, so your iPhone may still ring."
        WKInterfaceDevice.current().play(.failure)
      }
    }
  }

  private func hear(_ answer: WatchAnswer) {
    heard += 1
    if Keychain.token != answer.token {
      Keychain.token = answer.token
      Task.detached { if let info = await WidgetCenter.shared.currentPushInfo { await WatchServer.register(info.token) } }
    }
    take(answer.board)
  }

  private var asked = 0
  /// False if this ask was already over.
  private func finish(_ number: Int) -> Bool {
    guard busy, number == asked else { return false }
    busy = false
    return true
  }

  private func fail() {
    problem = "Your iPhone didn’t answer, so nothing changed. It sets the alarms, so it needs to be nearby."
    WKInterfaceDevice.current().play(.failure)
  }

  private func take(_ new: WatchBoard) {
    defer { WristAlarm.shared.arrange() }
    guard new != board else { return }
    board = new
    WatchBoard.saved = new
    WidgetCenter.shared.reloadAllTimelines()
  }

  nonisolated private func received(_ info: [String: Any]) {
    guard let data = info["board"] as? Data, let new = try? JSONDecoder().decode(WatchBoard.self, from: data) else { return }
    Task { @MainActor in
      heard += 1
      take(new)
    }
  }

  #if DEBUG
    /// Starts a timer after a moment, as a phone would. With `-fail` the phone doesn't answer.
    private func pretend(_ ask: WatchAsk, _ done: @escaping @MainActor () -> Void) {
      guard case .start(let title, let seconds, let id) = ask else { return done() }
      busy = true
      Task {
        try? await Task.sleep(for: .seconds(3))
        busy = false
        if ProcessInfo.processInfo.arguments.contains("-fail") { return fail() }
        board.items.append(.init(
          id: id ?? title, title: title.isEmpty ? WatchTime.short(seconds) : title, total: seconds, end: .now.addingTimeInterval(seconds), left: seconds, others: []))
        done()
      }
    }

    private func loadDemo() {
      demo = true
      if !ProcessInfo.processInfo.arguments.contains("-fresh") {
        recents = [("", 90), ("Rice", 1080), ("", 420)].map { .init(id: "\($0.1) \($0.0)", title: $0.0, seconds: $0.1) }
      }
      let ringing = ProcessInfo.processInfo.arguments.contains("-ringing")
      func item(_ title: String, _ total: Double, _ left: Double, paused: Bool = false, others: [String] = []) -> WatchBoard.Item {
        .init(id: title, title: title, total: total * 60, end: paused ? nil : .now.addingTimeInterval(left * 60), left: left * 60, others: others)
      }
      board = .init(
        items: [
          item("Veggies", 20, ringing ? -0.1 : 13.4, others: ["Dina"]), item("Rice", 18, 4.2), item("45 min", 45, 31.5),
          item("Dough", 90, 62, paused: true),
        ].sorted { ($0.end ?? .distantFuture) < ($1.end ?? .distantFuture) },
        presets: [("Rice", 18), ("Cookies", 12), ("Steak", 8)].map { .init(id: $0.0, title: $0.0, seconds: $0.1 * 60) })
      if ProcessInfo.processInfo.arguments.contains("-idle") { board.items = [] }
      WatchBoard.saved = board
      WidgetCenter.shared.reloadAllTimelines()
    }
  #endif
}

extension WatchModel: WCSessionDelegate {
  nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
    received(session.receivedApplicationContext)
    Task { @MainActor in ask(.look) }
  }
  nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) { received(context) }
  nonisolated func session(_ session: WCSession, didReceiveUserInfo info: [String: Any]) { received(info) }
}
