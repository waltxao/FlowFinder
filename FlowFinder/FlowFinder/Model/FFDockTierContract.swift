import Foundation
import CoreGraphics

/// v0.8.1 Task 0.2 · 极简轻盈版底坞硬契约（架构文档 §7.5 :414-462）。
///
/// 三态：44pt 药丸 / 245pt 详情卡 / 44pt AI 命令条。
/// 与既有 `Model/FFDockLayoutPolicy.swift` 的关系：那份是 B2 详情栏的固定几何，
/// 本文件是 v0.8.1 底坞的**新契约真源**；两者数值不同、用途不同，不得互相覆盖
/// （2026-11-06 的红灯就是两套数值混写造成的）。

public enum FFDockMode: Equatable {
    /// 默认 40pt 药丸（r=20）+ 右侧唯一 40pt ✦ 圆钮（间距 8pt）。
    case collapsedPill
    /// 展开 245pt 详情卡（r=18，右上角停靠圆钮，顶部 26pt 收起胶囊）。
    case expandedCard
    /// 40pt 全宽 AI 语义检索 / 命令输入条（✦ 或 ⌘K 切入，Esc / × 退出）。
    case aiCommandBar
}

public enum FFDockLayoutContract {
    public static let outerInset: CGFloat = 8
    public static let collapsedHeight: CGFloat = 44
    /// E01（2026-11-27 用户裁定 A）：168 → 245，严格对齐《FlowFinder-底坞交互设计稿-1127.html》。
    /// 245 = 上下内距 12+14 + 顶部工具行 32 + 间隙 11 + 主体 176 —— 缩略图才拖得到 156pt。
    public static let expandedHeight: CGFloat = 245
    /// 展开卡**自适应上限**（Wave 4B · W4B-0.14）。
    ///
    /// 245 是基线而非天花板：详情面板的缩略图画布可拖到 156pt、备注与标签行数会增长，
    /// 一律按 245 会把下半截直接裁掉。放开到 360 让内容撑开，但不再往上跑 ——
    /// 底坞吃掉半张卡会压住文件列表，超出部分由面板内部滚动承接。
    public static let expandedHeightMax: CGFloat = 360
    public static let terminalDrawerHeight: CGFloat = 136
    public static let circleEdge: CGFloat = 40
    /// 药丸右端与 40pt 圆钮左沿之间的间隙。
    /// 2026-11-27 B 方案（用户裁定）：贴齐归零，消灭 8pt 无玻璃覆盖的透底缝隙。
    public static let circleGap: CGFloat = 0
    public static let collapsedMinWidth: CGFloat = 160

    /// H03（2026-12-01）：底坞本体距卡片底边的浮空量。
    ///
    /// 旧值 outerInset(8) 让药丸紧贴卡片下沿，视觉上像「贴在窗口边上的一条」，
    /// 且阴影几乎没有下坠空间；改成 8 + 4 = 12 后药丸真正浮起来，双层阴影才看得出层次。
    /// 注意：内容避让必须用同一个浮空量，否则列表末行会被药丸压掉 4pt。
    public static let dockFloatingGap: CGFloat = 4
    /// 底坞胶囊与列表最后一行之间的呼吸间距（至少 12pt，末行文件名完整露出）。
    public static let bottomBreathGap: CGFloat = 12
    /// 宽卡展开底坞的最大舒适宽度；超过时钳制并水平居中停靠。
    public static let maxExpandedDockWidth: CGFloat = 680

    /// 底坞宽度真源。
    ///
    /// G02（2026-11-29）：两态统一为「左右各 8」—— ✦ 圆钮已进底坞自己的槽位序列
    /// （K >= 2 恒定最右），右侧不再需要为外挂 40pt 圆钮让出 48pt。
    /// 旧折叠态 `max(160, w - 56)` 留下的 40pt 空隙在真机上是一条没有玻璃覆盖的透底缝。
    /// - 折叠态：max(160, containerWidth - 16)
    /// - 展开态：max(0, containerWidth - 16)
    public static func preferredWidthR3(containerWidth: CGFloat, isExpanded: Bool) -> CGFloat {
        let allowance = outerInset * 2
        let minWidth: CGFloat = isExpanded ? 0 : collapsedMinWidth
        return max(minWidth, containerWidth - allowance)
    }

    /// 底坞距卡片底部偏移（终端抽屉展开时上移到抽屉顶 + 浮空量，关闭时为 12pt）。
    ///
    /// H03（2026-12-01）：两侧统一加上 `dockFloatingGap` —— 关闭态 8 → 12，
    /// 抽屉态 144 → 148，让药丸在两种情况下都浮起同样的距离。
    public static func dockBottomOffset(terminalOpen: Bool,
                                        terminalHeight: CGFloat = terminalDrawerHeight) -> CGFloat {
        // P2-9：可拖拽调高 —— 显式传入当前终端高度；默认值保持契约 136pt，旧调用语义不变。
        let base = terminalOpen ? max(0, terminalHeight) : 0
        return base + outerInset + dockFloatingGap
    }

    /// G02（2026-11-29）：态 5 = 26pt 规则药丸条 + 6pt 间距 + 44pt 输入条 = 76pt。
    /// 旧契约把它当成 44pt 单行，规则条只能锚在宿主之外被裁切。
    public static let aiCommandBarHeight: CGFloat = 76

    /// 该模式下的底坞自身高度。
    public static func height(for mode: FFDockMode) -> CGFloat {
        switch mode {
        case .expandedCard: return expandedHeight
        case .aiCommandBar: return aiCommandBarHeight
        case .collapsedPill: return collapsedHeight
        }
    }

    /// 列表与滚动条双避让（含终端抽屉：52 / 253 / 188 / 389pt，严禁遮挡末行与滚动条轨道）。
    public static func bottomOverlayInset(for mode: FFDockMode,
                                          terminalOpen: Bool = false,
                                          terminalHeight: CGFloat = terminalDrawerHeight) -> CGFloat {
        bottomOverlayInset(barHeight: height(for: mode),
                           terminalOpen: terminalOpen,
                           terminalHeight: terminalHeight)
    }

    /// N00（2026-12-02）：内容避让的**下限**，与「栏高 + 浮空量」取较大值。
    ///
    /// 纯几何公式在两种边界情形下不够用（真机目视实测）：
    /// ① 态 1 非焦点小药丸只有 28pt，28 + 12 = 40pt，滚动到最后一行时文件名仍被
    ///    药丸的玻璃边缘压住半个字；
    /// ② 态 2/3 焦点主药丸 44pt，44 + 12 = 56pt，末行下缘与药丸投影相切，读作「贴着」。
    /// 因此按下限抬到 48 / 64pt。展开卡（245）与 AI 条（76）本身远大于下限，不受影响。
    public static let unfocusedMinBottomInset: CGFloat = 48
    public static let focusedMinBottomInset: CGFloat = 64

    /// 该栏高属于哪一档下限：小于收起高度（44pt）即视为态 1 非焦点小药丸。
    public static func minBottomInset(barHeight: CGFloat) -> CGFloat {
        max(0, barHeight) < collapsedHeight ? unfocusedMinBottomInset : focusedMinBottomInset
    }

    /// 按「实际栏高」算双避让：拖拽过程中的任意中间高度也走同一公式，
    /// 生产代码（FileListView / FileGridView）只允许调这一个出口，不得再写「+8」。
    public static func bottomOverlayInset(barHeight: CGFloat,
                                          terminalOpen: Bool = false,
                                          terminalHeight: CGFloat = terminalDrawerHeight) -> CGFloat {
        // H03（2026-12-01）：必须与 `dockBottomOffset` 用同一个浮空量，
        // 否则药丸上移 4pt 而内容避让没跟上，末行会被压掉 4pt。
        // P2-9：终端可拖拽调高后按实际 terminalHeight 避让；默认仍 136pt。
        let geometric = max(0, barHeight) + outerInset + dockFloatingGap
            + bottomBreathGap + (terminalOpen ? max(0, terminalHeight) : 0)
        // N00：再与档位下限取大值 —— 终端抽屉打开时几何值必然远大于下限，等价于原公式。
        return max(geometric, minBottomInset(barHeight: barHeight))
    }
}
