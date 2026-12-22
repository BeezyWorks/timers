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
      await TimerStore.shared.timers.filter { identifiers.contains($0.id) }.map(TimerEntity.init)
    }
  }

  init(_ t: HouseTimer) {
    id = t.id
    duration = .milliseconds(t.total)
    durationRemaining = .seconds(t.remaining())
    state = t.isPaused ? .paused : t.isOver() ? .firing : .running
    label = t.label.isEmpty ? nil : t.label
    isSleepTimer = false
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
    .result(value: try await TimerStore.shared.startFromSiri(label: label ?? "", seconds: Double(duration.components.seconds)))
  }
}

@available(iOS 27.0, *)
extension TimerStore {
  fileprivate func startFromSiri(label: String, seconds: Double) async throws -> TimerEntity {
    guard Account.shared.token != nil else { throw Problem(message: "Open Timers and sign in first.") }
    var id: String?
    await fromLockScreen { id = $0.start(label: label, seconds: seconds) }
    guard let id, let timer = timer(id) else {
      defer { problem = nil }
      throw Problem(message: problem ?? "That timer couldn’t be set.")
    }
    return TimerEntity(timer)
  }
}
