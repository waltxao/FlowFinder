import Foundation

/// **W8-3.2**：降栏恢复记忆（60 秒限时状态机，纯值类型 + 注入时钟）。
///
/// 用户场景：3 栏时把窗口拖窄 → 系统自动降到 2 栏保可读性。但用户很可能只是
/// 「暂时拖窄看一眼」，很快又拖回来 —— 如果立刻正式降级，那张卡就永远回不来了。
/// 因此给 60 秒的「悔过期」：期间拉回足够宽度自动恢复，超时则正式降级。
///
/// 三个字段就是全部状态，时钟通过 `now` 注入，单测可瞬时验证 59s / 61s 两档。
public struct FFColumnDemotionMemory: Equatable {

    /// 降栏前的栏数（`nil` = 当前没有待恢复的记忆）。
    public private(set) var demotedFromColumns: Int?
    /// 降栏发生的时刻（`windowDidEndLiveResize` 起算点）。
    public private(set) var startedAt: Date?
    /// 恢复窗口时长（秒）。
    /// 恢复窗口时长（秒）。
    ///
    /// **W9-3.3（用户裁定）**：60 → **9**。60 秒太长 —— 用户往往「拖窄看一眼就拖回去」，
    /// 但 60 秒的悔过期意味着界面会一直吊着一个待还原意图；9 秒足够覆盖「拖一下再拖回」
    /// 的手速，又不会让状态长期悬着。
    public static let recoveryWindow: TimeInterval = 9

    public init() {}

    public init(demotedFromColumns: Int?, startedAt: Date?) {
        self.demotedFromColumns = demotedFromColumns
        self.startedAt = startedAt
    }

    /// 是否有待恢复记忆。
    public var isArmed: Bool { demotedFromColumns != nil && startedAt != nil }

    /// 记录一次降栏。
    ///
    /// `from` 必须**大于**当前降到的栏数，否则没有可恢复的目标，直接不记。
    public mutating func recordDemotion(from columns: Int, at now: Date) {
        guard columns > 1 else { return }
        demotedFromColumns = columns
        startedAt = now
    }

    /// **W9-3.3**：带「降到几栏」的重载 —— 便于调用方一次表达完整语义。
    public mutating func recordDemotion(from columns: Int, to demotedTo: Int, at now: Date) {
        guard columns > demotedTo, columns > 1 else { return }
        demotedFromColumns = columns
        startedAt = now
    }

    /// **W9-3.3**：按当前允许栏数求恢复目标（命名对齐施工单）。
    ///
    /// 与 `recoveryTarget(maxAllowed:at:)` 同一逻辑，只是换个更直白的标签，
    /// 让调用点读起来就是「按允许栏数找恢复目标」。
    public func recoveryTarget(forAllowedColumns allowed: Int) -> Int? {
        recoveryTarget(maxAllowed: allowed, at: Date())
    }

    /// 是否有待恢复记忆（施工单命名）。
    public var isActive: Bool { isArmed }

    /// 距起算点已过去的秒数。
    public func elapsed(since now: Date) -> TimeInterval {
        guard let startedAt else { return .infinity }
        return now.timeIntervalSince(startedAt)
    }

    /// 记忆是否已过期（超过 60 秒）。
    public func isExpired(at now: Date) -> Bool {
        guard isArmed else { return true }
        return elapsed(since: now) > Self.recoveryWindow
    }

    /// 尝试恢复：窗口宽度重新满足原栏数时调用。
    ///
    /// - Parameters:
    ///   - maxAllowed: 当前窗宽允许的最大栏数。
    ///   - now: 当前时刻。
    /// - Returns: 应恢复到的栏数；`nil` 表示不恢复（未武装 / 已过期 / 仍放不下）。
    public func recoveryTarget(maxAllowed: Int, at now: Date) -> Int? {
        guard isArmed, let target = demotedFromColumns, !isExpired(at: now) else { return nil }
        guard maxAllowed >= target else { return nil }
        return target
    }

    /// 过期检查：供宿主在定时器/宽度变化时调用，返回「应正式降级」的布尔。
    ///
    /// 一旦过期，调用方应当 `clear()`，把当前降栏状态固化下来。
    public func shouldFinalize(at now: Date) -> Bool {
        isArmed && isExpired(at: now)
    }

    /// 清空记忆（恢复成功 / 过期固化 / 主动操作取消）。
    public mutating func clear() {
        demotedFromColumns = nil
        startedAt = nil
    }
}