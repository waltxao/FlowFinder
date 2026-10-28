import Foundation

/// B2 侧栏位置行策略：图标与「推出」可用性（纯函数，便于测试）。
enum FFSidebarDevicePolicy {
    static func canEject(_ device: DeviceItem) -> Bool {
        device.isRemovable || device.isNetwork
    }

    static func iconName(for device: DeviceItem) -> FFIconName {
        if device.isNetwork { return .network }
        if device.isRemovable { return FFIconName("externaldrive") }
        return .hardDrive
    }
}
