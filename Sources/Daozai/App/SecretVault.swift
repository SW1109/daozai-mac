import Foundation
import Security

/// 凭据保险箱底层存储接口，便于单元测试隔离系统登录钥匙串。
protocol SecretVaultBackend: Sendable {
    func readVaultData() -> (status: OSStatus, data: Data?)
    func writeVaultData(_ data: Data) -> OSStatus
    func readLegacy(service: String, account: String) -> String?
    func deleteLegacy(service: String, account: String)
}

/// 系统登录钥匙串后端：全应用所有凭据共用唯一一条记录，更新时优先原地覆盖以保留「始终允许」访问权限。
struct KeychainVaultBackend: SecretVaultBackend {
    static let vaultService = "io.github.daozai.mac.vault"
    static let vaultAccount = "secrets"
    static let vaultLabel = "岛仔凭据保险箱"

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.vaultService,
            kSecAttrAccount as String: Self.vaultAccount,
        ]
    }

    func readVaultData() -> (status: OSStatus, data: Data?) {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return (status, result as? Data)
    }

    func writeVaultData(_ data: Data) -> OSStatus {
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrLabel as String: Self.vaultLabel,
        ]
        // 先尝试原地更新，保留用户在钥匙串中勾选的「始终允许」授权记录，避免先删后增破坏访问控制列表。
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus != errSecItemNotFound {
            return updateStatus
        }
        var item = baseQuery
        item[kSecValueData as String] = data
        item[kSecAttrLabel as String] = Self.vaultLabel
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(item as CFDictionary, nil)
    }

    func readLegacy(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func deleteLegacy(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// 统一凭据保险箱：全应用所有敏感凭据（AI 额度、邮箱授权码、和风天气 Key）合并存储在单条钥匙串记录里，
/// 配合进程内线程安全内存缓存与并发锁，无论连接多少个账号也至多触发一次授权弹窗。
final class SecretVault: @unchecked Sendable {
    static let shared = SecretVault(backend: KeychainVaultBackend())

    private let backend: SecretVaultBackend
    private let lock = NSLock()
    private var loaded = false
    private var entries: [String: String] = [:]
    private var checkedLegacy: Set<String> = []

    init(backend: SecretVaultBackend) {
        self.backend = backend
    }

    func load(key: String, legacyService: String? = nil, legacyAccount: String? = nil) -> String? {
        lock.lock()
        defer { lock.unlock() }

        guard ensureLoadedLocked() == errSecSuccess else { return nil }
        if let value = entries[key] {
            return value
        }

        guard let legacyService, let legacyAccount, !checkedLegacy.contains(key) else {
            return nil
        }
        checkedLegacy.insert(key)
        guard let legacy = backend.readLegacy(service: legacyService, account: legacyAccount), !legacy.isEmpty else {
            return nil
        }

        // 平滑迁入统一保险箱并清理旧分散条目，后续读取与更新均不再产生额外钥匙串条目。
        entries[key] = legacy
        if persistLocked() == errSecSuccess {
            backend.deleteLegacy(service: legacyService, account: legacyAccount)
        }
        return legacy
    }

    @discardableResult
    func save(_ value: String, for key: String, legacyService: String? = nil, legacyAccount: String? = nil) -> OSStatus {
        lock.lock()
        defer { lock.unlock() }

        let loadStatus = ensureLoadedLocked()
        guard loadStatus == errSecSuccess else { return loadStatus }

        let previous = entries[key]
        entries[key] = value
        let status = persistLocked()
        guard status == errSecSuccess else {
            if let previous {
                entries[key] = previous
            } else {
                entries.removeValue(forKey: key)
            }
            return status
        }

        checkedLegacy.insert(key)
        if let legacyService, let legacyAccount {
            backend.deleteLegacy(service: legacyService, account: legacyAccount)
        }
        return errSecSuccess
    }

    func delete(key: String, legacyService: String? = nil, legacyAccount: String? = nil) {
        lock.lock()
        defer { lock.unlock() }

        if ensureLoadedLocked() == errSecSuccess, entries.removeValue(forKey: key) != nil {
            _ = persistLocked()
        }
        checkedLegacy.remove(key)
        if let legacyService, let legacyAccount {
            backend.deleteLegacy(service: legacyService, account: legacyAccount)
        }
    }

    private func ensureLoadedLocked() -> OSStatus {
        if loaded { return errSecSuccess }
        let (status, data) = backend.readVaultData()
        switch status {
        case errSecSuccess:
            guard let data, let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
                return errSecDecode
            }
            entries = decoded
            loaded = true
            return errSecSuccess
        case errSecItemNotFound:
            entries = [:]
            loaded = true
            return errSecSuccess
        default:
            // 被用户拒绝或临时锁定等错误保持 loaded = false，避免空字典误覆盖已有凭据。
            return status
        }
    }

    private func persistLocked() -> OSStatus {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(entries) else { return errSecParam }
        return backend.writeVaultData(data)
    }
}
