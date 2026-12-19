import SwiftUI
import AppKit

/// Wave 4B · W4B-0.1 / Wave 4C · W4C-2：**穿透型 SwiftUI 宿主**。
///
/// 卡片级弹窗层要盖在文件列表上方，但它**平时是空的** ——
/// 空白处必须把点击原样交给下面的列表，否则整张卡都点不动。
///
/// **W4C-2 修复的误穿透**：旧实现只要 `hit === self` 就返回 `nil`。
/// 但 macOS SwiftUI 的 `ZStack` / `Rectangle` / 按钮都由 DisplayList 绘制，
/// **不创建子 `NSView`** —— `super.hitTest(point)` 几乎总是返回 `self`。
/// 于是弹窗与 Toast 的按钮点击被原样穿到下层文件列表里，弹窗点不动。
/// 现在改为「按宿主状态判定」：模态期间 100% 吃掉点击，空闲时 100% 穿透。
final class FFPassThroughHostingView<Content: View>: NSHostingView<Content> {

    /// 命中判定钩子：`true` = 吞掉该点（弹窗/Toast 需要可点），`false` = 穿透。
    ///
    /// 由挂载方按自己的作用域语义注入（卡片级看本卡有没有弹窗/Toast，
    /// 窗口级看是不是窗口作用域）。不注入时退化为「永不吃」——
    /// 也就是纯装饰层，绝不会凭空挡住下层交互。
    var shouldInterceptHitTest: ((NSPoint) -> Bool)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let shouldInterceptHitTest, shouldInterceptHitTest(point) else { return nil }
        // 吞掉：返回自身（或真正的子视图）。SwiftUI 的按钮由 DisplayList 绘制，
        // 没有子 NSView，因此这里必须回落到 `self` 才能收到点击。
        return super.hitTest(point) ?? self
    }
}

/// Wave 4B · W4B-0.1 / Wave 4C · W4C-2：**卡片级弹窗 / Toast 宿主**（`.card(cardID)` 作用域）。
struct FFCardDialogOverlayView: View {

    @ObservedObject var presenter: FFGlassDialogPresenter
    @ObservedObject var toastManager: FFGlassToastManager
    let cardID: UUID
    /// 底坞占用高度（Toast 需要避让，绝不压在底坞上）。
    var dockHeight: CGFloat = 0
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    private var activeModel: FFGlassDialogModel? {
        guard presenter.activeScope == .card(cardID) else { return nil }
        return presenter.activeDialog
    }

    private var cardToasts: [FFGlassToastItem] {
        toastManager.visible.filter { $0.scope == .card(cardID) }
    }

    var body: some View {
        // **W4C-2**：真正用 `GeometryReader` 实时读宽度 —— 卡片拖中缝 /
        // 单双栏切换后弹体夹紧必须立即跟上，不能停留在建视图时的快照。
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                if let model = activeModel {
                    scrim(model)
                    dialog(model, availableWidth: geo.size.width)
                }
                if !cardToasts.isEmpty {
                    toastStack
                        .padding(.bottom, dockHeight + FFGlassDialogMetrics.toastOffsetAboveDock)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func scrim(_ model: FFGlassDialogModel) -> some View {
        // **W7-2**：遮罩必须 `.ignoresSafeArea()` —— 否则在顶栏安全区内会留一条白边，
        // 真机上是「弹窗出现时顶部横着一条白带」的断层感。
        Rectangle()
            .fill(Color.black.opacity(isDark ? 0.32 : 0.18))
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture {
                guard !model.blocksScrimDismiss else { return }
                presenter.dismiss()
            }
    }

    private func dialog(_ model: FFGlassDialogModel, availableWidth: CGFloat) -> some View {
        let clamped = min(model.width,
                          max(280, availableWidth - FFGlassDialogMetrics.cardHorizontalInset))
        return FFGlassDialog(model: model, onFinish: { presenter.finish(index: $0) })
            .frame(width: clamped)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var toastStack: some View {
        VStack(spacing: 6) {
            ForEach(cardToasts) { item in
                FFGlassToastBanner(item: item,
                                   onAction: { toastManager.performAction(item.id) })
                    .onHover { inside in
                        toastManager.setPaused(item.id, paused: inside)
                    }
            }
        }
        .padding(.horizontal, 12)
    }

    // MARK: - 命中判定（W4C-2）

    /// 卡片级宿主的命中规则：
    ///   · 有本卡 L1 弹窗 → 整卡模态，**全部吃掉**（Scrim 与按钮都要可点）；
    ///   · 只有本卡 Toast → 只吃底部 Toast 带（`dockHeight + 120` 以内），其余穿透；
    ///   · 都没有 → 完全不拦。
    static func shouldIntercept(point: NSPoint,
                                hostBounds: NSRect,
                                cardID: UUID,
                                dockHeight: CGFloat,
                                presenter: FFGlassDialogPresenter,
                                toastManager: FFGlassToastManager) -> Bool {
        if presenter.activeScope == .card(cardID), presenter.activeDialog != nil {
            return true
        }
        let hasCardToast = toastManager.visible.contains { $0.scope == .card(cardID) }
        guard hasCardToast else { return false }
        // AppKit 非翻转坐标：y 从底边起算，Toast 贴底。
        return point.y <= dockHeight + 120
    }
}

/// Wave 4B · W4B-0.1 / Wave 4C · W4C-2：**窗口级弹窗 / Toast 宿主**（`.window` 作用域）。
struct FFWindowDialogOverlayView: View {

    @ObservedObject var presenter: FFGlassDialogPresenter
    @ObservedObject var toastManager: FFGlassToastManager
    var topBarHeight: CGFloat = FFTopBarMetrics.height
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    private var activeModel: FFGlassDialogModel? {
        presenter.activeScope == .window ? presenter.activeDialog : nil
    }

    private var windowToasts: [FFGlassToastItem] {
        toastManager.visible.filter { $0.scope == .window }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                if let model = activeModel {
                    // **W7-2**：卡片级遮罩同样忽略安全区，消除顶栏白条断层。
                    Rectangle()
                        .fill(Color.black.opacity(isDark ? 0.28 : 0.14))
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard !model.blocksScrimDismiss else { return }
                            presenter.dismiss()
                        }
                    FFGlassDialog(model: model, onFinish: { presenter.finish(index: $0) })
                        .frame(width: min(model.width, max(280, geo.size.width - 40)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if !windowToasts.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(windowToasts) { item in
                            FFGlassToastBanner(item: item,
                                               onAction: { toastManager.performAction(item.id) })
                                .onHover { inside in
                                    toastManager.setPaused(item.id, paused: inside)
                                }
                        }
                    }
                    .padding(.top, topBarHeight + FFGlassDialogMetrics.toastOffsetBelowTopBar)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 窗口级宿主的命中规则：
    ///   · 有窗口级 L1 弹窗 → 全窗吃掉；
    ///   · 只有窗口级 Toast → 只吃顶栏下方 Toast 带，其余穿透；
    ///   · 都没有 → 完全不拦（否则整个窗口点不动）。
    static func shouldIntercept(point: NSPoint,
                                hostBounds: NSRect,
                                topBarHeight: CGFloat,
                                presenter: FFGlassDialogPresenter,
                                toastManager: FFGlassToastManager) -> Bool {
        if presenter.activeScope == .window, presenter.activeDialog != nil {
            return true
        }
        let hasToast = toastManager.visible.contains { $0.scope == .window }
        guard hasToast else { return false }
        // AppKit 非翻转坐标：顶栏在上方，Toast 带从 bounds.height - (topBar + 120) 起。
        return point.y >= hostBounds.height - (topBarHeight + 120)
    }
}