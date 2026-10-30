import Foundation

/// macOS Finder 原生标签的 7 种颜色 + 无色。
///
/// rawValue 必须与 `com.apple.metadata:_kMDItemUserTags` 中 "名称\n颜色索引"
/// 的索引严格一致：0=无色, 1=灰, 2=绿, 3=紫, 4=蓝, 5=黄, 6=红, 7=橙。
/// 该顺序与 Finder 标签面板的排列一致，不能按视觉习惯重排。
public enum TagColor: Int, CaseIterable, Codable, Equatable {
    case none = 0
    case grey = 1
    case green = 2
    case purple = 3
    case blue = 4
    case yellow = 5
    case red = 6
    case orange = 7

    /// App 内使用的 hex 表示；无色返回 nil（由调用方决定回退色）
    public var hex: String? {
        switch self {
        case .none: return nil
        case .grey: return "#8E8E93"
        case .green: return "#34C759"
        case .purple: return "#BF5AF2"
        case .blue: return "#0A84FF"
        case .yellow: return "#FFCC00"
        case .red: return "#FF3B30"
        case .orange: return "#FF9500"
        }
    }

    public var displayName: String {
        switch self {
        case .none: return "无色"
        case .grey: return "灰"
        case .green: return "绿"
        case .purple: return "紫"
        case .blue: return "蓝"
        case .yellow: return "黄"
        case .red: return "红"
        case .orange: return "橙"
        }
    }

    /// Finder 颜色索引 -> TagColor；越界索引按无色处理
    public static func fromFinderIndex(_ index: Int) -> TagColor {
        TagColor(rawValue: index) ?? .none
    }

    /// 任意 hex -> 最接近的系统标签色（按 RGB 欧氏距离平方）；
    /// 空串 / 非法 hex 返回 .none
    public static func fromHex(_ hex: String?) -> TagColor {
        guard let hex, !hex.isEmpty else { return .none }
        let cleaned = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard cleaned.count == 6, let value = Int(cleaned, radix: 16) else { return .none }
        let target = (
            Double((value >> 16) & 0xFF),
            Double((value >> 8) & 0xFF),
            Double(value & 0xFF)
        )
        var best: (TagColor, Double)?
        for color in TagColor.allCases where color != .none {
            guard let candidateHex = color.hex,
                  let candidate = Int(candidateHex.dropFirst(), radix: 16) else { continue }
            let rgb = (
                Double((candidate >> 16) & 0xFF),
                Double((candidate >> 8) & 0xFF),
                Double(candidate & 0xFF)
            )
            let distance = pow(target.0 - rgb.0, 2) + pow(target.1 - rgb.1, 2) + pow(target.2 - rgb.2, 2)
            if best == nil || distance < best!.1 { best = (color, distance) }
        }
        return best?.0 ?? .grey
    }
}
