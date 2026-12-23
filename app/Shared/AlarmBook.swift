import ActivityKit
import AlarmKit
import AppIntents
import Foundation
import SwiftUI

struct TimerMeta: AlarmMetadata {
  var label: String
  var total: Double
  /// Seconds this phone rings after the timer ends, when the watch rings first.
  var late: Double?
  /// Someone else's, by a link: it can only be stopped here.
  var guest: Bool?
  var pomodoro: Pomodoro?
}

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
  /// It came by a link, so there is nothing to change: only Stop.
  var guest = false
  /// With this the second button starts the next round.
  var pomodoro: Pomodoro?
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
    var pomodoro: Pomodoro?
    /// The end time the watch has said it will ring for. If the timer moves, this no longer matches and the phone rings on time.
    var watch: Double?
    /// The alarm was set for later than the end, for the watch's sake.
    var late: Bool?

    var watchRings: Bool { if let watch, let endsAt { abs(watch - endsAt) < 1000 } else { false } }
  }
  /// How long the watch rings alone, in milliseconds.
  static let headStart = 60_000.0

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

  /// Makes this phone's alarms match everything the app knows as of server change `seq`, or for certain if nil.
  /// `guests` are timers that came by a link. Each is from another household, which counts its own changes.
  static func match(_ wishes: [AlarmWish], seq: Int?, guests: [(AlarmWish, Int)] = []) async {
    try? await locked { book in
      for wish in wishes { _ = try? await apply(wish, seq: seq, to: &book) }
      for (wish, seq) in guests { _ = try? await apply(wish, seq: seq, to: &book) }
      let wanted = Set((wishes + guests.map(\.0)).map(\.id))
      for alarm in (try? AlarmManager.shared.alarms) ?? [] where !wanted.contains(alarm.id.uuidString) {
        // Unless a push has told this phone about it since.
        if let seq, let known = book[alarm.id.uuidString]?.seq, known > seq { continue }
        remove(alarm)
      }
    }
  }

  /// The watch will ring for this end time, or with nil it won't. Apply the timer again afterwards.
  static func setWatch(_ id: String, _ endsAt: Double?) async throws {
    try await locked { book in book[id]?.watch = endsAt }
  }

  /// Whether this phone should keep quiet at the end, because the watch is ringing.
  static func watchRings(_ id: String) -> Bool {
    guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return false }
    return read(folder.appending(path: "alarms.json"))[id]?.watchRings ?? false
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
      endsAt: wish.endsAt, label: wish.label, seq: seq ?? old?.seq ?? 0, touched: .now, others: wish.others, quiet: quiet,
      pomodoro: wish.pomodoro, watch: old?.watch)
    let late = book[wish.id]?.watchRings ?? false
    book[wish.id]?.late = late

    guard wish.on else {
      if let current { remove(current) }
      return true
    }
    guard let endsAt = wish.endsAt else {
      // A guest can't resume it, so there is nothing to show until it runs again.
      if wish.guest, let current { remove(current); return true }
      // An alarm for an earlier round has the wrong name and time. The new one is set when it starts.
      if let current, let old, old.pomodoro != wish.pomodoro { remove(current); return true }
      // Paused. If it never ran here there is nothing to pause.
      if let current, current.state == .countdown { try AlarmManager.shared.pause(id: uuid) }
      else if let current, current.state != .paused { remove(current) }
      return true
    }
    let same = old?.label == wish.label && old?.others == wish.others && old?.quiet == quiet && old?.pomodoro == wish.pomodoro && (old?.late ?? false) == late
    if let current, current.state != .paused, let was = old?.endsAt, abs(was - endsAt) < 500, same { return true }
    var left = (endsAt + (late ? headStart : 0) - Date.now.ms) / 1000
    // The watch gave it back just as it ended: ring now, not at the later time.
    if left <= 0.5, old?.late == true, !late, let current, current.state != .alerting { left = 1 }
    // Already over: leave a ringing alarm alone, and don't start one late.
    guard left > 0.5 else { return current?.state == .alerting }
    if let current { remove(current) }
    do { try await schedule(uuid, wish, left: left, quiet: quiet, late: late) } catch {
      // So the next try doesn't think it is already set.
      book[wish.id]?.endsAt = nil
      throw error
    }
    return true
  }

  private static func schedule(_ id: UUID, _ wish: AlarmWish, left: TimeInterval, quiet: Bool, late: Bool) async throws {
    let more: AlarmButton =
      if let round = wish.pomodoro {
        .init(text: "\(round.startNext)", textColor: .white, systemImageName: "play.fill")
      } else if wish.others {
        .init(text: "Stop all", textColor: .white, systemImageName: "stop.fill")
      } else { .init(text: "+1 min", textColor: .white, systemImageName: "plus") }
    let title: LocalizedStringResource = "\(wish.label.isEmpty ? "Timer" : wish.label)"
    let attributes = AlarmAttributes(
      presentation: AlarmPresentation(
        alert: .init(
          title: title, secondaryButton: wish.guest ? nil : more,
          secondaryButtonBehavior: wish.guest ? nil : .custom),
        countdown: .init(title: title, pauseButton: wish.guest ? nil : .init(text: "Pause", textColor: .orange, systemImageName: "pause.fill")),
        paused: .init(title: title, resumeButton: .init(text: "Resume", textColor: .orange, systemImageName: "play.fill"))),
      metadata: TimerMeta(label: wish.label, total: wish.total, late: late ? headStart / 1000 : nil, guest: wish.guest, pomodoro: wish.pomodoro),
      tintColor: .orange)
    let stop = DismissTimer(id: wish.id)
    let act: any LiveActivityIntent =
      if let round = wish.pomodoro { NextRound(id: wish.id, step: round.step) } else if wish.others { StopForAll(id: wish.id) } else { AddMinute(id: wish.id) }
    let second = wish.guest ? nil : act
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

  private static func read(_ url: URL) -> [String: Entry] {
    (try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: url))) ?? [:]
  }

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
    var book = read(url)
    defer {
      book = book.filter { $0.value.touched > .now.addingTimeInterval(-8 * 86400) }
      try? JSONEncoder().encode(book).write(to: url, options: [.atomic, .noFileProtection])
    }
    return try await work(&book)
  }
}
