import Foundation
import AppKit

// MARK: - N07（2026-12-02）· 网络四协议统一挂载
//
// 为什么重做：`ConnectServerProtocol.isSupported` 此前硬编码 `self == .smb`，
// FTP / SFTP / WebDAV 三个分段点了只会把输入框变灰。macOS 自带 NetFS 处理器
// （`/System/Library/Filesystems/{smbfs,ftp,webdav}.fs` + NetFSPlugins），
// 三种协议都能走同一条 `NetFSMountURLSync` 通路，没有理由只放行 SMB。
// SFTP 系统没有 NetFS 处理器，只能交给 sshfs（FUSE）；未安装时如实说明，
// 不假装能连——否则用户会拿到一个永远转圈的挂载。

// MARK: - 挂载实现种类

enum FFNetworkMountKind: String, Equatable {
    /// 系统 NetFS 处理器（SMB / FTP / WebDAV）。
    case netfs
    /// sshfs（FUSE）用户态挂载（SFTP）。
    case sshfs
}

// MARK: - 协议能力

/// 四协议的 URL 组装与可用性判定。
enum FFRemoteProtocol: String, CaseIterable, Equatable {
    case smb
    case ftp
    case sftp
    case webdav

    var title: String {
        switch self {
        case .smb: return "SMB"
        case .ftp: return "FTP"
        case .sftp: return "SFTP"
        case .webdav: return "WebDAV"
        }
    }

    var defaultPort: String {
        switch self {
        case .smb: return "445"
        case .ftp: return "21"
        case .sftp: return "22"
        case .webdav: return "443"
        }
    }

    var mountKind: FFNetworkMountKind {
        self == .sftp ? .sshfs : .netfs
    }

    /// WebDAV 走 https；端口填 80 时降级成 http（自建 NAS 常见）。
    func scheme(port: String) -> String {
        switch self {
        case .smb: return "smb"
        case .ftp: return "ftp"
        case .sftp: return "sftp"
        case .webdav: return port == "80" ? "http" : "https"
        }
    }

    /// 后端是否就绪：NetFS 处理器随系统自带；SFTP 需要 sshfs。
    var isSupported: Bool {
        switch mountKind {
        case .netfs: return true
        case .sshfs: return FFSSHFS.isAvailable
        }
    }

    /// 后端缺失时把话说破（点名协议 + 给出可执行的下一步）。
    var unsupportedNotice: String? {
        guard !isSupported else { return nil }
        switch mountKind {
        case .netfs:
            return "\(title) 需要系统 NetFS 处理器，当前系统缺少对应组件。"
        case .sshfs:
            return "\(title) 需要 sshfs（FUSE）才能挂载为磁盘。请先安装：brew install --cask macfuse && brew install sshfs"
        }
    }

    /// 挂载用 URL。SMB 需要 `domain;user:pass@host`，其余协议是 `scheme://user:pass@host:port/path`。
    func mountURL(server: String,
                  port: String,
                  share: String,
                  user: String,
                  password: String,
                  domain: String) -> URL? {
        if self == .smb {
            return FFSMBURL.build(server: server, port: port, share: share,
                                  user: user, password: password, domain: domain)
        }
        return FFRemoteURL.build(protocol: self, server: server, port: port, share: share,
                                 user: user, password: password)
    }

    /// 界面上「共享名 / 路径」这一栏该怎么称呼。
    var pathFieldTitle: String {
        switch self {
        case .smb: return "共享名"
        case .ftp, .sftp: return "远端路径"
        case .webdav: return "路径"
        }
    }

    var pathFieldPlaceholder: String {
        switch self {
        case .smb: return "可选"
        case .ftp: return "可选（默认 /）"
        case .sftp: return "可选（默认 home）"
        case .webdav: return "可选（如 /dav）"
        }
    }
}

// MARK: - 通用 URL 组装

enum FFRemoteURL {

    /// `scheme://user:pass@host:port/path`；无用户名时不留 `@`，无密码时不留 `:`。
    static func build(protocol proto: FFRemoteProtocol,
                      server: String,
                      port: String = "",
                      share: String = "",
                      user: String = "",
                      password: String = "") -> URL? {
        let trimmedServer = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedServer.isEmpty else { return nil }
        let trimmedPort = port.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUser = user.trimmingCharacters(in: .whitespacesAndNewlines)

        var urlString = proto.scheme(port: trimmedPort) + "://"
        if !trimmedUser.isEmpty {
            urlString += trimmedUser.addingPercentEncoding(withAllowedCharacters: .urlUserAllowed) ?? trimmedUser
            if !password.isEmpty {
                urlString += ":" + (password.addingPercentEncoding(withAllowedCharacters: .urlPasswordAllowed) ?? password)
            }
            urlString += "@"
        }
        urlString += trimmedServer
        if !trimmedPort.isEmpty { urlString += ":" + trimmedPort }

        let trimmedShare = share.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedShare.isEmpty {
            let normalized = trimmedShare.hasPrefix("/") ? String(trimmedShare.dropFirst()) : trimmedShare
            if !normalized.isEmpty {
                urlString += "/" + (normalized.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? normalized)
            }
        }
        return URL(string: urlString)
    }

    /// 展示用地址（隐去密码），用于列表与错误提示。
    static func displayURL(protocol proto: FFRemoteProtocol,
                           server: String,
                           port: String = "",
                           share: String = "",
                           user: String = "") -> String {
        build(protocol: proto, server: server, port: port, share: share, user: user)?.absoluteString
            ?? "\(proto.title) \(server)"
    }
}

// MARK: - sshfs 可用性

enum FFSSHFS {

    /// 常见安装位置（Apple Silicon / Intel / MacPorts）。
    static let candidatePaths = [
        "/opt/homebrew/bin/sshfs",
        "/usr/local/bin/sshfs",
        "/opt/local/bin/sshfs",
    ]

    /// 测试可注入：`nil` 时按磁盘探测。
    static var availabilityOverride: Bool?

    static var isAvailable: Bool {
        if let override = availabilityOverride { return override }
        return executablePath != nil
    }

    static var executablePath: String? {
        candidatePaths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// SFTP 挂载点根目录：放用户目录，避免向 /Volumes 提权。
    static var mountRoot: String {
        let base = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Application Support/FlowFinder/mounts")
        try? FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
        return base
    }

    /// 挂载点：按 `user@host:port/路径` 派生稳定目录名。
    static func mountPoint(user: String, server: String, port: String, remotePath: String) -> String {
        let raw = "\(user.isEmpty ? "anonymous" : user)@\(server):\(port)\(remotePath)"
        let sanitized = raw.map { ch -> Character in
            ch.isLetter || ch.isNumber ? ch : "-"
        }
        let name = String(sanitized).prefix(80)
        return (mountRoot as NSString).appendingPathComponent(String(name))
    }

    /// sshfs 参数：`-o password_stdin` 让密码走 stdin，不落到命令行参数（ps 可见）。
    static func arguments(remote: String, mountPoint: String, volumeName: String) -> [String] {
        [
            remote,
            mountPoint,
            "-o", "password_stdin",
            "-o", "reconnect",
            "-o", "ServerAliveInterval=15",
            "-o", "ServerAliveCountMax=3",
            "-o", "defer_permissions",
            "-o", "idmap=user",
            "-o", "volname=\(volumeName)",
        ]
    }
}

// MARK: - SFTP 凭据（钥匙串）

/// SFTP 密码只进钥匙串，绝不写 UserDefaults / JSON / 日志。
enum FFSFTPCredentialStore {

    static let service = "com.flowfinder.sftp"

    static func account(user: String, server: String, port: String) -> String {
        "\(user.isEmpty ? "anonymous" : user)@\(server):\(port)"
    }

    static func save(password: String, user: String, server: String, port: String) -> Bool {
        guard !password.isEmpty else { return true }
        return FFKeychainStore.saveValue(password,
                                         service: service,
                                         account: account(user: user, server: server, port: port))
    }

    static func load(user: String, server: String, port: String) -> String? {
        FFKeychainStore.loadValue(service: service,
                                  account: account(user: user, server: server, port: port))
    }

    static func delete(user: String, server: String, port: String) {
        FFKeychainStore.deleteValue(service: service,
                                    account: account(user: user, server: server, port: port))
    }
}

// MARK: - 统一挂载服务

/// 四协议挂载入口：NetFS 三种走 `SMBBridge`，SFTP 走 sshfs，共用 3 次 2s/5s/10s 退避。
final class FFNetworkMountService {

    static let shared = FFNetworkMountService()

    /// 重试次数与退避（与 SMBBridge 一致，测试据此断言）。
    static let maxAttempts = 3
    static let retryDelays: [TimeInterval] = [2.0, 5.0, 10.0]

    private init() {}

    /// 一次挂载请求的全部输入（脱离对话框可测）。
    struct Request: Equatable {
        var `protocol`: FFRemoteProtocol
        var server: String
        var port: String
        var share: String
        var user: String
        var password: String
        var domain: String
        /// 勾了「记住密码」才把 SFTP 凭据写进钥匙串；其余协议由系统凭据管理。
        var rememberPassword: Bool = false

        var mountURL: URL? {
            `protocol`.mountURL(server: server, port: port, share: share,
                                user: user, password: password, domain: domain)
        }

        var displayAddress: String {
            FFRemoteURL.displayURL(protocol: `protocol`, server: server, port: port,
                                   share: share, user: user)
        }
    }

    enum MountError: Error, Equatable {
        case invalidAddress
        case backendMissing(FFRemoteProtocol)
        case mountFailed(String)

        var localizedDescription: String {
            switch self {
            case .invalidAddress:
                return "服务器地址无效，请检查主机名与端口。"
            case .backendMissing(let proto):
                return proto.unsupportedNotice ?? "\(proto.title) 暂时无法连接。"
            case .mountFailed(let detail):
                return detail
            }
        }
    }

    /// 挂载（主线程回调）。成功返回挂载点路径。
    func mount(_ request: Request, completion: @escaping (Result<String, Error>) -> Void) {
        guard let url = request.mountURL else {
            completion(.failure(MountError.invalidAddress))
            return
        }
        guard request.protocol.isSupported else {
            completion(.failure(MountError.backendMissing(request.protocol)))
            return
        }

        if request.rememberPassword, request.protocol == .sftp {
            _ = FFSFTPCredentialStore.save(password: request.password,
                                           user: request.user,
                                           server: request.server,
                                           port: request.port)
        }

        switch request.protocol.mountKind {
        case .netfs:
            mountViaNetFS(url: url, completion: completion)
        case .sshfs:
            mountViaSSHFS(request: request, completion: completion)
        }
    }

    /// 卸载：NetFS 与 sshfs 都是 `unmount(2)`。
    func unmount(mountPoint: String, completion: @escaping (Result<Void, Error>) -> Void) {
        SMBBridge.shared.unmount(mountPoint: mountPoint, completion: completion)
    }

    // MARK: - NetFS（SMB / FTP / WebDAV）

    private func mountViaNetFS(url: URL, completion: @escaping (Result<String, Error>) -> Void) {
        SMBBridge.shared.mount(url: url.absoluteString) { result in
            switch result {
            case .success(let path): completion(.success(path))
            case .failure(let error): completion(.failure(error))
            }
        }
    }

    // MARK: - sshfs（SFTP）

    /// sshfs 远端写法：`user@host:/path`（端口走 `-p`）。
    static func sshfsRemote(request: Request) -> String {
        let user = request.user.isEmpty ? "anonymous" : request.user
        let path = request.share.isEmpty ? "/" : request.share
        let normalized = path.hasPrefix("/") ? path : "/" + path
        return "\(user)@\(request.server):\(normalized)"
    }

    /// sshfs 参数（含端口）。
    static func sshfsArguments(request: Request, mountPoint: String) -> [String] {
        var args = ["-p", request.port.isEmpty ? request.protocol.defaultPort : request.port]
        let volumeName = request.server
        args += FFSSHFS.arguments(remote: sshfsRemote(request: request),
                                  mountPoint: mountPoint,
                                  volumeName: volumeName)
        return args
    }

    private func mountViaSSHFS(request: Request,
                               completion: @escaping (Result<String, Error>) -> Void) {
        guard let executable = FFSSHFS.executablePath else {
            completion(.failure(MountError.backendMissing(.sftp)))
            return
        }
        let remotePath = request.share.isEmpty ? "/" : request.share
        let mountPoint = FFSSHFS.mountPoint(user: request.user,
                                            server: request.server,
                                            port: request.port,
                                            remotePath: remotePath)
        try? FileManager.default.createDirectory(atPath: mountPoint, withIntermediateDirectories: true)

        let args = Self.sshfsArguments(request: request, mountPoint: mountPoint)
        let password = request.password
        attemptSSHFS(executable: executable,
                     arguments: args,
                     password: password,
                     mountPoint: mountPoint,
                     attempt: 0,
                     completion: completion)
    }

    private func attemptSSHFS(executable: String,
                              arguments: [String],
                              password: String,
                              mountPoint: String,
                              attempt: Int,
                              completion: @escaping (Result<String, Error>) -> Void) {
        guard attempt < Self.maxAttempts else {
            completion(.failure(MountError.mountFailed("SFTP 连接失败（已重试 \(Self.maxAttempts) 次）：\(mountPoint)")))
            return
        }
        let delay = Self.retryDelays[min(attempt, Self.retryDelays.count - 1)]

        let work = { [weak self] in
            guard let self = self else { return }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            let stdin = Pipe()
            let stderr = Pipe()
            process.standardInput = stdin
            process.standardError = stderr
            do {
                try process.run()
            } catch {
                completion(.failure(MountError.mountFailed(error.localizedDescription)))
                return
            }
            if let data = (password + "\n").data(using: .utf8) {
                stdin.fileHandleForWriting.write(data)
            }
            try? stdin.fileHandleForWriting.close()
            let errorData = stderr.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()

            DispatchQueue.main.async {
                if process.terminationStatus == 0 {
                    SMBBridge.shared.refreshMountedVolumes()
                    completion(.success(mountPoint))
                } else {
                    let detail = String(data: errorData, encoding: .utf8) ?? ""
                    FFDebug.log("sshfs 第 \(attempt + 1) 次失败：\(detail)")
                    let next = attempt + 1
                    let nextDelay = Self.retryDelays[min(next, Self.retryDelays.count - 1)]
                    _ = nextDelay
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) {
                        self.attemptSSHFS(executable: executable,
                                          arguments: arguments,
                                          password: password,
                                          mountPoint: mountPoint,
                                          attempt: next,
                                          completion: completion)
                    }
                }
            }
        }

        if attempt == 0 {
            DispatchQueue.global(qos: .userInitiated).async(execute: work)
        } else {
            work()
        }
    }
}
