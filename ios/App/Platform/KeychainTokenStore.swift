#if os(iOS)
import CaptureModels
import Foundation
import Security

// NEEDS DEVICE TEST: Keychain reads/writes, and that the session survives an app restart, have not been run on a
// device. Only compiled on macOS CI.
//
// Keeps our server's session (access + refresh token, engineer) in the iPad's Keychain, readable after the first
// unlock (so background uploads can sign requests) and never copied to another device or into backups.

struct KeychainError: Error, Equatable {
    var status: OSStatus
}

final class KeychainTokenStore: @unchecked Sendable {
    private let service: String
    private let account: String

    init(service: String = "com.prostructengineering.sitecapture.session", account: String = "session") {
        self.service = service
        self.account = account
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func save(_ tokens: SessionTokens) throws {
        let data = try JSONEncoder().encode(tokens)
        let attributes: [String: Any] = [kSecValueData as String: data,
                                         kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery
            add.merge(attributes) { _, new in new }
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func load() -> SessionTokens? {
        var query = baseQuery
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(SessionTokens.self, from: data)
    }

    func clear() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    /// For HTTPServerAPI / HTTPUploadTransport `accessToken:`.
    func accessToken() -> String? { load()?.accessToken }
}
#endif
