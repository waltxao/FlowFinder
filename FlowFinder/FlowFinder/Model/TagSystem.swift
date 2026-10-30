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

// MARK: - 标签库

/// 标签库的落盘条目。
///
/// 身份仍是规范化名称；`id` 只用于 UI 侧引用（设置页先取快照、
/// 之后按 id 改色/排序/删除），必须跨读取稳定，否则那些操作会静默失配。
struct TagLibraryEntry: Codable, Equatable {
    var id: String
    var name: String
    var colorIndex: TagColor
    var order: Int

    init(id: String = UUID().uuidString,
         name: String,
         colorIndex: TagColor,
         order: Int) {
        self.id = id
        self.name = name
        self.colorIndex = colorIndex
        self.order = order
    }
}

enum TagLibraryMutation: Equatable {
    case added(String)
    case renamed(from: String, to: String)
    case merged(into: String)
    case rejected(String)
}

/// 标签定义的唯一真值，落盘到
/// `~/Library/Application Support/FlowFinder/Tags/TagLibrary.json`。
/// 首次使用且本地无库时从旧 UserDefaults 键迁移，再回落默认三标签。
final class TagLibraryStore {
    static let shared = TagLibraryStore()

    private(set) var entries: [TagLibraryEntry] = []
    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.flowfinder.taglibrary")

    init(fileURL: URL = TagLibraryStore.defaultURL()) {
        self.fileURL = fileURL
        reload()
    }

    static func defaultURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = support.appendingPathComponent("FlowFinder/Tags", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("TagLibrary.json")
    }

    var tags: [Tag] {
        entries.sorted { $0.order < $1.order }
            .map { tag(from: $0) }
    }

    func tag(named name: String) -> Tag? {
        let key = TagIndexStore.normalize(name)
        return entries.first { TagIndexStore.normalize($0.name) == key }
            .map { tag(from: $0) }
    }

    @discardableResult
    func add(name: String, color: TagColor) -> Tag? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let existing = tag(named: trimmed) { return existing }
        let entry = TagLibraryEntry(name: trimmed, colorIndex: color, order: entries.count)
        entries.append(entry)
        save()
        postChange()
        return tag(from: entry)
    }

    @discardableResult
    func rename(named oldName: String, to newName: String) -> TagLibraryMutation {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = entries.firstIndex(where: {
                  TagIndexStore.normalize($0.name) == TagIndexStore.normalize(oldName)
              })
        else { return .rejected("名称为空或标签不存在") }

        if let target = entries.firstIndex(where: {
            $0.order != entries[index].order
                && TagIndexStore.normalize($0.name) == TagIndexStore.normalize(trimmed)
        }) {
            let targetName = entries[target].name
            entries.remove(at: index)
            normalizeOrders()
            save()
            postChange()
            return .merged(into: targetName)
        }

        let previous = entries[index].name
        entries[index].name = trimmed
        save()
        postChange()
        return .renamed(from: previous, to: trimmed)
    }

    func setColor(named name: String, color: TagColor) {
        guard let index = entries.firstIndex(where: {
            TagIndexStore.normalize($0.name) == TagIndexStore.normalize(name)
        }) else { return }
        entries[index].colorIndex = color
        save()
        postChange()
    }

    func delete(named name: String) {
        entries.removeAll { TagIndexStore.normalize($0.name) == TagIndexStore.normalize(name) }
        normalizeOrders()
        save()
        postChange()
    }

    func move(named name: String, to destination: Int) {
        guard let index = entries.firstIndex(where: {
            TagIndexStore.normalize($0.name) == TagIndexStore.normalize(name)
        }) else { return }
        let entry = entries.remove(at: index)
        entries.insert(entry, at: min(max(destination, 0), entries.count))
        normalizeOrders()
        save()
        postChange()
    }

    /// 仅在标签库文件尚不存在时迁移旧 UserDefaults / 补种默认标签。
    /// 文件一旦存在（包括用户删光标签后落盘的 `[]`）即视为已初始化，
    /// 绝不再回填，避免删除全部标签后重启被「复活」。
    func migrateLegacyDefaultsIfNeeded(defaults: UserDefaults = .standard) {
        guard !FileManager.default.fileExists(atPath: fileURL.path) else { return }

        // 区分「键不存在」与「键存在但为空数组」两种来源状态：
        // - 键不存在 = 首次安装，补种默认三标签；
        // - 键存在（哪怕解码结果是 []）= 用户曾明确清空过标签，迁成空库并落盘，
        //   绝不能把空数组当成缺失去复活默认标签。
        guard defaults.object(forKey: FFUserDefaultsKeys.sidebarTags) != nil else {
            entries = [TagLibraryEntry(name: "重要", colorIndex: .red, order: 0),
                       TagLibraryEntry(name: "工作", colorIndex: .blue, order: 1),
                       TagLibraryEntry(name: "个人", colorIndex: .green, order: 2)]
            save()
            return
        }

        let legacy = defaults.data(forKey: FFUserDefaultsKeys.sidebarTags)
            .flatMap { try? JSONDecoder().decode([Tag].self, from: $0) } ?? []
        var seen = Set<String>()
        entries = legacy.compactMap { tag in
            let key = TagIndexStore.normalize(tag.name)
            guard !key.isEmpty, seen.insert(key).inserted else { return nil }
            return TagLibraryEntry(id: tag.id,
                                   name: tag.name,
                                   colorIndex: tag.colorIndex,
                                   order: seen.count - 1)
        }
        save()
        if !entries.isEmpty { postChange() }
    }

    private func tag(from entry: TagLibraryEntry) -> Tag {
        Tag(id: entry.id, name: entry.name, colorIndex: entry.colorIndex)
    }

    private func normalizeOrders() {
        for index in entries.indices { entries[index].order = index }
    }

    private func reload() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([TagLibraryEntry].self, from: data)
        else { return }
        entries = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    private func postChange() {
        NotificationCenter.default.post(name: .sidebarTagsDidRefresh, object: nil)
    }
}

// MARK: - 文件标签 IO（原生 xattr 单源）

enum TagIOError: Error, Equatable {
    case unsupported
    case readOnly
    /// 原生 xattr 存在但内容无法解析（损坏的 plist / 非法编码）
    case malformed
    case failed(Int32)

    static func from(errno code: Int32) -> TagIOError {
        switch code {
        case EACCES, EPERM, EROFS: return .readOnly
        case ENOTSUP, EOPNOTSUPP: return .unsupported
        default: return .failed(code)
        }
    }
}

/// 文件标签的读写端口。生产实现是 `NativeTagIO`；测试可注入失败/记录实现。
protocol TagIO {
    func read(path: String) throws -> [Tag]
    func write(_ tags: [Tag], path: String) throws
    /// 旧自有 xattr（`com.flowfinder.tags`）内容；nil 表示不存在或不可解码
    func legacyTags(path: String) throws -> [Tag]?
    func removeLegacy(path: String)
}

/// 只读写 Finder 原生 `com.apple.metadata:_kMDItemUserTags`。
///
/// 格式：binary plist 字符串数组，每项 `名称\n颜色索引`。
/// 旧自有 xattr 仅作为迁移来源读取，任何写入都不再产生它。
struct NativeTagIO: TagIO {
    static let nativeName = "com.apple.metadata:_kMDItemUserTags"
    static let legacyName = "com.flowfinder.tags"

    func read(path: String) throws -> [Tag] {
        guard let data = try readXattr(path: path, name: Self.nativeName) else { return [] }
        if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
            guard let entries = plist as? [String] else { throw TagIOError.malformed }
            return entries.compactMap(Self.tag(fromEntry:))
        }
        // 旧错误格式：换行串，按两两配对。二进制 plist 损坏时不能当作空标签，
        // 否则读失败会被下游误判为「原生无标签」并用旧数据覆盖。
        guard let raw = String(data: data, encoding: .utf8),
              !raw.hasPrefix("bplist"),
              !raw.contains("\0") else {
            throw TagIOError.malformed
        }
        return Self.parseLegacyLines(raw.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
    }

    func write(_ tags: [Tag], path: String) throws {
        let unique = Self.dedupe(tags)
        if unique.isEmpty {
            try removeXattr(path: path, name: Self.nativeName)
            return
        }
        let entries = unique.map { "\($0.name)\n\($0.colorIndex.rawValue)" }
        let data = try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
        try writeXattr(path: path, name: Self.nativeName, data: data)
    }

    func legacyTags(path: String) throws -> [Tag]? {
        guard let data = try readXattr(path: path, name: Self.legacyName) else { return nil }
        return try? JSONDecoder().decode([Tag].self, from: data)
    }

    func removeLegacy(path: String) {
        try? removeXattr(path: path, name: Self.legacyName)
    }

    /// 按规范化名称去重，并把颜色收敛到 7 色 hex（无色为空串）。
    static func dedupe(_ tags: [Tag]) -> [Tag] {
        var seen = Set<String>()
        return tags.compactMap { tag in
            let key = TagIndexStore.normalize(tag.name)
            guard !key.isEmpty, seen.insert(key).inserted else { return nil }
            var normalized = tag
            normalized.color = tag.colorIndex.hex ?? ""
            return normalized
        }
    }

    static func tag(fromEntry entry: String) -> Tag? {
        let parts = entry.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let rawName = parts.first else { return nil }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let index = parts.dropFirst().compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }.first ?? 0
        return Tag(name: name, colorIndex: TagColor.fromFinderIndex(index))
    }

    static func parseLegacyLines(_ lines: [String]) -> [Tag] {
        var tags: [Tag] = []
        var index = 0
        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || Int(line) != nil { index += 1; continue }
            var color = TagColor.none
            if index + 1 < lines.count, let next = Int(lines[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)) {
                color = TagColor.fromFinderIndex(next)
                index += 2
            } else {
                index += 1
            }
            tags.append(Tag(name: line, colorIndex: color))
        }
        return tags
    }

    private func readXattr(path: String, name: String) throws -> Data? {
        let size = getxattr(path, name, nil, 0, 0, 0)
        if size < 0 {
            // 属性不存在 = 无标签；其它错误（EIO/EACCES…）必须上抛，
            // 读失败不得伪装成「空标签」。
            guard errno == ENOATTR else { throw TagIOError.from(errno: errno) }
            return nil
        }
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let result = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, 0) }
        if result < 0 {
            guard errno == ENOATTR else { throw TagIOError.from(errno: errno) }
            return nil
        }
        return data
    }

    private func writeXattr(path: String, name: String, data: Data) throws {
        let result = data.withUnsafeBytes { setxattr(path, name, $0.baseAddress, data.count, 0, 0) }
        guard result == 0 else { throw TagIOError.from(errno: errno) }
    }

    private func removeXattr(path: String, name: String) throws {
        let result = removexattr(path, name, 0)
        guard result == 0 || errno == ENOATTR else { throw TagIOError.from(errno: errno) }
    }
}

/// 写入失败卷的会话内标签：只在内存，不落盘、不进 TagIndexStore。
enum TagSessionReason: String, Equatable { case unsupported, readOnly }

final class SessionTagOverlay {
    private let lock = NSLock()
    private var tagsByPath: [String: [Tag]] = [:]
    private var failedVolumes: Set<String> = []

    static func volumeRoot(for path: String) -> String {
        let url = URL(fileURLWithPath: path)
        if let values = try? url.resourceValues(forKeys: [.volumeURLKey]),
           let volume = values.volume {
            return volume.path
        }
        return (path as NSString).deletingLastPathComponent
    }

    func set(_ tags: [Tag], for path: String, reason: TagSessionReason) {
        // volumeRoot 要走 URL resourceValues（阻塞文件系统查询），必须在锁外算，
        // 否则 cachedTags/tags 每次读取都会排在卷查询后面。
        let root = Self.volumeRoot(for: path)
        lock.lock(); defer { lock.unlock() }
        tagsByPath[path] = NativeTagIO.dedupe(tags)
        failedVolumes.insert(root)
    }

    /// 移除某路径的会话覆盖层（原生写入成功后调用，避免旧会话值继续优先返回）。
    func remove(path: String) {
        lock.lock(); defer { lock.unlock() }
        tagsByPath.removeValue(forKey: path)
    }

    func tags(for path: String) -> [Tag]? {
        lock.lock(); defer { lock.unlock() }
        return tagsByPath[path]
    }

    var volumeRoots: Set<String> {
        lock.lock(); defer { lock.unlock() }
        return failedVolumes
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        tagsByPath.removeAll()
        failedVolumes.removeAll()
    }
}

enum TagWriteOutcome: Equatable {
    case native
    case session(reason: TagSessionReason)
    case failed
}

/// 文件标签门面：原生 xattr 单源 + 缓存 + 会话覆盖层 + 旧数据迁移。
final class TagService {
    static let shared = TagService()
    private let io: TagIO
    private let overlay: SessionTagOverlay
    private let cache = NSCache<NSString, NSArray>()

    init(io: TagIO = NativeTagIO(), overlay: SessionTagOverlay = SessionTagOverlay()) {
        self.io = io
        self.overlay = overlay
        cache.countLimit = 5000
    }

    func tags(for path: String) -> [Tag] {
        if let session = overlay.tags(for: path) { return session }
        if let cached = cache.object(forKey: path as NSString) as? [Tag] { return cached }

        let native: [Tag]
        do {
            native = try io.read(path: path)
        } catch {
            // 原生读失败（ENOATTR 之外的错误 / 损坏内容）时无法确认原生标签，
            // 只读回退到旧自有 xattr：不写原生、不删旧 xattr、不写缓存，
            // 避免把旧数据覆盖到未知的原生内容上。
            guard let legacy = try? io.legacyTags(path: path), !legacy.isEmpty else { return [] }
            return NativeTagIO.dedupe(legacy)
        }
        // 旧自有 xattr 只在读取时迁移；迁移是 best-effort，失败不影响返回。
        if let legacy = try? io.legacyTags(path: path), !legacy.isEmpty {
            let nativeNames = Set(native.map { TagIndexStore.normalize($0.name) })
            let extra = legacy.filter { !nativeNames.contains(TagIndexStore.normalize($0.name)) }
            let merged = NativeTagIO.dedupe(native + extra)
            // 只有原生写入成功才删除旧 xattr；只读/不支持卷保留唯一存量。
            if (try? io.write(merged, path: path)) != nil {
                io.removeLegacy(path: path)
            }
            cache.setObject(merged as NSArray, forKey: path as NSString)
            return merged
        }

        let merged = NativeTagIO.dedupe(native)
        cache.setObject(merged as NSArray, forKey: path as NSString)
        return merged
    }

    func cachedTags(for path: String) -> [Tag] {
        if let session = overlay.tags(for: path) { return session }
        return cache.object(forKey: path as NSString) as? [Tag] ?? []
    }

    /// 后台预热；不触发主线程 IO。完成后在主线程回调（保留旧 TagBridge 语义：
    /// 广播必须晚于缓存填充，否则 UI 会在预热前刷新一次空标签）。
    func warm(paths: [String], completion: (() -> Void)? = nil) {
        guard !paths.isEmpty else {
            DispatchQueue.main.async { completion?() }
            return
        }
        DispatchQueue.global(qos: .utility).async {
            for path in paths { _ = self.tags(for: path) }
            DispatchQueue.main.async { completion?() }
        }
    }

    /// `.fileTagsDidChange` 统一回主线程广播：已在主线程则同步发出，
    /// 后台调用者改投 `DispatchQueue.main.async`，UI 观察者不会被动跨线程。
    private static func postTagsDidChange(path: String, tags: [Tag]) {
        let post = {
            NotificationCenter.default.post(name: .fileTagsDidChange, object: nil,
                                            userInfo: ["path": path, "tags": tags])
        }
        if Thread.isMainThread {
            post()
        } else {
            DispatchQueue.main.async(execute: post)
        }
    }

    @discardableResult
    func setTags(_ tags: [Tag], for path: String) -> TagWriteOutcome {
        let normalized = NativeTagIO.dedupe(tags)
        do {
            try io.write(normalized, path: path)
            io.removeLegacy(path: path)
            // 原生已是最新真值：清掉同路径的历史会话覆盖层，否则降级期间写入的
            // 旧标签会继续优先返回。
            overlay.remove(path: path)
            cache.setObject(normalized as NSArray, forKey: path as NSString)
            TagIndexStore.shared.record(tags: normalized, path: path)
            Self.postTagsDidChange(path: path, tags: normalized)
            return .native
        } catch {
            // 旧缓存与旧会话值都可能已过期，先清掉再按错误类型决定是否重建会话。
            cache.removeObject(forKey: path as NSString)
            overlay.remove(path: path)
            let reason: TagSessionReason?
            switch error as? TagIOError {
            case .unsupported: reason = .unsupported
            case .readOnly: reason = .readOnly
            case .failed, .malformed, nil: reason = nil
            }
            guard let reason else { return .failed }
            overlay.set(normalized, for: path, reason: reason)
            Self.postTagsDidChange(path: path, tags: normalized)
            return .session(reason: reason)
        }
    }

    @discardableResult
    func addTag(_ tag: Tag, for path: String) -> TagWriteOutcome {
        var tags = tags(for: path)
        guard !tags.contains(where: { TagIndexStore.normalize($0.name) == TagIndexStore.normalize(tag.name) }) else { return .native }
        tags.append(tag)
        return setTags(tags, for: path)
    }

    @discardableResult
    func removeTag(named name: String, for path: String) -> TagWriteOutcome {
        var tags = tags(for: path)
        guard tags.contains(where: { TagIndexStore.normalize($0.name) == TagIndexStore.normalize(name) }) else { return .native }
        tags.removeAll { TagIndexStore.normalize($0.name) == TagIndexStore.normalize(name) }
        return setTags(tags, for: path)
    }

    func invalidate(path: String) { cache.removeObject(forKey: path as NSString) }
    func invalidateAll() { cache.removeAllObjects() }
    func isSessionOnly(path: String) -> Bool { overlay.tags(for: path) != nil }
    func sessionVolumeRoot(for path: String) -> String? {
        let root = SessionTagOverlay.volumeRoot(for: path)
        return overlay.volumeRoots.contains(root) ? root : nil
    }
    func clearSessionOverlay() { overlay.clear() }
}
