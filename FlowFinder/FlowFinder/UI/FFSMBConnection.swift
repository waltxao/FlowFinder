import Foundation
import Security

// MARK: - SMB 连接持久化（批次 1 B1-08）

struct FFSavedSMBConnection: Codable, Equatable {
    let url: String
    let mountPoint: String?
    let volumeName: String
}

// MARK: - SMB 凭据存储（P0-4：密码只进钥匙串，绝不进 UserDefaults / 日志）

/// 可注入的凭据存储抽象：生产走真钥匙串，单测注入内存实现。
protocol FFSMBCredentialStoring {
    @discardableResult
    func save(password: String, account: String) -> Bool
    func load(account: String) -> String?
    func delete(account: String)
}

/// P0-4：SMB 密码独立存 macOS Keychain（`kSecClassGenericPassword`）。
/// - service 固定 `com.flowfinder.native.smb`
/// - account 为连接唯一键 `user@host/share`
/// - 明文只允许在「真正发起挂载请求」的那一刻被读取并拼进本次挂载 URL。
struct FFSMBCredentialStore: FFSMBCredentialStoring {
    static let service = "com.flowfinder.native.smb"
    static let shared = FFSMBCredentialStore()

    static func account(user: String, host: String, share: String) -> String {
        "\(user)@\(host)/\(share)"
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
        ]
    }

    @discardableResult
    func save(password: String, account: String) -> Bool {
        guard !password.isEmpty, !account.isEmpty else { return false }
        let query = baseQuery(account: account)
        let update = SecItemUpdate(query as CFDictionary,
            [kSecValueData as String: Data(password.utf8)] as CFDictionary)
        guard update == errSecItemNotFound else { return update == errSecSuccess }
        var add = query
        add[kSecValueData as String] = Data(password.utf8)
        // 不随 iCloud 钥匙串同步，密码只留在本机。
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let updates: [String: Any] = [kSecValueData as String: Data(password.utf8)]
            return SecItemUpdate(query as CFDictionary, updates as CFDictionary) == errSecSuccess
        }
        return status == errSecSuccess
    }

    func load(account: String) -> String? {
        guard !account.isEmpty else { return nil }
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func delete(account: String) {
        guard !account.isEmpty else { return }
        SecItemDelete(baseQuery(account: account) as CFDictionary)
    }
}

enum FFSMBConnectionStore {

    static let storageKey = "saved_smb_connections"

    /// 加载持久化列表。
    /// P0-4：旧版本的 UserDefaults 里存的是 `smb://domain;user:password@host/share`。
    /// 加载时把遗留明文密码迁移进钥匙串，并把 UserDefaults 中正在存的 JSON 改写为去密码版本。
    static func load(defaults: UserDefaults = .standard,
                     credentials: FFSMBCredentialStoring = FFSMBCredentialStore.shared) -> [FFSavedSMBConnection] {
        guard let data = defaults.data(forKey: storageKey),
              let list = try? JSONDecoder().decode([FFSavedSMBConnection].self, from: data) else {
            return []
        }
        var sanitized: [FFSavedSMBConnection] = []
        sanitized.reserveCapacity(list.count)
        var didMigrate = false
        let groups = Dictionary(grouping: list.compactMap { FFSMBURL.parse($0.url) }, by: \.legacyAccount)
        for item in list {
            if let p = FFSMBURL.parse(item.url), p.password == nil, !p.user.isEmpty,
               credentials.load(account: p.credentialAccount) == nil,
               let legacy = credentials.load(account: p.legacyAccount) {
                if groups[p.legacyAccount]?.count == 1,
                   credentials.save(password: legacy, account: p.credentialAccount) {
                    credentials.delete(account: p.legacyAccount)
                } else {
                    reportUnavailable()
                }
            }
            guard let parts = FFSMBURL.parse(item.url), parts.sanitizedURL != item.url else {
                sanitized.append(item)
                continue
            }
            if let password = parts.password, !password.isEmpty, !parts.user.isEmpty {
                if !credentials.save(password: password, account: parts.credentialAccount) { reportUnavailable() }
            }
            sanitized.append(FFSavedSMBConnection(
                url: parts.sanitizedURL,
                mountPoint: item.mountPoint,
                volumeName: item.volumeName
            ))
            didMigrate = true
        }
        if didMigrate, let newData = try? JSONEncoder().encode(sanitized) {
            defaults.set(newData, forKey: storageKey)
        }
        return sanitized
    }

    /// 保存连接。P0-4：持久化结构里永远只写去密码 URL；URL 内嵌的密码在保存前被提取写入钥匙串。
    private static func reportUnavailable() {
        DispatchQueue.main.async {
            FFGlassToast.show(kind: .warning, title: "无法恢复网络盘连接信息",
                              message: "请分别重新输入连接信息并保存。", scope: .window)
        }
    }

    @discardableResult
    static func save(_ connection: FFSavedSMBConnection,
                     defaults: UserDefaults = .standard,
                     credentials: FFSMBCredentialStoring = FFSMBCredentialStore.shared) -> Bool {
        let stored = load(defaults: defaults, credentials: credentials)
        guard FFSMBURL.parse(connection.url) != nil else { return false }
        var toStore = connection
        if let parts = FFSMBURL.parse(connection.url), parts.sanitizedURL != connection.url {
            if let password = parts.password, !password.isEmpty, !parts.user.isEmpty {
                guard credentials.save(password: password, account: parts.credentialAccount) else { return false }
            }
            toStore = FFSavedSMBConnection(
                url: parts.sanitizedURL,
                mountPoint: connection.mountPoint,
                volumeName: connection.volumeName
            )
        }
        var list = stored.filter { $0.url != toStore.url }
        list.append(toStore)
        guard let data = try? JSONEncoder().encode(list) else { return false }
        defaults.set(data, forKey: storageKey)
        return true
    }

    /// 移除连接，同时删除它在钥匙串里的密码条目。
    static func remove(url: String,
                       defaults: UserDefaults = .standard,
                       credentials: FFSMBCredentialStoring = FFSMBCredentialStore.shared) {
        let all = load(defaults: defaults, credentials: credentials)
        let target = FFSMBURL.parse(url)?.sanitizedURL ?? url
        for item in all where item.url == target {
            if let parts = FFSMBURL.parse(item.url), !parts.user.isEmpty {
                credentials.delete(account: parts.credentialAccount)
            }
        }
        let list = all.filter { $0.url != target }
        guard let data = try? JSONEncoder().encode(list) else { return }
        defaults.set(data, forKey: storageKey)
    }

    /// P0-4：只在真正发起挂载请求时调用——用持久化的去密码 URL 作为键，从钥匙串临时取出密码，
    /// 在内存中拼出这一次的挂载 URL。返回值绝不得写入 UserDefaults / 日志。
    static func mountURLString(for saved: FFSavedSMBConnection,
                               credentials: FFSMBCredentialStoring = FFSMBCredentialStore.shared) -> String {
        let stored = saved.url
        guard let parts = FFSMBURL.parse(stored),
              parts.password == nil,
              !parts.user.isEmpty else {
            // 已带内嵌密码的临时串或无法解析：原样交给挂载接口。
            return stored
        }
        guard let password = credentials.load(account: parts.credentialAccount),
              let authenticated = FFSMBURL.injecting(password: password, into: parts.sanitizedURL) else {
            // 钥匙串里没有该连接的密码（例如匿名共享）：按去密码 URL 挂载。
            return parts.sanitizedURL
        }
        return authenticated
    }
}

// MARK: - SMB URL 组装（B1-07 默认域）

enum FFSMBURL {

    /// 从 SMB URL 拆出的身份片段（P0-4）。
    struct Parsed: Equatable {
        /// 不含 domain 前缀的用户名（已做百分号解码）。
        let user: String
        /// 仅当 URL 内嵌了非空密码时存在（已解码）；只用于迁移或本次挂载，不得持久化。
        let password: String?
        let host: String
        let share: String
        /// 同一连接在钥匙串里的唯一 account：`user@host/share`。
        var legacyAccount: String { FFSMBCredentialStore.account(user: user, host: host, share: share) }
        var credentialAccount: String { "v2:" + sanitizedURL }
        /// 去掉 userinfo 中 `:password` 之后、可安全写入 UserDefaults 的 URL 串。
        let sanitizedURL: String
    }

    /// `smb://domain;user:password@host:port/share`；无域时退回 `smb://user@host`。
    static func build(server: String,
                      port: String = "",
                      share: String = "",
                      user: String = "",
                      password: String = "",
                      domain: String = "") -> URL? {
        guard !server.isEmpty else { return nil }
        var urlString = "smb://"

        let trimmedDomain = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUser = user.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDomain.isEmpty {
            urlString += trimmedDomain.addingPercentEncoding(withAllowedCharacters: .urlUserAllowed) ?? trimmedDomain
            urlString += ";"
            urlString += trimmedUser.addingPercentEncoding(withAllowedCharacters: .urlUserAllowed) ?? trimmedUser
        } else if !trimmedUser.isEmpty {
            urlString += trimmedUser.addingPercentEncoding(withAllowedCharacters: .urlUserAllowed) ?? trimmedUser
        }

        if !trimmedUser.isEmpty && !password.isEmpty {
            urlString += ":" + (password.addingPercentEncoding(withAllowedCharacters: .urlPasswordAllowed) ?? password)
        }
        if !trimmedUser.isEmpty || !trimmedDomain.isEmpty {
            urlString += "@"
        }

        urlString += server
        if !port.isEmpty { urlString += ":" + port }
        if !share.isEmpty {
            urlString += "/" + (share.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? share)
        }
        return URL(string: urlString)
    }

    /// 解析 URL 的 authority / userinfo / path，不跟随任何网络行为（纯字符串）。
    static func parse(_ urlString: String) -> Parsed? {
        guard let schemeRange = urlString.range(of: "://") else { return nil }
        let afterScheme = urlString[schemeRange.upperBound...]
        let authorityEnd = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? afterScheme.endIndex
        let authority = afterScheme[afterScheme.startIndex..<authorityEnd]
        let tail = afterScheme[authorityEnd...]

        var hostPort = String(authority)
        var hasUserinfo = false
        var userinfoOut = ""
        var rawUserPart = ""
        var password: String?
        if let at = authority.lastIndex(of: "@") {
            hasUserinfo = true
            var userinfo = String(authority[authority.startIndex..<at])
            hostPort = String(authority[authority.index(after: at)...])
            if let colon = userinfo.firstIndex(of: ":") {
                let rawPassword = String(userinfo[userinfo.index(after: colon)...])
                let decoded = rawPassword.removingPercentEncoding ?? rawPassword
                password = decoded.isEmpty ? nil : decoded
                userinfo = String(userinfo[userinfo.startIndex..<colon])
            }
            userinfoOut = userinfo
            rawUserPart = userinfo
            if let semi = rawUserPart.lastIndex(of: ";") {
                rawUserPart = String(rawUserPart[rawUserPart.index(after: semi)...])
            }
        }
        let user = rawUserPart.removingPercentEncoding ?? rawUserPart

        var host = hostPort
        if host.hasPrefix("[") {
            if let close = host.firstIndex(of: "]") { host = String(host[...close]) }
        } else if let colon = host.lastIndex(of: ":"),
                  host[host.index(after: colon)...].allSatisfy({ $0.isNumber }) {
            host = String(host[..<colon])
        }

        let tailString = String(tail)
        let withoutQuery = tailString.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let pathOnly = withoutQuery.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let shareRaw = pathOnly.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let share = shareRaw.removingPercentEncoding ?? shareRaw

        let sanitizedURL: String
        if hasUserinfo {
            let prefix = urlString[urlString.startIndex..<schemeRange.upperBound]
            sanitizedURL = String(prefix) + userinfoOut + "@" + hostPort + String(tail)
        } else {
            sanitizedURL = urlString
        }
        return Parsed(user: user, password: password, host: host, share: share, sanitizedURL: sanitizedURL)
    }

    /// 在真正发起挂载前，把刚从钥匙串取出的密码临时编码回 URL（只存在于本次调用的内存中）。
    static func injecting(password: String, into sanitizedURL: String) -> String? {
        guard !password.isEmpty, let schemeRange = sanitizedURL.range(of: "://") else { return nil }
        let afterScheme = sanitizedURL[schemeRange.upperBound...]
        let authorityEnd = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? afterScheme.endIndex
        let authority = afterScheme[afterScheme.startIndex..<authorityEnd]
        guard let at = authority.lastIndex(of: "@") else { return nil }
        let encoded = password.addingPercentEncoding(withAllowedCharacters: .urlPasswordAllowed) ?? password
        let prefix = sanitizedURL[sanitizedURL.startIndex..<schemeRange.upperBound]
        let userinfo = authority[authority.startIndex..<at]
        let hostPort = authority[authority.index(after: at)...]
        let tail = afterScheme[authorityEnd...]
        return String(prefix) + String(userinfo) + ":" + encoded + "@" + String(hostPort) + String(tail)
    }
}

// MARK: - 状态栏文案

enum FFSMBStatusText {
    static func reconnecting(volume: String, attempt: Int, max: Int) -> String {
        "正在重连「\(volume)」（\(attempt)/\(max)）"
    }
    static func reconnected(volume: String) -> String { "「\(volume)」已重新连接" }
    static func failed(volume: String) -> String { "「\(volume)」重连失败" }
}
