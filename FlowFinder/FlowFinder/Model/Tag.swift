import Foundation

public struct Tag: Identifiable, Equatable, Hashable, Codable {
    public let id: String
    public var name: String
    public var color: String  // hex color, e.g. "#FF0000"

    public init(id: String = UUID().uuidString, name: String, color: String = "#0a84ff") {
        self.id = id
        self.name = name
        self.color = color
    }

    /// 颜色在 macOS Finder 7 色体系中的归属（hex 取最接近的系统标签色）
    public var colorIndex: TagColor { TagColor.fromHex(color) }

    public init(id: String = UUID().uuidString, name: String, colorIndex: TagColor) {
        self.id = id
        self.name = name
        self.color = colorIndex.hex ?? ""
    }
}
