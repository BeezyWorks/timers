import Foundation

/// What the phone tells the watch: the timers that ring for me, and the presets.
struct WatchBoard: Codable, Equatable, Sendable {
  struct Item: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var total: TimeInterval
    /// Nil while paused.
    var end: Date?
    var left: TimeInterval
    /// Who else it still rings for.
    var others: [String]

    func remaining(at now: Date) -> TimeInterval { max(0, end?.timeIntervalSince(now) ?? left) }
    func fraction(at now: Date) -> Double { total > 0 ? min(1, remaining(at: now) / total) : 0 }
    func isOver(at now: Date) -> Bool { end.map { $0 <= now } ?? false }
  }
  struct Preset: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var seconds: TimeInterval
  }
  var items: [Item] = []
  var presets: [Preset] = []

  static let group = "group.com.beezyworks.timers"
  /// The watch's copy, which the complication reads.
  static var saved: WatchBoard {
    get {
      let data = UserDefaults(suiteName: group)?.data(forKey: "board")
      return data.flatMap { try? JSONDecoder().decode(WatchBoard.self, from: $0) } ?? WatchBoard()
    }
    set { UserDefaults(suiteName: group)?.set(try? JSONEncoder().encode(newValue), forKey: "board") }
  }
}

/// What the watch asks the phone to do.
enum WatchAsk: Codable, Sendable {
  case look
  case start(title: String, seconds: TimeInterval)
  case pause(String), resume(String), add(String, TimeInterval), dismiss(String), cancel(String)
}

/// An ask and when it was made. A slow connection can deliver one after the watch has said it failed, so an old one must
/// not be carried out.
struct WatchNote: Codable, Sendable {
  static let patience: TimeInterval = 10
  var ask: WatchAsk
  var at = Date.now
  var isStale: Bool { abs(at.timeIntervalSinceNow) > Self.patience }
}

struct WatchAnswer: Codable, Sendable {
  var board: WatchBoard
  /// Why it couldn't be done.
  var problem: String?
}

enum WatchTime {
  static func clock(_ seconds: TimeInterval) -> String {
    let s = Int((max(0, seconds) - 0.05).rounded(.up))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
  }
  static func short(_ seconds: TimeInterval) -> String {
    Duration.seconds(seconds.rounded()).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
  }
}
