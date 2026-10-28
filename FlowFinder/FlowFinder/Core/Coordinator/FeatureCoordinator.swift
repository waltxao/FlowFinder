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

/// 设置页（B1 唯一接入的工具页）。
final class SettingsFeatureCoordinator: FeatureCoordinating {
    let toolID: FFToolTabID = .settings

    @discardableResult
    func open(in window: WindowCoordinator) -> Bool {
        window.openToolTab(.settings)
    }
}
