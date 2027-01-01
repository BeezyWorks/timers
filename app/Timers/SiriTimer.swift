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

/// "Hey Siri, set a 5 minute timer for the rice", if Siri picks this app over Clock.
@available(iOS 27.0, *)
@AppIntent(schema: .clock.createTimer)
struct CreateTimerIntent {
  var duration: Duration
  var label: String?
  var isSleepTimer: Bool

  func perform() async throws -> some ReturnsValue<TimerEntity> {
    let words = SiriWords(label ?? "")
    return .result(value: TimerEntity(try await TimerStore.shared.startFromSiri(label: words.label, seconds: duration / .seconds(1), who: words.who)))
  }
}

/// "Hey Siri, start a household timer in All the Timers". Siri asks for the rest: a phrase can't hold a length or a name.
struct StartHouseholdTimer: AppIntent {
  static let title: LocalizedStringResource = "Start a household timer"
  static let description = IntentDescription("Starts a timer everyone in your household can see. It can ring for everyone too.")

  @Parameter(title: "Length", defaultUnit: .minutes, supportsNegativeNumbers: false, requestValueDialog: "For how long?")
  var length: Measurement<UnitDuration>
  @Parameter(title: "Name", requestValueDialog: "What’s it for?") var name: String
  @Parameter(title: "Ring for everyone", default: false) var ringsForEveryone: Bool

  static var parameterSummary: some ParameterSummary {
    Summary("Start a \(\.$length) household timer for \(\.$name)") { \.$ringsForEveryone }
  }

  init() {}
  init(ringsForEveryone: Bool) { self.ringsForEveryone = ringsForEveryone }

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let store = TimerStore.shared
    guard store.isSignedIn else { throw Problem(message: "Sign in to All the Timers first, so your household can see your timers.") }
    let words = SiriWords(name)
    let everyone = ringsForEveryone || words.who == .everyone
    let timer = try await store.startFromSiri(label: words.label, seconds: length.converted(to: .seconds).value, who: everyone ? .everyone : .household)
    let what = "\(timer.title), \(Length.spoken(timer.total / 1000))."
    if store.others.isEmpty { return .result(dialog: "\(what) Nobody else is in your household yet.") }
    return .result(dialog: everyone ? "\(what) It’s set to ring for everyone." : "\(what) Your household can see it.")
  }
}

struct TimerShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: StartHouseholdTimer(),
      phrases: [
        "Start a household timer in \(.applicationName)", "Set a household timer in \(.applicationName)",
        "Start a household timer with \(.applicationName)", "Set a household timer with \(.applicationName)",
        "New household timer in \(.applicationName)",
      ], shortTitle: "Household timer", systemImageName: "eye")
    AppShortcut(
      intent: StartHouseholdTimer(ringsForEveryone: true),
      phrases: [
        "Start a timer for everyone in \(.applicationName)", "Set a timer for everyone in \(.applicationName)",
        "Start a timer for everyone with \(.applicationName)", "Set a timer for everyone with \(.applicationName)",
      ], shortTitle: "Timer for everyone", systemImageName: "person.2")
  }
}

extension TimerStore {
  fileprivate func startFromSiri(label: String, seconds: Double, who: SiriWho) async throws -> HouseTimer {
    var id: String?
    await fromLockScreen { store in
      id = store.start(label: String(label.prefix(80)), seconds: seconds, shared: who == .usual ? nil : true)
      guard let id, who == .everyone else { return }
      // One by one, so someone who has just left the household can't stop the timer itself from being set.
      for person in store.others { store.push(id, to: person.id) }
    }
    guard let id, let timer = timer(id) else {
      defer { problem = nil }
      throw Problem(message: problem ?? "That timer couldn’t be set.")
    }
    return timer
  }
}
