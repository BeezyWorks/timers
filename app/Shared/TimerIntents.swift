import AppIntents

// The buttons on the ringing alarm and the lock screen countdown. They run in the app, which iOS starts if needed.
// The extensions compile them only to put them on buttons.

struct DismissTimer: LiveActivityIntent {
  static let title: LocalizedStringResource = "Dismiss timer"
  static let isDiscoverable = false
  @Parameter(title: "Timer") var id: String
  init() {}
  init(id: String) { self.id = id }
  func perform() async throws -> some IntentResult {
    #if APP
      await TimerStore.shared.fromLockScreen { $0.dismiss(id) }
    #endif
    return .result()
  }
}

struct StopForAll: LiveActivityIntent {
  static let title: LocalizedStringResource = "Stop timer for everyone"
  static let isDiscoverable = false
  @Parameter(title: "Timer") var id: String
  init() {}
  init(id: String) { self.id = id }
  func perform() async throws -> some IntentResult {
    #if APP
      await TimerStore.shared.fromLockScreen { $0.cancel(id) }
    #endif
    return .result()
  }
}

struct AddMinute: LiveActivityIntent {
  static let title: LocalizedStringResource = "Add a minute"
  static let isDiscoverable = false
  @Parameter(title: "Timer") var id: String
  init() {}
  init(id: String) { self.id = id }
  func perform() async throws -> some IntentResult {
    #if APP
      await TimerStore.shared.fromLockScreen { $0.add(60, to: id) }
    #endif
    return .result()
  }
}

/// Goes on to a Pomodoro's next round, at its end or before.
struct NextRound: LiveActivityIntent {
  static let title: LocalizedStringResource = "Start the next round"
  static let isDiscoverable = false
  @Parameter(title: "Timer") var id: String
  /// The round the button was made for.
  @Parameter(title: "Round") var step: Int
  init() {}
  init(id: String, step: Int) { (self.id, self.step) = (id, step) }
  func perform() async throws -> some IntentResult {
    #if APP
      await TimerStore.shared.nextFromLockScreen(id, after: step)
    #endif
    return .result()
  }
}

struct PauseOrResume: LiveActivityIntent {
  static let title: LocalizedStringResource = "Pause or resume timer"
  static let isDiscoverable = false
  @Parameter(title: "Timer") var id: String
  init() {}
  init(id: String) { self.id = id }
  func perform() async throws -> some IntentResult {
    #if APP
      await TimerStore.shared.fromLockScreen { store in
        guard let timer = store.timers.first(where: { $0.id == id }) else { return }
        if timer.isPaused { store.resume(id) } else { store.pause(id) }
      }
    #endif
    return .result()
  }
}
