import Cocoa
import Defaults
import SwiftUI

// MARK: - DeleteConfirmDialog

/// 删除确认对话框（Wave 4B · W4B-1.1：迁入 L1 卡片内 `FFGlassDialog`）。
///
/// 旧实现是旧模态窗的子类（实心圆角 + 手搓背景 + `beginSheetModal`），
/// 与新的液态玻璃底座双套并存会让同屏出现两种观感。现在拆掉旧壳：
///   · 红晕危险徽标（`isDestructive`）；
///   · 内凹待删列表井（列出将受影响的项目）；
///   · 「不再询问」复选框（永久删除时不显示）；
///   · 破坏性主钮 + 取消。
///
/// **保留** `shouldConfirm` / `confirmDelete` / `confirmImmediateDelete` 三个既有入口
/// 与全部语义（0 项直接执行、勾了不再询问就跳过、永久删除无窗口时不执行），
/// 调用方一行不用改。
enum DeleteConfirmDialog {

    /// 主消息（供内部与测试复用，纯函数）。
    static func defaultMessage(fileCount: Int) -> String {
        "确定要将 \(fileCount) 个项目移到废纸篓吗？"
    }

    /// 是否需要弹确认框（纯决策函数，供测试与统一入口共用）。
    /// - 0 个条目：无需确认（直接执行空操作）
    /// - 用户已勾选"不再询问"：跳过
    /// - 无宿主窗口：跳过（无法展示，直接执行，与既有回退行为一致）
    static func shouldConfirm(fileCount: Int,
                              confirmDisabled: Bool,
                              windowAvailable: Bool,
                              isPermanent: Bool = false) -> Bool {
        guard fileCount > 0 else { return false }
        if !isPermanent && confirmDisabled { return false }
        if !windowAvailable { return false }
        return true
    }

    /// 呈现删除确认（统一入口）。
    ///
    /// - Parameters:
    ///   - scope: 作用域。卡片内删除传 `.card(cardID)`；查重窗等多窗场景传 `.window`。
    static func present(fileCount: Int,
                        message: String? = nil,
                        confirmButtonTitle: String = FFNaming.moveToTrashBase,
                        isPermanent: Bool = false,
                        sampleNames: [String] = [],
                        scope: FFGlassDialogScope = .window,
                        onConfirm: @escaping () -> Void) {
        let dontAsk = FFGlassToggleDraft(false)
        // P1-2：单文件删除时标题直接带上该文件名（多文件保持原通用标题）。
        let baseTitle = isPermanent ? "确认永久删除" : "移到废纸篓"
        let singleName = fileCount == 1 ? sampleNames.first : nil
        var model = FFGlassDialogModel(
            title: singleName.map { "\(baseTitle)「\($0)」" } ?? baseTitle,
            message: message ?? defaultMessage(fileCount: fileCount),
            iconSymbol: "trash.fill",
            isDestructive: true)
        model.blocksScrimDismiss = isPermanent
        if !sampleNames.isEmpty {
            model.well = .list(Array(sampleNames.prefix(8)))
        }
        // 「不再询问」只在可恢复删除时提供 —— 永久删除每次都要问。
        if !isPermanent {
            model.accessoryToggle = (dontAsk.binding, label: "不再询问（可在设置中重新开启）")
        }
        model.buttons = [
            .cancel { },
            .destructive(confirmButtonTitle) { },
        ]
        FFGlassDialogHost.present(model, scope: scope) { index in
            guard index == 1 else { return }
            if !isPermanent && dontAsk.value {
                Defaults[.deleteConfirmDisabled] = true
            }
            onConfirm()
        }
    }

    /// T07（Plan 07）· 永久删除的强制二次确认（**永不**读「不再询问」开关）。
    ///
    /// 与 `confirmDelete` 的两处关键差别保持不变：
    /// 1. 没有 `confirmDisabled` 分支 —— 永久删除每次都要问；
    /// 2. 无窗口时**不执行**（宁可什么都不做并 beep，也不能在没有任何确认的情况下删数据）。
    static func confirmImmediateDelete(fileCount: Int,
                                      sampleName: String?,
                                      window: NSWindow?,
                                      scope: FFGlassDialogScope = .window,
                                      onConfirm: @escaping () -> Void) {
        guard fileCount > 0 else { return }
        guard window != nil else {
            NSSound.beep()
            return
        }
        let message = fileCount == 1
            ? "确定要立即删除「\(sampleName ?? "该项目")」吗？"
            : "确定要立即删除这 \(fileCount) 个项目吗？"
        // P1-2：scope 由调用方按当前焦点卡传入（无焦点卡时才回退 .window）；
        // 单文件时把文件名同时作为 sampleNames 传入，标题与内凹列表井都能直接显示文件名。
        present(fileCount: fileCount,
                message: message,
                confirmButtonTitle: "立即删除",
                isPermanent: true,
                sampleNames: sampleName.map { [$0] } ?? [],
                scope: scope,
                onConfirm: onConfirm)
    }

    /// 全应用唯一的破坏性删除确认入口。
    static func confirmDelete(fileCount: Int,
                              window: NSWindow?,
                              message: String? = nil,
                              confirmButtonTitle: String = FFNaming.moveToTrashBase,
                              isPermanent: Bool = false,
                              sampleNames: [String] = [],
                              scope: FFGlassDialogScope? = nil,
                              action: @escaping () -> Void) {
        let disabled = Defaults[.deleteConfirmDisabled]
        guard shouldConfirm(fileCount: fileCount,
                            confirmDisabled: disabled,
                            windowAvailable: window != nil,
                            isPermanent: isPermanent) else {
            action()
            return
        }
        // P1-2：单文件（可恢复）删除的正文直接点名该文件，而不是泛泛的「1 个项目」。
        let singleName = fileCount == 1 ? sampleNames.first : nil
        let resolvedMessage: String? = message
            ?? singleName.map { "确定要将「\($0)」移到废纸篓吗？" }
        present(fileCount: fileCount,
                message: resolvedMessage,
                confirmButtonTitle: confirmButtonTitle,
                isPermanent: isPermanent,
                sampleNames: sampleNames,
                scope: scope ?? .window,
                onConfirm: action)
    }
}