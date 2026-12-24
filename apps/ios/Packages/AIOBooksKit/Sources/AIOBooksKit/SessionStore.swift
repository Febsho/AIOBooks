import Foundation
import Synchronization
#if canImport(Security)
import Security
#endif

public struct StoredSession: Codable, Sendable, Equatable {
    public let sid: String
    public let username: String
    public let expiresAt: Date
    public let profileKey: String?

    public init(sid: String, username: String, expiresAt: Date, profileKey: String? = nil) {
        self.sid = sid
        self.username = username
        self.expiresAt = expiresAt
        self.profileKey = profileKey
    }

    var hasValidCookie: Bool {
        !sid.isEmpty && sid.utf8.allSatisfy {
            (33...126).contains($0) && ![34, 44, 59, 92].contains($0)
        }
    }
}

/// Keys are a canonical server origin, followed by a newline and the profile key once it is known. Implementations must support concurrent clients.
public protocol SessionStore: Sendable {
    func load(origin: String) throws -> StoredSession?
    func save(_ session: StoredSession, origin: String) throws
    func remove(origin: String) throws
}

public final class MemorySessionStore: SessionStore {
    private let sessions = Mutex<[String: StoredSession]>([:])

    public init() {}
    public func load(origin: String) -> StoredSession? {
        sessions.withLock { $0[origin] }
    }
    public func save(_ session: StoredSession, origin: String) {
        sessions.withLock { $0[origin] = session }
    }
    public func remove(origin: String) {
        sessions.withLock { _ = $0.removeValue(forKey: origin) }
    }
}

#if canImport(Security)
public struct KeychainSessionStore: SessionStore {
    public struct Failure: Error, Sendable {
        public let status: OSStatus
    }

    public let service: String
    public init(service: String = "AIOBooksKit.session") { self.service = service }

    public func load(origin: String) throws -> StoredSession? {
        var request = query(origin)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure(status: status) }
        guard let data = item as? Data else { throw Failure(status: errSecDecode) }
        return try JSONDecoder().decode(StoredSession.self, from: data)
    }

    public func save(_ session: StoredSession, origin: String) throws {
        var request = query(origin)
        let data = try JSONEncoder().encode(session)
        let attributes = [kSecValueData as String: data]
        var status = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            request[kSecValueData as String] = data
            request[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(request as CFDictionary, nil)
            if status == errSecDuplicateItem {
                status = SecItemUpdate(query(origin) as CFDictionary, attributes as CFDictionary)
            }
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    public func remove(origin: String) throws {
        let status = SecItemDelete(query(origin) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Failure(status: status)
        }
    }

    private func query(_ origin: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: origin,
         kSecUseDataProtectionKeychain as String: true]
    }
}
#endif
