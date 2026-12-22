import Foundation

struct ServerState: Decodable {
  struct Device: Decodable, Identifiable {
    var id, person, name: String
    var canPush: Bool
  }
  struct Timer: Decodable, Identifiable {
    var id, label, state: String
    var endsAt: Double
    var targets: [String]
    var ends: Date { Date(timeIntervalSince1970: endsAt / 1000) }
  }
  struct Event: Decodable, Identifiable {
    var n: Int
    var at: Double
    var kind: String
    var detail, label, device: String?
    var late: Double?
    var id: Int { n }
  }
  var pushReady: Bool
  var devices: [Device]
  var timers: [Timer]
  var events: [Event]
}

enum API {
  /// Set by the app. The extension gets its device id in the push instead.
  static var deviceID: String {
    if let id = UserDefaults.standard.string(forKey: "deviceID") { return id }
    let id = UUID().uuidString
    UserDefaults.standard.set(id, forKey: "deviceID")
    return id
  }

  @discardableResult
  static func call(_ path: String, _ body: [String: Any]? = nil) async throws -> ServerState {
    let info = Bundle.main.infoDictionary ?? [:]
    guard let host = info["TimersHost"] as? String, let key = info["TimersKey"] as? String,
      let url = URL(string: "https://\(host)/\(path)")
    else { throw URLError(.badURL) }
    var request = URLRequest(url: url, timeoutInterval: 10)
    request.setValue("Bearer \(key)", forHTTPHeaderField: "authorization")
    if let body {
      request.httpMethod = "POST"
      request.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let (data, response) = try await URLSession.shared.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
      throw TimerAlarm.Failure(errorDescription: String(decoding: data.prefix(200), as: UTF8.self))
    }
    return try JSONDecoder().decode(ServerState.self, from: data)
  }

  static func ms(_ date: Date) -> Double { (date.timeIntervalSince1970 * 1000).rounded() }

  /// Reports are the test results, so a brief loss of signal must not drop one.
  private static func report(_ path: String, _ body: [String: Any]) async {
    for wait in [0, 2, 6] {
      try? await Task.sleep(for: .seconds(wait))
      if (try? await call(path, body)) != nil { return }
    }
  }

  static func event(_ kind: String, timerID: String, detail: String, deviceID: String = API.deviceID) async {
    await report(
      "events",
      ["kind": kind, "timerId": timerID, "detail": detail, "deviceId": deviceID, "at": ms(Date())])
  }

  static func dismiss(id: String, at: Date) async {
    await report("dismiss", ["id": id, "deviceId": deviceID, "at": ms(at)])
  }
}

/// The `timer` part of a push, acted on by whichever of the app or the extension wakes first.
enum PushedTimer {
  static func handle(_ userInfo: [AnyHashable: Any], by source: String) async -> String? {
    guard let t = userInfo["timer"] as? [String: Any], let action = t["action"] as? String,
      let raw = t["id"] as? String, let id = UUID(uuidString: raw),
      let device = t["deviceId"] as? String
    else { return nil }
    guard action != "ring" else {
      await API.event("received-ring", timerID: raw, detail: source, deviceID: device)
      return nil
    }
    do {
      let result: String
      if action == "set", let label = t["label"] as? String, let ends = t["endsAt"] as? Double {
        result = try await TimerAlarm.set(id: id, label: label, endsAt: Date(timeIntervalSince1970: ends / 1000))
      } else {
        result = try TimerAlarm.stop(id: id)
      }
      await API.event("remote-\(action)", timerID: raw, detail: "\(source): \(result)", deviceID: device)
      return action == "set" ? "Alarm set on this phone" : "Alarm stopped on this phone"
    } catch {
      await API.event("remote-\(action)-FAILED", timerID: raw, detail: "\(source): \(error)", deviceID: device)
      return "Could not \(action) the alarm: \(error.localizedDescription)"
    }
  }
}
