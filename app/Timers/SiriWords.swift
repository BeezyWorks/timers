import Foundation

/// Who a timer set by voice is for.
enum SiriWho: String {
  /// As the person's settings say.
  case usual
  /// Everyone at home sees it. It rings only for the person who asked.
  case household
  /// It rings for everyone at home.
  case everyone
}

/// Siri's own timer request has a length and a label and nothing else, so "a household timer for the chicken" can only
/// arrive as part of the label. This takes those words out again.
struct SiriWords: Equatable {
  var label: String
  var who: SiriWho

  init(_ said: String) {
    let everyone = #"(?:that |to |and |it |have it |make it |should |will |which )*(?:rings? |ringing |goes off |go off )?(?:for|on) (?:everyone|everybody|the whole (?:household|family|house))(?:'s phones?)?(?: (?:at home|in the (?:house|household|family)))?"#
    let household = #"(?:(?:for|with|to|in) )?(?:(?:the|our|my|a) )?(?:shared )?household(?:'s)?(?: timer)?"#
    var text = said.replacing("’", with: "'")
    func take(_ pattern: String) -> Bool {
      let found = text.replacingOccurrences(of: #"(?<![\w'])(?:"# + pattern + #")(?![\w'])"#, with: " ", options: [.regularExpression, .caseInsensitive])
      defer { text = found }
      return found != text
    }
    // Both may be said, and ringing for everyone includes everyone seeing it.
    let (rings, seen) = (take(everyone), take(household))
    who = rings ? .everyone : seen ? .household : .usual
    guard who != .usual else {
      label = said.trimmingCharacters(in: .whitespacesAndNewlines)
      return
    }
    var words = text.split { $0.isWhitespace || $0 == "," }.map(String.init)
    // What is left around the words that went: "timer for the chicken", "chicken and".
    let before: Set = ["timer", "for", "the", "a", "an", "and", "called", "named"], after: Set = ["timer", "for", "the", "a", "and", "that", "to"]
    while let first = words.first, before.contains(first.lowercased()) { words.removeFirst() }
    while let last = words.last, after.contains(last.lowercased()) { words.removeLast() }
    label = words.joined(separator: " ")
  }
}
