import Foundation

/// 工具标签应落在哪里（B1 用户锁定规则）。
enum FFToolTabPlacement: Equatable {
    /// 该工具已有标签：聚焦它。调用方在单栏模式下需先切换/展开到该侧。
    case existing(PaneSide)
    /// 在当前活动栏新建（欢迎页专用：不自动分栏）。
    case newInActivePane(PaneSide)
    /// 双栏、两侧都无该工具：在非焦点栏新建。
    case newInOtherPane(PaneSide)
    /// 单栏、无该工具：切成双栏，在另一侧新建。
    case splitFromSingle(PaneSide)
}

/// 纯策略：只回答「工具标签应该去哪」，不触碰任何视图。
enum FFToolTabPlacementPolicy {
    static func placement(tool: FFToolTabID,
                          activePane: PaneSide,
                          contents: [PaneSide: [FFTabContent]],
                          isSinglePane: Bool) -> FFToolTabPlacement {
        let other: PaneSide = activePane == .left ? .right : .left
        let activeContents = contents[activePane] ?? []
        let otherContents = contents[other] ?? []

        // 「工具优先开在已有工具的那一栏」：活动栏优先，其次另一栏。
        if activeContents.contains(.tool(tool)) { return .existing(activePane) }
        if otherContents.contains(.tool(tool)) { return .existing(other) }

        // 欢迎页例外：占当前单栏，不自动分栏。
        if tool == .welcome { return .newInActivePane(activePane) }

        if isSinglePane { return .splitFromSingle(activePane) }
        return .newInOtherPane(other)
    }
}
