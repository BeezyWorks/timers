import Foundation

/// A timer from outside the household, as its link shows it. Times are milliseconds.
struct SharedTimer: Codable, Equatable, Sendable {
  struct Details: Codable, Equatable, Sendable {
    var id, label: String
    var total: Double
    /// Nil while paused.
    var endsAt: Double?
    var left: Double?
  }
  var seq: Int
  /// Who sent the link.
  var from: String
  var timer: Details
}

/// Timer links, `https://timers.baderech.app/t/CODE`. They need no account: a phone joins with a random id of its own.
/// The app and its App Clip both use this. iOS hands the App Clip's shared folder to the app when it is installed.
enum GuestLink {
  enum Failure: LocalizedError {
    /// Cancelled, or long over.
    case over
    /// Its owner stopped their own ring. It may go on ringing here.
    case rang
    case full, unreachable

    var errorDescription: String? {
      switch self {
      case .over, .rang: "This timer is over."
      case .full: "Too many people already have this timer."
      case .unreachable: "The timer server isn’t answering. Check your signal and try again."
      }
    }
  }

  private static var group: UserDefaults? { UserDefaults(suiteName: "group.com.beezyworks.timers") }

  /// This phone, to the server. The same in the App Clip and the app, so installing the app doesn't make a second guest.
  private static var id: String {
    if let id = group?.string(forKey: "guest") { return id }
    let id = UUID().uuidString
    group?.set(id, forKey: "guest")
    return id
  }

  /// Links opened in the App Clip, which the app picks up the first time it runs.
  static var fromClip: [String] {
    get { group?.stringArray(forKey: "clipLinks") ?? [] }
    set { group?.set(newValue, forKey: "clipLinks") }
  }

  /// The code in a link, or nil if it is some other link.
  static func code(in url: URL) -> String? {
    let parts = (url.scheme == "baderechtimers" ? [url.host() ?? ""] : []) + url.pathComponents.filter { $0 != "/" }
    guard parts.count == 2, parts[0] == "t" else { return nil }
    let code = parts[1].uppercased()
    return code.count == 12 && code.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } ? code : nil
  }

  static func look(_ code: String) async throws -> SharedTimer { try await call("GET", code) }
  /// The same, for a phone that has joined.
  static func refresh(_ code: String) async throws -> SharedTimer { try await call("GET", "\(code)/guests/\(id)") }

  /// Safe to repeat, as when the push token arrives later.
  static func join(_ code: String, pushToken: String?, clip: Bool) async throws -> SharedTimer {
    struct Body: Encodable { var pushToken: String?; var clip: Bool }
    return try await call("PUT", "\(code)/guests/\(id)", body: JSONEncoder().encode(Body(pushToken: pushToken, clip: clip)))
  }

  static func leave(_ code: String) async {
    struct Answer: Decodable {}
    let _: Answer? = try? await call("DELETE", "\(code)/guests/\(id)")
  }

  private static func call<T: Decodable>(_ method: String, _ path: String, body: Data? = nil) async throws -> T {
    var request = URLRequest(url: URL(string: "https://timers.baderech.app/v1/shared/\(path)")!, timeoutInterval: 15)
    #if DEBUG
      // For trying it against a server on this Mac: `-server http://localhost:8787`.
      if let local = UserDefaults.standard.string(forKey: "server"), let url = URL(string: "\(local)/v1/shared/\(path)") { request.url = url }
    #endif
    request.httpMethod = method
    request.httpBody = body
    request.cachePolicy = .reloadIgnoringLocalCacheData
    if body != nil { request.setValue("application/json", forHTTPHeaderField: "content-type") }
    guard let (data, response) = try? await URLSession.shared.data(for: request) else { throw Failure.unreachable }
    switch (response as? HTTPURLResponse)?.statusCode {
    case 200: return try JSONDecoder().decode(T.self, from: data)
    case 404: throw Failure.over
    case 410: throw Failure.rang
    case 409: throw Failure.full
    default: throw Failure.unreachable
    }
  }
}
