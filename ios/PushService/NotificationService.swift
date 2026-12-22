import UserNotifications

/// iOS starts this for a visible push even when the app is closed. The test: can it set and stop alarms?
final class NotificationService: UNNotificationServiceExtension {
  private var deliver: ((UNNotificationContent) -> Void)?
  private var content: UNMutableNotificationContent?

  override func didReceive(
    _ request: UNNotificationRequest, withContentHandler handler: @escaping (UNNotificationContent) -> Void
  ) {
    let content = request.content.mutableCopy() as! UNMutableNotificationContent
    self.deliver = handler
    self.content = content
    Task {
      if let body = await PushedTimer.handle(content.userInfo, by: "extension") { content.body = body }
      finish()
    }
  }

  override func serviceExtensionTimeWillExpire() { finish() }

  private func finish() {
    guard let content else { return }
    deliver?(content)
    deliver = nil
  }
}
