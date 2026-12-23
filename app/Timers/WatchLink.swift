import Foundation
@preconcurrency import WatchConnectivity

/// The phone's end of the watch app. The phone does everything: it sets the alarm, and iOS rings it on the watch too.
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

  private func answer(_ data: Data) async -> Data {
    let store = TimerStore.shared
    if let note = try? JSONDecoder().decode(WatchNote.self, from: data), !note.isStale {
      switch note.ask {
      case .look: break
      case .start(let title, let seconds): store.start(label: title, seconds: seconds)
      case .pause(let id): store.pause(id)
      case .resume(let id): store.resume(id)
      case .add(let id, let seconds): store.add(seconds, to: id)
      case .dismiss(let id): store.dismiss(id)
      case .cancel(let id): store.cancel(id)
      }
    }
    // Only say it is done once the alarm is really set.
    await store.alarmsSettled()
    let answer = WatchAnswer(board: store.watchBoard, problem: store.problem)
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
      items: mine.map { t in
        .init(
          id: t.id, title: t.title, total: t.total / 1000, end: t.endDate, left: (t.left ?? 0) / 1000,
          others: company(t).map { name($0.id) })
      },
      presets: settings.presets.map { .init(id: $0.id, title: $0.label, seconds: $0.total / 1000) })
  }
}
