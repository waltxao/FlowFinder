import Foundation

/// Feature 层协调器协议（B1 接缝）：一个工具页如何在一个窗口里打开。
protocol FeatureCoordinating: AnyObject {
    var toolID: FFToolTabID { get }
    @discardableResult
    func open(in window: WindowCoordinator) -> Bool
}

/// 工具页协调器注册表；B5 的标签/查重/任务/预览/欢迎页按同一协议接入。
final class FeatureCoordinatorRegistry {
    static let shared = FeatureCoordinatorRegistry()

    private var features: [FFToolTabID: FeatureCoordinating] = [:]

    private init() {}

    func register(_ feature: FeatureCoordinating) {
        features[feature.toolID] = feature
    }

    func feature(for id: FFToolTabID) -> FeatureCoordinating? {
        features[id]
    }

    var registeredToolIDs: Set<FFToolTabID> { Set(features.keys) }
}

/// 设置页（B1 首个接入的工具页）。
final class SettingsFeatureCoordinator: FeatureCoordinating {
    let toolID: FFToolTabID = .settings

    @discardableResult
    func open(in window: WindowCoordinator) -> Bool {
        window.openToolTab(.settings)
    }
}

/// 通用工具页路由协调器：按 toolID 把打开动作转给指定窗口。
/// L1 第三轴（§5.21）用同一协议把标签/查重/任务/预览/欢迎逐批接入注册表。
final class ToolRoutingFeatureCoordinator: FeatureCoordinating {
    let toolID: FFToolTabID

    init(toolID: FFToolTabID) {
        self.toolID = toolID
    }

    @discardableResult
    func open(in window: WindowCoordinator) -> Bool {
        window.openToolTab(toolID)
    }
}
