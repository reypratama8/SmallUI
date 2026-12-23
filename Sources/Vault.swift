import CryptoKit
import Foundation
import Security

/// Encrypts the small private data the app keeps on disk. The key lives in the Keychain and
/// never in a file, so the saved data is unreadable outside this Mac's login.
enum Vault {
    private static let service = "com.sideproject.SmallUI"
    private static let account = "data-key"

    private static func key() -> SymmetricKey? {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                      kSecAttrAccount: account, kSecReturnData: true]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data {
            return SymmetricKey(data: data)
        }
        let fresh = SymmetricKey(size: .bits256)
        let add: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                    kSecAttrAccount: account,
                                    kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                                    kSecValueData: fresh.withUnsafeBytes { Data($0) }]
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return nil }
        return fresh
    }

    static func seal(_ plain: Data) -> Data? {
        guard let key = key(), let box = try? AES.GCM.seal(plain, using: key) else { return nil }
        return box.combined
    }

    static func open(_ sealed: Data) -> Data? {
        guard let key = key(), let box = try? AES.GCM.SealedBox(combined: sealed) else { return nil }
        return try? AES.GCM.open(box, using: key)
    }
}
