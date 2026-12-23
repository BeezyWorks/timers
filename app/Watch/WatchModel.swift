import Foundation
@preconcurrency import WatchConnectivity
import WatchKit
import WidgetKit

/// The timers as the phone last described them. Every change is made by the phone, since the phone sets the alarm.
@MainActor @Observable
final class WatchModel: NSObject {
  static let shared = WatchModel()

  private(set) var board = WatchBoard.saved
  /// The phone is being asked for something.
  private(set) var busy = false
  var problem: String?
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

  /// `done` runs once the phone has done it.
  func ask(_ ask: WatchAsk, done: @escaping @MainActor () -> Void = {}) {
    if demo { return done() }
    let looking = if case .look = ask { true } else { false }
    let session = WCSession.default
    guard session.activationState == .activated, let data = try? JSONEncoder().encode(WatchNote(ask: ask)) else {
      return looking ? () : fail()
    }
    if looking {
      session.sendMessageData(data) { @Sendable data in
        guard let answer = try? JSONDecoder().decode(WatchAnswer.self, from: data) else { return }
        Task { @MainActor in self.take(answer.board) }
      }
      return
    }
    let number = asked + 1
    (asked, busy) = (number, true)
    // Both of these run on another thread. Only the first news about an ask counts.
    session.sendMessageData(data) { @Sendable data in
      let answer = try? JSONDecoder().decode(WatchAnswer.self, from: data)
      Task { @MainActor in
        if let answer { self.take(answer.board) }
        guard self.finish(number) else { return }
        guard let answer else { return self.fail() }
        self.problem = answer.problem
        WKInterfaceDevice.current().play(answer.problem == nil ? .click : .failure)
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
    guard new != board else { return }
    board = new
    WatchBoard.saved = new
    WidgetCenter.shared.reloadAllTimelines()
  }

  nonisolated private func received(_ info: [String: Any]) {
    guard let data = info["board"] as? Data, let new = try? JSONDecoder().decode(WatchBoard.self, from: data) else { return }
    Task { @MainActor in take(new) }
  }

  #if DEBUG
    private func loadDemo() {
      demo = true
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
