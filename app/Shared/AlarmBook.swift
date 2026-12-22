import ActivityKit
import AlarmKit
import AppIntents
import Foundation
import SwiftUI

struct TimerMeta: AlarmMetadata { var label: String; var total: Double }

/// What this phone's alarm for one timer should be.
struct AlarmWish: Equatable, Sendable {
  var id: String
  var label: String
  var total: Double
  /// Nil while paused.
  var endsAt: Double?
  /// False when it shouldn't ring here: cancelled, dismissed, or not mine.
  var on: Bool
  /// It rings for someone else too, so the second button is Stop all.
  var others = false
}

/// The only thing that touches AlarmKit. The app and the push extension both use it, at the same time, so every change
/// happens under a lock, and each timer remembers the newest server change it has seen: late news is ignored.
enum AlarmBook {
  static let group = "group.com.beezyworks.timers"

  private struct Entry: Codable {
    var endsAt: Double?
    var label: String
    var seq: Int
    var touched: Date
    var others: Bool?
    var quiet: Bool?
  }

  /// This phone, and the watch paired with it, vibrate without a sound.
  static var vibrateOnly: Bool {
    get { UserDefaults(suiteName: group)?.bool(forKey: "vibrateOnly") ?? false }
    set { UserDefaults(suiteName: group)?.set(newValue, forKey: "vibrateOnly") }
  }
  /// Five seconds of nothing. An alarm always plays something, so this is how to have it only vibrate.
  static let silence = "silence.caf"

  /// `seq` is the server's change number, or nil for something done on this phone just now.
  @discardableResult
  static func apply(_ wish: AlarmWish, seq: Int?) async throws -> Bool {
    try await locked { book in try await apply(wish, seq: seq, to: &book) }
  }

  /// Makes this phone's alarms match everything the app knows as of server change `seq`.
  static func match(_ wishes: [AlarmWish], seq: Int) async {
    try? await locked { book in
      for wish in wishes { _ = try? await apply(wish, seq: seq, to: &book) }
      let wanted = Set(wishes.map(\.id))
      for alarm in (try? AlarmManager.shared.alarms) ?? [] where !wanted.contains(alarm.id.uuidString) {
        // Unless a push has told this phone about it since.
        if (book[alarm.id.uuidString]?.seq ?? 0) <= seq { remove(alarm) }
      }
    }
  }

  static func clear() async {
    try? await locked { book in
      for alarm in (try? AlarmManager.shared.alarms) ?? [] { remove(alarm) }
      book = [:]
    }
  }

  static func isRinging(_ id: String) -> Bool { alarm(id)?.state == .alerting }

  static func authorize() async -> Bool {
    (try? await AlarmManager.shared.requestAuthorization()) == .authorized
  }

  // MARK: Under the lock

  private static func alarm(_ id: String) -> Alarm? {
    guard let uuid = UUID(uuidString: id) else { return nil }
    return try? AlarmManager.shared.alarms.first { $0.id == uuid }
  }

  private static func remove(_ alarm: Alarm) {
    if alarm.state == .alerting { try? AlarmManager.shared.stop(id: alarm.id) } else { try? AlarmManager.shared.cancel(id: alarm.id) }
  }

  /// Returns whether the alarm is as asked.
  private static func apply(_ wish: AlarmWish, seq: Int?, to book: inout [String: Entry]) async throws -> Bool {
    let old = book[wish.id]
    if let seq, let old, seq < old.seq { return false }
    guard let uuid = UUID(uuidString: wish.id) else { return false }
    let current = alarm(wish.id)
    let quiet = vibrateOnly
    book[wish.id] = Entry(
      endsAt: wish.endsAt, label: wish.label, seq: seq ?? old?.seq ?? 0, touched: .now, others: wish.others, quiet: quiet)

    guard wish.on else {
      if let current { remove(current) }
      return true
    }
    guard let endsAt = wish.endsAt else {
      // Paused. If it never ran here there is nothing to pause.
      if let current, current.state == .countdown { try AlarmManager.shared.pause(id: uuid) }
      else if let current, current.state != .paused { remove(current) }
      return true
    }
    let same = old?.label == wish.label && old?.others == wish.others && old?.quiet == quiet
    if let current, current.state != .paused, let was = old?.endsAt, abs(was - endsAt) < 500, same { return true }
    let left = (endsAt - Date.now.ms) / 1000
    // Already over: leave a ringing alarm alone, and don't start one late.
    guard left > 0.5 else { return current?.state == .alerting }
    if let current { remove(current) }
    do { try await schedule(uuid, wish, left: left, quiet: quiet) } catch {
      // So the next try doesn't think it is already set.
      book[wish.id]?.endsAt = nil
      throw error
    }
    return true
  }

  private static func schedule(_ id: UUID, _ wish: AlarmWish, left: TimeInterval, quiet: Bool) async throws {
    let title: LocalizedStringResource = "\(wish.label.isEmpty ? "Timer" : wish.label)"
    let attributes = AlarmAttributes(
      presentation: AlarmPresentation(
        alert: .init(
          title: title, secondaryButton: wish.others
            ? .init(text: "Stop all", textColor: .white, systemImageName: "stop.fill")
            : .init(text: "+1 min", textColor: .white, systemImageName: "plus"),
          secondaryButtonBehavior: .custom),
        countdown: .init(title: title, pauseButton: .init(text: "Pause", textColor: .orange, systemImageName: "pause.fill")),
        paused: .init(title: title, resumeButton: .init(text: "Resume", textColor: .orange, systemImageName: "play.fill"))),
      metadata: TimerMeta(label: wish.label, total: wish.total),
      tintColor: .orange)
    let stop = DismissTimer(id: wish.id)
    let second: any LiveActivityIntent = wish.others ? StopForAll(id: wish.id) : AddMinute(id: wish.id)
    let sound: AlertConfiguration.AlertSound = quiet ? .named(silence) : .default
    do {
      _ = try await AlarmManager.shared.schedule(
        id: id, configuration: .timer(
          duration: left, attributes: attributes, stopIntent: stop, secondaryIntent: second, sound: sound))
    } catch {
      // Live countdowns are limited. A plain alarm still rings.
      _ = try await AlarmManager.shared.schedule(
        id: id,
        configuration: .alarm(
          schedule: .fixed(.now.addingTimeInterval(left)), attributes: attributes, stopIntent: stop, secondaryIntent: second,
          sound: sound))
    }
  }

  // MARK: The lock and the book, shared with the extension

  private static func locked<T>(_ work: (inout [String: Entry]) async throws -> T) async throws -> T {
    guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
      throw CocoaError(.fileNoSuchFile)
    }
    let file = open(folder.appending(path: "alarms.lock").path, O_CREAT | O_RDWR, 0o600)
    guard file >= 0 else { throw CocoaError(.fileNoSuchFile) }
    defer { close(file) }
    // Wait without blocking a thread. Closing the file lets go, even if this process dies.
    var tries = 0
    while flock(file, LOCK_EX | LOCK_NB) != 0 {
      tries += 1
      // The extension only gets seconds to live, so carry on rather than miss the alarm.
      if tries > 100 { break }
      try? await Task.sleep(for: .milliseconds(50))
    }
    let url = folder.appending(path: "alarms.json")
    var book = (try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: url))) ?? [:]
    defer {
      book = book.filter { $0.value.touched > .now.addingTimeInterval(-8 * 86400) }
      try? JSONEncoder().encode(book).write(to: url, options: [.atomic, .noFileProtection])
    }
    return try await work(&book)
  }
}
