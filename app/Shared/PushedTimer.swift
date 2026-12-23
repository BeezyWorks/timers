import Foundation

/// The `timer` part of a push. The app and the extension may both act on it; the second finds it done.
struct PushedTimer: Sendable {
  var wish: AlarmWish
  var kind: String
  var seq: Int
  var receipt: String?
  var user: String

  init?(_ userInfo: [AnyHashable: Any]) {
    guard let t = userInfo["timer"] as? [String: Any], let id = t["id"] as? String, let kind = t["kind"] as? String,
      let seq = t["seq"] as? Int, let user = t["user"] as? String
    else { return nil }
    self.kind = kind
    self.seq = seq
    self.user = user
    receipt = t["receipt"] as? String
    let rounds = (t["pomodoro"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
    wish = AlarmWish(
      id: id, label: t["label"] as? String ?? "", total: t["total"] as? Double ?? 0, endsAt: t["endsAt"] as? Double,
      on: kind != "off", others: t["others"] as? Bool ?? false,
      guest: user == Self.guest, pomodoro: rounds.flatMap { try? JSONDecoder().decode(Pomodoro.self, from: $0) })
  }

  /// The `user` of a push for a timer that came by a link.
  static let guest = "guest"
  /// The ids of those timers still wanted here. One that was removed may still get a push.
  static var guestTimers: [String] {
    get { UserDefaults(suiteName: AlarmBook.group)?.stringArray(forKey: "guestTimers") ?? [] }
    set { UserDefaults(suiteName: AlarmBook.group)?.set(newValue, forKey: "guestTimers") }
  }

  /// Whether the push is for whoever is signed in here. After a sign-out, one may still be on its way.
  var isForMe: Bool {
    if user == Self.guest { return Self.guestTimers.contains(wish.id) }
    return UserDefaults(suiteName: AlarmBook.group)?.string(forKey: "user") == user
  }

  /// Throws if this phone couldn't set the alarm.
  func act() async throws {
    // "Time's up" changes nothing. It is a second bell in case the alarm is late.
    guard isForMe, kind != "ring" else { return }
    let done = try await AlarmBook.apply(wish, seq: seq)
    guard done, let receipt, let url = URL(string: "https://timers.baderech.app/v1/receipts/\(receipt)") else { return }
    var request = URLRequest(url: url, timeoutInterval: 8)
    request.httpMethod = "POST"
    _ = try? await URLSession.shared.data(for: request)
  }
}

/// Someone wants to share a timer with a person who asked to be asked. It sets nothing until they say yes.
struct PushedOffer: Sendable {
  /// The notification's category, and its two buttons.
  static let category = "offer", accept = "accept", decline = "decline"
  var id: String
  var user: String

  init?(_ userInfo: [AnyHashable: Any]) {
    guard let o = userInfo["offer"] as? [String: Any], let id = o["id"] as? String, let user = o["user"] as? String else { return nil }
    (self.id, self.user) = (id, user)
  }

  var isForMe: Bool { UserDefaults(suiteName: AlarmBook.group)?.string(forKey: "user") == user }
}
