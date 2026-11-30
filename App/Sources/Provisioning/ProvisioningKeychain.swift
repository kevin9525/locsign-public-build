import Foundation
import Security

protocol ProvisioningKeychainAPI {
    func copyData(_ query: [CFString: Any]) -> (OSStatus, Data?)
    func add(_ query: [CFString: Any]) -> OSStatus
    func update(_ query: [CFString: Any], attributes: [CFString: Any]) -> OSStatus
    func delete(_ query: [CFString: Any]) -> OSStatus
    func matchingAccounts(service: String, accountPrefix: String) throws -> [String]
}

private func provisioningKeychainError(_ status: OSStatus) -> NSError {
    let message = SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)"
    return NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [NSLocalizedDescriptionKey: message])
}

private final class SystemProvisioningKeychainAPI: ProvisioningKeychainAPI {
    func copyData(_ query: [CFString: Any]) -> (OSStatus, Data?) {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return (status, result as? Data)
    }

    func add(_ query: [CFString: Any]) -> OSStatus {
        SecItemAdd(query as CFDictionary, nil)
    }

    func update(_ query: [CFString: Any], attributes: [CFString: Any]) -> OSStatus {
        SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    }

    func delete(_ query: [CFString: Any]) -> OSStatus {
        SecItemDelete(query as CFDictionary)
    }

    func matchingAccounts(service: String, accountPrefix: String) throws -> [String] {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecMatchLimit: kSecMatchLimitAll,
            kSecReturnAttributes: true,
            kSecUseDataProtectionKeychain: true
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw provisioningKeychainError(status) }
        guard let rows = result as? [[CFString: Any]] else { throw provisioningKeychainError(errSecDecode) }
        return try rows.compactMap { row in
            guard let account = row[kSecAttrAccount] as? String else { throw provisioningKeychainError(errSecDecode) }
            return account.hasPrefix(accountPrefix) ? account : nil
        }
    }
}

// All API calls and compound read/update/delete operations are serialized by lock.
// No mutable API reference is exposed by this store; production uses the stateless system adapter.
final class ProvisioningKeychain: @unchecked Sendable {
    static let service = "com.locsign.provisioning"
    let accessibility: String

    private let api: ProvisioningKeychainAPI
    private let serviceName: String
    private let lock = NSRecursiveLock()
    private let rejectionDefaults: UserDefaults?
    private var rejectedSessionIDs: Set<String> {
        didSet {
            guard rejectedSessionIDs != oldValue else { return }
            rejectionDefaults?.set(Array(rejectedSessionIDs), forKey: Self.rejectionsKey)
        }
    }
    private static let rejectionsKey = "provisioning.rejectedSessionIDs"
    private static let markerContents = Data("LocSign provisioning installation marker v1\n".utf8)

    init(api: ProvisioningKeychainAPI? = nil, service: String = ProvisioningKeychain.service,
         rejectionDefaults: UserDefaults? = nil) {
        self.api = api ?? SystemProvisioningKeychainAPI()
        self.serviceName = service
        self.rejectionDefaults = rejectionDefaults
        self.rejectedSessionIDs = Set(rejectionDefaults?.stringArray(forKey: Self.rejectionsKey) ?? [])
        self.accessibility = kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String
    }

    func read(account: String, provider: String, team: String, key: String) throws -> Data? {
        try lock.withLock {
            let query = baseQuery(account: account, provider: provider, team: team, key: key)
            let (status, data) = api.copyData(query.merging([kSecReturnData: true]) { _, new in new })
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess else { throw provisioningKeychainError(status) }
            guard let data else { throw provisioningKeychainError(errSecDecode) }
            return data
        }
    }

    private func storedSession() throws -> AppleAccountSession? {
        guard let data = try read(account: "", provider: "engine", team: "", key: "session") else { return nil }
        return try JSONDecoder().decode(AppleAccountSession.self, from: data)
    }

    func restorableSession() throws -> AppleAccountSession? {
        try lock.withLock {
            let saved = try storedSession()
            if let saved, rejectedSessionIDs.contains(saved.account.id.uuidString) {
                // The phone may have locked between the request and Apple's reply.
                // Retry the deletion on an unlocked read without returning this token.
                _ = discardRejectedSession(saved.account.id)
                return nil
            }
            rejectedSessionIDs.removeAll()
            return saved
        }
    }

    /// Returns false if another login has already replaced this session.
    func discardRejectedSession(_ id: UUID) -> Bool {
        lock.withLock {
            do {
                if let saved = try storedSession() {
                    guard saved.account.id == id else { return false }
                    try remove(account: "", provider: "engine", team: "", key: "session")
                }
                rejectedSessionIDs.remove(id.uuidString)
            } catch {
                // Persist only the opaque handle so a relaunch can finish the deletion.
                rejectedSessionIDs.insert(id.uuidString)
            }
            return true
        }
    }

    func write(_ data: Data, account: String, provider: String, team: String, key: String) throws {
        try lock.withLock {
            let query = baseQuery(account: account, provider: provider, team: team, key: key)
            let attributes: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: accessibility]
            let status = api.update(query, attributes: attributes)
            if status == errSecSuccess { return }
            guard status == errSecItemNotFound else { throw provisioningKeychainError(status) }
            let addStatus = api.add(query.merging(attributes) { _, new in new })
            guard addStatus == errSecSuccess else { throw provisioningKeychainError(addStatus) }
        }
    }

    func remove(account: String, provider: String, team: String, key: String) throws {
        try lock.withLock {
            try checkDeletion(api.delete(baseQuery(account: account, provider: provider, team: team, key: key)))
        }
    }

    func removeAll(account: String) throws {
        try lock.withLock {
            let prefix = "v1|" + Self.component(Self.normalize(account)) + "|"
            for storedAccount in try api.matchingAccounts(service: serviceName, accountPrefix: prefix) {
                var query = serviceQuery
                query[kSecAttrAccount] = storedAccount
                try checkDeletion(api.delete(query))
            }
        }
    }

    /// Called before restoring credentials. A missing sandbox marker means Keychain
    /// items may belong to an earlier installation; the dedicated service is cleared.
    func prepareInstallation(markerURL: URL) throws {
        try lock.withLock {
            let fm = FileManager.default
            if fm.fileExists(atPath: markerURL.path),
               try Data(contentsOf: markerURL) == Self.markerContents { return }

            try checkDeletion(api.delete(serviceQuery))
            var directory = markerURL.deletingLastPathComponent()
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try directory.setResourceValues(attributes)
            var marker = markerURL
            do {
                try Self.markerContents.write(to: marker, options: [.atomic, .completeFileProtection])
                try marker.setResourceValues(attributes)
            } catch {
                // A partially created marker must not suppress cleanup on the next launch.
                try? fm.removeItem(at: marker)
                throw error
            }
        }
    }

    static func normalize(_ account: String) -> String {
        account.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func component(_ value: String) -> String {
        Data(value.utf8).base64EncodedString()
    }

    private var serviceQuery: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: serviceName, kSecUseDataProtectionKeychain: true]
    }

    private func baseQuery(account: String, provider: String, team: String, key: String) -> [CFString: Any] {
        var query = serviceQuery
        query[kSecAttrAccount] = "v1|" + [Self.normalize(account), provider, team, key].map(Self.component).joined(separator: "|")
        return query
    }

    private func checkDeletion(_ status: OSStatus) throws {
        guard status == errSecSuccess || status == errSecItemNotFound else { throw provisioningKeychainError(status) }
    }
}
