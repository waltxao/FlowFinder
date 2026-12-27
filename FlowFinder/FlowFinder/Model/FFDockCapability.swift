import Foundation
import CoreGraphics
import AppKit

/// Wave 1 · 第二阶段：全仓统一的**卡片停靠契约**。
///
/// 设计前提（用户冻结的 SSOT）：底坞不再是「每张卡片自己画的一条底栏」，而是
/// **全窗唯一**的一层窗口级宿主。卡片这一侧被彻底降级为纯停靠容器，只回答三件事：
///   ① 我有哪种底坞能力（`dockCapability`）；
///   ② 我的停靠槽在窗口坐标系里的矩形（`dockSlotRectInWindow`，终端开合自己加 136pt）；
///   ③ 我此刻要展示的数据（`dockPayload`：选中项 / 勾选数 / 差异汇总 / 预览队列）。
///
/// 这三件事之外，卡片**不许**再持有任何底坞视图、私有底栏、失焦小药丸。
/// 谁想在卡片里再画一条玻璃底条，先读一遍这条注释与 `FFCardGlassBottomDock` 的删除记录。

// MARK: - 能力枚举

/// 卡片对窗口级底坞暴露的能力。顺序即 SSOT 第 2 节的 7 有底坞 + 3 无底坞。
public enum FFDockCapability: Equatable {
    /// 目录卡：完整 5 态（空闲 / 选中 / 纯实底展开详情 / ⌘K AI / ⌘F 原地过滤）。
    case folder
    /// 独立搜索卡：复用目录卡外观，动作只能使用搜索卡自己的选中项。
    case search
    /// BLAKE3 查重：0 勾选隐退，勾选 >= 1 浮现待清理统计 + 红色主胶囊。
    case dedupBatch
    /// 双向目录同步：无差异隐退，检出差异浮现差异统计 + 预演 + 执行。
    case folderSync
    /// 预览 / 编辑卡：媒体态双层（胶片轨道 58 + 媒体控制 44，间距 >= 10）；源码态单层。
    case preview(FFDockPreviewMode)
    /// AI 助手 / 整理卡：底坞弹簧接力，承担唯一输入框 + PlanDiff 执行条。
    case aiOrganize
    /// 标签与规则：默认隐退，勾选规则/标签后浮现批量胶囊。
    case tagWorkbench
    /// 设置中心 / 插件中心 / 新建起始页（`.none`）：自动隐退。
    case none

    /// 该能力是否需要在屏上占据一条底坞。
    public var hasDock: Bool { self != .none }

    /// 是否属于「复用目录卡底坞」的那一类（决定是否走 5 态机器）。
    public var isFolderLike: Bool {
        switch self {
        case .folder, .search, .aiOrganize: return true
        default: return false
        }
    }

    /// 是否双层停靠（上层胶片轨道 + 下层媒体控制）。
    public var isDoubleDeck: Bool {
        if case .preview(.media) = self { return true }
        return false
    }
}

/// 预览卡的两种形态：媒体（双层）与源码（单层、无胶片）。
public enum FFDockPreviewMode: Equatable {
    case media
    case source
}

// MARK: - 载荷

/// 卡片推给窗口级底坞的**只读数据快照**。
///
/// 卡片只填自己知道的字段，其它留默认值；底坞侧按 `capability` 决定读哪几段。
/// 全部是值类型 —— 底坞永远不该持有一份能改回去的卡片引用。
public struct FFDockPayload: Equatable {
    /// 当前目录（空选时药丸写「N 项 · X GB 可用」用）。
    public var directoryPath: String = ""
    /// 当前目录显示名（AI 条 / 过滤条 placeholder）。
    public var directoryName: String = ""
    /// 目录条目数。
    public var itemCount: Int = 0
    /// 目录加载是否报错（如 TCC 拒绝），避免把权限错误误显示为「0 项」。
    public var hasError: Bool = false
    /// 磁盘可用空间文案（如「42.8 GB 可用」），空串表示未知。
    public var diskFreeText: String = ""
    /// 选中项（底坞只看前 3 个做缩略图叠层，但详情卡要完整数组）。
    public var selectedFiles: [FileEntry] = []
    /// 选中项缩略图（最多 3 张，由卡片/控制器侧预取）。
    public var selectedThumbnails: [NSImage] = []
    /// 缩略图路径签名（防「数量相同但内容换了」不刷新）。
    public var selectedThumbnailPaths: [String] = []
    /// 当前是否可写 / 可删除（决定动作候选）。
    public var allWritable: Bool = true
    public var allDeletable: Bool = true
    /// 查重：已标记待清理项数 / 可释放字节文案 / 是否可执行。
    public var markedCount: Int = 0
    public var reclaimableText: String = ""
    public var canTrashMarked: Bool = false
    /// 同步：新增 / 覆盖 / 冲突计数与差异总数。
    public var addedCount: Int = 0
    public var overwrittenCount: Int = 0
    public var conflictCount: Int = 0
    public var diffTotal: Int = 0
    /// 预览：可播放队列与当前帧。
    public var previewPlaylist: [FileEntry] = []
    public var previewIndex: Int = 0
    /// 预览：当前是否可旋转 / 是否有下一帧。
    public var previewCanRotate: Bool = false
    /// 标签工作台：勾选的规则/标签数（0 = 隐退）。
    public var tagSelectionCount: Int = 0
    /// 窗口里当前有几张可见卡片（决定「移动到…」是否出现）。
    public var visibleCardCount: Int = 1
    /// 是否存在「另一张可写目录卡」作为移动目标。
    public var hasOtherWritableTarget: Bool = false

    public init() {}

    public static let empty = FFDockPayload()

    /// 是否有可操作的选中项（决定态 2 / 态 3）。
    public var hasSelection: Bool { !selectedFiles.isEmpty }

    /// 手写 `==`：`NSImage` 没有值语义（它是 NSObject），合成的 `Equatable` 编不过。
    /// 缩略图按**实例同一性 + 数量**比：换了路径就一定会换图，路径签名本身已经在比较里。
    public static func == (lhs: FFDockPayload, rhs: FFDockPayload) -> Bool {
        lhs.directoryPath == rhs.directoryPath
            && lhs.directoryName == rhs.directoryName
            && lhs.itemCount == rhs.itemCount
            && lhs.hasError == rhs.hasError
            && lhs.diskFreeText == rhs.diskFreeText
            && lhs.selectedFiles == rhs.selectedFiles
            && lhs.selectedThumbnailPaths == rhs.selectedThumbnailPaths
            && lhs.selectedThumbnails.count == rhs.selectedThumbnails.count
            && zip(lhs.selectedThumbnails, rhs.selectedThumbnails).allSatisfy { $0 === $1 }
            && lhs.allWritable == rhs.allWritable
            && lhs.allDeletable == rhs.allDeletable
            && lhs.markedCount == rhs.markedCount
            && lhs.reclaimableText == rhs.reclaimableText
            && lhs.canTrashMarked == rhs.canTrashMarked
            && lhs.addedCount == rhs.addedCount
            && lhs.overwrittenCount == rhs.overwrittenCount
            && lhs.conflictCount == rhs.conflictCount
            && lhs.diffTotal == rhs.diffTotal
            && lhs.previewPlaylist == rhs.previewPlaylist
            && lhs.previewIndex == rhs.previewIndex
            && lhs.previewCanRotate == rhs.previewCanRotate
            && lhs.tagSelectionCount == rhs.tagSelectionCount
            && lhs.visibleCardCount == rhs.visibleCardCount
            && lhs.hasOtherWritableTarget == rhs.hasOtherWritableTarget
    }

    /// 该载荷是否值得让底坞出现（查重/同步/标签的「按需浮现」判据）。
    public func shouldReveal(for capability: FFDockCapability) -> Bool {
        switch capability {
        case .none:
            return false
        case .folder, .search, .aiOrganize, .preview:
            return true
        case .dedupBatch:
            return markedCount > 0
        case .folderSync:
            return diffTotal > 0
        case .tagWorkbench:
            return tagSelectionCount > 0
        }
    }
}

// MARK: - 停靠容器协议

/// 任何想把底坞停在自己底部的卡片（AppKit 卡壳 / SwiftUI 工具卡宿主）都实现它。
///
/// 唯一约束：实现方**只读**——协议里没有任何写入口，底坞永远不反过来改卡片状态。
@MainActor
public protocol FFDockContainerHosting: AnyObject {
    /// 本卡的能力（`.none` = 设置 / 插件 / 新建起始页这类无底坞卡）。
    var dockCapability: FFDockCapability { get }
    /// 停靠槽在**窗口坐标**里的矩形；nil = 卡片不在屏上（底坞应隐退）。
    /// 终端抽屉开着时必须自己把 `maxY` 抬 `FFDockLayoutContract.terminalDrawerHeight`。
    var dockSlotRectInWindow: CGRect? { get }
    /// 当前载荷。每次布局/选中变化由控制器主动取一次，不推送。
    var dockPayload: FFDockPayload { get }
}

// MARK: - 载荷盒子（SwiftUI 工具卡 → 控制器 的单向通道）

/// SwiftUI 工具卡（搜索 / 查重 / 同步 / 预览）用它把载荷推给窗口级底坞。
///
/// 为什么用引用类型盒子而不是 `@State` + 回调：卡片内部状态（勾选、差异、帧索引）
/// 分散在各自 `@State` 里，逐字段造闭包会退化成 20 个交叉赋值；盒子只暴露一个
/// `@Published payload`，卡片整体重算即可，控制器侧读同一个实例，零拷贝漂移。
/// 卡片 → 窗口级底坞的**唯一上行通道**，同时也是底坞 → 卡片的**唯一下行通道**。
///
/// 为什么下行动作挂在这里而不是让 `MainWindowController` 直接驱动 SwiftUI `@State`：
/// 特殊卡的业务状态（查重勾选、同步差异、预览帧号、标签勾选）全部住在 SwiftUI 视图内部，
/// 控制器拿不到也改不动。让卡片自己把「底坞点了这个钮要做什么」注册成闭包，
/// 控制器只负责「按当前焦点卡取它的 box，然后 `onXxx?()`」—— 单向、可测、零强耦合。
///
/// 反例（Wave 1 的现状）：`dockTrashMarked()` 里写 `trashMarkedCopies([])`，
/// `dockSyncCompare()` 里写 `refreshWindowDock()`。那不是「暂时留空」，
/// 是把按钮做成了装饰品 —— 点下去什么都不会发生，用户还以为自己的副本被清理了。
@MainActor
public final class FFDockPayloadBox: ObservableObject {
    @Published public var payload: FFDockPayload

    // MARK: 底坞 → 卡片的动作闭包（由卡片在 `onAppear` / `task` 中注册）

    /// 验证 SwiftUI 尚未上报新载荷时的真实选中项，不保留搜索卡本身。
    var searchSelectedPath: (() -> String?)?
    /// 查重卡：把已勾选的副本移入废纸篓。
    public var onTrashMarked: (() -> Void)?
    /// 同步卡：只读比对预演（重新扫描两侧）。
    public var onSyncCompare: (() -> Void)?
    /// 同步卡：按当前方向执行同步。
    public var onSyncExecute: (() -> Void)?
    /// 标签卡：立即运行选中的规则。
    public var onTagRun: (() -> Void)?
    /// 标签卡：删除选中的规则 / 标签。
    public var onTagDelete: (() -> Void)?
    /// 预览卡：切到目标帧（正数向后、负数向前），并反向同步源列表选中。
    public var onPreviewStep: ((Int) -> Void)?
    /// 预览卡：顺时针旋转 90°。
    public var onPreviewRotate: (() -> Void)?

    /// 载荷变更回调：协调器在这里挂 `refreshWindowDock()`，
    /// 保证卡片内部勾选 / 切帧 / 扫描结果一变，窗口级底坞在同一帧内跟上。
    public var onPayloadChanged: (() -> Void)?

    public init(_ payload: FFDockPayload = .empty) {
        self.payload = payload
    }

    /// 只在真的变化时写入（避免每帧 body 求值都触发底坞重排）。
    public func update(_ next: FFDockPayload) {
        guard next != payload else { return }
        payload = next
        onPayloadChanged?()
    }
}
