#if os(watchOS)
import Foundation

/// What the watch and its complication say to the server themselves. Everything else goes through the phone.
enum WatchServer {
  /// Stops the ring on all of this person's devices.
  static func dismiss(_ item: WatchBoard.Item) async -> Bool {
    struct Op: Encodable { var op = "dismiss"; var id: String; var endsAt: Double }
    guard let end = item.end else { return false }
    // It doesn't say which device it is, so the server tells them all, the paired phone too.
    return await send("POST", "timers", Op(id: item.id, endsAt: (end.timeIntervalSince1970 * 1000).rounded())) != nil
  }

  /// The timers that ring for me. Nil if there is no answer.
  static func items() async -> [WatchBoard.Item]? {
    struct Answer: Decodable {
      struct Timer: Decodable { var id, label: String; var total: Double; var endsAt, left: Double?; var rings: Bool }
      var timers: [Timer]
    }
    guard let data = await send("GET", "timers"), let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
    return answer.timers.filter(\.rings).map { t in
      .init(
        id: t.id, title: t.label.isEmpty ? WatchTime.short(t.total / 1000) : t.label, total: t.total / 1000,
        end: t.endsAt.map { Date(timeIntervalSince1970: $0 / 1000) }, left: (t.left ?? 0) / 1000, others: [])
    }
  }

  /// Where to push when the complication should fetch the timers again.
  static func register(_ token: Data) async {
    struct Device: Encodable { var name = "Apple Watch"; var platform = "watchos"; var pushToken: String }
    _ = await send("PUT", "devices/\(device)", Device(pushToken: token.map { String(format: "%02x", $0) }.joined()))
  }

  private static var device: String {
    let defaults = UserDefaults(suiteName: WatchBoard.group)
    if let id = defaults?.string(forKey: "deviceID") { return id }
    let id = UUID().uuidString
    defaults?.set(id, forKey: "deviceID")
    return id
  }

  private static func send(_ method: String, _ path: String, _ body: (any Encodable)? = nil) async -> Data? {
    guard let token = Keychain.token else { return nil }
    var request = URLRequest(url: URL(string: "https://timers.baderech.app/v1/\(path)")!, timeoutInterval: 15)
    request.httpMethod = method
    request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
    if let body {
      request.setValue("application/json", forHTTPHeaderField: "content-type")
      request.httpBody = try? JSONEncoder().encode(body)
    }
    guard let (data, response) = try? await URLSession.shared.data(for: request) else { return nil }
    return (response as? HTTPURLResponse)?.statusCode == 200 ? data : nil
  }
}
#endif
