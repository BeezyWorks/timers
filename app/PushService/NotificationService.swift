import UserNotifications

/// iOS starts this for every push, even with the app closed. It sets or stops the alarm before the banner shows.
final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
  // iOS calls these one at a time, and `finish` hands over only once.
  nonisolated(unsafe) private var deliver: ((UNNotificationContent) -> Void)?
  nonisolated(unsafe) private var content: UNMutableNotificationContent?

  override func didReceive(
    _ request: UNNotificationRequest, withContentHandler handler: @escaping (UNNotificationContent) -> Void
  ) {
    content = request.content.mutableCopy() as? UNMutableNotificationContent
    deliver = handler
    guard let push = PushedTimer(request.content.userInfo) else {
      if AlarmBook.vibrateOnly, content?.sound != nil { content?.sound = .init(named: .init(AlarmBook.silence)) }
      return finish()
    }
    Task { [self] in
      do { try await push.act() } catch {
        content?.body += ". This phone couldn’t set the alarm. Open All the Timers to allow alarms."
        content?.interruptionLevel = .active
      }
      if push.kind == "ring", AlarmBook.isRinging(push.wish.id) || AlarmBook.watchRings(push.wish.id) {
        // The alarm is already ringing, here or on the watch; one is enough.
        content?.sound = nil
        content?.interruptionLevel = .passive
      }
      // Silence instead of nothing: a notification with no sound doesn't vibrate.
      else if AlarmBook.vibrateOnly, content?.sound != nil { content?.sound = .init(named: .init(AlarmBook.silence)) }
      finish()
    }
  }

  override func serviceExtensionTimeWillExpire() { finish() }

  private func finish() {
    guard let content, let deliver else { return }
    self.deliver = nil
    deliver(content)
  }
}
