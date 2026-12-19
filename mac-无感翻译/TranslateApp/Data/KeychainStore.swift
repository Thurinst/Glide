import Foundation
import Security

/// API Key 安全存储：macOS Keychain（通用密码项）。
/// 迁移规则：旧值在 UserDefaults 时，读取即迁移到 Keychain 并回读验证，
/// 验证成功才清理旧值；迁移失败保留旧值继续可用，绝不因迁移丢 Key。

/// 读取结果三态：区分「确实不存在」与「读取失败」，禁止把失败当不存在。
enum SecretReadResult: Equatable {
    case found(String)
    case notFound
    case failed(Int32) // OSStatus
}

protocol SecretStore {
    func readResult(account: String) -> SecretReadResult
    @discardableResult func write(account: String, value: String) -> Bool
    @discardableResult func delete(account: String) -> Bool
}

extension SecretStore {
    /// 便利读取：仅在明确读到时返回值；失败与不存在都为 nil，
    /// 安全敏感路径必须用 readResult 区分。
    func read(account: String) -> String? {
        if case .found(let v) = readResult(account: account) { return v }
        return nil
    }
}

final class KeychainStore: SecretStore {
    static let shared = KeychainStore()
    private let service = "com.pudding.wuganfanyi"

    private func baseQuery(account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func readResult(account: String) -> SecretReadResult {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data,
                  let value = String(data: data, encoding: .utf8) else {
                return .failed(status)
            }
            return .found(value)
        case errSecItemNotFound:
            return .notFound
        default:
            return .failed(status)
        }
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

    /// 保存结果：严格区分写入失败、回读不一致已回滚、回滚失败。
    enum SaveResult: Equatable {
        case success
        /// 写入未成功，原凭据未被覆盖。
        case writeFailed
        /// 写入后回读不一致，已恢复原凭据。
        case readbackMismatchRolledBack
        /// 回读不一致且恢复原凭据失败：不能声称原凭据保留，必须明确报告。
        case readbackMismatchRollbackFailed
        /// 保存前读取旧凭据失败：拒绝覆盖，原凭据未被修改。
        case readFailed
    }

    /// 保存新凭据：先保留原凭据，写入后回读一致才成功；
    /// 回读不一致尝试恢复原凭据。绝不先删后写，绝不回退明文存储。
    static func save(account: String, value: String, store: SecretStore) -> SaveResult {
        // 保存前必须明确旧凭据状态；读取失败直接终止，绝不当作不存在
        let old: String?
        switch store.readResult(account: account) {
        case .found(let v): old = v
        case .notFound: old = nil
        case .failed: return .readFailed
        }
        if value.isEmpty {
            // 清除：删除并验证明确不存在；失败时原凭据仍在
            return (store.delete(account: account)
                    && store.readResult(account: account) == .notFound)
                ? .success : .writeFailed
        }
        guard store.write(account: account, value: value) else {
            return .writeFailed
        }
        if store.readResult(account: account) == .found(value) {
            return .success
        }
        // 回读不一致：原凭据可能已被覆盖，尝试恢复
        if let old {
            if store.write(account: account, value: old),
               store.readResult(account: account) == .found(old) {
                return .readbackMismatchRolledBack
            }
            return .readbackMismatchRollbackFailed
        }
        // 明确原本无凭据：删除刚写入的值并验证空状态
        if store.delete(account: account),
           store.readResult(account: account) == .notFound {
            return .readbackMismatchRolledBack
        }
        return .readbackMismatchRollbackFailed
    }

    /// 把 legacy 值迁入安全存储：写入后回读一致才算成功；
    /// 成功返回 .migrated（调用方再清旧值），失败保留旧值。
    static func migrate(account: String, legacyValue: String?,
                        store: SecretStore) -> Result {
        switch store.readResult(account: account) {
        case .found(let existing) where !existing.isEmpty:
            return .alreadyInKeychain
        case .failed:
            return .migrationFailedKeptLegacy
        default:
            break
        }
        guard let legacyValue, !legacyValue.isEmpty else { return .empty }
        // save 含回读验证与失败回滚；迁移失败时旧明文由调用方保留
        return save(account: account, value: legacyValue, store: store) == .success
            ? .migrated : .migrationFailedKeptLegacy
    }
}
