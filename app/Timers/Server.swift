import CryptoKit
import Foundation

struct Me: Codable, Equatable, Sendable {
  struct User: Codable, Equatable { var id, name: String }
  struct Member: Codable, Equatable, Identifiable { var id, name: String }
  struct Household: Codable, Equatable {
    var id: String
    var members: [Member]
  }
  struct Device: Codable, Equatable, Identifiable {
    var id, name, platform: String
    var canPush: Bool
  }
  var user: User
  var household: Household
  var devices: [Device]
}

struct Invite: Decodable, Sendable { var code: String; var url: URL; var expiresAt: Double }
struct InvitePreview: Decodable, Sendable { var invitedBy: String; var alreadyMember: Bool; var leaving: [String] }

/// Something to show the person, in plain words.
struct Problem: LocalizedError {
  var message: String
  /// The server's status, or 0 if this isn't an answer from it.
  var status = 0
  var signedOut: Bool { status == 401 }
  var errorDescription: String? { message }
}

/// The timer server and the Baderech accounts server.
enum Server {
  static let timers = URL(string: "https://timers.baderech.app")!
  static let accounts = URL(string: "https://auth.baderech.app")!
  static let scheme = "baderechtimers"

  /// No cookies: the token is the only sign-in, so a stale cookie can never act as someone else.
  private static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.httpCookieAcceptPolicy = .never
    config.timeoutIntervalForRequest = 15
    return URLSession(configuration: config)
  }()

  private static func send(
    _ method: String, _ url: URL, token: String? = nil, body: (any Encodable & Sendable)? = nil, device: String? = nil
  ) async throws -> (Data, HTTPURLResponse) {
    var request = URLRequest(url: url)
    request.httpMethod = method
    if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization") }
    if let device { request.setValue(device, forHTTPHeaderField: "x-device") }
    if let body {
      request.setValue("application/json", forHTTPHeaderField: "content-type")
      request.httpBody = try JSONEncoder().encode(body)
    }
    let (data, response) = try await session.data(for: request)
    return (data, response as! HTTPURLResponse)
  }

  // MARK: Timer server

  private struct Failure: Decodable { var message: String }

  static func call<T: Decodable & Sendable>(
    _ method: String, _ path: String, token: String?, body: (any Encodable & Sendable)? = nil, device: String? = nil
  ) async throws -> T {
    let (data, response) = try await send(method, timers.appending(path: "v1/\(path)"), token: token, body: body, device: device)
    guard response.statusCode == 200 else {
      let message = (try? JSONDecoder().decode(Failure.self, from: data))?.message
      throw Problem(message: message ?? "The timer server isn’t answering.", status: response.statusCode)
    }
    return try JSONDecoder().decode(T.self, from: data)
  }

  // MARK: Accounts. Each returns the token to keep.

  static func signIn(email: String, password: String) async throws -> String {
    try await accountToken("sign-in/email", ["email": email, "password": password], failure: "Wrong email or password.")
  }

  /// `nonce` is the raw one; Apple was given its hash.
  static func signIn(appleToken: String, nonce: String, first: String?, last: String?) async throws -> String {
    struct Body: Encodable {
      struct Name: Encodable { var firstName, lastName: String? }
      struct User: Encodable { var name: Name }
      struct IDToken: Encodable { var token, nonce: String; var user: User? }
      var provider = "apple"
      var idToken: IDToken
    }
    // Apple gives the name only the first time, so it has to go along now or it is lost.
    let user = first == nil && last == nil ? nil : Body.User(name: .init(firstName: first, lastName: last))
    return try await accountToken(
      "sign-in/social", Body(idToken: .init(token: appleToken, nonce: nonce, user: user)),
      failure: "Apple sign-in didn’t finish. Please try again.")
  }

  /// Google signs in through the browser, which comes back to the app with a one-time code.
  static var googleSignIn: URL {
    accounts.appending(path: "start/google").appending(queryItems: [
      .init(name: "return", value: "\(scheme)://account/callback")
    ])
  }

  static func finishGoogle(_ callback: URL) async throws -> String {
    let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems
    guard let code = items?.first(where: { $0.name == "ott" })?.value else {
      throw Problem(message: "Google sign-in didn’t finish. Please try again.")
    }
    return try await accountToken(
      "one-time-token/verify", ["token": code], failure: "That sign-in took too long. Please try again.")
  }

  static func signOut(token: String) async {
    _ = try? await send("POST", accounts.appending(path: "api/auth/sign-out"), token: token, body: [String: String]())
  }

  private static func accountToken(
    _ path: String, _ body: any Encodable & Sendable, failure: String
  ) async throws -> String {
    let (_, response) = try await send("POST", accounts.appending(path: "api/auth/\(path)"), body: body)
    if response.statusCode == 200, let token = response.value(forHTTPHeaderField: "set-auth-token") { return token }
    throw Problem(message: response.statusCode >= 500 ? "Sign-in isn’t answering. Try again in a minute." : failure)
  }

  static func sha256Hex(_ s: String) -> String {
    SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
  }
}
