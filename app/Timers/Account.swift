import SwiftUI
import UIKit

/// Who is signed in, their household, and this phone's place in it.
@MainActor @Observable
final class Account {
  static let shared = Account()

  private(set) var me: Me?
  private(set) var token: String?
  /// An invite that was opened, waiting for sign-in or for a yes.
  var invite: String?

  private let defaults = UserDefaults.standard
  private(set) var pushToken: String?

  private init() {
    // The keychain outlives the app: after a reinstall, start signed out.
    if defaults.bool(forKey: "installed") { token = Keychain.token } else { Keychain.token = nil }
    defaults.set(true, forKey: "installed")
    if token != nil, let saved = defaults.data(forKey: "me") { me = try? JSONDecoder().decode(Me.self, from: saved) }
  }

  var deviceID: String {
    if let id = defaults.string(forKey: "deviceID") { return id }
    let id = UUID().uuidString
    defaults.set(id, forKey: "deviceID")
    return id
  }

  func signIn(with token: String) async throws {
    let me: Me = try await Server.call("GET", "me", token: token)
    Keychain.token = token
    self.token = token
    keep(me)
    TimerStore.shared.signedIn()
    await saveDevice()
  }

  func signOut() async {
    guard let token else { return }
    let _: Me? = try? await Server.call("DELETE", "devices/\(deviceID)", token: token)
    await Server.signOut(token: token)
    forget()
  }

  /// Deletes the Baderech account and what the timer server keeps. What rings here keeps ringing, as after signing out.
  func delete() async throws {
    struct Answer: Decodable, Sendable {}
    let _: Answer = try await call("DELETE", "me")
    forget()
  }

  func refresh() async throws { keep(try await call("GET", "me")) }

  func leaveHousehold() async throws { keep(try await call("POST", "household/leave")) }

  func newInvite() async throws -> Invite { try await call("POST", "invites") }

  func preview(_ code: String) async throws -> InvitePreview { try await call("GET", "invites/\(code)") }

  func accept(_ code: String) async throws { keep(try await call("POST", "invites/\(code)/accept")) }

  func gotPushToken(_ data: Data) async {
    pushToken = data.map { String(format: "%02x", $0) }.joined()
    await TimerStore.shared.rejoin()
    await saveDevice()
  }

  /// Tells the server this phone exists. Runs at every launch, so a missed one fixes itself.
  func saveDevice() async {
    guard token != nil else { return }
    struct Body: Encodable { var name: String; var platform = "ios"; var pushToken: String? }
    let body = Body(name: UIDevice.current.model, pushToken: pushToken)
    if let me: Me = try? await call("PUT", "devices/\(deviceID)", body: body) { keep(me) }
  }

  /// `baderechtimers://join/CODE` or `https://timers.baderech.app/join/CODE`.
  func open(_ url: URL) {
    let parts = (url.scheme == Server.scheme ? [url.host() ?? ""] : []) + url.pathComponents.filter { $0 != "/" }
    if parts.count == 2, parts[0] == "join" { invite = Self.clean(parts[1]) }
  }

  /// A code as typed or pasted, without dashes and spaces. Nil unless it could be one.
  static func clean(_ code: String) -> String? {
    let letters = code.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
    return letters.count == 12 ? letters : nil
  }

  private func call<T: Decodable & Sendable>(
    _ method: String, _ path: String, body: (any Encodable & Sendable)? = nil
  ) async throws -> T {
    guard let token else { throw Problem(message: "Please sign in.", status: 401) }
    do { return try await Server.call(method, path, token: token, body: body) } catch let problem as Problem {
      // Only if it is still the same sign-in: an old request must not sign out a new one.
      if problem.signedOut, token == self.token { forget() }
      throw problem
    }
  }

  private func keep(_ me: Me) {
    self.me = me
    // The push extension checks this, so a push for someone who signed out here does nothing.
    UserDefaults(suiteName: AlarmBook.group)?.set(me.user.id, forKey: "user")
    defaults.set(try? JSONEncoder().encode(me), forKey: "me")
  }

  private func forget() {
    Keychain.token = nil
    token = nil
    me = nil
    defaults.removeObject(forKey: "me")
    UserDefaults(suiteName: AlarmBook.group)?.removeObject(forKey: "user")
    TimerStore.shared.signedOut()
  }

  #if DEBUG
    func loadDemo() {
      if ProcessInfo.processInfo.arguments.contains("-signedout") { return me = nil }
      me = Me(
        user: .init(id: "me", name: "Ari"),
        household: .init(id: "h", members: [.init(id: "me", name: "Ari"), .init(id: "dina", name: "Dina"), .init(id: "noa", name: "Noa")]),
        devices: [.init(id: deviceID, name: "iPhone", platform: "ios", canPush: true), .init(id: "x", name: "iPad", platform: "ios", canPush: true)])
    }
  #endif
}
