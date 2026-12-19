import SwiftUI
import AppKit
import Combine

/// 非隔离的轻量入口，供**既有** AppKit 代码在不确定线程的闭包里调用。
///
/// 为什么不把所有调用点都标 `@MainActor`：那会沿调用链一路上溯
/// （`presentError` → 各 action → 各种 `@objc` / 后台闭包），
/// 每加一个标注就把下一个调用方逼成编译错误，最终改动面远超「替换弹窗」本身。
/// 这里做一个集中的桥：主线程直接跑，非主线程派发过去。
enum FFGlassToast {
    static func show(kind: FFGlassToastKind,
                     title: String,
                     message: String? = nil,
                     scope: FFGlassDialogScope = .window,
                     actionTitle: String? = nil,
                     action: (() -> Void)? = nil) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                FFGlassToastManager.shared.show(kind: kind,
                                                title: title,
                                                message: message,
                                                scope: scope,
                                                actionTitle: actionTitle,
                                                action: action)
            }
        } else {
            DispatchQueue.main.async {
                FFGlassToastManager.shared.show(kind: kind,
                                                title: title,
                                                message: message,
                                                scope: scope,
                                                actionTitle: actionTitle,
                                                action: action)
            }
        }
    }
}

/// Wave 4A · W4A-1.1 / W4A-2：**L4 Toast 队列的唯一管理者**。
///
/// 为什么要有队列而不是「来一条显示一条」：
/// 批量操作（删除 200 个文件、同步 600 项）会连续抛出提示。
/// 全都叠上去的话，用户看到的是屏幕上糊成一片的胶囊，等于什么都没看到。
/// 上限 2 条、先进先出、过期自动弹掉 —— 这是「让提示可被读到」的最低条件。
@MainActor
final class FFGlassToastManager: ObservableObject {

    static let shared = FFGlassToastManager()

    /// 当前在屏的 Toast（最多 `toastMaxVisible` 条）。
    @Published private(set) var visible: [FFGlassToastItem] = []
    /// 每条 Toast 的动作回调（按 id 存；关闭时清理，避免闭包泄漏）。
    private var actions: [UUID: () -> Void] = [:]
    /// 每条 Toast 的倒计时任务。
    private var timers: [UUID: Task<Void, Never>] = [:]
    /// 悬停中的 Toast（暂停倒计时）。
    private var paused: Set<UUID> = []
    /// **W4B-0.3**：每条 Toast 的剩余时长与本次计时起点。
    ///
    /// 旧实现嘴上说「恢复时重起一段剩余时长」，代码却每次都按满额 `item.duration`
    /// 重头计时 —— 用户悬停 5 秒再移开，那条本该马上消失的 Toast 又活满一整轮。
    /// 现在真记账：暂停时扣减已流逝、恢复时按剩余重建 Task。
    private var remaining: [UUID: TimeInterval] = [:]
    private var timerStartedAt: [UUID: Date] = [:]
    /// 剩余时长下限：用户移开鼠标后不会「瞬间消失」（否则读不完）。
    static let minimumResumeDuration: TimeInterval = 0.8
    /// 排队等待显示的（超出上限时暂存）。
    private var pending: [FFGlassToastItem] = []

    private init() {}

    // MARK: - 展示

    /// 弹一条 Toast。
    ///
    /// - Parameters:
    ///   - kind: 语义色（成功/错误/警告/信息）。
    ///   - title: 主文案（一行）。
    ///   - message: 补充说明（可选，一行）。
    ///   - scope: `.card(cardID)` 锚在底坞上方 12pt；`.window` 锚在顶栏下方 12pt。
    ///   - actionTitle: 右侧胶囊按钮文字（如「撤销」）；传了就用 5.5s 时长。
    ///   - action: 按钮回调。
    @discardableResult
    func show(kind: FFGlassToastKind,
              title: String,
              message: String? = nil,
              scope: FFGlassDialogScope = .window,
              actionTitle: String? = nil,
              action: (() -> Void)? = nil) -> UUID {
        let duration = actionTitle == nil
            ? FFGlassDialogMetrics.toastDurationPlain
            : FFGlassDialogMetrics.toastDurationWithAction
        let item = FFGlassToastItem(id: UUID(),
                                    kind: kind,
                                    title: title,
                                    message: message,
                                    actionTitle: actionTitle,
                                    scope: scope,
                                    duration: duration)
        if let action { actions[item.id] = action }
        enqueue(item)
        return item.id
    }

    /// 动作回调（供视图层调用后立即关闭）。
    func performAction(_ id: UUID) {
        let action = actions[id]
        dismiss(id)
        action?()
    }

    /// 手动关闭一条。
    func dismiss(_ id: UUID) {
        timers[id]?.cancel()
        timers[id] = nil
        actions[id] = nil
        paused.remove(id)
        remaining[id] = nil
        timerStartedAt[id] = nil
        visible.removeAll { $0.id == id }
        drainPending()
    }

    /// 悬停暂停 / 恢复倒计时。
    ///
    /// 实现是「取消 task、恢复时重新起一段**剩余时长**」而不是「暂停 task」——
    /// SwiftUI 的 `Task.sleep` 没有 pause，重起一段是唯一可靠做法。
    func setPaused(_ id: UUID, paused isPaused: Bool) {
        guard let item = visible.first(where: { $0.id == id }) else { return }
        if isPaused {
            guard !paused.contains(id) else { return }
            paused.insert(id)
            // 扣减已流逝：剩余 = 上一轮剩余 − (now − 起点)。
            let base = remaining[id] ?? item.duration
            let elapsed = timerStartedAt[id].map { Date().timeIntervalSince($0) } ?? 0
            remaining[id] = max(Self.minimumResumeDuration, base - elapsed)
            timers[id]?.cancel()
            timers[id] = nil
            timerStartedAt[id] = nil
        } else {
            guard paused.contains(id) else { return }
            paused.remove(id)
            startTimer(for: id)
        }
    }

    /// 清空（测试与关窗时用）。
    func dismissAll() {
        for id in visible.map(\.id) {
            timers[id]?.cancel()
            actions[id] = nil
        }
        timers.removeAll()
        paused.removeAll()
        remaining.removeAll()
        timerStartedAt.removeAll()
        visible.removeAll()
        pending.removeAll()
    }

    // MARK: - 内部

    private func enqueue(_ item: FFGlassToastItem) {
        if visible.count < FFGlassDialogMetrics.toastMaxVisible {
            visible.append(item)
            startTimer(for: item.id)
        } else {
            pending.append(item)
        }
    }

    private func drainPending() {
        while visible.count < FFGlassDialogMetrics.toastMaxVisible, !pending.isEmpty {
            let next = pending.removeFirst()
            visible.append(next)
            startTimer(for: next.id)
        }
    }

    private func startTimer(for id: UUID) {
        timers[id]?.cancel()
        guard let item = visible.first(where: { $0.id == id }) else { return }
        // 首轮用满额时长；恢复轮用记账后的剩余时长。
        let duration = remaining[id] ?? item.duration
        remaining[id] = duration
        timerStartedAt[id] = Date()
        timers[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.dismiss(id) }
        }
    }

    /// 测试钩子：某条 Toast 的剩余时长（`nil` = 未记账）。
    func remainingDurationForTesting(_ id: UUID) -> TimeInterval? { remaining[id] }
}