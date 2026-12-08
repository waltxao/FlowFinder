import Foundation
import Security

// MARK: - v0.8.1 Phase 5 · Task 5.3 · macOS 钥匙串安全读写
//
// 红线（PLAN 第 0 节第 12 条 / 模块 F）：第三方 AI 的 API Key **只能**进 Keychain，
// 严禁写 UserDefaults / JSON / 日志。本文件是唯一出口：
// - 业务侧只拿到 `load() -> String?`，拿不到也不需要知道存储细节；
// - 测试用 `FFSecretStoring` 注入内存实现，绝不把真实 key 写进测试宿主；
// - 错误一律由 `FFKeychainError.localizedMessage` 翻成中文，不把 OSStatus 裸抛给用户。

/// 钥匙串读写失败原因。
enum FFKeychainError: Error, Equatable {
    /// SecItem* 返回的非 errSecSuccess 状态码。
    case osStatus(OSStatus)
    /// 存进去的不是 UTF-8 文本（理论上不该发生）。
    case unreadableData

    var localizedMessage: String {
        switch self {
        case .unreadableData:
            return "钥匙串里保存的不是可读文本，已忽略；请重新填写一次 API Key。"
        case .osStatus(let status):
            switch status {
            case errSecAuthFailed, errSecInteractionNotAllowed:
                return "系统拒绝了钥匙串访问（\(status)）。请到「钥匙串访问」里允许 FlowFinder 读取这条密码，或重新填写一次 API Key。"
            case errSecMissingEntitlement:
                return "当前运行方式没有钥匙串权限（\(status)）。请用从「访达」正常打开的 FlowFinder 保存 API Key。"
            case errSecDecode, errSecParam:
                return "钥匙串条目格式异常（\(status)）。请重新填写一次 API Key。"
            case errSecDuplicateItem:
                return "钥匙串里已存在同名条目（\(status)）。请先清除再保存。"
            default:
                let detail = (SecCopyErrorMessageString(status, nil) as String?) ?? ""
                return detail.isEmpty
                    ? "钥匙串操作失败（错误码 \(status)）。"
                    : "钥匙串操作失败：\(detail)（\(status)）。"
            }
        }
    }
}

/// 密钥存储抽象：真实实现走 Keychain，测试注入内存实现。
protocol FFSecretStoring {
    func save(_ secret: String) throws
    func load() -> String?
    func delete() throws
    /// 是否已保存过（只看存在性，不把明文读出来）。
    var hasSecret: Bool { get }
}

/// 内存实现：只在测试与预览里用，进程结束即消失。
final class FFInMemorySecretStore: FFSecretStoring {
    private(set) var stored: String?

    init(seed: String? = nil) {
        stored = seed
    }

    func save(_ secret: String) throws {
        stored = secret.isEmpty ? nil : secret
    }

    func load() -> String? { stored }

    func delete() throws { stored = nil }

    var hasSecret: Bool { !(stored ?? "").isEmpty }
}

/// 真钥匙串实现（`kSecClassGenericPassword`）。
enum FFKeychainStore {
    /// 服务名：所有 FlowFinder AI key 共用一条 generic password。
    static let defaultService = "com.flowfinder.ai.apikey"
    /// 账号名：provider 不参与 key 名，换服务商时同一把 key 位置不变，免得残留多条。
    static let defaultAccount = "third_party_provider"

    /// 基础查询（不含 value / return 标志，便于组合）。
    static func baseQuery(service: String = defaultService,
                          account: String = defaultAccount) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// 保存（覆盖式）：空串等价于删除，避免留下空条目。
    static func save(apiKey: String, service: String = defaultService) throws {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try delete(service: service)
            return
        }
        let query = baseQuery(service: service)
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = Data(trimmed.utf8)
        // ThisDeviceOnly：不随 iCloud 钥匙串同步，避免密钥离开本机。
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw FFKeychainError.osStatus(status) }
    }

    /// 读出明文（只有真正要发请求的那一刻才调用）。
    static func load(service: String = defaultService) -> String? {
        var query = baseQuery(service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(service: String = defaultService) throws {
        let status = SecItemDelete(baseQuery(service: service) as CFDictionary)
        // 本来就没有这条不算失败。
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw FFKeychainError.osStatus(status)
        }
    }

    // MARK: - N07（2026-12-02）· 多账号条目（SFTP 等非 AI 凭据复用同一套读写）

    /// 按 service + account 存一条 generic password。返回是否成功（不抛错，
    /// 因为挂载流程里凭据只是「记住密码」的可选项，失败不该中断连接）。
    @discardableResult
    static func saveValue(_ value: String, service: String, account: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            deleteValue(service: service, account: account)
            return true
        }
        let query = baseQuery(service: service, account: account)
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = Data(trimmed.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func loadValue(service: String, account: String) -> String? {
        var query = baseQuery(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func deleteValue(service: String, account: String) {
        SecItemDelete(baseQuery(service: service, account: account) as CFDictionary)
    }

    /// 是否已保存过（设置卡片用它显示「已保存在钥匙串」）。
    static func hasKey(service: String = defaultService) -> Bool {
        var query = baseQuery(service: service)
        query[kSecReturnData as String] = false
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }
}

/// 生产环境用的存储单例（视图与路由器都从这里取，避免各拿一份）。
final class FFSecretStoreBox {
    static let shared = FFSecretStoreBox()

    /// 默认走真钥匙串；测试可换成内存实现。
    var store: FFSecretStoring = FFKeychainBackedStore()

    private init() {}
}

/// `FFKeychainStore` 的实例封装，满足 `FFSecretStoring`。
struct FFKeychainBackedStore: FFSecretStoring {
    let service: String

    init(service: String = FFKeychainStore.defaultService) {
        self.service = service
    }

    func save(_ secret: String) throws { try FFKeychainStore.save(apiKey: secret, service: service) }
    func load() -> String? { FFKeychainStore.load(service: service) }
    func delete() throws { try FFKeychainStore.delete(service: service) }
    var hasSecret: Bool { FFKeychainStore.hasKey(service: service) }
}

/// 设置卡片与路由器共用的便捷入口（永远不缓存明文）。
enum FFAPIKeyCenter {
    static var store: FFSecretStoring {
        get { FFSecretStoreBox.shared.store }
        set { FFSecretStoreBox.shared.store = newValue }
    }

    static var hasKey: Bool { store.hasSecret }

    /// 保存后立即把明文从入参作用域里丢掉，调用方不该再持有它。
    static func save(_ key: String) throws { try store.save(key) }

    static func clear() throws { try store.delete() }

    static func load() -> String? { store.load() }
}
