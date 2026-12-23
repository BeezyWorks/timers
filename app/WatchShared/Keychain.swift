import Foundation
import Security

/// The sign-in token. Readable after the first unlock, so a locked phone can still act on a push.
enum Keychain {
  private static var query: [CFString: Any] {
    var query: [CFString: Any] = [
      kSecClass: kSecClassGenericPassword, kSecAttrService: "com.beezyworks.timers", kSecAttrAccount: "token",
    ]
    #if os(watchOS)
      // The complication reads it too.
      query[kSecAttrAccessGroup] = WatchBoard.group
    #endif
    return query
  }

  static var token: String? {
    get {
      var out: CFTypeRef?
      let ask = query.merging([kSecReturnData: true]) { $1 }
      guard SecItemCopyMatching(ask as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
      return String(decoding: data, as: UTF8.self)
    }
    set {
      SecItemDelete(query as CFDictionary)
      guard let newValue else { return }
      let item = query.merging([
        kSecValueData: Data(newValue.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
      ]) { $1 }
      SecItemAdd(item as CFDictionary, nil)
    }
  }
}
