import Foundation

// MARK: - SidebarItem

enum SidebarItem {
    case favorite(FavoriteItem)
    case tag(Tag)
    case device(DeviceItem)

    var name: String {
        switch self {
        case .favorite(let fav): return fav.name
        case .tag(let tag): return tag.name
        case .device(let dev): return dev.name
        }
    }

    var path: String? {
        switch self {
        case .favorite(let fav): return fav.path
        case .tag: return nil
        case .device(let dev): return dev.path
        }
    }
}

// MARK: - FavoriteItem

struct FavoriteItem: Codable, Equatable {
    let id: String
    var name: String
    var path: String

    init(id: String = UUID().uuidString, name: String, path: String) {
        self.id = id
        self.name = name
        self.path = path
    }
}

// MARK: - DeviceItem

struct DeviceItem {
    let name: String
    let path: String
    let isRemovable: Bool
    let isNetwork: Bool
    let totalSize: UInt64
    let freeSize: UInt64
    var isEjectable: Bool
    var isInternal: Bool
    var isLocal: Bool

    var isRootVolume: Bool { path == "/" }

    init(name: String, path: String, isRemovable: Bool, isNetwork: Bool,
         totalSize: UInt64, freeSize: UInt64,
         isEjectable: Bool = false, isInternal: Bool = false, isLocal: Bool = true) {
        self.name = name
        self.path = path
        self.isRemovable = isRemovable
        self.isNetwork = isNetwork
        self.totalSize = totalSize
        self.freeSize = freeSize
        self.isEjectable = isEjectable
        self.isInternal = isInternal
        self.isLocal = isLocal
    }
}
