import Foundation
import LocalAuthentication
import OSLog
import WatchKit

/// Rings the timers started on this watch. The phone always has an alarm too: on time until this has set its own, and a
/// minute late after that. So whatever goes wrong here, the phone rings.
///
/// watchOS lets an app have one alarm at a time and set it only while open. This one is for the next timer to end; until
/// the app is opened again, the phone rings the others on time.
@MainActor
final class WristAlarm: NSObject {
  static let shared = WristAlarm()

  private struct Plan: Codable, Equatable { var id: String; var end: Date; var claimed = false }
  /// The session starts this long before the end, to check the watch is being worn.
  private static let early: TimeInterval = 10
  private let log = Logger(subsystem: "com.beezyworks.timers", category: "wrist")
  private let defaults = UserDefaults.standard

  private var session: WKExtendedRuntimeSession?
  private var running = false
  private var ringing = false
  /// Kept, since watchOS may close the app before the alarm.
  private var plan: Plan? {
    didSet { defaults.set(try? JSONEncoder().encode(plan), forKey: "plan") }
  }
  private var owned: [String] {
    didSet { defaults.set(owned, forKey: "owned") }
  }

  private override init() {
    owned = defaults.stringArray(forKey: "owned") ?? []
    plan = defaults.data(forKey: "plan").flatMap { try? JSONDecoder().decode(Plan.self, from: $0) }
    super.init()
  }

  /// This timer was started here.
  func owns(_ id: String) -> Bool { owned.contains(id) }
  func own(_ id: String) { owned = owned.suffix(30) + [id] }

  // MARK: Setting it

  /// Makes the alarm fit the timers. Does nothing unless the app is open, since watchOS wouldn't allow it.
  func arrange() {
    let state = WKApplication.shared().applicationState
    log.notice("arrange: state \(state.rawValue), \(self.owned.count) started here")
    guard state == .active, !running else { return }
    let next = WatchModel.shared.board.items
      .filter { owned.contains($0.id) && ($0.end ?? .distantPast) > .now.addingTimeInterval(2) }
      .min { $0.end! < $1.end! }
    if let plan, let next, plan.id == next.id, abs(plan.end.timeIntervalSince(next.end!)) < 1 {
      if !plan.claimed { claim() }
      return
    }
    let old = plan
    drop()
    if let old, old.end > .now, old.id != next?.id { Task { await WatchModel.shared.tell(.release(old.id)) } }
    guard let next, let end = next.end, end.timeIntervalSinceNow < 36 * 3600 else { return }
    let new = WKExtendedRuntimeSession()
    new.delegate = self
    new.start(at: max(.now.addingTimeInterval(1), end.addingTimeInterval(-Self.early)))
    session = new
    log.notice("set for \(end)")
    plan = Plan(id: next.id, end: end)
    claim()
  }

  /// Tells the phone to hold back, but only once watchOS has really taken the alarm.
  private func claim() {
    guard let asked = plan else { return }
    Task {
      try? await Task.sleep(for: .milliseconds(300))
      guard let plan, plan.id == asked.id, plan.end == asked.end, !plan.claimed else { return }
      guard let session, [.scheduled, .running].contains(session.state) else { return }
      if await WatchModel.shared.tell(.claim(plan.id, plan.end)) != nil, self.plan == plan { self.plan?.claimed = true }
    }
  }

  private func drop() {
    let old = session
    (session, plan, running, ringing) = (nil, nil, false, false)
    old?.invalidate()
  }

  /// A button in the app dealt with the ringing timer.
  func hush(_ ask: WatchAsk) {
    guard ringing, let plan else { return }
    switch ask {
    case .dismiss(let id), .cancel(let id), .add(let id, _): if id == plan.id { drop() }
    default: break
    }
  }

  // MARK: Ringing

  func resume(_ session: WKExtendedRuntimeSession) {
    session.delegate = self
    // The app may already have set another by the time watchOS hands this one back.
    if let mine = self.session, mine !== session { return session.invalidate() }
    self.session = session
    if session.state == .running { begin(session) }
  }

  private func begin(_ session: WKExtendedRuntimeSession) {
    guard session === self.session, !running else { return }
    running = true
    Task { await run(session) }
  }

  private func run(_ session: WKExtendedRuntimeSession) async {
    let model = WatchModel.shared
    let mine = { session === self.session && session.state == .running }
    // The timer may have changed while the app was closed. Don't let a silent phone hold up the ring.
    let news = Task { await model.tell(.look) }
    var gaveBack = false
    while mine(), let plan {
      guard let item = model.board.items.first(where: { $0.id == plan.id }), let end = item.end,
        end < (session.expirationDate ?? .distantFuture).addingTimeInterval(-60)
      else {
        // Paused, ended, or moved too far off. The phone rings at the new time by itself.
        log.notice("nothing to ring")
        news.cancel()
        drop()
        return arrange()
      }
      if abs(end.timeIntervalSince(plan.end)) >= 1 {
        self.plan = Plan(id: plan.id, end: end)
        gaveBack = false
        claim()
      }
      let wait = end.timeIntervalSinceNow
      if wait <= Self.early, !gaveBack, await isOffWrist() {
        gaveBack = true
        log.notice("off the wrist: the phone rings")
        Task { await model.tell(.release(plan.id)) }
      }
      if end.timeIntervalSinceNow <= 0 { break }
      try? await Task.sleep(for: .seconds(max(0.01, min(end.timeIntervalSinceNow, wait > 15 ? 5 : 1))))
    }
    guard mine() else { return }
    ringing = true
    log.notice("ringing")
    // Even off the wrist: watchOS complains to the person about an alarm that never rings.
    // Every second, to be hard to miss: Apple keeps the stronger buzz of its own alarms to itself.
    session.notifyUser(hapticType: .notification) { @Sendable _ in 1 }
    // Someone may stop it on the phone.
    while mine(), let plan {
      try? await Task.sleep(for: .seconds(1))
      if mine(), !model.board.items.contains(where: { $0.id == plan.id && $0.isOver(at: .now) }) {
        drop()
        return arrange()
      }
    }
  }

  /// A watch with a passcode locks when it comes off, and only this check tells an app so. Without a passcode there is no
  /// way to know, and the phone still rings a minute later.
  private func isOffWrist() async -> Bool {
    let context = LAContext()
    context.interactionNotAllowed = true
    guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithWristDetection, error: nil) else { return false }
    do {
      return try await !context.evaluatePolicy(.deviceOwnerAuthenticationWithWristDetection, localizedReason: "Check the watch is worn")
    } catch {
      log.notice("wrist check: \((error as NSError).code)")
      return (error as? LAError)?.code == .notInteractive
    }
  }

  private func ended(_ session: WKExtendedRuntimeSession, _ reason: WKExtendedRuntimeSessionInvalidationReason, _ error: String?) {
    // Otherwise it was this app that ended it.
    guard session === self.session, let plan else { return }
    log.notice("session over: \(reason.rawValue) \(error ?? "")")
    let rang = ringing
    let item = WatchModel.shared.board.items.first { $0.id == plan.id }
    (self.session, self.plan, running, ringing) = (nil, nil, false, false)
    if rang {
      // The Stop button on Apple's alarm.
      if reason == .none, let item { WatchModel.shared.stop(item) }
    } else {
      Task { await WatchModel.shared.tell(.release(plan.id)) }
    }
  }
}

extension WristAlarm: WKExtendedRuntimeSessionDelegate {
  nonisolated func extendedRuntimeSessionDidStart(_ session: WKExtendedRuntimeSession) {
    nonisolated(unsafe) let session = session
    Task { @MainActor in self.begin(session) }
  }
  nonisolated func extendedRuntimeSessionWillExpire(_ session: WKExtendedRuntimeSession) {}
  nonisolated func extendedRuntimeSession(
    _ session: WKExtendedRuntimeSession, didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason, error: (any Error)?
  ) {
    nonisolated(unsafe) let session = session
    let error = error.map { "\($0)" }
    Task { @MainActor in self.ended(session, reason, error) }
  }
}
