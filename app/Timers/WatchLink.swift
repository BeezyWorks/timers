import Foundation
@preconcurrency import WatchConnectivity

/// The phone's end of the watch app. The phone makes every change and sets an alarm for every timer. For one
/// started on the watch, the watch rings first and the phone a minute later, unless it was stopped.
@MainActor
final class WatchLink: NSObject {
  static let shared = WatchLink()
  private var sent: WatchBoard?

  func begin() {
    guard WCSession.isSupported() else { return }
    WCSession.default.delegate = self
    WCSession.default.activate()
  }

  /// Sends the timers if the watch doesn't have them yet.
  func update() {
    let session = WCSession.isSupported() ? WCSession.default : nil
    guard let session, session.activationState == .activated, session.isWatchAppInstalled else { return }
    let board = TimerStore.shared.watchBoard
    guard board != sent, let data = try? JSONEncoder().encode(board) else { return }
    do { try session.updateApplicationContext(["board": data]) } catch { return }
    sent = board
    // This one wakes the watch to redraw the complication. iOS allows about 50 a day.
    if session.isComplicationEnabled, session.remainingComplicationUserInfoTransfers > 0 {
      session.transferCurrentComplicationUserInfo(["board": data])
    }
  }

  /// Sends the timers after a push. iOS lets this app sleep as soon as the push is dealt with, and if the push started
  /// the app, the watch can't be reached for the first moments.
  func updateBeforeSleep() async {
    guard WCSession.isSupported() else { return }
    for _ in 0..<30 where WCSession.default.activationState != .activated { try? await Task.sleep(for: .milliseconds(100)) }
    update()
  }

  private func answer(_ data: Data) async -> Data {
    let store = TimerStore.shared
    if let note = try? JSONDecoder().decode(WatchNote.self, from: data), !note.isStale {
      switch note.ask {
      case .look:
        // Something may have changed elsewhere without waking this app. Don't keep the watch waiting for it.
        var done = false
        Task {
          await store.refresh()
          done = true
        }
        for _ in 0..<30 where !done { try? await Task.sleep(for: .milliseconds(100)) }
      case .start(let title, let seconds, let id): store.start(label: title, seconds: seconds, id: id)
      case .claim(let id, let end): store.watchRings(id, at: end)
      case .release(let id): store.watchRings(id, at: nil)
      case .pause(let id): store.pause(id)
      case .resume(let id): store.resume(id)
      case .add(let id, let seconds): store.add(seconds, to: id)
      case .dismiss(let id): store.dismiss(id)
      case .cancel(let id): store.cancel(id)
      }
    }
    // Only say it is done once the alarm is really set.
    await store.alarmsSettled()
    let answer = WatchAnswer(board: store.watchBoard, problem: store.problem, token: Account.shared.token)
    store.problem = nil
    return (try? JSONEncoder().encode(answer)) ?? Data()
  }
}

extension WatchLink: WCSessionDelegate {
  nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
    Task { await self.update() }
  }
  nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
  /// Another watch was paired.
  nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
  nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
    Task { @MainActor in
      sent = nil
      update()
    }
  }
  nonisolated func session(_ session: WCSession, didReceiveMessageData data: Data, replyHandler: @escaping (Data) -> Void) {
    nonisolated(unsafe) let reply = replyHandler
    Task { reply(await self.answer(data)) }
  }
}

extension TimerStore {
  var watchBoard: WatchBoard {
    .init(
      // One that came by a link can't be changed, and the watch has only buttons that do. The phone's alarm still shows there.
      items: mine.filter { $0.linkFrom == nil }.map { t in
        .init(
          id: t.id, title: t.title, total: t.total / 1000, end: t.endDate, left: (t.left ?? 0) / 1000,
          others: company(t).map { name($0.id) })
      },
      presets: settings.presets.map { .init(id: $0.id, title: $0.label, seconds: $0.total / 1000) })
  }
}
