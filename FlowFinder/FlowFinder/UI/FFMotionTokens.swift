import SwiftUI
import QuartzCore

/// v0.8.1 Task 0.2 · 全局动效令牌单源（架构文档 §7.1 :248-317）。
///
/// 真源纪律：本文件是 M-01…M-08 全部弹簧与阈值的**唯一**定义处。
/// 任何 UI 代码需要动效数值时必须从这里取，禁止就地写裸 `Animation.spring(...)`
/// 或裸 `CASpringAnimation(...)`（架构 §7.3 防幻觉红线第 3 条的配套约束）。
public struct FFSpringSpec: Equatable {
    public let response: Double
    public let dampingFraction: Double

    public init(response: Double, dampingFraction: Double) {
        self.response = response
        self.dampingFraction = dampingFraction
    }

    /// SwiftUI 侧绑定。
    public var swiftUI: Animation { .spring(response: response, dampingFraction: dampingFraction) }

    /// AppKit CALayer 侧数学等价换算（mass = 1.0，ω = 2π/response，stiffness = ω²，damping = 2ζω）。
    /// 这是 AppKit 与 SwiftUI 两条渲染路径「同一个弹簧」的唯一保证，
    /// 所以 response 下限钳到 0.05 秒，避免 ω 发散成非法刚度。
    public func makeCASpring(keyPath: String) -> CASpringAnimation {
        let anim = CASpringAnimation(keyPath: keyPath)
        let omega = (2.0 * Double.pi) / max(0.05, response)
        anim.mass = 1.0
        anim.stiffness = CGFloat(omega * omega)
        anim.damping = CGFloat(2.0 * dampingFraction * omega)
        anim.duration = anim.settlingDuration
        return anim
    }
}

public enum FFMotionTokens {
    /// AppKit CALayer 侧唯一便捷入口（与需求 §8.1 / UIUX 规范中的 `FFMotionTokens.caSpring` 严格对齐）。
    public static func caSpring(_ spec: FFSpringSpec, keyPath: String) -> CASpringAnimation {
        spec.makeCASpring(keyPath: keyPath)
    }

    // MARK: - M-01 卡片拾起（8pt 阈值）

    public static let dragLiftThresholdPt: CGFloat = 8
    public static let liftSpec = FFSpringSpec(response: 0.22, dampingFraction: 0.82)
    public static let liftSpring = liftSpec.swiftUI
    public static let liftScale: CGFloat = 0.95
    public static let liftTiltDeg: Double = -0.6

    // MARK: - M-02 窗内拖拽换位让位

    public static let reorderSpec = FFSpringSpec(response: 0.26, dampingFraction: 0.84)
    public static let reorderSpring = reorderSpec.swiftUI

    // MARK: - M-03 拖出窗缘拆分为独立单栏窗口（36pt 阈值）

    public static let tearOffThresholdPt: CGFloat = 36
    public static let tearOffSpec = FFSpringSpec(response: 0.28, dampingFraction: 0.86)
    public static let tearOffSpring = tearOffSpec.swiftUI

    // MARK: - M-04 独立窗口拖回主窗替换首个非锁可见卡片（内缩 20pt 命中区）

    public static let redockInsetPt: CGFloat = 20
    public static let redockSpec = FFSpringSpec(response: 0.26, dampingFraction: 0.88)
    public static let redockSpring = redockSpec.swiftUI

    // MARK: - M-09 卡头双态收缩（D05：滚动过 16pt 收起）

    /// 展开态 52 / 紧凑态 36 之间的平滑过渡时长（计划原文 0.18s ease-out）。
    public static let headerCompactDuration: TimeInterval = 0.18
    /// 卡头两种高度与字体切换的滚动阈值（计划原文 16pt）。
    public static let headerCompactThresholdPt: CGFloat = 16
    /// E00：深处向上回看时，累计回滚超过这个距离就恢复展开（比收起阈值小，回看更跟手）。
    public static let headerExpandUpThresholdPt: CGFloat = 12
    /// E00：滚动回到这个距离以内直接展开（回顶必展开）。
    public static let headerExpandTopOffsetPt: CGFloat = 4
    /// E00：切换卡头高度会改视口高度并回调一次反向增量，这段冷却窗口内整段忽略。
    public static let headerCompactCooldown: TimeInterval = 0.28

    // MARK: - M-05 平面阴影分层堆叠与严格单步上下卡切换

    public static let exposeSpec = FFSpringSpec(response: 0.28, dampingFraction: 0.86)
    public static let exposeSpring = exposeSpec.swiftUI
    /// 纯平面纵向微缩 + 逐层阴影区分上下层（0 3D 透视）。
    public static let stackUnderScaleY: [CGFloat] = [0.968, 0.936, 0.904]
    /// 0/1/2/3+ 张纤细露边宽，仅切换上/下一张。
    public static let stackPeekWidthsPt: [CGFloat] = [0, 12, 18, 24]
    /// 拖文件悬停顶栏药丸 / 堆叠露边 / 总览钮时的 Spring-Loaded 展开延时。
    public static let springLoadedExposeDelayMs: Int = 350

    // MARK: - M-06 双向卡宽 / 窗宽自适应

    public static let resizeTickDuration: TimeInterval = 0.14

    // MARK: - M-07 轻量底坞（40pt 药丸 ↔ 168pt 详情卡）与目录头 46↔34pt

    public static let dockMorphSpec = FFSpringSpec(response: 0.24, dampingFraction: 0.86)
    public static let dockMorphSpring = dockMorphSpec.swiftUI
    public static let dockHeightMorphDuration: TimeInterval = 0.26
    public static let dockGripDragThresholdPt: CGFloat = 4
    public static let compactHeaderScrollThresholdPt: CGFloat = 16

    // MARK: - M-08 圆形图标悬停 Tooltip 与动态右键菜单

    /// N00（2026-12-02）：120 → 350ms，与 `NSInitialToolTipDelay` 注册值同源。
    /// 120ms 在真机上读作「鼠标刚经过就弹」，一屏十几个圆钮会连续闪；
    /// 350ms 是系统级 tooltip 的默认量级，既够稳又不会让人等。
    public static let tooltipHoverDelayMs: Int = 350
    public static let tooltipFadeDuration: TimeInterval = 0.12
    public static let contextMenuOpenDuration: TimeInterval = 0.14

    // MARK: - 无障碍兜底（架构 §7.3 红线 3）

    /// 开启「减弱动态效果」时，全部弹簧替换为 0.12s 线性渐变，禁止位移动画。
    public static let reduceMotionDuration: TimeInterval = 0.12

    /// 当前是否应降级为无位移的线性渐变。
    public static var prefersReducedMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// 取一个弹簧动画；减弱动效开启时退回线性渐变。
    public static func spring(_ spec: FFSpringSpec) -> Animation {
        prefersReducedMotion ? .linear(duration: reduceMotionDuration) : spec.swiftUI
    }
}
