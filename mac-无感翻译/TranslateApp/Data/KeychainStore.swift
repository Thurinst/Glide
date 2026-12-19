import Foundation
import Security

/// API Key 安全存储：macOS Keychain（通用密码项）。
/// 迁移规则：旧值在 UserDefaults 时，读取即迁移到 Keychain 并回读验证，
/// 验证成功才清理旧值；迁移失败保留旧值继续可用，绝不因迁移丢 Key。

protocol SecretStore {
    func read(account: String) -> String?
    @discardableResult func write(account: String, value: String) -> Bool
    @discardableResult func delete(account: String) -> Bool
}

final class KeychainStore: SecretStore {
    static let shared = KeychainStore()
    private let service = "com.pudding.wuganfanyi"

    private func baseQuery(account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func read(account: String) -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    func write(account: String, value: String) -> Bool {
        if value.isEmpty { return delete(account: account) }
        let data = Data(value.utf8)
        let status = SecItemUpdate(baseQuery(account: account) as CFDictionary,
                                   [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        if status == errSecItemNotFound {
            var attrs = baseQuery(account: account)
            attrs[kSecValueData as String] = data
            attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    @discardableResult
    func delete(account: String) -> Bool {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

enum SecretMigration {
    enum Result: Equatable {
        case alreadyInKeychain
        case migrated
        case migrationFailedKeptLegacy
        case empty
    }

    /// 保存新凭据：只写安全存储并回读验证；失败返回 false，
    /// 调用方必须提示用户，且不得回退明文存储、不得动原有凭据。
    static func save(account: String, value: String, store: SecretStore) -> Bool {
        if value.isEmpty {
            return store.delete(account: account) && store.read(account: account) == nil
        }
        return store.write(account: account, value: value)
            && store.read(account: account) == value
    }

    /// 把 legacy 值迁入安全存储：写入后回读一致才算成功；
    /// 成功返回 .migrated（调用方再清旧值），失败保留旧值。
    static func migrate(account: String, legacyValue: String?,
                        store: SecretStore) -> Result {
        if let existing = store.read(account: account), !existing.isEmpty {
            return .alreadyInKeychain
        }
        guard let legacyValue, !legacyValue.isEmpty else { return .empty }
        guard store.write(account: account, value: legacyValue),
              store.read(account: account) == legacyValue else {
            return .migrationFailedKeptLegacy
        }
        return .migrated
    }
}
