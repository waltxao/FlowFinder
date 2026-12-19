import Cocoa

// MARK: - ConnectServerProtocol

/// 支持的服务器协议
enum ConnectServerProtocol: Int, CaseIterable {
    case smb = 0
    case ftp = 1
    case sftp = 2
    case webdav = 3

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

    /// N07（2026-12-02）：SMB / FTP / WebDAV 走系统 NetFS 处理器，SFTP 走 sshfs。
    /// 可用性判定统一收在 `FFRemoteProtocol`，这里只做转发。
    var remote: FFRemoteProtocol {
        switch self {
        case .smb: return .smb
        case .ftp: return .ftp
        case .sftp: return .sftp
        case .webdav: return .webdav
        }
    }

    /// 后端是否就绪（SFTP 需要 sshfs，其余系统自带）。
    var isSupported: Bool {
        return remote.isSupported
    }

    /// R4-05：不可用协议必须自己把话说破。此前只把输入框变灰、
    /// 把「（FTP 暂不支持）」塞进占位符，用户看不出这个协议根本连不上。
    /// N07 起只剩「后端未安装」一种不可用，说明由 `FFRemoteProtocol` 给出具体安装命令。
    var unsupportedNotice: String? {
        return remote.unsupportedNotice
    }

    /// 「共享名 / 远端路径」这一栏随协议改名。
    var pathFieldTitle: String { remote.pathFieldTitle }

    var pathFieldPlaceholder: String { remote.pathFieldPlaceholder }

    /// 挂载 URL（SMB 带域，其余走通用 scheme）。
    func mountURL(server: String,
                  port: String,
                  share: String,
                  user: String,
                  password: String,
                  domain: String) -> URL? {
        remote.mountURL(server: server, port: port, share: share,
                        user: user, password: password, domain: domain)
    }
}

// MARK: - ConnectServerDialog

/// 连接服务器对话框：协议 segmented + 服务器地址 + 端口+共享名 + 用户名 + 密码 + 记住密码/自动连接 toggle
class ConnectServerDialog: FFGlassSheetHost {

    // UI 引用
    private var protocolSegmented: NSSegmentedControl!
    private var serverField: NSTextField!
    private var portField: NSTextField!
    private var shareField: NSTextField!
    private var domainField: NSTextField!
    private var userField: NSTextField!
    private var passwordField: NSSecureTextField!
    private var rememberToggle: NSButton!
    private var autoConnectToggle: NSButton!
    /// R4-05：不可用协议的显式说明（选中 SMB 时隐藏）
    private var protocolNoticeLabel: NSTextField!
    /// N07：这一栏在 SMB 叫「共享名」，FTP/SFTP/WebDAV 叫「远端路径」，切协议时改写。
    private var shareLabel: NSTextField!
    /// 域只有 SMB 有意义，切到其他协议时连同标签一起变灰。
    private var domainLabel: NSTextField!

    /// 连接回调
    private let connectAction: (ConnectServerResult) -> Void

    init(connectAction: @escaping (ConnectServerResult) -> Void) {
        self.connectAction = connectAction

        let bodyView = NSView()
        // 使用闭包持有盒延迟注入 self 依赖（Swift 6 严格模式禁止 super.init 前捕获 self）
        let box = FFClosureBox()
        super.init(title: FFNaming.connectServerBase,
                   bodyView: bodyView,
                   primaryButton: (title: "连接", isDestructive: false),
                   secondaryButton: "取消",
                   primaryAction: { box.closure?() })

        box.closure = { [weak self] in
            guard let self = self else { return }
            let result = ConnectServerResult(
                protocol: ConnectServerProtocol(rawValue: self.protocolSegmented.selectedSegment) ?? .smb,
                server: self.serverField.stringValue,
                port: self.portField.stringValue,
                share: self.shareField.stringValue,
                user: self.userField.stringValue,
                password: self.passwordField.stringValue,
                domain: self.domainField.stringValue,
                rememberPassword: self.rememberToggle.state == .on,
                autoConnect: self.autoConnectToggle.state == .on
            )
            self.connectAction(result)
        }

        setupBody(bodyView: bodyView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupBody(bodyView: NSView) {
        // 协议 segmented
        let protocolLabel = makeFieldLabel("协议")
        protocolSegmented = NSSegmentedControl(labels: ConnectServerProtocol.allCases.map { $0.title },
                                               trackingMode: .selectOne,
                                               target: self,
                                               action: #selector(protocolChanged))
        protocolSegmented.selectedSegment = 0
        protocolSegmented.controlSize = .small
        protocolSegmented.translatesAutoresizingMaskIntoConstraints = false

        // R4-05：选到不可用协议时，在协议行下方直接说明，而不是只把输入框变灰。
        protocolNoticeLabel = NSTextField(wrappingLabelWithString: "")
        protocolNoticeLabel.font = .systemFont(ofSize: 11)
        protocolNoticeLabel.textColor = .secondaryLabelColor
        protocolNoticeLabel.isSelectable = false
        protocolNoticeLabel.isHidden = true
        protocolNoticeLabel.translatesAutoresizingMaskIntoConstraints = false

        // 服务器地址
        let serverLabel = makeFieldLabel("服务器地址")
        serverField = NSTextField()
        serverField.placeholderString = "例: 192.168.1.100 或 server.local"
        serverField.translatesAutoresizingMaskIntoConstraints = false

        // 端口 + 共享名（同行）
        let portLabel = makeFieldLabel("端口")
        portField = NSTextField()
        portField.stringValue = "445"
        portField.translatesAutoresizingMaskIntoConstraints = false

        shareLabel = makeFieldLabel(ConnectServerProtocol.smb.pathFieldTitle)
        shareField = NSTextField()
        shareField.placeholderString = "可选"
        shareField.translatesAutoresizingMaskIntoConstraints = false

        let portShareStack = NSStackView(views: [portField, shareField])
        portShareStack.orientation = .horizontal
        portShareStack.spacing = 8
        portShareStack.distribution = .fill
        portShareStack.translatesAutoresizingMaskIntoConstraints = false

        let portShareLabels = NSStackView(views: [portLabel, shareLabel])
        portShareLabels.orientation = .horizontal
        portShareLabels.spacing = 8
        portShareLabels.distribution = .fillEqually
        portShareLabels.translatesAutoresizingMaskIntoConstraints = false

        // 用户名
        let userLabel = makeFieldLabel("用户名")
        userField = NSTextField()
        userField.placeholderString = "可选（匿名访问留空）"
        userField.translatesAutoresizingMaskIntoConstraints = false

        // 密码
        let passwordLabel = makeFieldLabel("密码")
        passwordField = NSSecureTextField()
        passwordField.placeholderString = "可选"
        passwordField.translatesAutoresizingMaskIntoConstraints = false

        // 选项 toggles
        rememberToggle = NSButton(checkboxWithTitle: "记住密码", target: nil, action: nil)
        rememberToggle.font = .systemFont(ofSize: 11)
        rememberToggle.translatesAutoresizingMaskIntoConstraints = false

        autoConnectToggle = NSButton(checkboxWithTitle: "下次自动连接", target: nil, action: nil)
        autoConnectToggle.font = .systemFont(ofSize: 11)
        autoConnectToggle.translatesAutoresizingMaskIntoConstraints = false

        let togglesStack = NSStackView(views: [rememberToggle, autoConnectToggle])
        togglesStack.orientation = .horizontal
        togglesStack.spacing = 16
        togglesStack.translatesAutoresizingMaskIntoConstraints = false

        // 布局
        bodyView.addSubview(protocolLabel)
        bodyView.addSubview(protocolSegmented)
        bodyView.addSubview(protocolNoticeLabel)
        bodyView.addSubview(serverLabel)
        bodyView.addSubview(serverField)
        bodyView.addSubview(portShareLabels)
        domainLabel = makeFieldLabel("域（可选）")
        domainField = NSTextField()
        domainField.placeholderString = "WORKGROUP"
        domainField.stringValue = FFAppSettings.smbDomain()
        domainField.translatesAutoresizingMaskIntoConstraints = false

        bodyView.addSubview(portShareStack)
        bodyView.addSubview(domainLabel)
        bodyView.addSubview(domainField)
        bodyView.addSubview(userLabel)
        bodyView.addSubview(userField)
        bodyView.addSubview(passwordLabel)
        bodyView.addSubview(passwordField)
        bodyView.addSubview(togglesStack)

        let labelHeight: CGFloat = 14
        let fieldHeight: CGFloat = 22
        let spacing: CGFloat = 6

        NSLayoutConstraint.activate([
            // 协议
            protocolLabel.topAnchor.constraint(equalTo: bodyView.topAnchor),
            protocolLabel.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
            protocolLabel.heightAnchor.constraint(equalToConstant: labelHeight),

            protocolSegmented.topAnchor.constraint(equalTo: protocolLabel.bottomAnchor, constant: 2),
            protocolSegmented.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
            protocolSegmented.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor),

            protocolNoticeLabel.topAnchor.constraint(equalTo: protocolSegmented.bottomAnchor, constant: 4),
            protocolNoticeLabel.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
            protocolNoticeLabel.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor),
            noticeHeightConstraint,

            // 服务器地址
            serverLabel.topAnchor.constraint(equalTo: protocolNoticeLabel.bottomAnchor, constant: spacing),
            serverLabel.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
            serverLabel.heightAnchor.constraint(equalToConstant: labelHeight),

            serverField.topAnchor.constraint(equalTo: serverLabel.bottomAnchor, constant: 2),
            serverField.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
            serverField.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor),
            serverField.heightAnchor.constraint(equalToConstant: fieldHeight),

            // 端口+共享名
            portShareLabels.topAnchor.constraint(equalTo: serverField.bottomAnchor, constant: spacing),
            portShareLabels.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
            portShareLabels.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor),
            portShareLabels.heightAnchor.constraint(equalToConstant: labelHeight),

            portShareStack.topAnchor.constraint(equalTo: portShareLabels.bottomAnchor, constant: 2),
            portShareStack.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
            portShareStack.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor),
            portShareStack.heightAnchor.constraint(equalToConstant: fieldHeight),

            // 域
            domainLabel.topAnchor.constraint(equalTo: portShareStack.bottomAnchor, constant: spacing),
            domainLabel.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
            domainLabel.heightAnchor.constraint(equalToConstant: labelHeight),

            domainField.topAnchor.constraint(equalTo: domainLabel.bottomAnchor, constant: 2),
            domainField.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
            domainField.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor),
            domainField.heightAnchor.constraint(equalToConstant: fieldHeight),

            // 用户名
            userLabel.topAnchor.constraint(equalTo: domainField.bottomAnchor, constant: spacing),
            userLabel.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
            userLabel.heightAnchor.constraint(equalToConstant: labelHeight),

            userField.topAnchor.constraint(equalTo: userLabel.bottomAnchor, constant: 2),
            userField.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
            userField.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor),
            userField.heightAnchor.constraint(equalToConstant: fieldHeight),

            // 密码
            passwordLabel.topAnchor.constraint(equalTo: userField.bottomAnchor, constant: spacing),
            passwordLabel.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
            passwordLabel.heightAnchor.constraint(equalToConstant: labelHeight),

            passwordField.topAnchor.constraint(equalTo: passwordLabel.bottomAnchor, constant: 2),
            passwordField.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
            passwordField.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor),
            passwordField.heightAnchor.constraint(equalToConstant: fieldHeight),

            // 选项
            togglesStack.topAnchor.constraint(equalTo: passwordField.bottomAnchor, constant: spacing),
            togglesStack.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
            togglesStack.bottomAnchor.constraint(equalTo: bodyView.bottomAnchor),

            // 端口与共享名宽度比例
            portField.widthAnchor.constraint(equalTo: portShareStack.widthAnchor, multiplier: 0.3),
        ])
    }

    /// R4-05：说明行隐藏时高度归零，不留空档。
    private lazy var noticeHeightConstraint: NSLayoutConstraint =
        protocolNoticeLabel.heightAnchor.constraint(equalToConstant: 0)

    private func makeFieldLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    @objc private func protocolChanged() {
        let proto = ConnectServerProtocol(rawValue: protocolSegmented.selectedSegment) ?? .smb
        portField.stringValue = proto.defaultPort
        // N07：这一栏的称呼随协议变（共享名 / 远端路径 / 路径）。
        shareLabel.stringValue = proto.pathFieldTitle
        shareField.placeholderString = proto.pathFieldPlaceholder
        // 域只有 SMB 有意义，其余协议留着只会误导。
        domainField.isEnabled = proto == .smb
        domainLabel.isEnabled = proto == .smb
        // 后端未安装时禁用连接（F2: 同时禁用「连接」按钮，避免点击后静默无效果）
        if let notice = proto.unsupportedNotice {
            userField.isEnabled = false
            passwordField.isEnabled = false
            shareField.isEnabled = false
            setPrimaryButtonEnabled(false)
            protocolNoticeLabel.stringValue = notice
            protocolNoticeLabel.isHidden = false
            noticeHeightConstraint.constant = 16
        } else {
            userField.isEnabled = true
            passwordField.isEnabled = true
            shareField.isEnabled = true
            setPrimaryButtonEnabled(true)
            protocolNoticeLabel.stringValue = ""
            protocolNoticeLabel.isHidden = true
            noticeHeightConstraint.constant = 0
        }
        userField.placeholderString = proto == .smb ? "可选（匿名访问留空）" : "可选"
    }
}

// MARK: - ConnectServerResult

/// 连接服务器对话框结果
struct ConnectServerResult {
    let `protocol`: ConnectServerProtocol
    let server: String
    let port: String
    let share: String
    let user: String
    let password: String
    var domain: String = ""
    let rememberPassword: Bool
    let autoConnect: Bool

    /// 生成挂载 URL（SMB / FTP / WebDAV / SFTP 全协议有效）
    /// F2: user/password 需 URL 编码（含 @、:、/ 等字符时否则 URL 解析错误）
    func mountURL() -> URL? {
        `protocol`.mountURL(server: server, port: port, share: share,
                           user: user, password: password, domain: domain)
    }

    /// N07：交给统一挂载服务的请求（SFTP 走 sshfs，其余走 NetFS）。
    func mountRequest() -> FFNetworkMountService.Request {
        FFNetworkMountService.Request(protocol: `protocol`.remote,
                                      server: server,
                                      port: port,
                                      share: share,
                                      user: user,
                                      password: password,
                                      domain: domain,
                                      rememberPassword: rememberPassword)
    }

    /// 兼容旧调用名（SMB 专用时期的方法名，保留避免断链）。
    func smbURL() -> URL? { mountURL() }
}
