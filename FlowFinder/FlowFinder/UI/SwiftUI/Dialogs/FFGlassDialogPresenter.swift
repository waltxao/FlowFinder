import SwiftUI
import AppKit

/// Wave 4A · W4A-1.1 / Wave 4B · W4B-0.1：**弹窗呈现器** —— 全仓「要弹点东西」的唯一入口。
///
/// 这是替代 `NSAlert` 的关键一步。`NSAlert.runModal()` 的问题不只是样式：
/// 它在主线程开一个**独立 run loop**，于是：
///   · 单测必须为每次弹窗准备拦截钩子，否则整轮 `xctest` 卡死；
///   · 调用方拿到的是阻塞式返回值，没法在弹窗期间继续处理别的事件。
///
/// 这里的每个 API 都是**非阻塞**的：弹窗进视图树、回调带结果出来。
/// 同时保留一个 `testInterceptor`，让测试能「假装用户点了某个按钮」而不真的渲染 ——
/// 这是把 43 处 `NSAlert` 迁移过来之后，测试仍能全绿的前提。
///
/// **W4B-0.1 修复的静默黑洞**：本类原来只写了 `@Published` 却**没有遵循
/// `ObservableObject`**，全仓也没有任何视图订阅它 —— 于是 `present(...)` 只是把值写进
/// 一个没人看的属性，弹窗永远不会出现在屏幕上。Toast 侧是同一个病（`FFGlassToastBanner`
/// 定义完整、0 处引用）。现在遵循 `ObservableObject` 并由 `FFGlassOverlayHosts.swift`
/// 的卡片级 / 窗口级宿主真实订阅。
@MainActor
final class FFGlassDialogPresenter: ObservableObject {

    static let shared = FFGlassDialogPresenter()

    /// 当前弹窗（`nil` 表示没有）。
    @Published private(set) var activeDialog: FFGlassDialogModel?
    /// 当前弹窗的作用域。
    @Published private(set) var activeScope: FFGlassDialogScope = .window

    /// **测试拦截钩子**。
    ///
    /// 非 nil 时：`present*` 不写 `activeDialog`、不渲染任何东西，
    /// 只把「本该弹出的模型」交给钩子，由测试决定返回哪个按钮的下标。
    /// 生产代码恒为 nil。
    var testInterceptor: ((FFGlassDialogModel, FFGlassDialogScope) -> Int?)?

    /// 完成回调（由视图层在按钮点击 / Scrim 点击时调用）。
    private var onFinish: ((Int?) -> Void)?

    private init() {}

    // MARK: - 作用域解析（纯函数，供测试直接调用）

    /// 把「调用方请求的作用域」按卡片宽度收敛成「实际应使用的作用域」。
    ///
    /// 窄卡兜底铁律：卡片级 L2 复杂工作表在 `cardWidth < 360pt` 时必须平滑升格为主窗居中，
    /// 否则表单会被挤成逐字换行。这个判定必须是**纯函数**——
    /// 只有纯函数才能被单测直接调用（W4B-0.7 禁止在测试里复制一份私有逻辑自测）。
    ///
    /// - Parameters:
    ///   - requested: 调用方请求的作用域。
    ///   - cardWidth: 目标卡片的当前宽度；`nil`（窗口级 / 未知）时原样返回。
    static func resolvedScope(_ requested: FFGlassDialogScope,
                              cardWidth: CGFloat?) -> FFGlassDialogScope {
        guard case .card = requested, let cardWidth else { return requested }
        return cardWidth < FFGlassDialogMetrics.narrowCardThreshold ? .window : requested
    }

    // MARK: - L1 呈现

    /// 呈现一个 L1 弹窗；点击任一按钮后回调该按钮下标并自动关闭。
    ///
    /// - Parameters:
    ///   - model: 弹窗内容。
    ///   - scope: `.card(id)` 只在该卡内显示；`.window` 覆盖主窗。
    ///   - completion: 按钮下标（从 0 起）；`nil` 表示被 Scrim 取消。
    func present(_ model: FFGlassDialogModel,
                 scope: FFGlassDialogScope,
                 cardWidth: CGFloat? = nil,
                 completion: ((Int?) -> Void)? = nil) {
        // W4C-2：**真正执行窄卡自动升格**。
        //
        // 旧实现定义了 `resolvedScope(_:cardWidth:)` 却从未调用 ——
        // 于是 `< 360pt` 的窄卡在真机上永远不会升格，表单被挤成逐字换行。
        let effectiveScope = Self.resolvedScope(scope, cardWidth: cardWidth)
        if let interceptor = testInterceptor {
            let index = interceptor(model, effectiveScope)
            completion?(index)
            return
        }
        // 并发覆盖：若已有弹窗在显示，必须先把**旧回调**以 `nil`（= 被取消）收尾。
        //
        // 不这么做的话，旧弹窗的 completion 永远不会被调用 —— 对调用方而言就是
        // 「我发了请求、什么也没发生」。这类静默泄漏在批量操作里会累积成卡死的流程。
        if activeDialog != nil {
            let previous = onFinish
            onFinish = nil
            previous?(nil)
        }
        activeDialog = model
        activeScope = effectiveScope
        FFWindowStateRegistry.shared.setActiveDialog(
            effectiveScope.cardID.map { FFActiveDialogToken.card(cardID: $0, id: UUID()) }
                ?? FFActiveDialogToken.window(id: UUID()))
        onFinish = { [weak self] index in
            self?.activeDialog = nil
            FFWindowStateRegistry.shared.setActiveDialog(.none)
            self?.onFinish = nil
            // 保存确认之后可能紧接「关闭最后一张卡片」，不能清掉新弹窗的回调。
            completion?(index)
        }
    }

    /// 视图层用：点了第 index 个按钮（`nil` = Scrim 取消）。
    func finish(index: Int?) { onFinish?(index) }

    /// 视图层用：点击 Scrim / 按 Esc 关闭（与「取消」等价）。
    func dismiss() { finish(index: nil) }

    // MARK: - 便捷 API

    /// 纯提示（替代「只有一个『好』按钮」的 `NSAlert`）。
    func presentAlert(title: String,
                      message: String? = nil,
                      iconSymbol: String = "info.circle.fill",
                      scope: FFGlassDialogScope = .window) {
        let model = FFGlassDialogModel(title: title,
                                       message: message,
                                       iconSymbol: iconSymbol,
                                       buttons: [.primary("好") { }])
        present(model, scope: scope)
    }

    /// 确认（替代「取消 / 确定」两钮 `NSAlert`）。
    func presentConfirm(title: String,
                        message: String? = nil,
                        confirmTitle: String = "确定",
                        cancelTitle: String = "取消",
                        isDestructive: Bool = false,
                        iconSymbol: String = "questionmark.circle.fill",
                        scope: FFGlassDialogScope = .window,
                        completion: ((Bool) -> Void)? = nil) {
        var model = FFGlassDialogModel(title: title,
                                       message: message,
                                       iconSymbol: iconSymbol,
                                       isDestructive: isDestructive)
        model.buttons = [
            .cancel(cancelTitle) { },
            isDestructive ? .destructive(confirmTitle) { } : .primary(confirmTitle) { },
        ]
        present(model, scope: scope) { index in
            completion?(index == 1)
        }
    }

    /// 单字段输入（替代「文本框 + 确定」`NSAlert`）。
    func presentInput(title: String,
                      message: String? = nil,
                      placeholder: String,
                      value: Binding<String>,
                      confirmTitle: String = "确定",
                      iconSymbol: String = "pencil.circle.fill",
                      scope: FFGlassDialogScope = .window,
                      completion: ((Bool) -> Void)? = nil) {
        var model = FFGlassDialogModel(title: title,
                                       message: message,
                                       iconSymbol: iconSymbol,
                                       well: .text(value, placeholder: placeholder))
        model.buttons = [.cancel { }, .primary(confirmTitle) { }]
        present(model, scope: scope) { index in
            completion?(index == 1)
        }
    }
}

/// 非隔离的弹窗入口，供既有 AppKit 代码在不确定线程的闭包里调用。
///
/// 与 `FFGlassToast` 同一个理由：把 `@MainActor` 沿调用链上溯会波及几十个方法，
/// 而真正需要隔离的只有「改状态」那几行。这里集中收口：主线程直接跑，否则派发。
enum FFGlassDialogHost {
    /// 呈现 L1 弹窗（非隔离入口）。
    static func present(_ model: FFGlassDialogModel,
                        scope: FFGlassDialogScope,
                        completion: ((Int?) -> Void)? = nil) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                FFGlassDialogPresenter.shared.present(model, scope: scope, completion: completion)
            }
        } else {
            DispatchQueue.main.async {
                FFGlassDialogPresenter.shared.present(model, scope: scope, completion: completion)
            }
        }
    }

    /// 纯提示（非隔离入口）。
    static func presentAlert(title: String,
                             message: String? = nil,
                             iconSymbol: String = "info.circle.fill",
                             scope: FFGlassDialogScope = .window) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                FFGlassDialogPresenter.shared.presentAlert(title: title,
                                                           message: message,
                                                           iconSymbol: iconSymbol,
                                                           scope: scope)
            }
        } else {
            DispatchQueue.main.async {
                FFGlassDialogPresenter.shared.presentAlert(title: title,
                                                           message: message,
                                                           iconSymbol: iconSymbol,
                                                           scope: scope)
            }
        }
    }

    /// 确认框（非隔离入口）。
    static func presentConfirm(title: String,
                               message: String? = nil,
                               confirmTitle: String = "确定",
                               cancelTitle: String = "取消",
                               isDestructive: Bool = false,
                               iconSymbol: String = "questionmark.circle.fill",
                               scope: FFGlassDialogScope = .window,
                               completion: ((Bool) -> Void)? = nil) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                FFGlassDialogPresenter.shared.presentConfirm(title: title,
                                                             message: message,
                                                             confirmTitle: confirmTitle,
                                                             cancelTitle: cancelTitle,
                                                             isDestructive: isDestructive,
                                                             iconSymbol: iconSymbol,
                                                             scope: scope,
                                                             completion: completion)
            }
        } else {
            DispatchQueue.main.async {
                FFGlassDialogPresenter.shared.presentConfirm(title: title,
                                                             message: message,
                                                             confirmTitle: confirmTitle,
                                                             cancelTitle: cancelTitle,
                                                             isDestructive: isDestructive,
                                                             iconSymbol: iconSymbol,
                                                             scope: scope,
                                                             completion: completion)
            }
        }
    }
}

/// 把 `FFWindowState.activeDialog` 写出去的注册表。
///
/// 为什么不直接持有某个 `FFWindowState`：弹窗可能发生在**任何**窗口里，
/// 也可能发生在没有窗口的启动期（`AppDelegate` 致命错误 / 多实例检测）。
/// 注册表让「谁持有窗口状态」变成可查询的，而不是靠全局单例硬猜。
///
/// **W4B-0.1 多窗口修正**：改为「按窗口登记 + 优先取 `NSApp.keyWindow`」的解析，
/// 而不是一个 `weak var` 被后登记者覆盖 —— 多窗口时后开的窗会抢走前一个窗的模态态写入。
@MainActor
final class FFWindowStateRegistry {

    static let shared = FFWindowStateRegistry()

    /// 弱引用盒。
    ///
    /// **W4C-1 根治的整窗泄漏**：旧实现把元组直接存进字典 ——
    /// `(window: NSWindow, state: FFWindowState)` 里的两个字段都是**强引用**。
    /// 全量 1,710 条测试每建一个 `MainWindowController` 就登记一次，
    /// 于是上百个已关闭窗口连同它们的 `NSHostingView` / `PaneViewModel` / `FileWatcher` /
    /// Combine 订阅 / 通知观察者全部滞留 —— 主线程队列被拖垮，
    /// 表现为 `TagRuleTests` / `PaneStateFlowTests` / `FFTagPhase5Tests` 等 49 条超时。
    /// 用弱引用盒之后，窗口一释放条目自然失效，不再需要谁记得来清理。
    private struct WeakWindowStateEntry {
        weak var window: NSWindow?
        weak var state: FFWindowState?
    }
    private var states: [ObjectIdentifier: WeakWindowStateEntry] = [:]
    /// 没有窗口期（启动 / 崩溃）的兜底状态（同样弱引用：它由 AppDelegate/MainWindowController 持有）。
    private weak var fallback: FFWindowState?

    private init() {}

    /// 登记某窗口的状态。
    func register(_ state: FFWindowState, for window: NSWindow?) {
        // 写入前顺手清掉已失效条目，避免字典无限增长。
        pruneDeadEntries()
        if let window {
            states[ObjectIdentifier(window)] = WeakWindowStateEntry(window: window, state: state)
        } else {
            fallback = state
        }
    }

    /// 兼容旧签名（Wave 4A 的 `register(_:)`）：登记为兜底状态。
    func register(_ state: FFWindowState) { register(state, for: nil) }

    /// 注销某窗口（窗口关闭时调用；即使不调，弱引用也会自然失效）。
    func unregister(window: NSWindow?) {
        guard let window else { return }
        states.removeValue(forKey: ObjectIdentifier(window))
    }

    /// 清掉窗口或状态已释放的条目。
    private func pruneDeadEntries() {
        states = states.filter { $0.value.window != nil && $0.value.state != nil }
    }

    /// 当前登记条数（测试用：验证窗口释放后归零）。
    var entryCountForTesting: Int {
        pruneDeadEntries()
        return states.count
    }

    /// 当前应写入的状态：优先 key window，其次 main window，最后兜底。
    private var activeState: FFWindowState? {
        pruneDeadEntries()
        if let key = NSApp.keyWindow,
           let hit = states[ObjectIdentifier(key)] { return hit.state }
        if let main = NSApp.mainWindow,
           let hit = states[ObjectIdentifier(main)] { return hit.state }
        if let any = states.values.first { return any.state }
        return fallback
    }

    func setActiveDialog(_ token: FFActiveDialogToken) {
        activeState?.activeDialog = token
    }

    /// 清空登记（测试 / 关窗）。
    func reset() {
        states.removeAll()
        fallback = nil
    }
}
