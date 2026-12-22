import Foundation

enum Timers {
  /// Sets this phone's alarm first, so it works with no signal, then tells the Worker.
  @discardableResult
  static func start(
    label: String, seconds: Double, from source: String, on targets: [String] = [API.deviceID], backup: Bool = false
  ) async throws -> String {
    let id = UUID()
    let ends = Date().addingTimeInterval(seconds)
    var how = "not on this phone"
    if targets.contains(API.deviceID) { how = try await TimerAlarm.set(id: id, label: label, endsAt: ends) }
    let raw = id.uuidString
    do {
      try await API.call(
        "timers",
        ["id": raw, "label": label, "endsAt": API.ms(ends), "deviceId": API.deviceID, "targets": targets,
          "backup": backup])
      await API.event("set-by-\(source)", timerID: raw, detail: how)
    } catch where targets == [API.deviceID] {
      // Offline: the alarm on this phone still rings.
    }
    return raw
  }

  /// 20 timers over 5½ hours. No backup push: it would wake the phone and hide a late alarm.
  static let reliabilityMinutes: [Double] = [
    2, 5, 9, 14, 20, 27, 35, 44, 54, 65, 77, 90, 105, 120, 140, 165, 195, 230, 270, 330,
  ]
}
