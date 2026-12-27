import Foundation
import Security

/// Stores one password per router address in the login Keychain.
enum Keychain {
    struct Failure: LocalizedError {
        let status: OSStatus
        var errorDescription: String? {
            "The password couldn’t be saved in the Keychain: "
                + (SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)")
        }
    }

    private static func query(_ host: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: "AmpliFiMac router password",
         kSecAttrAccount: host]
    }

    static func password(for host: String) -> String? {
        var q = query(host)
        q[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ password: String, for host: String) throws {
        let data = [kSecValueData: Data(password.utf8)]
        var status = SecItemUpdate(query(host) as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(host).merging(data) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    static func delete(for host: String) { SecItemDelete(query(host) as CFDictionary) }
}
