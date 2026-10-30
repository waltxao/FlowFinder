import Foundation

/// 文件标签桥接的兼容薄壳。
///
/// B3 起文件侧唯一真值是 Finder 原生 xattr
/// `com.apple.metadata:_kMDItemUserTags`；读写、缓存、旧数据迁移与会话覆盖层
/// 全部收敛到 `TagService`。本类只保留既有公开签名，供旧调用点继续编译。
///
/// 返回值语义：会话内降级（SMB/只读/不支持 xattr）视为成功——UI 已能看到标签，
/// 只是重启后消失；只有非降级类 I/O 失败（如文件已不存在）才返回 false。
public final class TagBridge {
    public static let shared = TagBridge()
    private init() {}

    public func getTags(path: String) -> [Tag] { TagService.shared.tags(for: path) }
    public func cachedTags(path: String) -> [Tag] { TagService.shared.cachedTags(for: path) }
    public func invalidateCache(path: String) { TagService.shared.invalidate(path: path) }
    public func invalidateAllCache() { TagService.shared.invalidateAll() }
    public func warmCache(paths: [String], completion: (() -> Void)? = nil) {
        TagService.shared.warm(paths: paths, completion: completion)
    }

    public func setTags(_ tags: [Tag], path: String) -> Bool {
        if case .failed = TagService.shared.setTags(tags, for: path) { return false }
        return true
    }

    public func addTag(_ tag: Tag, path: String) -> Bool {
        setTags(getTags(path: path) + [tag], path: path)
    }

    public func removeTag(_ tagId: String, path: String) -> Bool {
        var tags = getTags(path: path)
        tags.removeAll { $0.id == tagId || TagIndexStore.normalize($0.name) == TagIndexStore.normalize(tagId) }
        return setTags(tags, path: path)
    }

    public func removeTagByName(_ name: String, path: String) -> Bool {
        var tags = getTags(path: path)
        tags.removeAll { TagIndexStore.normalize($0.name) == TagIndexStore.normalize(name) }
        return setTags(tags, path: path)
    }
}
