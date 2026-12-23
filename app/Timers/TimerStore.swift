import SwiftUI
import UIKit
import UserNotifications

/// The timers, and everything a person can do to them. Changes show and set alarms at once, then go to the server in order;
/// with no signal they wait here. Signed out, everything stays on this phone and there is no server.
@MainActor @Observable
final class TimerStore {
  static let shared = TimerStore()

  struct Preset: Codable, Identifiable, Equatable, Sendable {
    var id = UUID().uuidString
    var label: String
    /// Milliseconds.
    var total: Double
  }
  struct Settings: Codable, Equatable, Sendable {
    /// New timers are visible to the household.
    var sharedByDefault = false
    /// Timers people push to me ring only after I accept them.
    var askFirst = false
    var presets: [Preset] = [
      .init(label: "Rice", total: 18 * 60_000), .init(label: "Cookies", total: 12 * 60_000), .init(label: "Steak", total: 8 * 60_000),
    ]
    /// The lengths a new Pomodoro gets.
    var pomodoro = Pomodoro()

    init() {}
    /// What was saved before a setting existed doesn't have it.
    init(from decoder: any Decoder) throws {
      let from = try decoder.container(keyedBy: CodingKeys.self)
      sharedByDefault = try from.decode(Bool.self, forKey: .sharedByDefault)
      askFirst = try from.decodeIfPresent(Bool.self, forKey: .askFirst) ?? false
      presets = try from.decode([Preset].self, forKey: .presets)
      pomodoro = try from.decodeIfPresent(Pomodoro.self, forKey: .pomodoro) ?? Pomodoro()
    }
  }

  private struct Snapshot: Codable, Sendable {
    /// The server's clock when it answered.
    var now = 0.0
    var seq = 0
    var timers: [HouseTimer] = []
  }
  /// One change, exactly as the server takes it.
  private struct Op: Codable, Sendable {
    var op: String
    var id: String
    var at = Date.now.ms
    var label: String?
    var total, endsAt, left: Double?
    var shared, on: Bool?
    var people: [String]?
    var person: String?
    var pomodoro: Pomodoro?
    var step: Int?
  }
  private struct Saved: Codable { var snapshot: Snapshot; var waiting: [Op]; var settings: Settings; var settingsWaiting: Bool; var guests: [Guest]? }
  /// A timer that came by a link, from another household or with no account at all.
  private struct Guest: Codable { var code: String; var shared: SharedTimer }

  /// Everything this person can see, soonest first, with paused ones last.
  private(set) var timers: [HouseTimer] = []
  private(set) var settings = Settings()
  /// Something went wrong that the person should know. The screen shows it and sets it back to nil.
  var problem: String?
  /// The code of a link that was just opened. The screen asks about it and sets it back to nil.
  var openedLink: String?
  /// Changes are waiting for a signal.
  private(set) var isOffline = false
  private(set) var alarmsAllowed = true
  /// Without this iOS never starts `PushService`, so a change made elsewhere can't set or stop an alarm here.
  private(set) var pushesAllowed = true

  var isSignedIn: Bool { Account.shared.token != nil }
  /// Running, paused or ringing for me.
  var mine: [HouseTimer] { timers.filter(\.rings) }
  /// Other people's, which I can see but don't ring here. A finished one is of no interest.
  var household: [HouseTimer] { timers.filter { !$0.rings && $0.offeredBy == nil && !$0.isOver() } }
  /// Ones people want to share with me, waiting for a yes or no.
  var offers: [HouseTimer] { timers.filter { $0.offeredBy != nil && !$0.isOver() } }

  private var snapshot = Snapshot()
  private var waiting: [Op] = []
  private var settingsWaiting = false
  private var guests: [Guest] = []
  private var sending: Task<Void, Never>?
  private var demo = false
  private var myID: String { Account.shared.me?.user.id ?? "" }
  private static let file = URL.applicationSupportDirectory.appending(path: "timers.json")

  private init() {
    guard let data = try? Data(contentsOf: Self.file), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
    (snapshot, waiting, settings, settingsWaiting) = (saved.snapshot, saved.waiting, saved.settings, saved.settingsWaiting)
    guests = saved.guests ?? []
    rebuild()
  }

  // MARK: What a person can do

  /// Starts a timer here and for `people`. Returns nil, with `problem` set, if it can't be.
  @discardableResult
  func start(label: String = "", seconds: TimeInterval, shared: Bool? = nil, people: [String] = [], id: String? = nil) -> String? {
    let ends = Date.now.addingTimeInterval(seconds)
    guard seconds >= 1 else { return nil }
    let id = id ?? UUID().uuidString
    change(Op(op: "start", id: id, label: label, total: seconds * 1000, endsAt: ends.ms, shared: shared ?? settings.sharedByDefault, people: people))
    return id
  }

  func start(_ preset: Preset) { start(label: preset.label, seconds: preset.total / 1000) }

  /// Private unless asked otherwise, whatever other timers are: it is usually for one person.
  @discardableResult
  func startPomodoro(shared: Bool = false, people: [String] = []) -> String {
    let round = settings.pomodoro, id = UUID().uuidString
    change(Op(
      op: "start", id: id, label: round.label, total: round.length, endsAt: Date.now.ms + round.length, shared: shared, people: people,
      pomodoro: round))
    return id
  }

  /// Starts a Pomodoro's next round, whether or not this one is over.
  func next(_ id: String) {
    guard let round = timer(id)?.pomodoro?.next else { return }
    change(Op(op: "next", id: id, endsAt: Date.now.ms + round.length, step: round.step))
  }

  /// The same from the alarm. A push may have set that alarm while this app was closed, so it may be news here.
  func nextFromLockScreen(_ id: String, after step: Int) async {
    if timer(id)?.pomodoro?.step != step { await refresh() }
    // Someone else may have started it first.
    guard timer(id)?.pomodoro?.step == step else { return }
    await fromLockScreen { $0.next(id) }
  }

  func pause(_ id: String) {
    guard let t = timer(id), !t.isPaused, !t.isOver() else { return }
    change(Op(op: "time", id: id, total: t.total, left: (t.remaining() * 1000).rounded()))
  }

  func resume(_ id: String) {
    guard let t = timer(id), t.isPaused else { return }
    let ends = Date.now.addingTimeInterval(t.remaining())
    change(Op(op: "time", id: id, total: t.total, endsAt: ends.ms))
  }

  /// Adds or, if negative, takes away. On a ringing timer it starts again with just that much.
  func add(_ seconds: TimeInterval, to id: String) {
    guard let t = timer(id) else { return }
    let left = max(1, t.remaining() + seconds)
    let total = t.isOver() ? left * 1000 : max(t.total + seconds * 1000, left * 1000)
    if t.isPaused { return change(Op(op: "time", id: id, total: total, left: left * 1000)) }
    let ends = Date.now.addingTimeInterval(left)
    change(Op(op: "time", id: id, total: total, endsAt: ends.ms))
  }

  /// Silences the ring on all my devices. Other people's keep ringing.
  func dismiss(_ id: String) {
    guard let t = timer(id), let ends = t.endsAt else { return }
    change(Op(op: "dismiss", id: id, endsAt: ends))
  }

  /// The watch will ring at `end`, so this phone waits a minute longer. With nil the watch can't, and this phone rings on time.
  func watchRings(_ id: String, at end: Date?) {
    guard let wish = timer(id).map(wish) else { return }
    match { [weak self] in
      do {
        try await AlarmBook.setWatch(id, end?.ms)
        _ = try await AlarmBook.apply(wish, seq: nil)
      } catch { await self?.alarmFailed(error) }
    }
  }

  /// Ends it for everyone.
  func cancel(_ id: String) { change(Op(op: "cancel", id: id)) }
  func rename(_ id: String, to label: String) { change(Op(op: "label", id: id, label: label)) }
  /// Owner only.
  func setShared(_ id: String, _ shared: Bool) { change(Op(op: "share", id: id, shared: shared)) }
  /// Makes it ring on someone else's devices too.
  func push(_ id: String, to person: String) { change(Op(op: "push", id: id, person: person)) }
  /// Whether it rings on my devices.
  func setRings(_ id: String, _ on: Bool) { change(Op(op: "ring", id: id, on: on)) }

  /// Yes or no to a timer someone wants to share.
  func answer(_ id: String, _ yes: Bool) {
    setRings(id, yes)
    // The server names each notification after its timer.
    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
  }

  /// The same from the notification's own buttons. The app may have just been started, and nobody is looking at it, so
  /// a yes that didn't work has to say so.
  func answerFromNotification(_ id: String, _ yes: Bool) async {
    await refresh()
    let name = timer(id)?.title
    await fromLockScreen { $0.answer(id, yes) }
    guard yes else { return }
    let set = timer(id).map { $0.rings && !$0.isOver() } ?? false
    guard !set || isOffline || problem != nil else { return }
    let note = UNMutableNotificationContent()
    note.title = name ?? "Timer"
    note.body = problem ?? (isOffline ? "No signal, so this timer may not ring here. Open All the Timers to check." : "That timer is already over.")
    note.sound = vibrateOnly ? .init(named: .init(AlarmBook.silence)) : .default
    problem = nil
    try? await UNUserNotificationCenter.current().add(.init(identifier: UUID().uuidString, content: note, trigger: nil))
  }

  /// This phone and its watch vibrate without a sound. Set per phone, not per person.
  private(set) var vibrateOnly = AlarmBook.vibrateOnly
  func setVibrateOnly(_ on: Bool) {
    vibrateOnly = on
    AlarmBook.vibrateOnly = on
    guard isSignedIn else { return matchAlone() }
    matchAll(seq: snapshot.seq)
  }

  func save(_ settings: Settings) {
    self.settings = settings
    settingsWaiting = true
    keep()
    send()
  }

  // MARK: Handy for screens

  func timer(_ id: String) -> HouseTimer? { timers.first { $0.id == id } }
  func isMine(_ timer: HouseTimer) -> Bool { timer.owner == myID }
  func name(_ person: String) -> String {
    person == myID ? "You" : Account.shared.me?.household.members.first { $0.id == person }?.name ?? "Someone"
  }
  /// The household, without me.
  var others: [Me.Member] { Account.shared.me?.household.members.filter { $0.id != myID } ?? [] }

  // MARK: Keeping up

  /// While the app is on screen.
  func keepFresh() async {
    guard !demo else { return }
    // First, so the timer is on screen before anything is asked.
    await adoptFromClip()
    // Beside the rest, because a question left unanswered must not keep changes from arriving.
    Task {
      alarmsAllowed = await AlarmBook.authorize()
      // In case the app was closed before an alarm was set, or alarms were only allowed just now.
      matchAll(seq: isSignedIn ? snapshot.seq : nil)
      if isSignedIn || !guests.isEmpty { await askToNotify() }
    }
    if !settingsWaiting, let token = Account.shared.token {
      struct Answer: Decodable, Sendable { var settings: Settings? }
      let answer: Answer? = try? await Server.call("GET", "settings", token: token)
      if let theirs = answer?.settings, !settingsWaiting { settings = theirs }
    }
    while !Task.isCancelled {
      await refresh()
      try? await Task.sleep(for: .seconds(10))
    }
  }

  func refresh() async {
    guard !demo else { return }
    await refreshMine()
    await refreshGuests()
  }

  private func refreshMine() async {
    guard let token = Account.shared.token else { return await refreshAlone() }
    send()
    await sending?.value
    guard waiting.isEmpty else { return }
    if let fresh: Snapshot = try? await Server.call("GET", "timers", token: token) { take(fresh) }
  }

  /// For buttons outside the app: does it, and stays awake until the server knows.
  func fromLockScreen(_ work: @MainActor (TimerStore) -> Void) async {
    work(self)
    await sending?.value
    await matching?.value
  }

  /// Timers and presets made before signing in go to the account.
  func signedIn() {
    guard !demo, let token = Account.shared.token else { return }
    let (local, mine) = (snapshot, settings)
    let hadChanges = settingsWaiting
    snapshot = Snapshot()
    settingsWaiting = false
    waiting = local.timers.filter { !$0.isOver() }.flatMap { t -> [Op] in
      let ends = t.endsAt ?? Date.now.addingTimeInterval(t.remaining()).ms
      // The server ignores a start it has seen before, so signing in again is safe.
      let start = Op(op: "start", id: t.id, label: t.label, total: t.total, endsAt: ends, shared: false, pomodoro: t.pomodoro)
      return t.isPaused ? [start, Op(op: "time", id: t.id, total: t.total, left: t.left)] : [start]
    }
    rebuild()
    keep()
    Task {
      struct Answer: Decodable, Sendable { var settings: Settings? }
      if let answer: Answer = try? await Server.call("GET", "settings", token: token), !settingsWaiting {
        if var theirs = answer.settings {
          if hadChanges {
            theirs.presets += mine.presets.filter { p in !theirs.presets.contains { $0.label == p.label && $0.total == p.total } }
          }
          save(theirs)
        } else { save(mine) }
      }
      await refresh()
    }
  }

  /// After signing out, or when the sign-in ran out. What rings here keeps ringing, as timers of this phone alone: losing
  /// a sign-in must never mean a missed alarm.
  func signedOut() {
    guard !demo else { return }
    sending?.cancel()
    let kept = timers.filter { $0.rings && $0.linkFrom == nil }.map { t in
      var t = t
      (t.owner, t.shared, t.people) = ("", false, [.init(id: "", dismissed: false, phones: [])])
      return t
    }
    (settings.sharedByDefault, settings.askFirst) = (false, false)
    (snapshot, waiting, settingsWaiting) = (Snapshot(timers: kept), [], false)
    rebuild()
    keep()
    matchAlone()
  }

  // MARK: Signed out

  /// Drops rings nobody answered for an hour, as the server does.
  private func refreshAlone() async {
    let old = Date.now.ms - 3_600_000
    if snapshot.timers.contains(where: { ($0.endsAt ?? .infinity) < old }) {
      snapshot.timers = snapshot.timers.compactMap { t in
        var t = t
        return (t.endsAt ?? .infinity) >= old || t.waitForNext() ? t : nil
      }
      rebuild()
      keep()
      matchAlone()
    }
  }

  private func matchAlone() { matchAll(seq: nil) }

  // MARK: Links

  /// A link to one of my timers, for someone outside the household.
  func link(for id: String) async throws -> URL {
    if demo { return URL(string: "https://timers.baderech.app/t/DEMQDEMQDEMQ")! }
    struct Body: Encodable, Sendable { var timer: String }
    struct Answer: Decodable, Sendable { var url: URL }
    // It may have been started a moment ago, and the server has to know it first.
    send()
    await sending?.value
    guard waiting.isEmpty else { throw GuestLink.Failure.unreachable }
    guard let token = Account.shared.token else { throw Problem(message: "Please sign in.") }
    let answer: Answer = try await Server.call("POST", "links", token: token, body: Body(timer: id))
    return answer.url
  }

  /// Rings here for a timer someone sent a link to.
  func join(_ code: String) async throws {
    let shared = try await GuestLink.join(code, pushToken: Account.shared.pushToken, clip: false)
    // From home after all, so it is here already or can be.
    if timers.contains(where: { $0.id == shared.timer.id && $0.linkFrom == nil }) {
      await GuestLink.leave(code)
      return setRings(shared.timer.id, true)
    }
    guests.removeAll { $0.shared.timer.id == shared.timer.id }
    guests.append(Guest(code: code, shared: shared))
    guestsChanged()
    // Not waited for: the timer is already here, whatever the answer.
    Task { await askToNotify() }
  }

  /// This phone's push token arrived, maybe after it joined.
  func rejoin() async {
    guard let token = Account.shared.pushToken else { return }
    for guest in guests { _ = try? await GuestLink.join(guest.code, pushToken: token, clip: false) }
  }

  /// The person said yes in the App Clip, so the first time the app runs its timers are simply here.
  private func adoptFromClip() async {
    for code in GuestLink.fromClip {
      do { try await join(code) } catch GuestLink.Failure.unreachable { continue } catch {}
      GuestLink.fromClip.removeAll { $0 == code }
    }
  }

  private func refreshGuests() async {
    for guest in guests {
      let id = guest.shared.timer.id
      do {
        let fresh = try await GuestLink.refresh(guest.code)
        // It may have been stopped here, or moved on, in the meantime.
        guard let i = guests.firstIndex(where: { $0.code == guest.code }), fresh.seq >= guests[i].shared.seq, fresh != guests[i].shared else { continue }
        guests[i].shared = fresh
        guestsChanged()
      } catch GuestLink.Failure.over { drop(id) } catch {}
    }
    // Rings nobody answered for an hour.
    let old = Date.now.ms - 3_600_000
    for guest in guests where (guest.shared.timer.endsAt ?? .infinity) < old { drop(guest.shared.timer.id) }
  }

  /// Stops it on this phone. It goes on for everyone else.
  private func leave(_ id: String) {
    guard let guest = guests.first(where: { $0.shared.timer.id == id }) else { return }
    drop(id)
    let pass = UIApplication.shared.beginBackgroundTask()
    Task {
      await GuestLink.leave(guest.code)
      UIApplication.shared.endBackgroundTask(pass)
    }
  }

  private func drop(_ id: String) {
    guests.removeAll { $0.shared.timer.id == id }
    guestsChanged()
    match { _ = try? await AlarmBook.apply(.init(id: id, label: "", total: 0, endsAt: nil, on: false), seq: nil) }
  }

  private func guestsChanged() {
    PushedTimer.guestTimers = guests.map(\.shared.timer.id)
    rebuild()
    keep()
    for guest in guests {
      let (wish, seq) = (wish(HouseTimer(guest.shared)), guest.shared.seq)
      match { [weak self] in
        do { _ = try await AlarmBook.apply(wish, seq: seq) } catch { await self?.alarmFailed(error) }
      }
    }
  }

  // MARK: Inside

  /// Makes this phone's alarms match the timers here. `seq` is the household's; a guest's timer has its own.
  private func matchAll(seq: Int?) {
    let wishes = timers.filter { $0.linkFrom == nil }.map(wish)
    let guests = guests.map { (wish(HouseTimer($0.shared)), $0.shared.seq) }
    match { await AlarmBook.match(wishes, seq: seq, guests: guests) }
  }

  private func askToNotify() async {
    pushesAllowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
  }

  private func wish(_ t: HouseTimer) -> AlarmWish {
    .init(
      id: t.id, label: t.label, total: t.total, endsAt: t.endsAt, on: t.rings,
      others: t.linkFrom == nil && t.people.contains { $0.id != myID && !$0.dismissed }, guest: t.linkFrom != nil,
      pomodoro: t.pomodoro)
  }

  private func change(_ op: Op) {
    if timer(op.id)?.linkFrom != nil {
      // Not mine to change. Whatever would end it only ends it here.
      if ["dismiss", "cancel"].contains(op.op) || op.on == false { leave(op.id) }
      return
    }
    if isSignedIn || demo { waiting.append(op) } else { Self.apply(op, to: &snapshot.timers, me: myID) }
    rebuild()
    // This phone first: the alarm must not wait for the network.
    if let wish = timer(op.id).map(wish) {
      match { [weak self] in
        do { _ = try await AlarmBook.apply(wish, seq: nil) } catch { await self?.alarmFailed(error) }
      }
    }
    else { match { _ = try? await AlarmBook.apply(.init(id: op.id, label: "", total: 0, endsAt: nil, on: false), seq: nil) } }
    keep()
    send()
  }

  /// A timer that can't ring must never look like one that will.
  private func alarmFailed(_ error: any Error) async {
    alarmsAllowed = await AlarmBook.authorize()
    print("alarm not set:", error)
    problem = alarmsAllowed
      ? "iOS didn’t set that alarm, so it won’t ring here. (\(error.localizedDescription))"
      : "All the Timers isn’t allowed to set alarms, so it won’t ring here. Turn on Alarms for All the Timers in Settings."
  }

  /// Waits until this phone's alarms are as last asked.
  func alarmsSettled() async { await matching?.value }

  private var matching: Task<Void, Never>?
  /// Alarm changes happen one after another, in the order they were made.
  private func match(_ work: @escaping @Sendable () async -> Void) {
    guard !demo else { return }
    let before = matching
    matching = Task {
      await before?.value
      await work()
    }
  }

  private func take(_ fresh: Snapshot) {
    // Answers can arrive out of order.
    guard fresh.now >= snapshot.now else { return }
    snapshot = fresh
    rebuild()
    keep()
    matchAll(seq: fresh.seq)
  }

  private func send() {
    guard !demo, sending == nil, !waiting.isEmpty || settingsWaiting, let token = Account.shared.token else { return }
    let pass = UIApplication.shared.beginBackgroundTask()
    sending = Task {
      defer {
        sending = nil
        UIApplication.shared.endBackgroundTask(pass)
      }
      while let op = waiting.first, !Task.isCancelled {
        do {
          let fresh: Snapshot = try await Server.call("POST", "timers", token: token, body: op, device: Account.shared.deviceID)
          guard !Task.isCancelled else { return }
          waiting.removeFirst()
          isOffline = false
          take(fresh)
        } catch let refusal as Problem where (400..<500).contains(refusal.status) {
          guard !refusal.signedOut, !Task.isCancelled else { return }
          // The server said no, so put things back as they were.
          waiting.removeFirst()
          problem = refusal.message
          rebuild()
          keep()
          matchAll(seq: snapshot.seq)
        } catch {
          isOffline = true
          return
        }
      }
      if settingsWaiting, !Task.isCancelled {
        struct Answer: Decodable, Sendable {}
        let sent = settings
        if (try? await Server.call("PUT", "settings", token: token, body: sent) as Answer) != nil, settings == sent { settingsWaiting = false }
        keep()
      }
    }
  }

  private func keep() {
    guard !demo else { return }
    Task { WatchLink.shared.update() }
    try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
    let saved = Saved(snapshot: snapshot, waiting: waiting, settings: settings, settingsWaiting: settingsWaiting, guests: guests)
    try? JSONEncoder().encode(saved).write(to: Self.file, options: [.atomic, .noFileProtection])
  }

  /// What the server last said, plus what it hasn't heard yet.
  private func rebuild() {
    var list = snapshot.timers
    for op in waiting { Self.apply(op, to: &list, me: myID) }
    // If a timer is here both ways, the household's own is the one that can be changed.
    list += guests.map { HouseTimer($0.shared) }.filter { g in !list.contains { $0.id == g.id } }
    timers = list.sorted { ($0.endsAt ?? .infinity, $0.id) < ($1.endsAt ?? .infinity, $1.id) }
    // After this change is finished, since this also runs while the store is being made.
    Task { WatchLink.shared.update() }
  }

  private static func apply(_ op: Op, to list: inout [HouseTimer], me: String) {
    if op.op == "start" {
      guard !list.contains(where: { $0.id == op.id }) else { return }
      let people = ([me] + (op.people ?? [])).map { HouseTimer.Person(id: $0, dismissed: false, phones: []) }
      list.append(.init(
        id: op.id, label: op.label ?? "", owner: me, shared: op.shared ?? false, total: op.total ?? 0, endsAt: op.endsAt,
        rings: true, people: people, pomodoro: op.pomodoro))
      return
    }
    guard let i = list.firstIndex(where: { $0.id == op.id }) else { return }
    func ear(_ id: String) { if !list[i].people.contains(where: { $0.id == id }) { list[i].people.append(.init(id: id, dismissed: false, phones: [])) } }
    switch op.op {
    case "time": (list[i].total, list[i].endsAt, list[i].left) = (op.total ?? list[i].total, op.endsAt, op.left)
    case "next":
      guard var round = list[i].pomodoro, let step = op.step else { return }
      round.step = step
      list[i].go(to: round, endsAt: op.endsAt)
      list[i].rings = list[i].people.contains { $0.id == me }
    case "label": list[i].label = op.label ?? ""
    case "share": list[i].shared = op.shared ?? false
    case "push": if let person = op.person { ear(person) }
    case "ring":
      list[i].rings = op.on ?? false
      list[i].offeredBy = nil
      if list[i].rings { ear(me) } else { list[i].people.removeAll { $0.id == me } }
      if !list[i].shared, list[i].people.isEmpty || !list[i].rings { list.remove(at: i) }
    case "dismiss":
      if list[i].people.allSatisfy({ $0.id == me || $0.dismissed }) {
        if !list[i].waitForNext() { list.remove(at: i) }
      } else {
        list[i].rings = false
        for p in list[i].people.indices where list[i].people[p].id == me { list[i].people[p].dismissed = true }
      }
    default: list.remove(at: i)
    }
  }

  #if DEBUG
    /// Made-up timers and people, no server and no alarms: launch with `-demo`.
    func loadDemo() {
      demo = true
      (waiting, guests) = ([], [])
      func t(_ label: String, _ total: Double, left: Double, owner: String = "me", paused: Bool = false, shared: Bool = false,
        rings: Bool = true, with people: [HouseTimer.Person] = [], source: String? = nil) -> HouseTimer {
        let me: [HouseTimer.Person] = rings ? [.init(id: "me", dismissed: false, phones: [])] : []
        return .init(
          id: UUID().uuidString, label: label, owner: owner, shared: shared, total: total * 60_000,
          endsAt: paused ? nil : Date.now.addingTimeInterval(left * 60).ms, left: paused ? left * 60_000 : nil, source: source,
          rings: rings, people: me + people)
      }
      let dina = HouseTimer.Person(id: "dina", dismissed: false, phones: [.init(name: "iPhone", isSet: true)])
      var offer = t("Kugel", 60, left: 48, owner: "dina", rings: false, with: [dina])
      offer.offeredBy = "dina"
      let ringing = ProcessInfo.processInfo.arguments.contains("-ringing")
      snapshot = Snapshot(now: 1, timers: [
        t("Veggies", 20, left: ringing ? -0.1 : 13.4, with: [dina]), t("Rice", 18, left: 4.2, source: "Tavshil"), t("", 45, left: 31.5),
        t("Dough", 90, left: 62, paused: true, shared: true),
        offer,
        t("Video games", 20, left: 8.7, owner: "dina", shared: true, rings: false, with: [dina]),
      ])
      // `-pomodoro 2` adds one in its third round, or with `-ringing` at the end of it.
      if let step = UserDefaults.standard.string(forKey: "pomodoro").flatMap(Int.init) {
        var p = t("", 25, left: ringing ? -0.1 : 17.3)
        p.go(to: Pomodoro(step: step), endsAt: p.endsAt)
        if ProcessInfo.processInfo.arguments.contains("-ready") { p.go(to: Pomodoro(step: step), endsAt: nil) }
        snapshot.timers.insert(p, at: 0)
      }
      if ProcessInfo.processInfo.arguments.contains("-signedout") {
        snapshot.timers = snapshot.timers.filter(\.rings).map { t in
          var t = t
          (t.owner, t.shared, t.source, t.people) = ("", false, nil, [.init(id: "", dismissed: false, phones: [])])
          return t
        }
      }
      if ProcessInfo.processInfo.arguments.contains("-empty") { snapshot.timers = [] }
      rebuild()
    }
  #endif
}

extension HouseTimer {
  /// One that came by a link, as if it were from the household.
  init(_ shared: SharedTimer) {
    let t = shared.timer
    self.init(
      id: t.id, label: t.label, owner: "link", shared: false, total: t.total, endsAt: t.endsAt, left: t.left, rings: true, people: [],
      linkFrom: shared.from)
  }
}
