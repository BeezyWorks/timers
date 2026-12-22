import ActivityKit
import AlarmKit
import AppIntents
import Foundation
import SwiftUI

struct TimerMeta: AlarmMetadata {
  var label: String
}

/// The only place that touches AlarmKit. Used by the app, Siri and the notification extension.
enum TimerAlarm {
  struct Failure: LocalizedError {
    var errorDescription: String?
  }

  /// Sets the alarm on this device and says how it went in.
  static func set(id: UUID, label: String, endsAt: Date) async throws -> String {
    let manager = AlarmManager.shared
    if let alarms = try? manager.alarms, alarms.contains(where: { $0.id == id }) { return "already set" }
    let left = endsAt.timeIntervalSinceNow
    guard left > 1 else { throw Failure(errorDescription: "arrived after the timer ended") }

    let title: LocalizedStringResource = "\(label)"
    let attributes = AlarmAttributes(
      presentation: AlarmPresentation(
        alert: .init(title: title),
        countdown: .init(title: title)),
      metadata: TimerMeta(label: label),
      tintColor: .orange)
    let stop = DismissTimerIntent(timerID: id.uuidString)
    do {
      _ = try await manager.schedule(
        id: id, configuration: .timer(duration: left, attributes: attributes, stopIntent: stop))
      return "countdown"
    } catch {
      // Live countdowns may be limited; a plain alarm still rings.
      _ = try await manager.schedule(
        id: id, configuration: .alarm(schedule: .fixed(endsAt), attributes: attributes, stopIntent: stop))
      return "no countdown (\(error))"
    }
  }

  /// Stops a ringing alarm, or removes one that has not rung yet.
  static func stop(id: UUID) throws -> String {
    let manager = AlarmManager.shared
    guard let alarm = try manager.alarms.first(where: { $0.id == id }) else { return "was not set here" }
    if alarm.state == .alerting {
      try manager.stop(id: id)
      return "stopped while ringing"
    }
    try manager.cancel(id: id)
    return "removed while \(alarm.state)"
  }
}

/// Runs in the app when someone taps Stop on the ringing alarm.
struct DismissTimerIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Dismiss timer"
  static let isDiscoverable = false

  @Parameter(title: "Timer") var timerID: String

  init() {}
  init(timerID: String) { self.timerID = timerID }

  func perform() async throws -> some IntentResult {
    let at = Date()
    if let id = UUID(uuidString: timerID) { try? AlarmManager.shared.stop(id: id) }
    await API.dismiss(id: timerID, at: at)
    return .result()
  }
}
