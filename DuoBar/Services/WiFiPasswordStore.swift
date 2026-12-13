import CoreWLAN
import Foundation
import Security

/// Login keychain entries of Status Ring, one per network name.
///
/// macOS ties an entry of a self-signed app to that exact build: the next update could neither read nor
/// replace it. With an Apple team certificate later builds keep access, so the store exists only there.
final class KeychainWiFiPasswordStore: WiFiPasswordStoring {
    private let service: String
    /// The interaction switch below is process-wide, so one access at a time.
    fileprivate static let lock = NSLock()

    init(service: String = "com.jurek.statusring.wifi") {
        self.service = service
    }

    static func ifSupported() -> KeychainWiFiPasswordStore? {
        hasTeamIdentifier ? KeychainWiFiPasswordStore() : nil
    }

    private static var hasTeamIdentifier: Bool {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
        else { return false }
        return !team.isEmpty
    }

    func password(forSSID ssid: String) -> String? {
        Self.withoutSystemWindows {
            var query = item(ssid)
            query[kSecReturnData as String] = true
            var result: AnyObject?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data, !data.isEmpty else { return nil }
            return String(data: data, encoding: .utf8)
        }
    }

    func save(_ password: String, forSSID ssid: String) {
        let data = Data(password.utf8)
        Self.withoutSystemWindows {
            let status = SecItemUpdate(item(ssid) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            guard status == errSecItemNotFound else { return }
            var new = item(ssid)
            new[kSecValueData as String] = data
            new[kSecAttrLabel as String] = "Status Ring Wi-Fi: \(ssid)"
            SecItemAdd(new as CFDictionary, nil)
        }
    }

    /// Only the build that created an entry may delete it. A newer one empties it instead.
    func forget(ssid: String) {
        Self.withoutSystemWindows {
            let status = SecItemDelete(item(ssid) as CFDictionary)
            guard status != errSecSuccess, status != errSecItemNotFound else { return }
            SecItemUpdate(item(ssid) as CFDictionary, [kSecValueData as String: Data()] as CFDictionary)
        }
    }

    private func item(_ ssid: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: ssid
        ]
    }

    /// A refused access returns an error instead of opening a macOS permission window. The query flag
    /// `kSecUseAuthenticationUIFail` does not do this for login keychain entries (tested on 27.2.1).
    private static func withoutSystemWindows<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(true) }
        return body()
    }
}

/// The Wi-Fi passwords of macOS in the system keychain. macOS wants an administrator's name and password per entry.
struct SystemWiFiPasswordReader: SystemWiFiPasswordReading {
    func isKnown(ssid: String) -> Bool {
        let profiles = CWWiFiClient.shared().interface()?.configuration()?.networkProfiles.array as? [CWNetworkProfile]
        return profiles?.contains { $0.ssid == ssid } ?? false
    }

    func password(forSSID ssid: String) -> String? {
        // Same lock as the own entries: while those are read, approval windows are switched off for the whole app.
        KeychainWiFiPasswordStore.lock.lock()
        defer { KeychainWiFiPasswordStore.lock.unlock() }
        var password: NSString?
        guard CWKeychainFindWiFiPassword(.system, Data(ssid.utf8), &password) == errSecSuccess,
              let password, password.length > 0 else { return nil }
        return password as String
    }
}
