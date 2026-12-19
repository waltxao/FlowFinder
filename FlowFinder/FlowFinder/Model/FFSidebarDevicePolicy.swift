import Foundation

/// macOS URLResourceKey 提供的卷属性真源（统一策略输入，纯值可测）。
struct FFSidebarVolumeTraits: Equatable {
    let isRemovable: Bool
    let isEjectable: Bool
    let isNetwork: Bool
    let isInternal: Bool
    let isLocal: Bool
    let isRootVolume: Bool
}

/// B2 侧栏位置行策略：图标与「推出」可用性（行数据与按钮显隐共用同一函数）。
enum FFSidebarDevicePolicy {
    static func canEject(_ traits: FFSidebarVolumeTraits) -> Bool {
        (traits.isRemovable || traits.isEjectable || traits.isNetwork) && !traits.isRootVolume
    }

    static func traits(for device: DeviceItem) -> FFSidebarVolumeTraits {
        FFSidebarVolumeTraits(isRemovable: device.isRemovable,
                              isEjectable: device.isEjectable,
                              isNetwork: device.isNetwork,
                              isInternal: device.isInternal,
                              isLocal: device.isLocal,
                              isRootVolume: device.isRootVolume)
    }

    static func canEject(_ device: DeviceItem) -> Bool {
        canEject(traits(for: device))
    }

    /// 以 URLResourceKey 为真源读取卷属性；内置 APFS 卷会被 isRemovable/isEjectable=false 过滤。
    static func traits(for url: URL, isNetwork: Bool = false) -> FFSidebarVolumeTraits {
        let keys: Set<URLResourceKey> = [
            .volumeIsRemovableKey, .volumeIsEjectableKey,
            .volumeIsInternalKey, .volumeIsLocalKey,
        ]
        let values = try? url.resourceValues(forKeys: keys)
        let path = url.standardizedFileURL.path
        return FFSidebarVolumeTraits(
            isRemovable: values?.volumeIsRemovable ?? false,
            isEjectable: values?.volumeIsEjectable ?? false,
            isNetwork: isNetwork,
            isInternal: values?.volumeIsInternal ?? false,
            isLocal: values?.volumeIsLocal ?? true,
            isRootVolume: path == "/")
    }

    static func canEject(path: String, isNetwork: Bool = false) -> Bool {
        canEject(traits(for: URL(fileURLWithPath: path), isNetwork: isNetwork))
    }

    static func iconName(for device: DeviceItem) -> FFIconName {
        if device.isNetwork { return .network }
        if device.isRemovable || device.isEjectable { return FFIconName("externaldrive") }
        return .hardDrive
    }
}
