import CoreGraphics
import Foundation

/// 详情检查器的尺寸策略：宽度决定列数，面板高度决定展开上限，设置滑块决定图标大小。
/// 压缩包信息（只读文件尾，不调用外部命令）。
enum FFArchiveInfo {
    /// 读取 ZIP End of Central Directory 的总条目数。
    static func zipEntryCount(path: String) -> Int? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size > 22 else { return nil }
        let tailLength = min(UInt64(65_557), size)
        guard (try? handle.seek(toOffset: size - tailLength)) != nil,
              let tail = try? handle.read(upToCount: Int(tailLength)),
              tail.count >= 22 else { return nil }

        let signature: [UInt8] = [0x50, 0x4B, 0x05, 0x06]
        var matchIndex: Int?
        var index = tail.count - 22
        while index >= 0 {
            if tail[index] == signature[0], tail[index + 1] == signature[1],
               tail[index + 2] == signature[2], tail[index + 3] == signature[3] {
                matchIndex = index
                break
            }
            index -= 1
        }
        guard let eocd = matchIndex else { return nil }
        // EOCD.TotalNumberOfEntries 是 16 位（offset 10）；ZIP64 的超大条目数此处不展开。
        let count = Int(UInt16(tail[eocd + 10]) | (UInt16(tail[eocd + 11]) << 8))
        return count > 0 ? count : nil
    }
}
/// 详情栏两档高度（v0.8.1 Task 2.1：三档 54 / 156 / 240 → 两档 44 / 245）。
/// 44pt 药丸 r=22；245pt 详情卡 r=18。真源数值来自 `FFDockLayoutContract`，此处只做枚举封装。
enum FFDetailsTier: Double, Equatable, CaseIterable {
    case collapsed = 44
    case expanded = 245

    var height: CGFloat { CGFloat(rawValue) }
}

/// 两档状态机：点击在「折叠 ↔ 展开」之间切换；拖动松手按中点吸附。
struct FFDetailsBarTierState {
    private(set) var tier: FFDetailsTier

    init(tier: FFDetailsTier = .collapsed) {
        self.tier = tier
    }

    /// 点击小白条：折叠 → 展开；已展开 → 折叠。
    @discardableResult
    mutating func click() -> FFDetailsTier {
        tier = (tier == .collapsed) ? .expanded : .collapsed
        return tier
    }

    /// 拖动松手：按中点吸附到最近一档。
    @discardableResult
    mutating func snap(to height: CGFloat, paneHeight: CGFloat) -> FFDetailsTier {
        let next = FFDetailsLayoutPolicy.snapTier(forHeight: height, paneHeight: paneHeight)
        tier = next
        return next
    }
}

enum FFDetailsLayoutPolicy {
    static let defaultIconSize: CGFloat = 96
    static let minimumIconSize: CGFloat = 48
    /// 2026-10-23 重做：图标上限 96 → 200（D-04a）。
    static let maximumIconSize: CGFloat = 200
    /// 2026-10-21 Phase 4：展开高度上限（保留给滚动/单列判定使用）。
    static let defaultExpandedHeight: CGFloat = 132
    static let minimumExpandedHeight: CGFloat = 132
    static let maximumExpandedHeight: CGFloat = 300
    /// 两档吸附阈值：44 + (245 − 44) / 2 = 144.5（L0 §5.10 G5③ 的中点吸附口径）。
    static let snapThreshold: CGFloat = 144.5
    /// 展开卡预览框边长 82pt（HTML .dock-preview-box 82×82，v0.8.1 Task 2.1）。
    static let expandedPreviewEdge: CGFloat = 82
    /// 历史档位记忆 key（v0.8.1 起两档，仅保留 key 以免旧偏好读取报错）。
    static let lastExpandedTierKey = "FFDetailsBarLastExpandedTier"
    /// 左侧预览列宽 96–232，默认 132（上限 200 → 232，D-04a）。
    static let defaultPreviewColumnWidth: CGFloat = 132
    static let minimumPreviewColumnWidth: CGFloat = 96
    static let maximumPreviewColumnWidth: CGFloat = 232
    /// 图标区内边距：图标区宽 = 图标边长 + 32。
    static let iconColumnPadding: CGFloat = 32
    /// 图标上下留白（内容高 − 8 = 图标最大边长；上下各 4pt）。
    static let iconVerticalPadding: CGFloat = 8
    /// 信息区单列/双列分界（按信息区实际宽度，D-05）。
    static let infoSingleColumnWidth: CGFloat = 340

    static func clampedPreviewColumnWidth(_ value: CGFloat) -> CGFloat {
        min(maximumPreviewColumnWidth, max(minimumPreviewColumnWidth, value))
    }

    static func storedPreviewColumnWidth(defaults: UserDefaults = .standard) -> CGFloat {
        guard let raw = defaults.object(forKey: "FFDetailsBarIconWidth") as? Double,
              raw >= Double(minimumPreviewColumnWidth) else {
            return defaultPreviewColumnWidth
        }
        return clampedPreviewColumnWidth(CGFloat(raw))
    }

    static func columns(forWidth width: CGFloat) -> Int {
        width < 480 ? 1 : 2
    }

    static func maxExpandedHeight(forPaneHeight height: CGFloat) -> CGFloat {
        min(maximumExpandedHeight, max(minimumExpandedHeight, height * 0.45))
    }

    /// 展开档实际高度：固定 168pt（`FFDockLayoutContract.expandedHeight`），
    /// 只在面板本身矮于 200pt 时按「面板高 − 32」收缩，避免卡片顶到窗口外。
    static func expandedHeight(forPaneHeight height: CGFloat) -> CGFloat {
        let fixed = FFDockLayoutContract.expandedHeight
        guard height > 0 else { return fixed }
        return max(FFDockLayoutContract.collapsedHeight, min(fixed, height - 32))
    }

    /// 两档中点吸附（v0.8.1 Task 2.1）。
    static func snapTier(forHeight height: CGFloat, paneHeight: CGFloat) -> FFDetailsTier {
        height < snapThreshold ? .collapsed : .expanded
    }

    /// 图标实际边长：设定值 / 列宽上限 / 当前内容高上限三者取小（D-04a）。
    static func iconEdge(setting: CGFloat,
                         columnWidth: CGFloat,
                         contentHeight: CGFloat) -> CGFloat {
        let bySetting = clampedIconSize(setting)
        let byWidth = max(minimumIconSize, columnWidth - iconColumnPadding)
        let byHeight = max(minimumIconSize, contentHeight - iconVerticalPadding)
        return max(minimumIconSize, min(bySetting, byWidth, byHeight))
    }

    /// 图标区宽度 = max(默认 132, 图标边长 + 32)，上限 232。
    static func iconColumnWidth(forEdge edge: CGFloat) -> CGFloat {
        min(maximumPreviewColumnWidth,
            max(defaultPreviewColumnWidth, edge + iconColumnPadding))
    }

    /// 信息区列数（滚动模式）：< 340pt 单列；≥ 340pt 起双列，最多 4 列。
    static func scrollColumnCount(forWidth width: CGFloat) -> Int {
        if width < infoSingleColumnWidth { return 1 }
        let estimated = Int(floor((width + FFDetailsFlowLayout.columnGap) /
                                  (FFDetailsFlowLayout.minColumnWidth + FFDetailsFlowLayout.columnGap)))
        return max(2, min(FFDetailsFlowLayout.maxColumnCount, estimated))
    }

    static func clampedIconSize(_ value: CGFloat) -> CGFloat {
        min(maximumIconSize, max(minimumIconSize, value))
    }

    static func storedIconSize(defaults: UserDefaults = .standard) -> CGFloat {
        let raw = defaults.object(forKey: FFUserDefaultsKeys.detailsPreviewSize) as? Double
        let value = raw.map { CGFloat($0) } ?? defaultIconSize
        return clampedIconSize(value)
    }
}
