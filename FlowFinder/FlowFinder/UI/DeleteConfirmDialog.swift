import Cocoa
import Defaults

// MARK: - DeleteConfirmDialog

/// 删除确认对话框：警告图标 + 主消息 + 副消息 + "不再询问"复选框
/// "不再询问"勾选 → 写入 UserDefaults `delete_confirm_disabled`
class DeleteConfirmDialog: FFModalSheet {

    /// "不再询问"复选框
    private var dontAskAgainCheckbox: NSButton!
    /// 文件数（用于显示消息）
    private let fileCount: Int

    /// 初始化
    /// - Parameters:
    ///   - fileCount: 待删除文件数
    ///   - message: 主消息（nil 时使用默认"确定要将 N 个项目移到废纸篓吗？"）
    ///   - confirmButtonTitle: 确认按钮标题（默认与菜单「移动到废纸篓」一致；永久删除场景传"永久删除"）
    ///   - deleteAction: 确认删除回调
    init(fileCount: Int,
         message: String? = nil,
         confirmButtonTitle: String = FFNaming.moveToTrashBase,
         isPermanent: Bool = false,
         deleteAction: @escaping () -> Void) {
        self.fileCount = fileCount

        let bodyView = NSView()
        // 先创建 checkbox 引用，供闭包捕获（避免在 super.init 前引用 self）
        let checkbox = NSButton(checkboxWithTitle: "不再询问", target: nil, action: nil)
        checkbox.isHidden = isPermanent
        self.dontAskAgainCheckbox = checkbox
        // 捕获局部 deleteAction，避免闭包中引用 self
        let capturedDeleteAction = deleteAction

        super.init(title: "确认删除",
                   bodyView: bodyView,
                   primaryButton: (confirmButtonTitle, .destructive),
                   secondaryButton: "取消",
                   primaryAction: {
                       if !isPermanent, checkbox.state == .on {
                           Defaults[.deleteConfirmDisabled] = true
                       }
                       capturedDeleteAction()
                   })

        setupBody(bodyView: bodyView, checkbox: checkbox, message: message, isPermanent: isPermanent)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupBody(bodyView: NSView,
                           checkbox: NSButton,
                           message: String?,
                           isPermanent: Bool) {
        // 警告图标（黄色三角）
        let warningIcon = NSImageView()
        warningIcon.image = FFIcon.image(.triangleAlert, size: 26, color: .systemYellow)
        warningIcon.contentTintColor = .systemYellow
        warningIcon.imageScaling = .scaleProportionallyDown
        warningIcon.translatesAutoresizingMaskIntoConstraints = false

        // 主消息
        let mainMessage = NSTextField(labelWithString: message ?? "确定要将 \(fileCount) 个项目移到废纸篓吗？")
        mainMessage.font = .systemFont(ofSize: 13, weight: .medium)
        mainMessage.textColor = .labelColor
        mainMessage.lineBreakMode = .byWordWrapping
        mainMessage.maximumNumberOfLines = 0
        mainMessage.translatesAutoresizingMaskIntoConstraints = false

        // 副消息
        let subMessage = NSTextField(labelWithString: isPermanent
                                     ? FFDeleteCopy.permanentDeleteWarning
                                     : "此操作可以通过 Finder 的「放回原处」或应用的撤销功能恢复。")
        subMessage.font = .systemFont(ofSize: 11)
        subMessage.textColor = .secondaryLabelColor
        subMessage.lineBreakMode = .byWordWrapping
        subMessage.maximumNumberOfLines = 0
        subMessage.translatesAutoresizingMaskIntoConstraints = false

        // "不再询问"复选框：使用 init 中创建的同一实例（与闭包捕获的 checkbox 是同一对象）
        checkbox.font = .systemFont(ofSize: 11)
        checkbox.translatesAutoresizingMaskIntoConstraints = false

        bodyView.addSubview(warningIcon)
        bodyView.addSubview(mainMessage)
        bodyView.addSubview(subMessage)

        NSLayoutConstraint.activate([
            warningIcon.topAnchor.constraint(equalTo: bodyView.topAnchor),
            warningIcon.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
            warningIcon.widthAnchor.constraint(equalToConstant: 28),
            warningIcon.heightAnchor.constraint(equalToConstant: 28),

            mainMessage.topAnchor.constraint(equalTo: bodyView.topAnchor, constant: 2),
            mainMessage.leadingAnchor.constraint(equalTo: warningIcon.trailingAnchor, constant: 10),
            mainMessage.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor),

            subMessage.topAnchor.constraint(equalTo: mainMessage.bottomAnchor, constant: 6),
            subMessage.leadingAnchor.constraint(equalTo: mainMessage.leadingAnchor),
            subMessage.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor),
        ])

        if isPermanent {
            subMessage.bottomAnchor.constraint(equalTo: bodyView.bottomAnchor).isActive = true
        } else {
            bodyView.addSubview(checkbox)
            NSLayoutConstraint.activate([
                checkbox.topAnchor.constraint(equalTo: subMessage.bottomAnchor, constant: 12),
                checkbox.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
                checkbox.bottomAnchor.constraint(equalTo: bodyView.bottomAnchor),
            ])
        }
    }
}

// MARK: - 统一删除确认入口（任务 T12）

extension DeleteConfirmDialog {

    /// 是否需要弹确认框（纯决策函数，供测试与统一入口共用）。
    /// - 0 个条目：无需确认（直接执行空操作）
    /// - 用户已勾选"不再询问"：跳过
    /// - 无宿主窗口：跳过（无法展示 sheet，直接执行，与既有回退行为一致）
    static func shouldConfirm(fileCount: Int,
                              confirmDisabled: Bool,
                              windowAvailable: Bool,
                              isPermanent: Bool = false) -> Bool {
        guard fileCount > 0 else { return false }
        if !isPermanent && confirmDisabled { return false }
        if !windowAvailable { return false }
        return true
    }

    /// 全应用唯一的破坏性删除确认入口。
    /// 所有调用方（主菜单 / 右键菜单 / 键盘 Del / 重复扫描批量删除）统一经此入口，
    /// "不再询问"语义与 UserDefaults key 全入口一致。
    /// - Parameters:
    ///   - fileCount: 待删除条目数（0 时直接执行）
    ///   - window: 宿主窗口（nil 时直接执行 action，与既有无窗口回退行为一致）
    ///   - message: 主消息覆盖（重复扫描永久删除等业务差异）
    ///   - confirmButtonTitle: 确认按钮标题覆盖
    ///   - action: 确认后执行的实际删除动作
    /// T07（Plan 07）· 永久删除的强制二次确认（`.critical`，**永不**读「不再询问」开关）。
    ///
    /// 与 `confirmDelete` 的两处关键差别：
    /// 1. 没有 `confirmDisabled` 分支 —— 永久删除每次都要问；
    /// 2. 无窗口时**不执行**（`confirmDelete` 在无窗口时直接执行 action，那对永久删除是灾难）。
    ///    宁可什么都不做并 beep，也不能在没有任何确认的情况下删数据。
    static func confirmImmediateDelete(fileCount: Int,
                                      sampleName: String?,
                                      window: NSWindow?,
                                      onConfirm: @escaping () -> Void) {
        guard fileCount > 0 else { return }
        guard let window else {
            NSSound.beep()
            return
        }
        let message = fileCount == 1
            ? "确定要立即删除「\(sampleName ?? "该项目")」吗？"
            : "确定要立即删除这 \(fileCount) 个项目吗？"
        let dialog = DeleteConfirmDialog(fileCount: fileCount,
                                         message: message,
                                         confirmButtonTitle: "立即删除",
                                         isPermanent: true,
                                         deleteAction: onConfirm)
        dialog.beginSheetModal(for: window)
    }

    static func confirmDelete(fileCount: Int,
                              window: NSWindow?,
                              message: String? = nil,
                              confirmButtonTitle: String = FFNaming.moveToTrashBase,
                              isPermanent: Bool = false,
                              action: @escaping () -> Void) {
        let disabled = Defaults[.deleteConfirmDisabled]
        guard shouldConfirm(fileCount: fileCount,
                            confirmDisabled: disabled,
                            windowAvailable: window != nil,
                            isPermanent: isPermanent) else {
            action()
            return
        }
        let dialog = DeleteConfirmDialog(fileCount: fileCount,
                                         message: message,
                                         confirmButtonTitle: confirmButtonTitle,
                                         isPermanent: isPermanent,
                                         deleteAction: action)
        dialog.beginSheetModal(for: window!)
    }
}
