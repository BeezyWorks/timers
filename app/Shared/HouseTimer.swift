import Foundation

/// A timer as the server describes it. Times are milliseconds, as sent.
struct HouseTimer: Codable, Identifiable, Equatable, Sendable {
  struct Phone: Codable, Equatable, Sendable { var name: String; var isSet: Bool }
  struct Person: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var dismissed: Bool
    /// Phones it was pushed to, and whether each has set its alarm.
    var phones: [Phone]
  }

  var id: String
  var label: String
  var owner: String
  /// Everyone in the household can see it.
  var shared: Bool
  var total: Double
  /// When it rings. Nil while paused.
  var endsAt: Double?
  /// What was left when it was paused.
  var left: Double?
  /// The app that made it, like "Tavshil".
  var source: String?
  /// It rings for me.
  var rings: Bool
  /// Everyone it rings for.
  var people: [Person]
  /// Who wants to share it with me, until I answer. It doesn't ring here before that.
  var offeredBy: String?
  /// Everyone who hasn't answered yet.
  var asked: [String]?
  /// How many phones outside the household have it, by its link.
  var guests: Int?
  /// Who sent me its link, if it came by one. Then it isn't mine to change, only to stop here.
  var linkFrom: String?
  /// Its rounds, if it is a Pomodoro. Then `label` and `total` are the round's.
  var pomodoro: Pomodoro?

  var isPaused: Bool { endsAt == nil }
  /// A Pomodoro between rounds: the next one is ready to start.
  var isReady: Bool { pomodoro != nil && isPaused && left == total }
  var endDate: Date? { endsAt.map { Date(timeIntervalSince1970: $0 / 1000) } }
  func remaining(at now: Date = .now) -> TimeInterval { max(0, endDate?.timeIntervalSince(now) ?? (left ?? 0) / 1000) }
  func isOver(at now: Date = .now) -> Bool { endDate.map { $0 <= now } ?? false }
  /// 1 when full, 0 when over.
  func fraction(at now: Date = .now) -> Double { total > 0 ? min(1, remaining(at: now) * 1000 / total) : 0 }

  /// Puts a Pomodoro at a round, running until `endsAt` or, with nil, ready to start.
  mutating func go(to round: Pomodoro, endsAt: Double?) {
    (pomodoro, label, total) = (round, round.label, round.length)
    (self.endsAt, left) = (endsAt, endsAt == nil ? round.length : nil)
    for i in people.indices { people[i].dismissed = false }
  }

  /// Its ring is over. False if there is no round after it, so the timer is over too.
  mutating func waitForNext() -> Bool {
    guard let pomodoro, !pomodoro.isLast else { return false }
    go(to: pomodoro.next, endsAt: nil)
    return true
  }
}

extension Date {
  var ms: Double { (timeIntervalSince1970 * 1000).rounded() }
}
