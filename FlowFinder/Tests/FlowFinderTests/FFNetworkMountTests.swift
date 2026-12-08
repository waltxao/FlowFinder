import XCTest
@testable import FlowFinder

// MARK: - N07（2026-12-02）网络四协议：URL 组装 / sshfs 参数 / 可用性 / 挂载入口
//
// 为什么这批断言长这样：四协议能不能连，靠的不是界面上多了三个分段，
// 而是「URL 拼得对、参数里没有明文密码、后端缺失时说实话、重试策略与 SMB 一致」。
final class FFNetworkMountTests: XCTestCase {

    // MARK: - URL 组装

    func testRemoteURLBuildsEveryProtocolWithCredentials() {
        XCTAssertEqual(FFRemoteURL.build(protocol: .ftp, server: "nas.local", port: "21",
                                         share: "/pub", user: "alice", password: "p@ss")?.absoluteString,
                       "ftp://alice:p%40ss@nas.local:21/pub")
        XCTAssertEqual(FFRemoteURL.build(protocol: .sftp, server: "nas.local", port: "22",
                                         share: "home/alice", user: "alice")?.absoluteString,
                       "sftp://alice@nas.local:22/home/alice")
        XCTAssertEqual(FFRemoteURL.build(protocol: .webdav, server: "dav.example.com", port: "443",
                                         share: "dav")?.absoluteString,
                       "https://dav.example.com:443/dav")
        XCTAssertNil(FFRemoteURL.build(protocol: .ftp, server: "   "))
    }

    /// 自建 NAS 的 WebDAV 常跑在 80 端口，硬编码 https 会直接连不上。
    func testWebDAVSchemeDowngradesOnPort80() {
        XCTAssertEqual(FFRemoteProtocol.webdav.scheme(port: "80"), "http")
        XCTAssertEqual(FFRemoteProtocol.webdav.scheme(port: "443"), "https")
        XCTAssertEqual(FFRemoteProtocol.webdav.scheme(port: ""), "https")
    }

    /// SMB 走 domain;user:pass@host 的老格式，不能因为统一入口而退化。
    func testSMBStillUsesDomainAwareBuilder() {
        let url = FFRemoteProtocol.smb.mountURL(server: "server.local", port: "445", share: "Team",
                                                user: "alice", password: "secret", domain: "WORKGROUP")
        XCTAssertEqual(url?.absoluteString, "smb://WORKGROUP;alice:secret@server.local:445/Team")
    }

    func testPathFieldTitlesMatchProtocol() {
        XCTAssertEqual(FFRemoteProtocol.smb.pathFieldTitle, "共享名")
        XCTAssertEqual(FFRemoteProtocol.ftp.pathFieldTitle, "远端路径")
        XCTAssertEqual(FFRemoteProtocol.sftp.pathFieldTitle, "远端路径")
        XCTAssertEqual(FFRemoteProtocol.webdav.pathFieldTitle, "路径")
        for proto in FFRemoteProtocol.allCases {
            XCTAssertFalse(proto.pathFieldPlaceholder.isEmpty, "\(proto.title) 缺占位提示")
        }
    }

    // MARK: - 可用性

    func testOnlySFTPDependsOnExternalBackend() {
        let original = FFSSHFS.availabilityOverride
        defer { FFSSHFS.availabilityOverride = original }

        FFSSHFS.availabilityOverride = true
        for proto in FFRemoteProtocol.allCases {
            XCTAssertTrue(proto.isSupported)
            XCTAssertNil(proto.unsupportedNotice)
            XCTAssertEqual(proto.mountKind, proto == .sftp ? .sshfs : .netfs)
        }

        FFSSHFS.availabilityOverride = false
        XCTAssertTrue(FFRemoteProtocol.smb.isSupported)
        XCTAssertTrue(FFRemoteProtocol.ftp.isSupported)
        XCTAssertTrue(FFRemoteProtocol.webdav.isSupported)
        XCTAssertFalse(FFRemoteProtocol.sftp.isSupported)
        let notice = FFRemoteProtocol.sftp.unsupportedNotice ?? ""
        XCTAssertTrue(notice.contains("sshfs"), notice)
        XCTAssertTrue(notice.contains("brew install"), "必须给出可执行安装命令：\(notice)")
    }

    // MARK: - sshfs 参数

    /// 密码只能走 stdin：一旦进 argv，同机任何进程 `ps` 都能看到明文。
    func testSSHFSArgumentsKeepPasswordOutOfCommandLine() {
        let request = FFNetworkMountService.Request(protocol: .sftp, server: "nas.local", port: "2222",
                                                    share: "srv/data", user: "alice", password: "topsecret",
                                                    domain: "")
        let mountPoint = "/tmp/n07-mount"
        let args = FFNetworkMountService.sshfsArguments(request: request, mountPoint: mountPoint)

        XCTAssertTrue(args.contains("password_stdin"), "缺 password_stdin 会退化成交互式输入")
        XCTAssertFalse(args.contains { $0.contains("topsecret") }, "密码泄漏到命令行参数：\(args)")
        XCTAssertTrue(args.contains("alice@nas.local:/srv/data"), "远端写法不对：\(args)")
        XCTAssertTrue(args.contains(mountPoint))
        XCTAssertEqual(args.first, "-p")
        XCTAssertEqual(args.dropFirst().first, "2222")
    }

    func testSSHFSRemoteNormalizesPath() {
        let bare = FFNetworkMountService.Request(protocol: .sftp, server: "host", port: "22",
                                                 share: "", user: "", password: "", domain: "")
        XCTAssertEqual(FFNetworkMountService.sshfsRemote(request: bare), "anonymous@host:/")

        let relative = FFNetworkMountService.Request(protocol: .sftp, server: "host", port: "22",
                                                     share: "srv", user: "bob", password: "", domain: "")
        XCTAssertEqual(FFNetworkMountService.sshfsRemote(request: relative), "bob@host:/srv")
    }

    /// 挂载点必须稳定（同一目标重连落到同一目录），且不含路径分隔符以外的危险字符。
    func testSSHFSMountPointIsStableAndSanitized() {
        let a = FFSSHFS.mountPoint(user: "alice", server: "nas.local", port: "22", remotePath: "/srv/data")
        let b = FFSSHFS.mountPoint(user: "alice", server: "nas.local", port: "22", remotePath: "/srv/data")
        XCTAssertEqual(a, b)
        XCTAssertTrue(a.hasPrefix(FFSSHFS.mountRoot), a)
        let name = (a as NSString).lastPathComponent
        XCTAssertFalse(name.contains(":"), name)
        XCTAssertFalse(name.contains(" "), name)
        XCTAssertLessThanOrEqual(name.count, 80)
    }

    // MARK: - 凭据

    /// 账号键必须带端口：同主机不同端口的两个 SFTP 账号不能互相覆盖密码。
    func testSFTPCredentialAccountIsPortScoped() {
        XCTAssertEqual(FFSFTPCredentialStore.account(user: "alice", server: "nas.local", port: "22"),
                       "alice@nas.local:22")
        XCTAssertNotEqual(FFSFTPCredentialStore.account(user: "alice", server: "nas.local", port: "22"),
                          FFSFTPCredentialStore.account(user: "alice", server: "nas.local", port: "2222"))
        XCTAssertEqual(FFSFTPCredentialStore.account(user: "", server: "nas.local", port: "22"),
                       "anonymous@nas.local:22")
        XCTAssertFalse(FFSFTPCredentialStore.service.isEmpty)
        XCTAssertNotEqual(FFSFTPCredentialStore.service, FFKeychainStore.defaultService,
                          "网络凭据不能和 AI Key 共用 service，否则删除 AI Key 会连带清掉服务器密码")
    }

    // MARK: - 挂载入口

    func testMountRejectsInvalidAddressWithoutTouchingBackend() {
        let request = FFNetworkMountService.Request(protocol: .smb, server: "  ", port: "445",
                                                    share: "", user: "", password: "", domain: "")
        let done = expectation(description: "mount 回调")
        FFNetworkMountService.shared.mount(request) { result in
            guard case .failure(let error) = result,
                  let mountError = error as? FFNetworkMountService.MountError else {
                return XCTFail("空地址必须返回 MountError.invalidAddress")
            }
            XCTAssertEqual(mountError, .invalidAddress)
            done.fulfill()
        }
        wait(for: [done], timeout: 3)
    }

    func testMountReportsBackendMissingForSFTPWithoutSSHFS() {
        let original = FFSSHFS.availabilityOverride
        defer { FFSSHFS.availabilityOverride = original }
        FFSSHFS.availabilityOverride = false

        let request = FFNetworkMountService.Request(protocol: .sftp, server: "nas.local", port: "22",
                                                    share: "/srv", user: "alice", password: "", domain: "")
        let done = expectation(description: "mount 回调")
        FFNetworkMountService.shared.mount(request) { result in
            guard case .failure(let error) = result,
                  let mountError = error as? FFNetworkMountService.MountError else {
                return XCTFail("sshfs 缺失时必须返回 backendMissing")
            }
            XCTAssertEqual(mountError, .backendMissing(.sftp))
            XCTAssertTrue(mountError.localizedDescription.contains("sshfs"))
            done.fulfill()
        }
        wait(for: [done], timeout: 3)
    }

    /// 重试策略与 SMBBridge 保持一致，避免两套网络栈给出不同的等待手感。
    func testRetryPolicyMatchesSMBBridge() {
        XCTAssertEqual(FFNetworkMountService.maxAttempts, 3)
        XCTAssertEqual(FFNetworkMountService.retryDelays, [2.0, 5.0, 10.0])
    }

    // MARK: - 对话框结果

    func testDialogResultProducesProtocolAwareRequest() {
        let ftp = ConnectServerResult(`protocol`: .ftp, server: "nas.local", port: "21",
                                      share: "pub", user: "alice", password: "x",
                                      rememberPassword: true, autoConnect: false)
        XCTAssertEqual(ftp.mountRequest().protocol, .ftp)
        XCTAssertEqual(ftp.mountRequest().displayAddress, "ftp://alice@nas.local:21/pub")
        XCTAssertEqual(ftp.mountURL()?.absoluteString, "ftp://alice:x@nas.local:21/pub")

        let sftp = ConnectServerResult(`protocol`: .sftp, server: "nas.local", port: "22",
                                       share: "", user: "alice", password: "",
                                       rememberPassword: false, autoConnect: false)
        XCTAssertEqual(sftp.mountRequest().protocol, .sftp)
        XCTAssertNotNil(sftp.mountURL())
    }

    /// 展示地址永不带密码（列表、错误提示、日志都会用到）。
    func testDisplayAddressNeverLeaksPassword() {
        let result = ConnectServerResult(`protocol`: .webdav, server: "dav.example.com", port: "443",
                                         share: "dav", user: "alice", password: "topsecret",
                                         rememberPassword: true, autoConnect: false)
        XCTAssertFalse(result.mountRequest().displayAddress.contains("topsecret"))
    }
}
