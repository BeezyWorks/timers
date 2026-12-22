import AppIntents
import Foundation

@available(iOS 27.0, *)
@AppEnum(schema: .clock.timerState)
enum TimerState: String {
  case firing, paused, running, undefined

  static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
    .firing: "Firing", .paused: "Paused", .running: "Running", .undefined: "Undefined",
  ]
}

@available(iOS 27.0, *)
@AppEntity(schema: .clock.timer)
struct TimerEntity {
  static let defaultQuery = TimerEntityQuery()

  let id: String
  var duration: Duration
  var durationRemaining: Duration
  var state: TimerState
  var label: String?
  var isSleepTimer: Bool

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(label ?? "Timer")")
  }

  struct TimerEntityQuery: EntityQuery {
    func entities(for identifiers: [TimerEntity.ID]) async throws -> [TimerEntity] {
      try await API.call("state").timers.filter { identifiers.contains($0.id) }.map(TimerEntity.init)
    }
  }

  init(id: String, label: String?, seconds: Double) {
    self.id = id
    self.duration = .seconds(seconds)
    self.durationRemaining = .seconds(seconds)
    self.state = .running
    self.label = label
    self.isSleepTimer = false
  }

  init(_ t: ServerState.Timer) {
    self.init(id: t.id, label: t.label, seconds: max(0, t.ends.timeIntervalSinceNow))
  }
}

/// "Hey Siri, set a 5 minute timer", if Siri picks this app over Clock.
@available(iOS 27.0, *)
@AppIntent(schema: .clock.createTimer)
struct CreateTimerIntent {
  var duration: Duration
  var label: String?
  var isSleepTimer: Bool

  func perform() async throws -> some ReturnsValue<TimerEntity> {
    let seconds = Double(duration.components.seconds)
    let id = try await Timers.start(label: label ?? "Timer", seconds: seconds, from: "siri")
    return .result(value: TimerEntity(id: id, label: label, seconds: seconds))
  }
}
