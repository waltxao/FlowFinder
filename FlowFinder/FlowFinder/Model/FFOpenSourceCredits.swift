import Foundation
import AppKit

/// Q05-1（2026-12-03）：设置 → 关于 → 「开源许可与鸣谢」的真源清单。
///
/// 为什么单列一份数据：许可页是**事实**，不是文案。版本号必须与
/// `Package.resolved` / `Cargo.toml` 逐条对齐，改依赖时只改这一处，
/// 界面按组渲染，测试按 `totalComponentCount` 守住「少写一个就红」。
///
/// 计数口径：Swift / macOS 核心 9 + Rust 直接依赖 17 + 传递依赖 9 = 35。
enum FFOpenSourceCredits {

    struct Component: Identifiable, Equatable {
        let id: String
        let name: String
        let version: String
        let role: String
        let license: String
        let url: String

        init(_ name: String,
             version: String,
             role: String,
             license: String,
             url: String) {
            self.id = name
            self.name = name
            self.version = version
            self.role = role
            self.license = license
            self.url = url
        }
    }

    // MARK: - 分组

    enum Group: String, CaseIterable, Identifiable {
        case swiftCore
        case rustCore
        case transitive

        var id: String { rawValue }

        var title: String {
            switch self {
            case .swiftCore: return "Swift / macOS 核心"
            case .rustCore: return "Rust 内核"
            case .transitive: return "底层与传递依赖"
            }
        }

        var detail: String {
            switch self {
            case .swiftCore: return "9 个"
            case .rustCore: return "17 个"
            case .transitive: return "9 个"
            }
        }
    }

    // MARK: - Swift / macOS 核心（9）

    static let swiftCore: [Component] = [
        Component("SwiftTerm", version: "1.11.2",
                  role: "卡片内内置终端", license: "MIT",
                  url: "https://github.com/migueldeicaza/SwiftTerm"),
        Component("STTextView", version: "2.4.1",
                  role: "文本编辑卡片的编辑区", license: "MIT",
                  url: "https://github.com/krzyzanowskim/STTextView"),
        Component("Neon & STTextView-Plugin-Neon", version: "ce8d252",
                  role: "编辑区语法高亮", license: "BSD-3 / MIT",
                  url: "https://github.com/kylemacomber/Neon"),
        Component("Tree-sitter & SwiftTreeSitter", version: "0.25.10",
                  role: "增量语法解析", license: "MIT",
                  url: "https://github.com/tree-sitter/tree-sitter"),
        Component("Textual", version: "0.5.0",
                  role: "富文本排版容器", license: "MIT",
                  url: "https://github.com/gonzalezreal/textual"),
        Component("Sparkle", version: "2.10.1",
                  role: "应用自动更新", license: "MIT",
                  url: "https://github.com/sparkle-project/Sparkle"),
        Component("mlx-swift", version: "0.33.0",
                  role: "本地语义检索推理", license: "MIT",
                  url: "https://github.com/ml-explore/mlx-swift"),
        Component("Defaults", version: "9.0.9",
                  role: "强类型偏好键", license: "MIT",
                  url: "https://github.com/sindresorhus/Defaults"),
        Component("KeyboardShortcuts", version: "2.4.0",
                  role: "快捷键录制与存储", license: "MIT",
                  url: "https://github.com/sindresorhus/KeyboardShortcuts")
    ]

    // MARK: - Rust 内核直接依赖（17）

    static let rustCore: [Component] = [
        Component("jwalk", version: "0.9",
                  role: "并行目录遍历", license: "MIT",
                  url: "https://github.com/Byron/jwalk"),
        Component("walkdir", version: "2.5",
                  role: "单线程目录遍历", license: "MIT / Unlicense",
                  url: "https://github.com/BurntSushi/walkdir"),
        Component("nucleo-matcher", version: "0.3",
                  role: "模糊匹配与排序", license: "MPL-2.0",
                  url: "https://github.com/helix-editor/nucleo"),
        Component("blake3", version: "1.5",
                  role: "重复文件内容哈希", license: "CC0 / Apache-2.0",
                  url: "https://github.com/BLAKE3-team/BLAKE3"),
        Component("rayon", version: "1.10",
                  role: "数据并行扫描", license: "MIT / Apache-2.0",
                  url: "https://github.com/rayon-rs/rayon"),
        Component("rusqlite", version: "0.31",
                  role: "索引与元数据存储", license: "MIT",
                  url: "https://github.com/rusqlite/rusqlite"),
        Component("zip", version: "2",
                  role: "压缩包读取", license: "MIT",
                  url: "https://github.com/zip-rs/zip2"),
        Component("tar", version: "0.4",
                  role: "tar 归档读取", license: "MIT / Apache-2.0",
                  url: "https://github.com/alexcrichton/tar-rs"),
        Component("flate2", version: "1",
                  role: "deflate 解压", license: "MIT / Apache-2.0",
                  url: "https://github.com/rust-lang/flate2-rs"),
        Component("plist", version: "1.7",
                  role: "plist 解析", license: "MIT",
                  url: "https://github.com/ebarnard/rust-plist"),
        Component("serde", version: "1.0",
                  role: "结构体序列化", license: "MIT / Apache-2.0",
                  url: "https://github.com/serde-rs/serde"),
        Component("serde_json", version: "1.0",
                  role: "JSON 编解码", license: "MIT / Apache-2.0",
                  url: "https://github.com/serde-rs/json"),
        Component("parking_lot", version: "0.12",
                  role: "跨线程同步原语", license: "MIT / Apache-2.0",
                  url: "https://github.com/Amanieu/parking_lot"),
        Component("lru", version: "0.12",
                  role: "缩略图与查询缓存", license: "MIT",
                  url: "https://github.com/jeromefroe/lru-rs"),
        Component("chrono", version: "0.4",
                  role: "时间与日期处理", license: "MIT / Apache-2.0",
                  url: "https://github.com/chronotope/chrono"),
        Component("libc", version: "0.2",
                  role: "POSIX 系统调用", license: "MIT / Apache-2.0",
                  url: "https://github.com/rust-lang/libc"),
        Component("log", version: "0.4",
                  role: "日志门面", license: "MIT / Apache-2.0",
                  url: "https://github.com/rust-lang/log")
    ]

    // MARK: - 底层与传递依赖（9）

    static let transitive: [Component] = [
        Component("Rearrange", version: "1.8.1",
                  role: "TextKit 文本范围工具", license: "MIT",
                  url: "https://github.com/ChimeHQ/Rearrange"),
        Component("CoreTextSwift", version: "0.2.0",
                  role: "Core Text 排版桥接", license: "MIT",
                  url: "https://github.com/krzyzanowskim/CoreTextSwift"),
        Component("STTextKitPlus", version: "0.3.1",
                  role: "TextKit 2 补充能力", license: "MIT",
                  url: "https://github.com/krzyzanowskim/STTextKitPlus"),
        Component("swift-numerics", version: "1.1.1",
                  role: "数值与复数运算", license: "Apache-2.0",
                  url: "https://github.com/apple/swift-numerics"),
        Component("swift-argument-parser", version: "1.8.2",
                  role: "命令行参数解析", license: "Apache-2.0",
                  url: "https://github.com/apple/swift-argument-parser"),
        Component("swift-syntax", version: "604.0.0",
                  role: "Swift 源码语法树", license: "Apache-2.0",
                  url: "https://github.com/swiftlang/swift-syntax"),
        Component("swift-concurrency-extras", version: "1.4.3",
                  role: "并发工具补充", license: "MIT",
                  url: "https://github.com/pointfreeco/swift-concurrency-extras"),
        Component("swiftui-math", version: "0.1.0",
                  role: "几何与数值类型", license: "MIT",
                  url: "https://github.com/gonzalezreal/swiftui-math"),
        Component("tempfile", version: "3.10",
                  role: "测试临时目录", license: "MIT / Apache-2.0",
                  url: "https://github.com/Stebalien/tempfile")
    ]

    // MARK: - 查询

    static func components(in group: Group) -> [Component] {
        switch group {
        case .swiftCore: return swiftCore
        case .rustCore: return rustCore
        case .transitive: return transitive
        }
    }

    /// 全仓开源组件总数（许可页首行「35 个开源组件」与测试同源）。
    static var totalComponentCount: Int {
        swiftCore.count + rustCore.count + transitive.count
    }

    /// 按关键词过滤（名称 / 职责 / 许可证都参与匹配，大小写不敏感）。
    static func filtered(_ keyword: String) -> [Group: [Component]] {
        let needle = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            return Dictionary(uniqueKeysWithValues: Group.allCases.map { ($0, components(in: $0)) })
        }
        var result: [Group: [Component]] = [:]
        for group in Group.allCases {
            let hits = components(in: group).filter { component in
                component.name.localizedCaseInsensitiveContains(needle)
                    || component.role.localizedCaseInsensitiveContains(needle)
                    || component.license.localizedCaseInsensitiveContains(needle)
            }
            if !hits.isEmpty { result[group] = hits }
        }
        return result
    }

    static func open(_ component: Component) {
        guard let url = URL(string: component.url) else { return }
        NSWorkspace.shared.open(url)
    }
}
