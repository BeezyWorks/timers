import Foundation

/// Rounds of focus with a break after each, the last one long. A Pomodoro is one timer that goes from round to round.
/// Lengths are milliseconds, as sent. The server has the same in `pomodoro.ts`.
struct Pomodoro: Codable, Equatable, Hashable, Sendable {
  var focus = 25 * 60_000.0
  var short = 5 * 60_000.0
  var long = 15 * 60_000.0
  var rounds = 4
  /// Even while focusing, odd on a break: 0 is the first focus, `rounds * 2 - 1` the long break.
  var step = 0

  var isFocus: Bool { step % 2 == 0 }
  var isLast: Bool { step == rounds * 2 - 1 }
  var length: Double { isFocus ? focus : isLast ? long : short }
  /// After the long break it starts over.
  var next: Pomodoro {
    var p = self
    p.step = isLast ? 0 : step + 1
    return p
  }
  /// The timer's name, so whatever shows a timer shows the round.
  var label: String {
    if isLast { return "Long break" }
    let name = isFocus ? "Focus" : "Break"
    return rounds == 1 ? name : "\(name), \(step / 2 + 1) of \(rounds)"
  }
  /// The button that goes on to the next round.
  var startNext: String { next.isFocus ? "Start focus" : "Start break" }
}
