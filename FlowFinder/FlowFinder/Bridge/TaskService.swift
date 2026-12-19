import Foundation
import Combine

/// N06（2026-12-02）：任务类型。任务环与任务面板据此选图标、决定能否撤销。
///
/// 为什么不做成字符串：撤销动作只有复制/移动能回滚（有源有目标），
/// 回收站/压缩/其他都不可撤销，靠字符串比较迟早写错一个 case。
enum FFTaskOperationKind: String, Equatable {
    case copy
    case move
    case trash
    case archive
    case other

    var title: String {
        switch self {
        case .copy: return "复制"
        case .move: return "移动"
        case .trash: return "移到废纸篓"
        case .archive: return "压缩"
        case .other: return "处理"
        }
    }

    /// 可撤销的类型：只有复制与移动能凭「源 + 目标」精确回滚。
    var isUndoable: Bool {
        switch self {
        case .copy, .move: return true
        case .trash, .archive, .other: return false
        }
    }
}

struct FFTask: Identifiable, Equatable {
    let id: String
    var title: String
    var detail: String
    var completedBytes: Int64
    var totalBytes: Int64
    var state: FFTaskState
    let startedAt: Date
    /// 任务作用的对象（R4-24）：任务中心据此提供「定位」。nil = 这条任务没有可跳转的东西。
    var locationPath: String? = nil

    // MARK: - N06 任务面板字段

    /// 任务类型（决定图标、能否撤销）。
    var operationKind: FFTaskOperationKind = .other
    /// 操作源（复制/移动的来源目录或单文件），面板「源」一栏可跳转。
    var sourcePath: String? = nil
    /// 本批涉及的具体条目（最多展示前 5 条）。
    var items: [String] = []
    /// 进入终态的时刻；进行中为 nil。
    var finishedAt: Date? = nil
    /// 已被撤销。撤销是一次性动作，标记后不再允许二次撤销。
    var isUndone: Bool = false
    /// 失败详情（`state == .failed` 时的完整原因，比 statusText 里的短句更详细）。
    var errorDetail: String? = nil

    /// 结束到现在的耗时描述（进行中返回 nil）。
    var elapsedText: String? {
        guard let finishedAt else { return nil }
        let seconds = max(0, finishedAt.timeIntervalSince(startedAt))
        if seconds < 1 { return "不足 1 秒" }
        if seconds < 60 { return String(format: "%.1f 秒", seconds) }
        let minutes = Int(seconds) / 60
        let rest = Int(seconds) % 60
        return rest == 0 ? "\(minutes) 分" : "\(minutes) 分 \(rest) 秒"
    }

    var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(completedBytes) / Double(totalBytes)))
    }

    var isActive: Bool {
        switch state {
        case .queued, .running, .paused: return true
        case .finished, .failed, .cancelled: return false
        }
    }

    var statusText: String {
        switch state {
        case .queued: return "等待中"
        case .running: return "进行中"
        case .paused: return "已暂停"
        case .finished: return "已完成"
        case .failed(let reason): return "失败：\(reason)"
        case .cancelled: return "已取消"
        }
    }
}

enum FFTaskState: Equatable {
    case queued
    case running
    case paused
    case finished
    case failed(String)
    case cancelled
}

/// 应用任务真值：复制/移动/查重等操作写入进度，任务中心只读订阅。
/// 服务本身不执行文件操作；取消/重试由任务拥有者注入闭包。
final class FFTaskService: ObservableObject {

    static let shared = FFTaskService()

    @Published private(set) var tasks: [FFTask] = []

    /// N06：历史条数上限。超限只淘汰**已完成**的最旧条目，绝不淘汰进行中的任务。
    static let historyLimit = 50

    private var cancelHandlers: [String: () -> Void] = [:]
    private var retryHandlers: [String: () -> Void] = [:]
    private var pauseHandlers: [String: () -> Void] = [:]
    private var resumeHandlers: [String: () -> Void] = [:]
    private var undoHandlers: [String: () -> Void] = [:]

    init() {}

    func upsert(_ task: FFTask) {
        let signpost = FFPerf.begin("Task.publish")
        defer { FFPerf.end("Task.publish", signpost) }
        var incoming = task
        // N06：进终态却没带 finishedAt 的调用点（旧管线）自动补一个，
        // 否则面板的「耗时」永远空着，用户看不出这批到底跑了多久。
        if !incoming.isActive, incoming.finishedAt == nil { incoming.finishedAt = Date() }
        if let index = tasks.firstIndex(where: { $0.id == incoming.id }) {
            // 终态是事实的终点：迟到的进度不能把已结束的任务改回「进行中」（R4-02）。
            // 重新激活只走 retry()。
            guard tasks[index].isActive || !incoming.isActive else { return }
            // 撤销标记不可被后续同 id 的写入洗掉：一旦撤过就是撤过。
            if tasks[index].isUndone { incoming.isUndone = true }
            guard tasks[index] != incoming else { return }
            tasks[index] = incoming
        } else {
            tasks.append(incoming)
            trimHistoryIfNeeded()
        }
    }

    /// 只淘汰最旧的**已完成**条目；进行中/排队/暂停的一律不动。
    private func trimHistoryIfNeeded() {
        guard tasks.count > Self.historyLimit else { return }
        var excess = tasks.count - Self.historyLimit
        var index = 0
        while excess > 0, index < tasks.count {
            if !tasks[index].isActive {
                let removedID = tasks[index].id
                tasks.remove(at: index)
                cancelHandlers.removeValue(forKey: removedID)
                retryHandlers.removeValue(forKey: removedID)
                pauseHandlers.removeValue(forKey: removedID)
                resumeHandlers.removeValue(forKey: removedID)
                undoHandlers.removeValue(forKey: removedID)
                excess -= 1
            } else {
                index += 1
            }
        }
    }

    func setCancelHandler(for id: String, handler: @escaping () -> Void) {
        cancelHandlers[id] = handler
    }

    func setRetryHandler(for id: String, handler: @escaping () -> Void) {
        retryHandlers[id] = handler
    }

    // MARK: - N06 暂停 / 继续 / 撤销

    func setPauseHandler(for id: String, handler: @escaping () -> Void) {
        pauseHandlers[id] = handler
    }

    func setResumeHandler(for id: String, handler: @escaping () -> Void) {
        resumeHandlers[id] = handler
    }

    /// 注入撤销动作。只有真正持有「源/目标」两侧信息的调用方才能提供。
    func setUndoHandler(for id: String, handler: @escaping () -> Void) {
        undoHandlers[id] = handler
    }

    func canCancel(_ id: String) -> Bool {
        cancelHandlers[id] != nil && tasks.first(where: { $0.id == id })?.isActive == true
    }

    func canRetry(_ id: String) -> Bool {
        retryHandlers[id] != nil && tasks.first(where: { $0.id == id })?.isActive == false
    }

    /// 能否暂停：必须有注入的暂停闭包，且任务正处于 running。
    func canPause(_ id: String) -> Bool {
        guard let task = tasks.first(where: { $0.id == id }) else { return false }
        return pauseHandlers[id] != nil && task.state == .running
    }

    /// 能否继续：必须有注入的继续闭包，且任务正处于 paused。
    func canResume(_ id: String) -> Bool {
        guard let task = tasks.first(where: { $0.id == id }) else { return false }
        return resumeHandlers[id] != nil && task.state == .paused
    }

    /// 能否撤销：已进终态、未被撤销过、类型可撤销、且注入了撤销闭包。
    func canUndo(_ id: String) -> Bool {
        guard let task = tasks.first(where: { $0.id == id }) else { return false }
        return undoHandlers[id] != nil
            && !task.isActive
            && !task.isUndone
            && task.operationKind.isUndoable
    }

    func cancel(_ id: String) {
        guard canCancel(id), let cancel = cancelHandlers.removeValue(forKey: id) else { return }
        cancel()
        if let index = tasks.firstIndex(where: { $0.id == id && $0.isActive }) {
            tasks[index].state = .cancelled
        }
    }

    func retry(_ id: String) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].state = .queued
        tasks[index].completedBytes = 0
        retryHandlers[id]?()
    }

    /// N06：暂停。只有注入了暂停闭包且任务正在跑时才生效。
    func pause(_ id: String) {
        guard let index = tasks.firstIndex(where: { $0.id == id }), canPause(id) else { return }
        pauseHandlers[id]?()
        tasks[index].state = .paused
    }

    /// N06：继续。与 pause 对称。
    func resume(_ id: String) {
        guard let index = tasks.firstIndex(where: { $0.id == id }), canResume(id) else { return }
        resumeHandlers[id]?()
        tasks[index].state = .running
    }

    /// N06：撤销。幂等 —— 先标记再执行，且立刻摘掉撤销闭包，
    /// 所以连点两下只回滚一次（第二下 canUndo 已经是 false）。
    func undo(_ id: String) {
        guard let index = tasks.firstIndex(where: { $0.id == id }), canUndo(id) else { return }
        let handler = undoHandlers.removeValue(forKey: id)
        tasks[index].isUndone = true
        handler?()
    }

    func removeFinished() {
        let removed = tasks.filter { !$0.isActive }.map(\.id)
        tasks.removeAll { task in
            switch task.state {
            case .finished, .cancelled: return true
            default: return false
            }
        }
        for id in removed {
            cancelHandlers.removeValue(forKey: id)
            retryHandlers.removeValue(forKey: id)
            pauseHandlers.removeValue(forKey: id)
            resumeHandlers.removeValue(forKey: id)
            undoHandlers.removeValue(forKey: id)
        }
    }
}

// MARK: - 任务存在与聚合进度（底栏任务按钮）

/// 底栏任务按钮需要的只读快照：
/// - `hasTasks`：有任何任务记录（含已完成/失败/取消，直到清除）
/// - `progress`：活动任务（排队/进行中/暂停）的平均进度；无活动但有记录 = 1
struct FFTaskSummary: Equatable {
    let hasTasks: Bool
    let activeCount: Int
    let progress: Double

    static let empty = FFTaskSummary(hasTasks: false, activeCount: 0, progress: 0)
}

enum FFTaskPresence {

    /// 合并 App 任务（复制/整理等）与 Rust 系统任务。
    static func summary(appTasks: [FFTask] = FFTaskService.shared.tasks,
                        systemTasks: [TaskInfo] = TaskSchedulerManager.shared.allTasks) -> FFTaskSummary {
        let total = appTasks.count + systemTasks.count
        guard total > 0 else { return .empty }

        let activeApp = appTasks.filter(\.isActive)
        let activeSystem = systemTasks.filter { $0.isActive }
        let activeCount = activeApp.count + activeSystem.count

        // 没有活动任务时注满：历史记录只用于保持入口存在，不再计算平均。
        guard activeCount > 0 else {
            return FFTaskSummary(hasTasks: true, activeCount: 0, progress: 1)
        }

        let values = activeApp.map { $0.progress } + activeSystem.map { $0.progress }
        let average = values.reduce(0, +) / Double(values.count)
        return FFTaskSummary(hasTasks: true,
                             activeCount: activeCount,
                             progress: min(1, max(0, average)))
    }
}
