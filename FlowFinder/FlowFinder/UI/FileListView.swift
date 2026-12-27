import Cocoa
import Combine
import ImageIO
import UniformTypeIdentifiers
import Defaults

// MARK: - R-26: AX 行虚拟化

/// 表格 AX 行的数据源。只按需提供行数与摘要，不触发 cell view 创建。
protocol FFAXRowDataSource: AnyObject {
    var axRowCount: Int { get }
    func axLabel(forRow row: Int) -> String?
    func axSelect(row: Int) -> Bool
}

/// 轻量 AX 行元素：每行只暴露一个摘要元素，不暴露 cell 子元素。
/// 继承 NSAccessibilityElement 才能被 AX 服务端识别；不创建任何行视图。
final class FFAXRowElement: NSAccessibilityElement {
    let rowIndex: Int
    weak var table: FFQuickLookTableView?

    init(rowIndex: Int, table: FFQuickLookTableView) {
        self.rowIndex = rowIndex
        self.table = table
        super.init()
    }

    override func accessibilityIndex() -> Int { rowIndex }

    override func accessibilityRole() -> NSAccessibility.Role? { .row }

    override func accessibilityLabel() -> String? {
        table?.axLabel(forRow: rowIndex)
    }

    override func accessibilityHelp() -> String? {
        "按空格预览，按回车重命名"
    }

    override func accessibilityParent() -> Any? { table }

    override func isAccessibilitySelected() -> Bool {
        table?.selectedRowIndexes.contains(rowIndex) ?? false
    }

    override func accessibilityChildren() -> [Any]? { [] }

    override func accessibilityFrame() -> NSRect {
        guard let table, let window = table.window else { return .zero }
        let rowRect = table.rect(ofRow: rowIndex)
        guard !rowRect.isEmpty else { return .zero }
        return window.convertToScreen(table.convert(rowRect, to: nil))
    }

    override func accessibilityPerformPress() -> Bool {
        table?.axSelect(row: rowIndex) ?? false
    }
}


// MARK: - FFQuickLookTableView

/// 拦截空格键的 NSTableView 子类：
/// first responder 是 NSTableView 时，空格键事件到达 tableView.keyDown 即被
/// interpretKeyEvents 消耗，不会冒泡到 FileListView.keyDown——QuickLook 无法触发
/// （问题 6 根因）。此子类在 keyDown 拦截空格并发送通知转发给 MainWindowController。
final class FFQuickLookTableView: NSTableView {
    /// 空格键触发 QuickLook 通知（userInfo 携带 side）
    var onSpaceKey: ((String) -> Void)?
    /// Enter 键触发内联重命名（tableView 是 firstResponder 时 Enter 被其 keyDown/
    /// interpretKeyEvents 消耗不冒泡到 FileListView.keyDown，需在此拦截转发）
    var onEnterKey: (() -> Void)?
    /// Del 键触发删除（移到废纸篓，访达语义）
    var onDeleteKey: (() -> Void)?
    /// 当前所属面板标识（left/right）
    var side: String = "left"

    /// R-26: AX 行数据源（FileListView）。AX 枚举只读它，不触发行视图。
    weak var axDataSource: FFAXRowDataSource?

    private var axRowsCache: [FFAXRowElement] = []
    private var axRowsCacheCount = -1

    var axRowCount: Int {
        axDataSource?.axRowCount ?? numberOfRows
    }

    func axLabel(forRow row: Int) -> String? {
        axDataSource?.axLabel(forRow: row)
    }

    /// 数据行变化后丢弃代理缓存；下次 AX 查询按新行数重建。
    func invalidateAXRows() {
        axRowsCacheCount = -1
        axRowsCache.removeAll(keepingCapacity: true)
    }

    private func axRowElements() -> [FFAXRowElement] {
        let count = axRowCount
        if axRowsCacheCount == count { return axRowsCache }
        axRowsCacheCount = count
        axRowsCache = (0..<count).map { FFAXRowElement(rowIndex: $0, table: self) }
        return axRowsCache
    }

    private func axSelectedRowElements() -> [FFAXRowElement] {
        let selected = selectedRowIndexes
        guard !selected.isEmpty else { return [] }
        return axRowElements().filter { selected.contains($0.rowIndex) }
    }

    @discardableResult
    func axSelect(row: Int) -> Bool {
        guard row >= 0, row < axRowCount else { return false }
        if let axDataSource {
            let handled = axDataSource.axSelect(row: row)
            if handled { scrollRowToVisible(row) }
            return handled
        }
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        scrollRowToVisible(row)
        window?.makeFirstResponder(self)
        return true
    }

    override func reloadData() {
        super.reloadData()
        invalidateAXRows()
    }

    override func selectRowIndexes(_ indexes: IndexSet, byExtendingSelection extend: Bool) {
        super.selectRowIndexes(indexes, byExtendingSelection: extend)
        NSAccessibility.post(element: self, notification: .selectedRowsChanged)
    }

    // MARK: - Plan 09.4 · P0-5 · 右键菜单单一高亮

    /// 右键菜单弹出前的选中语义（Finder 语义），**不碰菜单本身**（可单测）。
    ///
    /// - 命中未选中行 → 先把它选成唯一选中项（返回 false）；
    /// - 命中已在选中的行 → 保留当前多选集，绝不把多选塌成单选（返回 true）；
    /// - 命中空白区 → 清空选中（访达同语义）。
    ///
    /// 为什么单独抽出来：menu(for:) 内部会真的 popUpContextMenu（阻塞到菜单关闭），
    /// 单测没法在里面断言。选中语义在这里，测试直接调本函数即可覆盖三种分支。
    @discardableResult
    func prepareContextMenuSelection(atRow row: Int) -> Bool {
        guard row >= 0, row < numberOfRows else {
            if !selectedRowIndexes.isEmpty { deselectAll(nil) }
            return false
        }
        if selectedRowIndexes.contains(row) { return true }
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        return false
    }

    /// 自绘唯一一层 FFAccent 胶囊，屏蔽 AppKit 系统那层满宽右键高亮轮廓。
    ///
    /// 缺陷现场（用户实操反馈）：列表已选中文件（紫色 8pt 圆角胶囊），右键弹菜单时
    /// 原高亮被系统另一层矩形/蓝色右键高亮框覆盖，出现双层高亮框。
    ///
    /// 根因：FFTableRowView 只设了 selectionHighlightStyle = .none + 自绘胶囊，
    /// 但 NSTableView 在**自己弹菜单**时仍会为 clickedRow 画一层系统右键高亮，
    /// 直接压在自定义胶囊之上。
    ///
    /// 修法：本类接管 menu(for:) —— 先按 Finder 语义定选中集，再**自己**
    /// NSMenu.popUpContextMenu，最后返回 nil。返回 nil 让 AppKit 认为
    /// 「这张表没有菜单」，它那层右键高亮就再也不会被画出来；
    /// 屏幕上只留下我们自绘的那一层 FFAccent 圆角胶囊。
    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        prepareContextMenuSelection(atRow: row(at: point))
        contextMenuPresentationCountForTesting += 1
        guard let menu = self.menu else { return nil }
        // 自己弹：菜单跟踪照常触发 NSMenuDelegate.menuNeedsUpdate（动态图标/可见性）。
        NSMenu.popUpContextMenu(menu, with: event, for: self)
        return nil
    }

    /// 测试钩子：本表接管过多少次右键菜单（证明走的是本类路径，不是 AppKit 默认路径）。
    var contextMenuPresentationCountForTesting: Int = 0

    override func accessibilityRowCount() -> Int { axRowCount }

    override func accessibilityRows() -> [NSAccessibilityRow]? {
        unsafeBitCast(axRowElements(), to: [NSAccessibilityRow].self)
    }

    override func accessibilityVisibleRows() -> [NSAccessibilityRow]? {
        let range = rows(in: visibleRect)
        guard range.length > 0 else { return [] }
        let visible = axRowElements().filter { range.contains($0.rowIndex) }
        return unsafeBitCast(visible, to: [NSAccessibilityRow].self)
    }

    override func accessibilitySelectedRows() -> [NSAccessibilityRow]? {
        unsafeBitCast(axSelectedRowElements(), to: [NSAccessibilityRow].self)
    }

    override func setAccessibilitySelectedRows(_ selectedRows: [NSAccessibilityRow]) {
        // 只接受本表产出的行元素：外来对象既可能不是 FFAXRowElement，也不该用它的索引改本表选中。
        // 显式传空数组仍然清空选中；只含外来对象的调用视为无效输入，保持选中不变。
        guard !selectedRows.isEmpty else {
            selectRowIndexes(IndexSet(), byExtendingSelection: false)
            return
        }
        let bridged = selectedRows as NSArray
        let indexes = bridged.compactMap { obj -> Int? in
            guard let mine = obj as? FFAXRowElement, mine.table === self,
                  mine.rowIndex >= 0, mine.rowIndex < axRowCount else { return nil }
            return mine.rowIndex
        }
        guard !indexes.isEmpty else { return }
        selectRowIndexes(IndexSet(indexes), byExtendingSelection: false)
    }

    override func accessibilityChildren() -> [Any]? {
        axRowElements()
    }

    override func accessibilitySelectedChildren() -> [Any]? {
        axSelectedRowElements()
    }

    override func accessibilitySelectedCells() -> [Any]? { [] }

    override func accessibilityVisibleCells() -> [Any]? { [] }

    override func accessibilityRowHeaderUIElements() -> [Any]? { [] }

    /// Wave3 Task 1: 拖拽目标反馈复位回调（宿主 FileListView 借此清除 Drop 高亮 / Spring 计时）。
    /// tableView 是注册的拖拽目标，NSDraggingDestination 的 draggingExited/draggingEnded/
    /// concludeDragOperation 只发给注册视图本身，FileListView 收不到——经此转发给宿主复位。
    var onDropDestinationReset: (() -> Void)?
    /// Wave3 Task 2: 拖拽会话结束回调（落包/取消时触发，宿主借此清防重入集合）
    var onDropSessionEnded: (() -> Void)?

    /// Wave3 Task 1: 拖拽离开本视图（换行/退出/取消都会触发）——复位全部 Drop 视觉状态
    override func draggingExited(_ sender: NSDraggingInfo?) {
        super.draggingExited(sender)
        onDropDestinationReset?()
    }

    /// Wave3 Task 1: 拖拽会话结束（无论是否落包）——复位全部 Drop 视觉状态
    ///
    /// 注意：**不能调 `super.draggingEnded(sender)`**。
    /// `draggingEnded:` 是 `NSDraggingDestination` 的 `@optional` 方法，
    /// `NSTableView` 并未实现它（只有 `NSView` 一层的转发），
    /// 调 super 会走到 `doesNotRecognizeSelector:` 直接崩掉
    /// （2026-10-20 实测：系统拖拽结束时 100% 崩溃）。
    override func draggingEnded(_ sender: NSDraggingInfo) {
        onDropDestinationReset?()
        onDropSessionEnded?()
    }

    /// Wave3 Task 1: 落包视觉收尾——复位全部 Drop 视觉状态
    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        super.concludeDragOperation(sender)
        onDropDestinationReset?()
        onDropSessionEnded?()
    }

    /// 拦截 QuickLook 键触发预览。
    /// 用 performKeyEquivalent 而非 keyDown：NSTableView 的字符键（含空格）先经
    /// interpretKeyEvents 处理，keyDown 可能收不到（问题 5 根因）。performKeyEquivalent
    /// 由 NSWindow 在 interpretKeyEvents 之前分发，能可靠捕获。
    /// Wave2 P0-3：判定键经 ShortcutCenter 读取 shortcut_quicklook 设置（默认空格）。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder is NSTextView { return false }
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutQuicklook, event: event) {
            // 修复问题 2（右操作区 QuickLook 不可用根因）：
            // performKeyEquivalent 由 NSWindow 对「所有可见 responder」分发，左 tableView 即便不是
            // firstResponder 也会拦截空格 → 永远走 side=left 通知。改为只在「self 或其子视图是
            // firstResponder」时拦截，让真正拥有焦点的面板处理空格。
            let fr = window?.firstResponder as? NSObject
            // N01：原 `(fr as! NSView)` 在 firstResponder 是 NSObject 非 NSView 时会崩；
            // 条件里已判 `fr is NSView`，这里用 as? 保持同一语义但不留强制转换。
            let isMyResponder = (fr === self) || ((fr as? NSView)?.isDescendant(of: self) == true)
            if !isMyResponder {
                return super.performKeyEquivalent(with: event)
            }
            // 问题 2 诊断：记录 firstResponder 与 onSpaceKey 状态
            FFDebug.log("FFQuickLookTableView.performKeyEquivalent side=\(side) firstResponderIsSelf=\(fr === self) onSpaceKeySet=\(onSpaceKey != nil)")
            FFDebug.log("FFQuickLookTableView.performKeyEquivalent: quicklook key intercepted")
            onSpaceKey?(side)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        // Wave2 P0-3：键位判定经 ShortcutCenter 读设置（默认 空格/Return/Del = 原硬编码行为）
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutQuicklook, event: event) {
            FFDebug.log("FFQuickLookTableView.keyDown: quicklook key intercepted (fallback)")
            onSpaceKey?(side)
            return
        }
        // 修复 Enter 重命名：tableView 为 firstResponder 时 Enter 被本方法拦截转发，
        // 否则被 interpretKeyEvents 消化，FileListView.keyDown 收不到 → 无法内联重命名。
        // （shortcut_rename 配置为 Return(36) 时，ShortcutCenter.eventMatches 已兼容小键盘 Enter 76）
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutRename, event: event) {
            onEnterKey?()
            return
        }
        // Del 删除（访达语义：keyCode 51 = backspace/Del）
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutDelete, event: event) {
            onDeleteKey?()
            return
        }
        super.keyDown(with: event)
    }
}

// MARK: - FFDebug (file-based debug logger)

/// 文件日志工具：写入 /tmp/ff-debug.log，不依赖系统日志
/// G4: 仅 DEBUG 编译生效（release 零开销）；常驻 FileHandle 避免每次日志 open/close。
enum FFDebug {
    private static let logPath = "/tmp/ff-debug.log"
    private static let queue = DispatchQueue(label: "ff.debug.log")
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    /// 常驻写入句柄（首次使用时打开，进程生命周期内复用）
    private static var persistentHandle: FileHandle?

    static func log(_ msg: String) {
        #if DEBUG
        queue.async {
            let ts = formatter.string(from: Date())
            let line = "[\(ts)] \(msg)\n"
            guard let data = line.data(using: .utf8) else { return }
            let handle: FileHandle
            if let existing = persistentHandle {
                handle = existing
            } else if FileManager.default.fileExists(atPath: logPath),
                      let opened = FileHandle(forWritingAtPath: logPath) {
                persistentHandle = opened
                handle = opened
            } else {
                FileManager.default.createFile(atPath: logPath, contents: nil)
                guard let created = FileHandle(forWritingAtPath: logPath) else { return }
                persistentHandle = created
                handle = created
            }
            handle.seekToEndOfFile()
            handle.write(data)
        }
        #endif
    }

    static func clear() {
        #if DEBUG
        try? FileManager.default.removeItem(atPath: logPath)
        #endif
    }
}

// MARK: - FFPillHeaderCell

/// 任务 F10-7: 访达风格药丸列头（圆角背景 + 文字 + 排序箭头）
///
/// 自定义 NSTableHeaderCell：
/// - 列头文字绘制在圆角药丸背景内（半透明次级填充色），仿访达列头视觉
/// - 当前排序列在右侧绘制升降序箭头（chevron.up / chevron.down）
/// - 点击列头切换排序的逻辑由 NSTableView 标准机制处理（sortDescriptorPrototype +
///   tableView(_:sortDescriptorsDidChange:)），本类仅负责绘制
/// 列头条容器：只负责把表头底色铺成操作区令牌色，其余交给每个 `FFPillHeaderCell`。
///
/// 为什么必须自绘：`NSTableHeaderView` 用**系统外观**自己画整条带渐变的表头底，
/// 既不跟随 `tableView.backgroundColor`，也不跟随窗口深色；结果是「卡片深、列头白」。
/// 而给 headerView 显式设 `appearance` 会波及整棵子树（反证：卡头整块被带成深色），
/// 所以改由这里接管绘制：铺底色 → 按真实列矩形调用各列 cell 自己画药丸/文字/箭头。
final class FFPillHeaderView: NSTableHeaderView {
    private var hoverTracking: NSTrackingArea?
    private var hovered = -1 { didSet { if oldValue != hovered { needsDisplay = true } } }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited], owner: self)
        addTrackingArea(area)
        hoverTracking = area
    }
    override func mouseMoved(with event: NSEvent) {
        hovered = column(at: convert(event.locationInWindow, from: nil))
        super.mouseMoved(with: event)
    }
    override func mouseExited(with event: NSEvent) { hovered = -1; super.mouseExited(with: event) }
    func isHovered(_ rect: NSRect) -> Bool {
        hovered >= 0 && hovered < (tableView?.numberOfColumns ?? 0) && headerRect(ofColumn: hovered) == rect
    }
    override func headerRect(ofColumn column: Int) -> NSRect {
        var rect = super.headerRect(ofColumn: column)
        if let tableView, tableView.tableColumns.indices.contains(column) {
            rect.origin.x = tableView.rect(ofColumn: column).minX + visibleRect.minX
                - (column == 0 ? 0 : max(0, tableView.visibleRect.minX))
        }
        return rect
    }
    override func column(at point: NSPoint) -> Int {
        if let tableView, tableView.numberOfColumns > 0, headerRect(ofColumn: 0).contains(point) { return 0 }
        guard let tableView else { return -1 }
        return tableView.column(at: CGPoint(x: point.x - visibleRect.minX + tableView.visibleRect.minX, y: 0))
    }

    override func draw(_ dirtyRect: NSRect) {
        // Q00 P0-3（2026-12-03 用户裁定·底部灰白断层带）：卡片流接管后，列表整块正文
        // 已经搬进卡片，卡片纸面（纯白）才是底色来源。列头若继续铺 #F5F5F5，
        // 就会在卡头下方留一条比纸面暗的灰带。
        //
        // S02（2026-12-04，Plan 06）：**但不能就此不铺**。Q00 直接跳过填充，列头变成
        // 100% 透明 —— 列表一滚动，行内容就从列头文字背后透上来，名称/大小/修改日期
        // 与第一行文件字直接叠穿（真机 26120414 实拍）。改为：卡片内铺**同源纸面色**
        // （FFCardSurfaceContext.cardPaperColor，取 sheen 顶端的不透明版），既挡住行，
        // 又不重新长出灰带；卡片外仍走操作区令牌色。
        if FFCardSurfaceContext.isInsideCard(self) {
            FFCardSurfaceContext.cardPaperColor(self).setFill()
            dirtyRect.fill()
        } else {
            FFDesign.operationAreaBackground.setFill()
            dirtyRect.fill()
        }
        guard let tableView else { return }
        for index in (0..<tableView.numberOfColumns).reversed() {
            let rect = headerRect(ofColumn: index)
            guard rect.intersects(dirtyRect) else { continue }
            tableView.tableColumns[index].headerCell.draw(withFrame: rect, in: self)
        }
    }
}

final class FFPillHeaderCell: NSTableHeaderCell {

    /// 药丸内边距（左右）
    private let horizontalPadding: CGFloat = 10
    /// 文字与箭头间距
    private let arrowGap: CGFloat = 4
    /// 箭头尺寸
    private let arrowSize: CGFloat = 10

    /// 绘制列头：圆角药丸背景 + 居中文字 + （排序列）排序箭头
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        // P9 真缺陷修复：浅色模式下列头是一条**深灰带**（实测 #454545）。
        // 根因：NSTableHeaderView 用系统外观自己画整条表头背景，不跟随
        // tableView.backgroundColor（operationAreaBackground）。
        // 这里先把整格填成本栏底色，让表头与内容同色，只留 3% 药丸与 0.5pt 分隔线
        // 表达层级；深色下同样收敛到 #2D2D2D，不再比卡片更亮。
        //
        // S02（2026-12-04，Plan 06）：卡片内同样必须**逐格**铺同源纸面底 ——
        // 只靠 headerView.draw 铺一次不够：每个 cell 的 cellFrame 会盖掉那层底，
        // 且灵活动画的列宽下 headerView 的 dirtyRect 不等于各 cell 的并集。
        // 两处都铺同一份 FFCardSurfaceContext.cardPaperColor，颜色同源、无灰带。
        if FFCardSurfaceContext.isInsideCard(controlView) {
            FFCardSurfaceContext.cardPaperColor(controlView).setFill()
            NSBezierPath(rect: cellFrame).fill()
        } else {
            FFDesign.operationAreaBackground.setFill()
            NSBezierPath(rect: cellFrame).fill()
        }

        if (controlView as? FFPillHeaderView)?.isHovered(cellFrame) == true {
            NSColor.labelColor.withAlphaComponent(0.075).setFill()
            FFContinuousCornerPath.roundedRectPath(in: cellFrame.insetBy(dx: 2, dy: 2), cornerRadius: 7).fill()
        }
        NSColor.labelColor.withAlphaComponent(0.23).setFill()
        FFContinuousCornerPath.roundedRectPath(in: NSRect(x: cellFrame.maxX - 3, y: cellFrame.midY - 6, width: 1.5, height: 12), cornerRadius: 0.75).fill()
        let pillRect = NSRect(x: cellFrame.origin.x + 2,
                              y: cellFrame.origin.y,
                              width: cellFrame.width - 4,
                              height: cellFrame.height)
        // 0.5pt 细线（消除「厚灰条」观感，同时保留列头与内容的边界）
        //
        // Plan 10C · T5 改口径：这条线从「列头顶沿」移到「列头底沿、并上移 1pt」。
        //
        // 坐标系事实（实测 `NSTableHeaderView.isFlipped == true`）：`cellFrame.minY`
        // 是列头**顶沿**、`maxY` 是**底沿**。旧实现的线压在顶沿，实际分隔的是
        // 「卡片头 ↔ 列头」—— 而那条边界已经由卡片自己的呼吸渐隐分割线
        //（`FFWorkspaceCardView.updateHeaderDivider`）画过一次，等于同一条缝画两道。
        // 真正缺分割的是「列头 ↔ 首行」：那里的旧观感是列头文字与首行文件名硬切。
        //
        // 现在线落到底沿内侧 1pt（`headerBottomBreath`），线到列头下沿之间留出一条
        // 纸面色呼吸带，首行不再读作「被列头压住」；一处只画一条线，没有新增灰带。
        let lineY = cellFrame.maxY - 0.5 - FFListRowRhythm.headerBottomBreath
        let line = NSBezierPath()
        line.move(to: NSPoint(x: cellFrame.minX, y: lineY))
        line.line(to: NSPoint(x: cellFrame.maxX, y: lineY))
        line.lineWidth = 0.5
        // **W7-5（对齐 SSOT `.col-head` border-bottom）**：分隔线弱化到极轻 ——
        // 浅色 `black 0.06` / 深色 `white 0.08`。旧值 `separatorColor@0.65` 在浅色下
        // 会读成一条明确的灰线，把「列头 ↔ 首行」硬切成两块。
        let headerIsDark = FFCardSurface.isDark(controlView.effectiveAppearance)
        let dividerColor = headerIsDark
            ? NSColor.white.withAlphaComponent(0.08)
            : NSColor.black.withAlphaComponent(0.06)
        dividerColor.setStroke()
        line.stroke()

        // 文字颜色：标签色
        // 06-4 目录卡片表头沿用次级色，增强小字号辨识度。
        let headerTextIsDark = FFCardSurface.isDark(controlView.effectiveAppearance)
        let headerTextColor = headerTextIsDark
            ? NSColor.white.withAlphaComponent(0.72)
            : NSColor.black.withAlphaComponent(0.62)
        let titleAttr: [NSAttributedString.Key: Any] = [
            .font: FFDesign.Font.system(12, weight: .semibold),
            .foregroundColor: headerTextColor,
        ]
        let title = self.title as NSString

        // 检查本列是否为当前排序列，并取得升降序方向
        // 通过 controlView（NSTableHeaderView）-> tableView -> sortDescriptors 反查
        let ascending = self.sortAscendingForCurrentColumn(controlView: controlView)
        let hasSortIndicator = ascending != nil

        // 文字区域：整格内左右各留 horizontalPadding；排序列右侧为箭头预留空间
        var textRect = pillRect
        textRect.origin.x += horizontalPadding
        textRect.size.width -= horizontalPadding * 2
        if let table = (controlView as? NSTableHeaderView)?.tableView,
           table.tableColumns.first(where: { $0.headerCell === self })?.identifier.rawValue == FFListColumn.name.rawValue {
            let inset = FileListView.listIconSide + FileListView.iconNameGap + 24
            textRect.origin.x += inset
            textRect.size.width -= inset
        }
        if hasSortIndicator {
            textRect.size.width -= (arrowSize + arrowGap)
        }

        // 文字垂直居中
        let titleHeight = title.size(withAttributes: titleAttr).height
        textRect.origin.y = pillRect.origin.y + (pillRect.height - titleHeight) / 2
        textRect.size.height = titleHeight

        title.draw(in: textRect, withAttributes: titleAttr)

        // 绘制排序箭头（仅排序列）
        if let ascending = ascending {
            var indicator = cellFrame
            indicator.size.width = min(cellFrame.width, textRect.minX - cellFrame.minX
                + title.size(withAttributes: titleAttr).width + arrowGap + arrowSize + horizontalPadding)
            self.drawSortIndicator(withFrame: indicator, in: controlView, ascending: ascending, priority: 0)
        }
    }

    /// 绘制排序指示器（升降序箭头）
    /// 仅当本列为当前排序列时，NSTableView 才会调用此方法
    override func drawSortIndicator(withFrame cellFrame: NSRect, in controlView: NSView, ascending: Bool, priority: Int) {
        // 仅绘制主排序（priority == 0）
        guard priority == 0 else { return }
        let arrowRect = self.sortIndicatorRect(forBounds: cellFrame)
        // 2026-10-19 #11：列头箭头改用 Lucide（原 SF Symbol chevron.up/down）
        let iconName = ascending ? FFIconName.chevronUp : FFIconName.chevronDown
        let arrow = FFIcon.image(iconName, size: arrowSize, color: .secondaryLabelColor)
        arrow.draw(in: arrowRect)
    }

    /// 排序指示器位置：列头右侧，垂直居中
    override func sortIndicatorRect(forBounds rect: NSRect) -> NSRect {
        return NSRect(x: rect.maxX - horizontalPadding - arrowSize,
                      y: rect.origin.y + (rect.height - arrowSize) / 2,
                      width: arrowSize,
                      height: arrowSize)
    }

    /// 反查当前列是否为排序列，返回升降序方向（nil 表示非排序列）
    /// 通过 controlView（NSTableHeaderView）-> tableView -> sortDescriptors 反查
    private func sortAscendingForCurrentColumn(controlView: NSView?) -> Bool? {
        guard let headerView = controlView as? NSTableHeaderView,
              let tableView = headerView.tableView else { return nil }
        // 找到本 cell 所属列
        guard let column = tableView.tableColumns.first(where: { ($0.headerCell as AnyObject) === self }) else {
            return nil
        }
        guard let descriptor = tableView.sortDescriptors.first,
              let key = descriptor.key else { return nil }
        // 列 identifier 与 sortDescriptor key 对应关系
        let identifier = column.identifier.rawValue
        let matched: Bool
        switch key {
        case "name": matched = identifier == "name"
        // 元信息列（identifier "meta"）的排序语义就是修改时间
        case "modifiedAt": matched = identifier == "modifiedAt" || identifier == "meta"
        case "type": matched = identifier == "type"
        case "size": matched = identifier == "size"
        default: matched = false
        }
        return matched ? descriptor.ascending : nil
    }
}

// MARK: - FFTableCellView

/// 自定义 NSTableCellView：layer-backed，背景保持透明（.clear）以让 NSTableRowView
/// 的标准 drawSelection 选中绘制可见。选中高亮完全由 rowView 标准机制处理，
/// cellView 不参与选中绘制。
private final class FFColumnDetails: NSView {
    override var isFlipped: Bool { true }
    let image = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let summary = NSTextField(labelWithString: "")
    private let separator = NSBox()
    private let heading = NSTextField(labelWithString: "信息")
    private var fields: [(NSTextField, NSTextField)] = []

    init(entry: FileEntry) {
        super.init(frame: .zero)
        image.imageScaling = .scaleProportionallyUpOrDown
        title.stringValue = entry.name
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.toolTip = entry.name
        title.lineBreakMode = .byTruncatingMiddle
        let type = UTType(filenameExtension: entry.fileExtension)
        let kind = type?.localizedDescription ?? (entry.fileExtension.isEmpty ? "文件" : entry.fileExtension.uppercased() + " 文件")
        summary.stringValue = kind + " · " + ByteCountFormatter.string(fromByteCount: Int64(clamping: entry.size), countStyle: .file)
        summary.toolTip = summary.stringValue
        summary.font = .systemFont(ofSize: 12)
        summary.textColor = .secondaryLabelColor
        summary.lineBreakMode = .byTruncatingMiddle
        title.alignment = .center
        summary.alignment = .center
        separator.boxType = .separator
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        for v in [image, title, summary, separator, heading] as [NSView] { addSubview(v) }
        append("创建日期", FFFormat.date(entry.creationDate))
        append("修改日期", FFFormat.date(entry.modificationDate))
        if !entry.tags.isEmpty { append("标签", entry.tags.map { $0.name }.joined(separator: "、")) }
        let url = URL(fileURLWithPath: entry.path)
        let isImage = type?.conforms(to: .image) == true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let values = Self.metadata(url, image: isImage)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                for (key, value) in values { self.append(key, value) }
                self.fit()
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    nonisolated static func metadata(_ url: URL, image: Bool) -> [(String, String)] {
        var values: [(String, String)] = []
        if let last = try? url.resourceValues(forKeys: [.contentAccessDateKey]).contentAccessDate {
            values.append(("上次打开", FFFormat.date(last)))
        }
        guard image, let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return values }
        if let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int {
            values.append(("尺寸", "\(w) × \(h) 像素"))
        }
        if let color = props[kCGImagePropertyColorModel] as? String { values.append(("颜色空间", color)) }
        if let profile = props[kCGImagePropertyProfileName] as? String { values.append(("颜色描述", profile)) }
        if let depth = props[kCGImagePropertyDepth] as? Int { values.append(("位深度", "\(depth) 位/通道")) }
        return values
    }

    private func append(_ label: String, _ value: String) {
        let key = NSTextField(labelWithString: label)
        let text = NSTextField(wrappingLabelWithString: value)
        key.font = .systemFont(ofSize: 11)
        key.textColor = .secondaryLabelColor
        text.font = .systemFont(ofSize: 11)
        text.alignment = .right
        text.isSelectable = true
        text.toolTip = value
        addSubview(key)
        addSubview(text)
        fields.append((key, text))
    }

    func fit() {
        guard let clip = superview as? NSClipView else { return }
        let w = max(1, clip.bounds.width)
        let h = min(320, max(92, clip.bounds.height * 0.40))
        image.frame = NSRect(x: 0, y: 14, width: w, height: h)
        title.frame = NSRect(x: 0, y: h + 26, width: w, height: 19)
        summary.frame = NSRect(x: 0, y: h + 48, width: w, height: 17)
        separator.frame = NSRect(x: 0, y: h + 80, width: w, height: 1)
        heading.frame = NSRect(x: 0, y: h + 94, width: w, height: 18)
        var y = h + 120
        for (key, text) in fields {
            key.frame = NSRect(x: 0, y: y, width: 52, height: 16)
            let width = max(1, w - 56)
            let height = ceil(text.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 200)).height ?? 16)
            text.frame = NSRect(x: 56, y: y, width: width, height: height)
            y += max(16, height) + 7
        }
        let size = NSSize(width: w, height: y + 8)
        if frame.size != size { setFrameSize(size) }
    }
}

private final class FFColumnDivider: NSView {
    var resize: ((CGFloat) -> Void)?
    private var originX: CGFloat = 0
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDown(with event: NSEvent) { originX = event.locationInWindow.x }
    override func mouseDragged(with event: NSEvent) {
        resize?(event.locationInWindow.x - originX)
        originX = event.locationInWindow.x
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.midX - 0.5, y: 0, width: 1, height: bounds.height).fill()
    }
}

private class FFTableCellView: NSTableCellView {
    var columnArrow: NSImageView?
    /// 任务 F8：记录该 cell 当前显示文件的完整路径。
    /// 用于缩略图异步回调时校验 cell 仍显示同一文件（避免旧请求覆盖新 cell）。
    /// 注意：不能用 cellView.identifier 记录路径--identifier 用于 NSTableView
    /// 的复用匹配（makeView(withIdentifier:owner:)），覆写会破坏 cell 复用机制。
    var currentFilePath: String?

    /// 任务 F11-7: 记录该 cell 当前工作区图标对应的文件路径（含目录）。
    /// 与 currentFilePath 分离：currentFilePath 仅记录文件（用于缩略图取消），
    /// 目录时为 nil；而 iconPath 同时覆盖目录与文件，用于工作区图标回调校验，
    /// 避免目录的异步图标回调无法通过 currentFilePath 校验而被丢弃。
    var iconPath: String?

    /// 任务 F11-7: 标记该 cell 是否已收到缩略图。
    /// 缩略图返回后置 true，工作区图标回调若此时才返回则跳过覆盖（缩略图优先级更高）。
    /// 每次 viewFor 重新绑定文件时复位为 false。
    var didReceiveThumbnail: Bool = false

    /// 任务 F11-5: 名称列图标 leading 约束引用。
    /// 分组开启时文件行需缩进（仿访达），通过动态调整此约束的 constant 实现。
    /// 复用时每次 tableView(_:viewFor:row:) 重新设置 constant。
    var nameLeadingConstraint: NSLayoutConstraint?
    var disclosure: NSButton?
    var guideDepth = 0
    var guideOrigin: CGFloat = 0

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard guideDepth > 0 else { return }
        NSColor.separatorColor.withAlphaComponent(0.18).setFill()
        for level in 0..<guideDepth {
            NSRect(x: guideOrigin + CGFloat(level) * 18, y: 0, width: 1, height: bounds.height).fill()
        }
    }
}

// MARK: - Plan 10C · T5：列表行节奏与斑马纹的唯一真源

/// 列表行节奏（Plan 10C · T5）。
///
/// 为什么单列一份纯值：斑马纹、选中胶囊、表头呼吸三处都在不同方法里画同一组「行几何」，
/// 各自写一份数字必然漂移（本仓历史上就因为「斑马纹 10pt / 选中 6pt / 分组头 0pt」
/// 三条错位边线返工过一次）。这里只放常量，绘制仍由各自的 draw 负责。
enum FFListRowRhythm {
    /// 斑马纹的**左右内缩**（相对行视图 bounds）。
    ///
    /// Plan 10C · T5 改口径：旧实现把斑马纹铺满行宽，紧贴 `.inset` 表格样式自带的
    /// 系统内边，两边各画一条「半截就被圆角啃掉」的灰边。现在显式 `.plain` 样式 +
    /// 行内 8pt 内缩的圆角色带，斑马纹成为一条完整的、两端有圆头的色带。
    static let zebraHorizontalInset: CGFloat = 8
    /// 斑马纹上下各收 1pt：相邻两行之间留 2pt 缝，色带不连成一块灰墙。
    static let zebraVerticalInset: CGFloat = 1
    /// 斑马纹圆角（连续曲率，走 FFContinuousCornerPath）。
    /// **W7-5（SSOT `.row` border-radius 6.5px）**：6 → 6.5。
    static let zebraCornerRadius: CGFloat = 6.5
    /// **W7-5**：选中胶囊圆角 8pt（比斑马纹略大，选中块读作「浮起来一层」）。
    static let selectionCornerRadius: CGFloat = 8
    /// 斑马纹浓度（浅色 / 深色）。深色底色本来就被纸面提亮，需要略高一点才读得出条纹。
    ///
    /// Wave 3 · W3-2.1（SSOT `v0.8.1-folder-card-final-ssot-1209` 实测 `--zebra:`）：
    /// 浅色 0.032 → **0.042**（4.2%）、深色 0.04 → **0.048**（4.8%）。
    /// 旧值在 16pt 圆角 + 0.96 亮纸面上几乎读不出条纹（真机反复确认「看不出斑马」），
    /// 终稿把浓度抬到刚好能分辨、又不至于读成「隔行变色块」的那一档。
    static let zebraLightAlpha: CGFloat = 0.065
    static let zebraDarkAlpha: CGFloat = 0.078
    /// 表头与首行之间的**呼吸缝**：列头底部分割线上移 1pt，行内容不贴死那条线。
    static let headerBottomBreath: CGFloat = 1
}

// MARK: - FFTableRowView

/// 自定义 NSTableRowView：不覆盖任何绘制方法，完全使用 NSTableView 标准选中绘制。
///
/// 设计决策（A3 修复）：此前覆盖 drawSelection 硬编码亮蓝色 RGB(0.039, 0.518, 1.0)
/// 用于诊断选中不可见问题。诊断完成后应恢复标准行为：
/// - 窗口处于 key 状态时：选中行为强调色（systemBlue）+ 白色文字
/// - 窗口失焦时：选中为灰色（de-emphasized）+ 黑色文字
/// 这正是访达的标准行为，无需任何自定义。
private class FFTableRowView: NSTableRowView {
    /// 02 终局：原生行悬停高亮（单层 CALayer + 单一 tracking area）。
    private let hoverHighlightLayer = CALayer()
    private var hoverTrackingArea: NSTrackingArea?
    private var isPointerHovered = false {
        didSet {
            guard oldValue != isPointerHovered else { return }
            updateHoverHighlight()
            for case let cell as NSTableCellView in subviews {
                (cell.imageView as? FFDirectoryImageView)?.hover(isPointerHovered)
            }
        }
    }
    /// Wave 3 · W3-2.1：非焦点选中行的名称列要加粗。
    ///
    /// 为什么挂在 rowView 上：`drawSelection` 只画底色，改不了 cell 的字体；
    /// 而「焦点/选中」这两个布尔只有 rowView 收得到系统变化（`isEmphasized` 是
    /// `NSTableRowView` 的属性，NSTableView 会自己写）。
    /// 这里回调出去，由 FileListView 去改名称列 cell 的字重。
    var onEmphasisChanged: (() -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.inVisibleRect, .activeInActiveApp,
                                            .mouseEnteredAndExited, .mouseMoved],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverTrackingArea = area
        ensureHoverLayer()
        updateHoverHighlight()
    }

    override func mouseEntered(with event: NSEvent) { isPointerHovered = true }
    override func mouseMoved(with event: NSEvent) { isPointerHovered = true }
    override func mouseExited(with event: NSEvent) { isPointerHovered = false }

    override func layout() {
        super.layout()
        updateHoverHighlight()
        pinName()
    }

    func pinName() {
        guard let table = superview as? NSTableView, table.numberOfColumns > 0 else { return }
        let offset = max(0, table.visibleRect.minX)
        let edge = table.rect(ofColumn: 0).maxX + offset
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for case let cell as FFTableCellView in subviews {
            if cell.identifier?.rawValue == "name" {
                let x = table.rect(ofColumn: 0).minX + table.intercellSpacing.width / 2 + offset
                if abs(cell.frame.minX - x) >= 0.75 { cell.setFrameOrigin(NSPoint(x: x, y: cell.frame.minY)) }
                cell.layer?.zPosition = offset > 0 ? 1 : 0
            } else {
                let clip = edge - cell.frame.minX
                if offset > 0 && clip > 0 {
                    let mask = cell.layer?.mask ?? CALayer()
                    mask.backgroundColor = NSColor.black.cgColor
                    mask.frame = CGRect(x: clip, y: 0, width: max(0, cell.bounds.width - clip), height: cell.bounds.height)
                    cell.layer?.mask = mask
                } else { cell.layer?.mask = nil }
            }
        }
        needsDisplay = true
    }

    private func ensureHoverLayer() {
        wantsLayer = true
        guard let layer else { return }
        if hoverHighlightLayer.superlayer == nil {
            hoverHighlightLayer.isHidden = true
            layer.insertSublayer(hoverHighlightLayer, at: 0)
        }
    }

    private func updateHoverHighlight() {
        ensureHoverLayer()
        let actions = ScopedCAActionDisabler()
        defer { actions.commit() }
        hoverHighlightLayer.frame = bounds.insetBy(dx: FFListRowRhythm.zebraHorizontalInset,
                                                   dy: FFListRowRhythm.zebraVerticalInset)
        hoverHighlightLayer.ff_applyContinuousCorner(FFListRowRhythm.zebraCornerRadius)
        hoverHighlightLayer.backgroundColor = ffLayerColor(NSColor.labelColor.withAlphaComponent(0.05),
                                                          in: effectiveAppearance)
        hoverHighlightLayer.isHidden = !isPointerHovered || isSelected
    }

    /// 焦点/选中变化时通知外部刷新名称列字重。
    var columnActive: Bool?
    override var isEmphasized: Bool {
        didSet {
            guard oldValue != isEmphasized else { return }
            onEmphasisChanged?()
        }
    }

    /// Wave3 Task 1: Drop 目标高亮（拖到文件夹行上时由 FileListView 置位）。
    /// 绘制：accent 8% 底 + 1.5pt accent 圆角描边（与网格 item Drop 高亮同语言）。
    var isDropTarget: Bool = false {
        didSet {
            guard oldValue != isDropTarget else { return }
            needsDisplay = true
        }
    }

    /// M4（Plan 09）· 列表斑马纹（访达语义）。
    ///
    /// 只有 `row >= 0` 的**普通文件行**参与：分组标题行（`isGroupRow`）与占位行永远不画，
    /// 否则隔行底色会在分组之间错位，读作「一段一段的灰块」。
    /// 底色**严格内缩在安全留白内**（左右各 10pt）—— 旧访达是整行铺到卡边，
    /// 在 14pt 双曲率圆角上会被啃掉一块；内缩后斑马纹是一条完整的圆角色带。
    var isAlternateRow: Bool = false {
        didSet {
            guard oldValue != isAlternateRow else { return }
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        hoverHighlightLayer.isHidden = !isPointerHovered || isSelected
        // 修复 Issue 3：selectionHighlightStyle = .none 时 super.draw 不调 drawSelection(in:)，
        // 需手动在 cell 内容之前绘制选中高亮（inset + 圆角 + 间隙），
        // 再走 super.draw 画 cell 内容（覆盖在选中高亮之上），最后叠 Drop 高亮。
        // M4：斑马纹必须画在选中高亮**之前**，否则选中行会透出半层灰。
        let isDark = FFCardSurface.isDark(effectiveAppearance)
        // M4（Plan 09）斑马纹 → **Plan 09.4 · P0-7 取消二次内缩**。
        //
        // 旧实现这里再 `insetBy(dx: safeHorizontalInset)` 一次，而外层 `contentHost`
        // 已经左右各内缩 10pt —— 于是同一张目录卡里出现两条错位边线：斑马纹在 20pt、
        // 选中胶囊在 6pt、分组头在 0pt、列头底线也在 0pt，四条线互相打架。
        // 现在**只有一个基准**：`contentHost` 的安全留白。本视图的 bounds 就是
        // contentHost 的 bounds，斑马纹铺满整行即与基准线严格对齐。
        if isAlternateRow && !isSelected {
            // Plan 10C · T5：斑马纹收口为**圆角色带**（左右各内缩 8pt、上下各收 1pt、r=6）。
            //
            // 旧实现是 `bounds.fill()`：色带左右顶到行边，而表格样式是系统 `.inset`
            // （列头与行一起被内缩、首尾行还各留系统 padding）—— 两条边线在视觉上互相
            // 打架，「条纹从行边被切掉半截」+「首行贴住列头」。现在：
            //   ① 表格显式 `.plain`（见 `tableViewStyle`），系统不再叠自己的 inset 灰边；
            //   ② 条纹自己在行内缩 8pt 并给 6pt 连续曲率圆角，成为一条完整色带；
            //   ③ 选中胶囊用同一套左右边（`FFListRowRhythm.zebraHorizontalInset`），
            //      选中行与相邻条纹重合，不再出现「选中块比条纹窄一截」。
            let ink = isDark
                ? NSColor.white.withAlphaComponent(FFListRowRhythm.zebraDarkAlpha)
                : NSColor.black.withAlphaComponent(FFListRowRhythm.zebraLightAlpha)
            let rect = bounds.insetBy(dx: FFListRowRhythm.zebraHorizontalInset,
                                      dy: FFListRowRhythm.zebraVerticalInset)
            ink.setFill()
            FFContinuousCornerPath
                .bezierPath(in: rect, cornerRadius: FFListRowRhythm.zebraCornerRadius)
                .fill()
        }
        if isSelected {
            drawSelection(in: dirtyRect)
        }
        if let table = superview as? NSTableView, table.numberOfColumns > 0, table.visibleRect.minX > 0.5 {
            let x = table.rect(ofColumn: 0).maxX + table.visibleRect.minX
            NSGradient(starting: NSColor.black.withAlphaComponent(0.09), ending: .clear)?
                .draw(in: NSRect(x: x, y: 0, width: 7, height: bounds.height), angle: 0)
        }
        super.draw(dirtyRect)
        guard isDropTarget else { return }
        // Plan 10C · T5：Drop 高亮与斑马纹/选中胶囊共用同一组行内几何，
        // 否则「拖到某行」的高亮框会与条纹左右各错开 6pt（旧值 dx: 2 / r: 5）。
        let rect = bounds.insetBy(dx: FFListRowRhythm.zebraHorizontalInset,
                                  dy: FFListRowRhythm.zebraVerticalInset)
        let path = FFContinuousCornerPath.bezierPath(in: rect,
                                                     cornerRadius: FFListRowRhythm.zebraCornerRadius)
        FFAccent.current.withAlphaComponent(0.08).setFill()
        path.fill()
        FFAccent.current.setStroke()
        path.lineWidth = 1.5
        path.stroke()
    }

    /// 选中底色统一走应用强调色（DESIGN-SPEC C-04 / C-05）。
    ///
    /// 2026-10-17 修复跨视图不一致：此前完全交给 NSTableView 默认绘制，取的是
    /// **系统**强调色；而侧栏与网格用的是 **应用**强调色（FFAccent，可在设置里改）。
    /// 用户把强调色改成红后，列表选中是蓝、侧栏与网格是红——同一「选中」概念两种颜色。
    /// 现三处都从 FFAccent 取，获焦实底、失焦灰底（白字由 backgroundStyle 自动处理）。
    override func drawSelection(in dirtyRect: NSRect) {
        // 注意：行视图的 selectionHighlightStyle 默认为 .none（NSTableView 不会把
        // 自己的 style 传给委托创建的 row view），若按 style 提前返回会一行都画不出来。
        // 故只以 isSelected 判定。
        guard isSelected else { return }
        // Wave 3 · W3-2.1（SSOT 终稿）：非焦点选中**不再**走系统灰底。
        //
        // 旧实现在失焦时用 `unemphasizedSelectedContentBackgroundColor`（系统中性灰），
        // 于是「切到另一栏后，刚刚那张卡里选中的文件变成一块读不出归属的灰」。
        // 终稿要求：失焦仍保留**应用强调色**的语义，只是压到 10% 淡填充 + 1pt 同色描边 ——
        // 用户一眼就知道「这是我在这张卡里选中的东西」，而不是「某个系统控件被禁用」。
        //
        // 明确禁止：左侧竖条（那是 Finder 侧栏的语义，列表里会读成「拖拽指示」）。
        let isFocusedRow = columnActive ?? isEmphasized
        let color = isFocusedRow
            ? FFAccent.current
            : FFAccent.current.withAlphaComponent(0.10)
        // R02（2026-12-03，Plan 05）：8pt 连续曲率悬浮胶囊。
        // Plan 09.4 · P0-7：左右内缩 6 → **0**，与同一基线上的斑马纹严格等宽。
        //
        // 旧实现斑马纹内缩 10pt、选中胶囊内缩 6pt —— 选中行与相邻行左右各错位 4pt，
        // 真机上肉眼可见「选中块比条纹窄一截」。现在两者的左右边都由 contentHost 的
        // 安全留白给出（唯一基准），行内只保留上下 1pt 让相邻选中行之间留 2pt 间隙。
        let rect = bounds.insetBy(dx: 0, dy: 1)
        // Plan 10C · T5：选中胶囊与斑马纹用**同一组左右内缩**。
        //
        // 上面那条 insetBy(dx: 0, dy: 1) 是 P0-7 定下的「上下 1pt、让相邻选中行留 2pt 缝」
        // 基准行矩形；T5 把斑马纹改成左右内缩 8pt 的圆角色带后，选中块必须跟着收同样的
        // 8pt，否则「选中块比条纹宽一截」的旧缺陷会在新条纹宽度下重新出现。
        // 左右收边只发生在**绘制**层，选中语义（selectedRowIndexes / isEmphasized）不变。
        // **W7-5（SSOT `.row`）**：选中态左右各缩进 6pt（不顶穿卡片边缘）、
        // 圆角 **8pt 连续曲率** —— 比斑马纹的 6.5pt 略大，选中块读作浮起一层。
        let capsule = rect.insetBy(dx: 6, dy: 0)
        let path = FFContinuousCornerPath.bezierPath(in: capsule,
                                                    cornerRadius: FFListRowRhythm.selectionCornerRadius)
        color.setFill()
        path.fill()
        // Plan 14+ Batch 8：拆除焦点态强调色柔影光晕，收敛为干净的纯色连续曲率胶囊，
        // 消除密集列表多选时的彩色溢光与边缘脏影；非焦点态仍保留 10% 淡填充 + 1pt 同色描边。
        // 非焦点态补 1pt 同色描边：10% 淡填充在浅色纸面上边界很弱，
        // 加一条 1pt 环后「选中的范围」才立得住（且不会读成系统灰块）。
        if !isFocusedRow {
            FFAccent.current.withAlphaComponent(0.55).setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }
}

/// 任务 F10-8 / F11-5: 分组标题行的 rowView。
/// 仿访达列表视图分组：浅灰背景、小字号标题 + 计数徽章，不参与选中绘制（标题行不可选）。
///
/// 任务 F11-5 重叠 bug 根因（v0.6.6 问题14）：
/// 此前标题文字在两处同时绘制——本类的 draw() 绘制 sectionTitle，
/// 而 makeSectionHeaderCell 又在 name 列 cell 中添加 NSTextField 显示 "key  (count)"。
/// 两层文字重叠（rowView 的 draw 与 cellView 的 textField 各画一遍），造成肉眼可见的重影。
/// 修复方案：单一绘制源——所有标题文字（分组名 + 计数）仅由本类 draw() 绘制，
/// makeSectionHeaderCell 返回完全透明的空 cell（仅占位保持列对齐，不显示任何文本）。
/// Only the destination owns the timer. Edge speed ramps up while the pointer stays near an edge.
@MainActor final class FFDirectoryEdgeScroll {
    private var timer: Timer?
    private var vector = CGPoint.zero
    private var start: TimeInterval = 0
    private weak var scroll: NSScrollView?

    static func velocity(point: CGPoint, bounds: CGRect, elapsed: Double) -> CGPoint {
        guard bounds.contains(point) else { return .zero }
        func axis(_ p: CGFloat, _ size: CGFloat) -> CGFloat {
            let band = min(44, size / 4)
            let distance = min(p, size - p)
            guard band > 0, distance < band else { return 0 }
            return (p < band ? -1 : 1) * pow(1 - distance / band, 2) * (4 + 16 * min(1, elapsed / 0.85))
        }
        let dx = axis(point.x - bounds.minX, bounds.width)
        let dy = axis(point.y - bounds.minY, bounds.height)
        return abs(dx) > abs(dy) ? CGPoint(x: dx, y: 0) : CGPoint(x: 0, y: dy)
    }

    func update(_ view: NSScrollView, location: CGPoint, paused: Bool) {
        let clip = view.contentView
        let p = clip.convert(location, from: nil)
        guard !paused, clip.bounds.contains(p) else { stop(); return }
        if scroll !== view || timer?.isValid == false { stop() }
        scroll = view
        vector = CGPoint(x: p.x - clip.bounds.minX, y: p.y - clip.bounds.minY)
        guard Self.velocity(point: vector, bounds: CGRect(origin: .zero, size: clip.bounds.size), elapsed: 0) != .zero else { stop(); return }
        guard timer == nil else { return }
        start = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1/60, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                guard let scroll = self.scroll, scroll.window != nil else { self.stop(); return }
                let clip = scroll.contentView
                let v = Self.velocity(point: self.vector, bounds: CGRect(origin: .zero, size: clip.bounds.size),
                                      elapsed: ProcessInfo.processInfo.systemUptime - self.start)
                let next = clip.bounds.offsetBy(dx: v.x, dy: v.y)
                clip.scroll(to: clip.constrainBoundsRect(next).origin)
                scroll.reflectScrolledClipView(clip)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    func stop() { timer?.invalidate(); timer = nil; scroll = nil }
}

@MainActor enum FFDirectoryDrag {
    static func roots(_ entries: [FileEntry]) -> [FileEntry] { FileEntry.selectionRoots(entries) }

    static func dragArtwork(path: String, side: CGFloat, folder: Bool = false) -> NSImage {
        let manager = ThumbnailManager.shared
        for size in [side, 128, 94, 80, 64, 48, 32, 22, 18, 16] {
            if let hit = manager.cachedWorkspaceIcon(for: path, pointSize: size) { return hit }
        }
        return folder ? FFIcon.directoryArtwork(folder: true, side: side, filled: false)
                                 : FFIcon.image(.file, size: side)
    }

    static func style(_ session: NSDraggingSession, source: NSView, entries: [FileEntry]) {
        let files = roots(entries)
        guard !files.isEmpty else { return }
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .none

        var images = files.prefix(4).map { dragArtwork(path: $0.path, side: 64, folder: $0.isDirectory) }
        func render() -> NSImage {
            NSImage(size: NSSize(width: 102, height: 96), flipped: false) { _ in
                for index in images.indices.reversed() {
                    let delta = CGFloat(index) * 5
                    let img = images[index]
                    let scale = 64 / max(1, max(img.size.width, img.size.height))
                    let w = img.size.width * scale, h = img.size.height * scale
                    img.draw(in: NSRect(x: 40 + delta - w / 2, y: 40 + delta - h / 2, width: w, height: h))
                }
                guard files.count > 1 else { return true }
                let label = String(files.count) as NSString
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 12), .foregroundColor: NSColor.white]
                let width = label.size(withAttributes: attrs).width
                FFAccent.current.setFill()
                FFContinuousCornerPath.roundedRectPath(in: NSRect(x: 89 - width, y: 63, width: width + 12, height: 21), cornerRadius: 10).fill()
                label.draw(at: NSPoint(x: 95 - width, y: 66), withAttributes: attrs)
                return true
            }
        }
        func refresh() {
            let point = source.convert(source.window?.convertPoint(fromScreen: session.draggingLocation) ?? .zero, from: nil)
            let preview = render()
            session.enumerateDraggingItems(options: [], for: source, classes: [NSURL.self], searchOptions: [:]) { item, index, _ in
                if index == 0 {
                    item.setDraggingFrame(NSRect(x: point.x - 40, y: point.y - 40, width: 102, height: 96), contents: preview)
                } else { item.imageComponentsProvider = nil }
            }
        }
        refresh()
        for (index, file) in files.prefix(4).enumerated() {
            ThumbnailManager.shared.generateStackThumbnail(path: file.path, size: CGSize(width: 128, height: 128)) { image in
                guard let image, NSEvent.pressedMouseButtons != 0 else { return }
                images[index] = image
                refresh()
            }
        }
    }
}

final class FFGroupHitView: NSView, NSDraggingSource {
    var entries: () -> [FileEntry] = { [] }
    var toggle: () -> Void = {}
    var select: ([FileEntry]) -> Void = { _ in }
    private var down: NSEvent?
    private var hover = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInActiveApp], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func draw(_ dirtyRect: NSRect) {
        if hover { FFIcon.image(FFIconName("ellipsis"), size: 16, color: .secondaryLabelColor).draw(in: NSRect(x: visibleRect.maxX - 26, y: 4, width: 16, height: 16)) }
    }
    override func mouseDown(with event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x
        down = nil
        if x < visibleRect.minX + 22 { toggle() }
        else if x > visibleRect.maxX - 32 { rightMouseDown(with: event) }
        else { down = event; select(entries()) }
    }
    override func mouseUp(with event: NSEvent) { down = nil }
    override func mouseDragged(with event: NSEvent) {
        guard let start = down, hypot(start.locationInWindow.x - event.locationInWindow.x,
            start.locationInWindow.y - event.locationInWindow.y) >= 4 else { return }
        down = nil
        let files = FFDirectoryDrag.roots(entries())
        guard !files.isEmpty else { return }
        let local = convert(event.locationInWindow, from: nil)
        let items = Self.dragItems(files, at: local)
        let session = beginDraggingSession(with: items, event: event, source: self)
        FFDirectoryDrag.style(session, source: self, entries: files)
    }
    static func dragItems(_ files: [FileEntry], at local: NSPoint) -> [NSDraggingItem] {
        files.enumerated().map { index, file in
            let item = NSDraggingItem(pasteboardWriter: NSURL(fileURLWithPath: file.path))
            item.setDraggingFrame(NSRect(x: local.x - 16, y: local.y - 16, width: 32, height: 32),
                                  contents: index == 0 ? FFDirectoryDrag.dragArtwork(path: file.path, side: 32, folder: file.isDirectory) : nil)
            return item
        }
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { [.copy, .move] }
    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        for (title, action) in [("选择整组", #selector(selectAllGroup)), ("复制整组", #selector(copyGroup)), ("展开或折叠", #selector(changeFold))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    @objc private func selectAllGroup() { select(entries()) }
    @objc private func changeFold() { toggle() }
    @objc private func copyGroup() {
        let urls = FFDirectoryDrag.roots(entries()).map { NSURL(fileURLWithPath: $0.path) }
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls)
    }
    static func attach(to view: NSView, model: PaneViewModel, key: String, toggle: @escaping () -> Void, select: @escaping ([FileEntry]) -> Void) {
        let hit = view.subviews.compactMap { $0 as? FFGroupHitView }.first ?? FFGroupHitView(frame: view.bounds)
        hit.autoresizingMask = [.width, .height]
        hit.entries = { [weak model] in model?.groupedFiles.first { $0.key == key }?.entries ?? [] }
        hit.toggle = toggle
        hit.select = select
        hit.setAccessibilityLabel(key)
        if hit.superview == nil { view.addSubview(hit) }
    }
}

private final class FFSectionHeaderRowView: NSTableRowView {
    /// 分组名（用于绘制）
    var sectionTitle: String = ""
    /// 分组内文件数量（用于绘制计数徽章，如 "图片  12"）
    var sectionCount: Int = 0
    /// M4（Plan 09）· 该分组当前是否已折叠（决定绘制 ▸ 还是 ▾）。
    var isCollapsed: Bool = false {
        didSet {
            guard oldValue != isCollapsed else { return }
            needsDisplay = true
        }
    }
    /// M4（Plan 09）· 单击分组头 → 折叠 / 展开。
    var onToggle: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        guard let onToggle else {
            super.mouseDown(with: event)
            return
        }
        onToggle()
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        // 浅灰背景（次级填充色，仿访达 section header）
        //
        // Plan 09.4 · P0-7：分组头的底色/底线也必须落在 contentHost 的**同一基准线**上。
        // 旧实现直接 `dirtyRect.fill()` 铺满整行（含 0pt 边沿），与斑马纹 / 选中胶囊
        // 的左右边线错位；现在只铺 bounds（= contentHost 安全留白内），底线同宽。
        if #available(macOS 14.0, *) {
            NSColor.tertiarySystemFill.setFill()
        } else {
            NSColor.controlBackgroundColor.withAlphaComponent(0.6).setFill()
        }
        bounds.fill()

        // 标题文字：小字号、次级标签色，左对齐留 12pt 边距（Wave4 Task 5：emphasis 令牌）
        let attrs: [NSAttributedString.Key: Any] = [
            .font: FFDesign.Text.captionEmphasis,
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let title = sectionTitle as NSString
        let titleSize = title.size(withAttributes: attrs)

        // M4（Plan 09）：折叠箭头（▾ 展开 / ▸ 折叠），与访达分组头一致。
        let chevron = (isCollapsed ? "\u{25B8}" : "\u{25BE}") as NSString
        let chevronAttrs: [NSAttributedString.Key: Any] = [
            .font: FFDesign.Font.system(10, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let chevronSize = chevron.size(withAttributes: chevronAttrs)
        chevron.draw(in: NSRect(x: 4,
                                y: (bounds.height - chevronSize.height) / 2,
                                width: chevronSize.width,
                                height: chevronSize.height),
                     withAttributes: chevronAttrs)
        // 标题绘制区域：垂直居中，左侧 12pt 边距
        let titleX: CGFloat = 16
        let titleY = (bounds.height - titleSize.height) / 2
        let titleRect = NSRect(x: titleX, y: titleY, width: bounds.width - 24, height: titleSize.height)
        title.draw(in: titleRect, withAttributes: attrs)

        // 计数徽章：标题右侧 6pt，使用更弱的次级标签色（仿访达分组数量样式）
        // 仅当数量 > 0 时绘制，避免单 "全部" 分组显示无意义的 0
        if sectionCount > 0 {
            let countText = "\(sectionCount)" as NSString
            let countAttrs: [NSAttributedString.Key: Any] = [
                .font: FFDesign.Text.sm,
                .foregroundColor: NSColor.tertiaryLabelColor,
            ]
            let countSize = countText.size(withAttributes: countAttrs)
            let countX = titleX + titleSize.width + 6
            let countY = (bounds.height - countSize.height) / 2
            let countRect = NSRect(x: countX, y: countY, width: countSize.width, height: countSize.height)
            countText.draw(in: countRect, withAttributes: countAttrs)
        }

        // 底部细分隔线（增强分组层次，仿访达）
        if #available(macOS 14.0, *) {
            NSColor.separatorColor.withAlphaComponent(0.5).setFill()
        } else {
            NSColor.gridColor.withAlphaComponent(0.5).setFill()
        }
        // 底线同样只落在基准线内（不再整行铺到卡边）。
        NSRect(x: 0, y: 0, width: bounds.width, height: 0.5).fill()
    }

    // 标题行不绘制选中高亮
    override func drawSelection(in dirtyRect: NSRect) {
        // 空实现：标题行不可选，不绘制选中
    }
}

// MARK: - FFStickySectionHeaderView

/// 任务 F11-5: 粘性分组标题浮层。
///
/// 访达行为：列表滚动时，当前可见分组的标题固定在列表顶部，直到下一分组标题顶上来再切换。
/// NSTableView 无原生粘性 section header 支持，本类作为 scrollView.contentView 之上的
/// 浮层视图实现该效果：由 FileListView 监听 clipView 滚动，计算当前应固定的分组并刷新本视图。
///
/// 视觉与 FFSectionHeaderRowView 完全一致（浅灰背景 + 标题 + 计数徽章 + 底部分隔线），
/// 保证粘性标题与行内标题无缝衔接。分组关闭（groupBy == "none"）时本视图隐藏。
private final class FFStickySectionHeaderView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        // Wave4 Task 5：分组标题统一 emphasis(11 semibold) 令牌（与网格分组标题同档）
        titleLabel.font = FFDesign.Text.captionEmphasis
        titleLabel.textColor = NSColor.secondaryLabelColor
        titleLabel.backgroundColor = .clear
        titleLabel.isBezeled = false
        titleLabel.drawsBackground = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        countLabel.font = FFDesign.Text.sm
        countLabel.textColor = FFVisualTokens.hint
        countLabel.backgroundColor = .clear
        countLabel.isBezeled = false
        countLabel.drawsBackground = false
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(countLabel)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            countLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 6),
            countLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 配置粘性标题内容（标题 + 计数），空标题时隐藏整个视图
    func configure(title: String, count: Int) {
        if title.isEmpty {
            isHidden = true
            return
        }
        isHidden = false
        titleLabel.stringValue = title
        countLabel.stringValue = count > 0 ? "\(count)" : ""
    }

    override func draw(_ dirtyRect: NSRect) {
        // 浅灰背景（与 FFSectionHeaderRowView 一致）
        if #available(macOS 14.0, *) {
            NSColor.tertiarySystemFill.setFill()
        } else {
            NSColor.controlBackgroundColor.withAlphaComponent(0.6).setFill()
        }
        dirtyRect.fill()
        // 底部分隔线
        if #available(macOS 14.0, *) {
            NSColor.separatorColor.withAlphaComponent(0.5).setFill()
        } else {
            NSColor.gridColor.withAlphaComponent(0.5).setFill()
        }
        NSRect(x: 0, y: 0, width: bounds.width, height: 0.5).fill()
    }
}

// MARK: - FileListView

/// 任务 F10-8: 分组渲染用的单行映射条目。
/// - isHeader == true 时该行为分组标题，key 为分组名（如"图片"），fileIndex 为 nil
/// - 根行通过 fileIndex 取值，树形子行通过 child 取值，两者统一走 entry(in:)。
private struct FFDisplayRow {
    let isHeader: Bool
    let key: String
    let fileIndex: Int
    /// v0.6.9: 预计算该文件是否有标签，避免 heightOfRow 高频调用 TagBridge I/O
    var hasTags: Bool = false
    /// M4（Plan 09）· 访达斑马纹：该行是否要铺隔行底色。
    ///
    /// 判据是「**组内**文件序号的奇偶」，不是表格行号：分组头占一行，用行号会让
    /// 每个新分组的第一行底色翻转（视觉上是「一段一段的灰块」）。分组头行恒 false。
    var alternateShade: Bool = false
    var child: FileEntry?
    var depth = 0

    func entry(in model: PaneViewModel?) -> FileEntry? {
        if let child { return child }
        guard !isHeader, let model, model.files.indices.contains(fileIndex) else { return nil }
        return model.files[fileIndex]
    }
}

/// P1-4：列表专用滚动容器 —— 把卡片常规模式下的双指横向滑动还给图 A 翻卡。
///
/// 缺陷现场：用户偏好勾了 7 列（总列宽 > 卡片可见宽）后，NSScrollView 会把触控板
/// `scrollingDeltaX` 全部吞去横移表格，名称列被滚出左边界、卡组轨道收不到翻卡手势。
/// 现在仅当横向分量明确占优、且本窗口正处于卡片流接管态时，把事件沿响应链上送给舞台
/// `FFDeckStageView.scrollWheel`（由它的阈值 + 冷却状态机步进一张卡）；
/// 纵向滚动仍走 `NSScrollView` 本来的逻辑，显式拖拽底部横向滚动条也不受影响。
final class FFListScrollView: FFOverlayScrollView {
    /// P1-4 回归：卡片接管态下，横向滑动先判断表格是否真的还有横向内容可滚。
    /// 注意 NSEvent 方向约定：dx < 0 = 手指向左滑（看右边，clip.origin.x 增大）；
    /// dx > 0 = 手指向右滑（回左边，clip.origin.x 减小）。
    func canScrollHorizontally(withDeltaX dx: CGFloat) -> Bool {
        guard let documentView else { return false }
        let documentWidth = documentView.bounds.width
        let clip = contentView.bounds
        guard documentWidth > clip.width + 1, clip.width > 0 else { return false }
        let maxOriginX = documentWidth - clip.width
        let originX = clip.minX
        if dx < 0 {
            // 向左滑看右侧列：尚未到右端才由表格消费。
            return originX < maxOriginX - 0.5
        }
        if dx > 0 {
            // 向右滑回左侧列：尚未到左端（minX = 0）才由表格消费。
            return originX > 0.5
        }
        return false
    }

    override func scrollWheel(with event: NSEvent) {
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY

        // Shift + 滚轮：显式横向滚动表格（外接鼠标/非精准滚轮常把 Shift+滚轮仍放在 deltaY，
        // 或被卡片接管态误转发给翻卡；此处直接按水平位移滚动内容，绝不触发翻卡）。
        if event.modifierFlags.contains(.shift) {
            guard let documentView else { return }
            let rawDelta = abs(dx) > 0.001 ? dx : dy
            guard abs(rawDelta) > 0.001 else { return }
            let pixelDelta = event.hasPreciseScrollingDeltas ? rawDelta : rawDelta * 24.0
            let clip = contentView.bounds
            let maxOriginX = max(0, documentView.bounds.width - clip.width)
            let newX = max(0, min(maxOriginX, clip.minX - pixelDelta))
            if abs(newX - clip.minX) > 0.1 {
                contentView.scroll(to: NSPoint(x: newX, y: clip.minY))
                reflectScrolledClipView(contentView)
                flashScrollers()
            }
            return
        }

        let horizontalDominant = abs(dx) > abs(dy) && abs(dx) > 0.5
        if horizontalDominant,
           let controller = window?.windowController as? MainWindowController,
           controller.isCardDeckTakeoverOn {
            // 列溢出视口且该方向还能继续滚：优先滚表格，让右侧「大小/修改日期/创建日期/标签」可见。
            if canScrollHorizontally(withDeltaX: dx) {
                super.scrollWheel(with: event)
                return
            }
            // 兜底：若表格已无横向溢出但曾残留 origin.x > 0，向右滑时先归零，避免左侧卡死。
            if dx > 0, let documentView,
               documentView.bounds.width <= contentView.bounds.width + 1,
               contentView.bounds.minX > 0.5 {
                contentView.scroll(to: NSPoint(x: 0, y: contentView.bounds.minY))
                reflectScrolledClipView(contentView)
                return
            }
            // 无横向溢出，或已顶到左/右边缘继续往外滑：才上送舞台翻卡。
            nextResponder?.scrollWheel(with: event)
            return
        }
        super.scrollWheel(with: event)
    }
}

/// P2-1：无真实图文预览的纯文本文档 / 源码文件的回退分类图标。
///
/// 18pt QuickLook 缩略图对纯文本只渲染出一张白纸：浅色卡片上隐身、深色卡片上成刺眼白块。
/// 这类文件在列表里改用可辨认的分类单色图标（文档类 `.fileText` / 源码类 `.fileCode`），
/// 不发起缩略图请求；图片 / PDF / 视频 / 压缩包等真实图文 / 图标预览仍走原有缩略图管线。
enum FFListTextDocumentIconPolicy {
    private static let plainTextExtensions: Set<String> = [
        "txt", "md", "markdown", "mdown", "mkd", "text", "rtf", "rtfd", "log",
        "csv", "tsv", "json", "jsonc", "json5", "yaml", "yml", "xml", "plist",
        "ini", "conf", "cfg", "toml", "env", "properties", "tex", "latex", "typ",
        "diff", "patch", "srt", "ass", "vtt"
    ]
    private static let sourceCodeExtensions: Set<String> = [
        "swift", "m", "mm", "h", "hpp", "hh", "c", "cc", "cpp", "cxx", "cs",
        "js", "jsx", "mjs", "cjs", "ts", "tsx", "py", "pyw", "rb", "go", "rs",
        "java", "kt", "kts", "scala", "groovy", "gradle", "groovy", "php", "pl", "pm",
        "lua", "r", "jl", "dart", "ex", "exs", "erl", "hrl", "hs", "lhs", "ml", "mli",
        "clj", "cljs", "cljc", "el", "scm", "lisp", "vim", "sql", "graphql", "gql",
        "html", "htm", "xhtml", "css", "scss", "sass", "less", "styl", "vue", "svelte",
        "astro", "sh", "bash", "zsh", "fish", "ksh", "csh", "bat", "cmd", "ps1", "psm1",
        "asm", "s", "v", "sv", "vhd", "vhdl", "zig", "nim", "cr", "d", "f", "f90", "for",
        "pas", "rsl", "proto", "thrift", "avsc", "dockerfile", "makefile", "cmake"
    ]

    /// 返回该路径应使用的分类回退图标；非纯文本 / 源码文件返回 nil（继续走缩略图）。
    static func iconName(forPath path: String) -> FFIconName? {
        let ext = ((path as NSString).pathExtension).lowercased()
        if plainTextExtensions.contains(ext) { return .fileText }
        if sourceCodeExtensions.contains(ext) { return .fileCode }
        // 常见无扩展名文本文件（README / LICENSE / Makefile / Dockerfile 等按文件名识别）。
        let base = ((path as NSString).lastPathComponent).lowercased()
        let namedTextFiles: Set<String> = ["readme", "license", "licence", "makefile",
                                           "dockerfile", "containerfile", "changelog",
                                           "authors", "notice", "copying", "procfile",
                                           "gemfile", "rakefile", "podfile", "brewfile"]
        if namedTextFiles.contains(base) || base.hasPrefix("readme.") || base.hasPrefix("license.") {
            return .fileText
        }
        return nil
    }
}

/// NSTableView-based file list view with 4 columns (名称/修改日期/类型/大小)
/// 标签以药丸形式内联显示在名称列的文件名之后
public class FileListView: NSView, FFRegionAware {
    /// §5.17 数据流第二批：selector 式通知观察 token（deinit 自动清理）
    var noteTokens: [FFNoteSelectorToken] = []

    private var contentChangedToken: FFNoteSelectorToken?

    /// 单栏 40 / 双栏 34（确认稿 ff-rowheight B）。
    private var millerScroll: NSScrollView?
    private var millerPanes = [FileListView]()
    private var millerRoot = ""
    private var transientColumn: Int?
    private weak var columnParent: FileListView?
    private var columnIndex = 0
    private var lastPreviewViewport: CGFloat = 0
    private var columnPreview: NSScrollView?
    private var columnWidths: [Int: CGFloat] = [:]
    private var columnRule: FFColumnDivider?
    private var selectedColumn = 0
    private func emphasizeColumn(_ index: Int) {
        selectedColumn = index
        for pane in millerPanes {
            let active = pane.columnIndex == index
            pane.tableView.enumerateAvailableRowViews { row, _ in
                guard let row = row as? FFTableRowView else { return }
                row.columnActive = active
                pane.applyNameEmphasis(rowView: row)
                for cell in row.subviews.compactMap({ $0 as? FFTableCellView }) {
                    cell.columnArrow?.contentTintColor = active && row.isSelected ? .white : .secondaryLabelColor
                }
                row.needsDisplay = true
            }
        }
    }
    var visibleDirectoryColumns: Int { millerPanes.count }

    private func syncColumnBrowser() {
        guard columnParent == nil else { return }
        guard let vm = viewModel, isSinglePaneMode, vm.state.directory.viewMode == .columns,
              vm.state.viewMode == .list, vm.state.smartFolder == nil, !vm.currentPath.isEmpty else {
            if let browser = millerScroll {
                browser.removeFromSuperview()
                millerScroll = nil
                columnPreview = nil
                selectedColumn = 0
                millerPanes.removeAll()
                millerRoot = ""
                transientColumn = nil
                scrollView.isHidden = false
                stateOverlayView.isHidden = false
                restoreSelectionFromViewModel()
            }
            return
        }
        if millerScroll == nil {
            let browser = NSScrollView(frame: bounds)
            browser.drawsBackground = false
            browser.hasHorizontalScroller = true
            browser.scrollerStyle = .overlay
            browser.autoresizingMask = [.width, .height]
            browser.documentView = NSView(frame: bounds)
            addSubview(browser, positioned: .above, relativeTo: nil)
            millerScroll = browser
            scrollView.isHidden = true
            stateOverlayView.isHidden = true
        }
        if millerRoot != vm.currentPath {
            millerRoot = vm.currentPath
            transientColumn = nil
            showDirectoryColumn(vm.currentPath, at: 0)
        }
        layoutDirectoryColumns()
    }

    private func layoutDirectoryColumns() {
        guard let browser = millerScroll, let doc = browser.documentView else { return }
        let width = max(180, min(320, floor(browser.contentSize.width / 3)))
        let height = max(1, browser.contentSize.height)
        var x: CGFloat = 0
        for (i, pane) in millerPanes.enumerated() {
            let span = columnWidths[i] ?? width
            pane.frame = NSRect(x: x + 5, y: 0, width: span - 10, height: height)
            x += span
            pane.columnRule?.frame = NSRect(x: x - 4, y: 0, width: 8, height: height)
        }
        if let preview = columnPreview {
            let preceding = millerPanes.indices.suffix(2).reduce(CGFloat.zero) { $0 + (columnWidths[$1] ?? width) }
            let span = max(width, browser.contentSize.width - preceding)
            let bottom = FFDockLayoutContract.bottomOverlayInset(barHeight: dockBarHeight, terminalOpen: dockTerminalOpen, terminalHeight: dockTerminalHeight) + toolCardBarHeight
            preview.frame = NSRect(x: x + 12, y: doc.isFlipped ? 0 : bottom, width: span - 24, height: max(1, height - bottom))
            (preview.documentView as? FFColumnDetails)?.fit()
            x += span
        }
        doc.frame.size = NSSize(width: max(browser.contentSize.width, x), height: height)
        if let preview = columnPreview, lastPreviewViewport != browser.contentSize.width {
            lastPreviewViewport = browser.contentSize.width
            doc.scrollToVisible(preview.frame.insetBy(dx: -12, dy: 0))
        }
    }

    private func previewColumnFile(_ entry: FileEntry) {
        guard let doc = millerScroll?.documentView else { return }
        let panel = NSScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: 340))
        panel.drawsBackground = false
        panel.hasVerticalScroller = true
        panel.scrollerStyle = .overlay
        panel.autohidesScrollers = true
        let details = FFColumnDetails(entry: entry)
        panel.documentView = details
        let image = details.image
        columnPreview = panel
        doc.addSubview(panel)
        layoutDirectoryColumns()
        doc.scrollToVisible(panel.frame.insetBy(dx: -12, dy: 0))
        ThumbnailManager.shared.fetchWorkspaceIcon(for: entry.path, pointSize: 160) { [weak image] icon in
            if image?.image == nil { image?.image = icon }
        }
        ThumbnailManager.shared.generateThumbnail(path: entry.path, size: CGSize(width: 480, height: 480)) { [weak image] result in
            if let result { image?.image = result }
        }
    }

    private func trimColumns(_ count: Int) {
        columnPreview?.removeFromSuperview()
        columnPreview = nil
        while millerPanes.count > count {
            let pane = millerPanes.removeLast()
            pane.columnRule?.removeFromSuperview()
            pane.removeFromSuperview()
        }
        if selectedColumn >= count { emphasizeColumn(max(0, count - 1)) }
        layoutDirectoryColumns()
    }

    func showDirectoryColumn(_ path: String, at index: Int) {
        guard let browser = millerScroll, let doc = browser.documentView, index <= millerPanes.count else { return }
        trimColumns(index)
        let pane = FileListView(frame: NSRect(x: 0, y: 0, width: 210, height: max(1, bounds.height)))
        pane.translatesAutoresizingMaskIntoConstraints = true
        pane.columnParent = self
        pane.columnIndex = index
        let divider = FFColumnDivider()
        divider.resize = { [weak self, weak pane] delta in
            guard let self, let pane else { return }
            self.columnWidths[index] = max(180, min(720, pane.bounds.width + 10 + delta))
            self.layoutDirectoryColumns()
        }
        pane.columnRule = divider
        doc.addSubview(divider)
        let child = PaneViewModel()
        child.directoryPreferenceStore = nil
        child.state.directory = viewModel?.state.directory ?? FFDirectoryViewConfig()
        child.state.directory.visibleColumns = ["name"]
        child.state.directory.viewMode = .list
        child.state.sortField = viewModel?.state.sortField ?? .name
        child.state.sortAscending = viewModel?.state.sortAscending ?? true
        child.navigate(to: path)
        pane.viewModel = child
        pane.rebuildColumns()
        pane.tableView.headerView = nil
        pane.onDoubleClick = { [weak self] entry in self?.onDoubleClick?(entry) }
        pane.onSelectionChanged = { [weak self, weak pane] entries in
            guard let self, let pane, self.millerPanes.indices.contains(index), self.millerPanes[index] === pane else { return }
            self.emphasizeColumn(index)
            self.viewModel?.state.selectedFiles = entries
            self.onSelectionChanged?(entries)
            if entries.count == 1, let entry = entries.first, entry.isDirectory, !entry.isSymlink, entry.fileExtension != "app" {
                self.showDirectoryColumn(entry.path, at: index + 1)
            } else {
                self.trimColumns(index + 1)
                if entries.count == 1, let file = entries.first, !file.isDirectory { self.previewColumnFile(file) }
            }
        }
        pane.applyDockBottomAvoidance(barHeight: dockBarHeight, terminalOpen: dockTerminalOpen, terminalHeight: dockTerminalHeight)
        millerPanes.append(pane)
        doc.addSubview(pane)
        layoutDirectoryColumns()
        doc.scrollToVisible(pane.frame.insetBy(dx: -5, dy: 0))
    }

    var isSinglePaneMode = false

    /// 文件列表属于面板区：空白处保留框选，按下不产生任何拖动
    var ffRegion: FFRegion { .panel }

    /// 2026-10-20 #1：列表区不参与窗口拖动（列表空白处要保留框选）
    public override var mouseDownCanMoveWindow: Bool { false }
    private var tableView: NSTableView!

    /// 供测试：列表头视图类型（P9 起必须是自绘的 `FFPillHeaderView`）。
    var headerViewForTesting: NSTableHeaderView? { tableView?.headerView }
    private var scrollView: NSScrollView!
    /// Wave 2 · W2-A6：底部 Scroll Edge 柔和过渡（完全穿透的纯视觉遮罩）。
    private let scrollEdgeFade = FFScrollEdgeFadeView(frame: .zero)
    /// v0.8.1 Task 2.2：终端抽屉开合状态（Task 4.3 的真实抽屉落地前，只作为避让公式的一维）。
    private(set) var dockTerminalOpen = false
    /// P2-9：终端抽屉当前高度（用户拖拽调高后变化；默认契约 136pt）。
    private(set) var dockTerminalHeight: CGFloat = FFDockLayoutContract.terminalDrawerHeight
    /// M4（Plan 09）· 已折叠的分组 key 集合（访达语义：点分组头折叠/展开）。
    /// 只影响 displayRows 的构建，不改 `viewModel` 的任何状态 —— 折叠是纯视觉的。
    private var collapsedGroupKeys: Set<String> = []
    private var groupScope = ""
    private var lastDirectory: FFDirectoryViewConfig?
    private var lastLane = false
    var needsHorizontalLane: Bool {
        if let browser = millerScroll { return !isHiddenOrHasHiddenAncestor && (browser.documentView?.bounds.width ?? 0) > browser.contentSize.width + 1 }
        guard let scrollView, let tableView, !isHiddenOrHasHiddenAncestor, window != nil,
              scrollView.contentSize.width > 0 else { return false }
        return tableView.bounds.width > scrollView.contentSize.width + 1
    }

    private func syncFrozenColumn() {
        guard let tableView else { return }
        tableView.enumerateAvailableRowViews { row, _ in (row as? FFTableRowView)?.pinName() }
        tableView.headerView?.needsDisplay = true
        if lastLane != needsHorizontalLane {
            lastLane = needsHorizontalLane
            DispatchQueue.main.async { [weak self] in
                (self?.window?.windowController as? MainWindowController)?.windowDockCoordinator.refresh()
            }
        }
    }

    private func syncDirectoryStyle() {
        syncColumnBrowser()
        guard let vm = viewModel, lastDirectory != vm.state.directory else { return }
        let old = lastDirectory
        let config = vm.state.directory
        lastDirectory = config
        if old?.visibleColumns != config.visibleColumns || old?.columnOrder != config.columnOrder {
            adaptiveColumns = nil
            lastColumnFitWidth = -1
            rebuildColumns()
            needsLayout = true
        }
        if old?.showExtensions != config.showExtensions || old?.showHiddenFiles != config.showHiddenFiles { reloadData() }
    }
    /// 供测试：当前折叠的分组。
    var collapsedGroupsForTesting: Set<String> { collapsedGroupKeys }
    /// 供测试：切换某分组折叠态（生产路径由分组头单击触发）。
    func toggleGroupCollapseForTesting(key: String) {
        toggleGroupCollapse(key: key)
    }

    /// M4（Plan 09）：切换某个分组的折叠态并重建行。
    /// 折叠后该组只留分组头（清单里那一组文件全部从 displayRows 消失），
    /// 但 `viewModel.state.files` 一字不动 —— 所以选中集、排序、外部 API 全不受影响。
    private func toggleGroupCollapse(key: String) {
        if collapsedGroupKeys.contains(key) {
            collapsedGroupKeys.remove(key)
        } else {
            collapsedGroupKeys.insert(key)
        }
        if let vm = viewModel, !vm.currentPath.isEmpty {
            vm.directoryPreferenceStore?.setGroupCollapsed(collapsedGroupKeys.contains(key), groupID: key,
                for: vm.currentPath, groupBy: vm.state.groupBy)
        }
        reloadData()
    }
    /// 最近一次应用的底坞高度（终端抽屉切换时要按它重算，不能丢）
    private(set) var dockBarHeight: CGFloat = 0
    /// Plan 10C · T8：卡片自己挂在列表底部的常驻操作条高度（0 = 没有操作条）。
    ///
    /// 必须存在**类内**（不是 extension）：`FFPaneViewHost` 那个 extension 里同时要读它
    /// 算避让，而 Swift 的 extension 不能声明存储属性。
    private(set) var toolCardBarHeight: CGFloat = 0
    /// B2：滚动偏移回调（驱动单栏大标题收起/恢复）。
    var onVerticalScrollOffset: ((CGFloat) -> Void)?
    /// E00：同一个滚动回调顺带给出 (当前偏移, 最大偏移) —— 卡头方向状态机要用最大偏移
    /// 才能区分「向上回看」与「到底后的橡皮筋回弹」（后者不得误触发展开）。
    var onVerticalScrollMetrics: ((CGFloat, CGFloat) -> Void)?
    /// D06：供测试断言滚动条确实是悬浮 + 静止自动隐藏（计划 D06 的必写回归项）。
    var scrollerConfigurationForTesting: (style: NSScroller.Style, autohides: Bool, vertical: Bool, horizontal: Bool) {
        (scrollView.scrollerStyle, scrollView.autohidesScrollers,
         scrollView.hasVerticalScroller, scrollView.hasHorizontalScroller)
    }

    /// H05：滚动容器是不是「真悬浮」子类（写 `.legacy` 也改不动、且不画槽）。
    var scrollViewIsOverlayForTesting: Bool { scrollView is FFOverlayScrollView }
    /// H05：直接对滚动容器写 `.legacy`，读回来必须仍是 `.overlay`。
    func attemptLegacyScrollerStyleForTesting() -> NSScroller.Style {
        scrollView.scrollerStyle = .legacy
        return scrollView.scrollerStyle
    }

    /// 滚动条 doubleValue 在 overlay scroller 下可能恒为 0，直接读 clip 原点。
    static func verticalOffset(clipOriginY: CGFloat, topInset: CGFloat = 0) -> CGFloat {
        abs(clipOriginY + topInset)
    }

    private func reportVerticalScrollOffset() {
        guard let scrollView else { return }
        let offset = Self.verticalOffset(clipOriginY: scrollView.contentView.bounds.origin.y,
                                         topInset: scrollView.contentInsets.top)
        onVerticalScrollOffset?(offset)
        let maxOffset = max(0, tableView.bounds.height - scrollView.contentView.bounds.height)
        onVerticalScrollMetrics?(offset, maxOffset)
    }
    private var cancellables = Set<AnyCancellable>()
    private var lastFilesCount: Int = -1

    // 任务 F11-5: 粘性分组标题浮层（仿访达，滚动时固定当前分组标题于列表顶部）
    private var stickyHeader: FFStickySectionHeaderView?
    // 任务 F11-5: 滚动监听观察者（clipView.boundsDidChange 通知）
    private var clipViewObserver: NSObjectProtocol?
    /// T09（Plan 07）：目录大小计算的面板 token（切目录即取消该面板全部在途任务）。
    private let folderSizeToken = UUID()
    /// T09：已在途的目录路径（避免同一行每帧重复发请求）。
    private var pendingFolderSizes = Set<String>()
    /// T09：上一次算大小请求所属的目录（变了就取消一批在途任务）。
    private var lastFolderSizePath: String = ""

    // 任务 F10-8: 显示行映射缓存。
    // 将"分组渲染"的显示行号映射为 (是否分组标题行, 文件在 viewModel.files 中的下标)。
    // groupBy == "none" 时仅含文件行（fileIndex 与行号一一对应），保持原有行为。
    // 每次 reloadData / state.files 变更时重建。
    private var displayRows: [FFDisplayRow] = []
    private var treeRoot = ""
    private var expandedFolders = Set<String>()
    private var temporaryFolders = Set<String>()
    private var seenRevision: UInt64 = 0
    private var childListings: [String: [FileEntry]] = [:]
    private var treeTasks: [String: Task<Void, Never>] = [:]
    private var treeErrors: [String: String] = [:]

    private func resetTree() {
        treeTasks.values.forEach { $0.cancel() }
        treeTasks.removeAll()
        treeErrors.removeAll()
        childListings.removeAll()
        expandedFolders.removeAll()
        temporaryFolders.removeAll()
        springFiredPaths.removeAll()
        seenRevision = 0
    }

    private func readBranch(_ path: String) {
        guard treeTasks[path] == nil, let vm = viewModel else { return }
        let timeout = vm.directoryTimeout
        let root = treeRoot
        treeTasks[path] = Task { @MainActor [weak self, weak vm] in
            do {
                if case .denied = await FFDirectoryPermissionPreflight.verdict(path: path) {
                    throw FFDirectoryAccessError.permissionDenied(path)
                }
                try Task.checkCancellation()
                let entries = try await FFDirectoryTimeout.race(seconds: timeout) {
                    try await FFDirectoryService.shared.list(path: path)
                }
                try Task.checkCancellation()
                guard let self, let vm, self.viewModel === vm, vm.currentPath == root else { return }
                self.treeTasks[path] = nil
                self.childListings[path] = entries
                self.reloadData()
            } catch {
                guard !Task.isCancelled, let self, self.treeRoot == root else { return }
                self.treeTasks[path] = nil
                self.expandedFolders.remove(path)
                self.temporaryFolders.remove(path)
                self.treeErrors[path] = error.localizedDescription
                self.reloadData()
            }
        }
    }

    private func appendBranch(_ folder: FileEntry, depth: Int, key: String, groupStart: Int,
                              model: PaneViewModel, rows: inout [FFDisplayRow]) {
        guard folder.isDirectory, expandedFolders.contains(folder.path) || temporaryFolders.contains(folder.path) else { return }
        guard let children = childListings[folder.path] else {
            readBranch(folder.path)
            return
        }
        for child in model.visibleTreeChildren(children) {
            rows.append(FFDisplayRow(isHeader: false, key: key, fileIndex: -1,
                hasTags: !TagBridge.shared.cachedTags(path: child.path).isEmpty,
                alternateShade: (rows.count - groupStart) % 2 == 1, child: child, depth: depth))
            appendBranch(child, depth: depth + 1, key: key, groupStart: groupStart, model: model, rows: &rows)
        }
    }

    @objc private func toggleBranch(_ button: NSButton) {
        guard let path = button.identifier?.rawValue, let vm = viewModel,
              !actionsController.isRenaming,
              let folder = displayRows.lazy.compactMap({ $0.entry(in: vm) }).first(where: { $0.path == path }) else { return }
        treeErrors[path] = nil
        if expandedFolders.remove(path) != nil {
            let prefix = path + "/"
            for key in Array(treeTasks.keys) where key == path || key.hasPrefix(prefix) {
                treeTasks.removeValue(forKey: key)?.cancel()
            }
            childListings = childListings.filter { $0.key != path && !$0.key.hasPrefix(prefix) }
            if vm.state.selectedFiles.contains(where: { $0.path.hasPrefix(prefix) }) {
                var retained = vm.state.selectedFiles.filter { !$0.path.hasPrefix(prefix) }
                if !retained.contains(where: { $0.path == path }) { retained.append(folder) }
                vm.state.selectedFiles = retained
            }
        } else {
            expandedFolders.insert(path)
        }
        reloadData()
    }

    // Bug 9 修复：reload 期间标志位，防止 selectionDidChange -> state 变更 -> reload 形成循环
    private var isReloading: Bool = false

    /// 任务 T12: 面板状态浮层（加载/空/错误+重试/删除进度），由 PaneState 真值驱动
    private let stateOverlayView = FFPaneStateOverlayView()

    /// 统一操作控制器：处理右键菜单、键盘操作、内联重命名等（与 FileGridView 共用同一套逻辑）
    private(set) lazy var actionsController: FFPaneActionsController = FFPaneActionsController(host: self)

    /// Wave2 P0-1：keyViewLoop 焦点落点（内部表格视图）。
    /// MainWindowController 构建面板 keyViewLoop 时把链尾接到此视图，
    /// Tab 流转到文件列表后由 tableView 接管方向键/选中。
    var keyFocusTarget: NSView? { millerPanes.first?.tableView ?? tableView }

    /// 核心旅程 J3（⌘F → ↑↓ → Enter）：搜索框按 ↓/↑ 时把焦点交给列表，
    /// 选中第一个 / 最后一个**可选**行（跳过分组标题行）并滚动到可见。
    func focusFirstSelectableRow(toLast: Bool) {
        let selectable = displayRows.indices.filter { !displayRows[$0].isHeader }
        guard let row = toLast ? selectable.last : selectable.first else { return }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
        window?.makeFirstResponder(tableView)
    }

    // 问题 7 根因修复：拖拽过程中持续捕获修饰键（用于 ⌘ 判断，访达语义）。
    // validateDrop/acceptDrop 回调中 NSApp.currentEvent 不可靠（可能为 nil 或非拖拽事件），
    // 故在 draggingUpdated 及各拖拽回调中双保险写入。
    private var lastDragModifierFlags: NSEvent.ModifierFlags = []

    // Wave3 Task 1: Drop 目标高亮状态（当前高亮的文件夹行；nil = 无高亮）。
    // 仅保留一个目标行：换行先清旧行再设新行；退出/落包/会话结束全部复位。
    private var dropHighlightRow: Int? = nil

    // Wave3 Task 2: Spring Loading 驻留展开状态（主线程专用）。
    // 悬停文件夹 1.0s 后自动进入该文件夹（Finder 驻留展开语义）。
    private var springLoadingWorkItem: DispatchWorkItem?
    /// 当前计时中的驻留展开目标文件夹
    private var springTargetPath: String? = nil
    /// 本次拖拽会话内已驻留展开过的文件夹（防重入：同文件夹只触发一次）
    private let edgeScroll = FFDirectoryEdgeScroll()
    private var springFiredPaths: Set<String> = []

    /// Wave3 Task 5: 两指轻扫节流器（前进/后退动画期间忽略重复轻扫）
    private lazy var swipeThrottler = FFSwipeThrottler()

    public var viewModel: PaneViewModel? {
        didSet {
            // 清空旧订阅，防止累积泄漏
            cancellables.removeAll()
            tableView.dataSource = self
            tableView.delegate = self
            // 任务 T12: 状态浮层绑定（由 PaneState 真值驱动，独立于表格刷新逻辑）
            if oldValue !== viewModel { resetTree(); groupScope = ""; lastDirectory = nil }
            syncDirectoryStyle()
            stateOverlayView.viewModel = viewModel
            updateRowHeight()
            // 任务 F10-7: 初始同步排序描述符，使列头箭头显示在当前排序列上
            applySortDescriptorsFromViewModel()
            // 任务 F10-8: 初始构建 displayRows（分组渲染映射）
            rebuildDisplayRows()
            viewModel?.$state
                .receive(on: DispatchQueue.main)
                .sink { [weak self] state in
                    guard let self = self else { return }
                    // 任务 F10-7: 排序字段/方向变化时同步列头排序描述符与箭头
                    self.syncDirectoryStyle()
                    self.updateRowHeight()
                    self.applySortDescriptorsFromViewModel()
                    // **W7-4**：全屏空态/无权限态隐藏表头 —— 否则空目录里会留一排
                    // 孤立列头浮在「没有内容」的提示上方，读作「表格坏了」。
                    // 回到 `.content` 时恢复显示。
                    let descriptor = FFPaneStateDescriptor.make(from: state)
                    let shouldHideHeader = descriptor.isFullScreen && descriptor.mode != .content
                    if self.tableView.headerView?.isHidden != shouldHideHeader {
                        self.tableView.headerView?.isHidden = shouldHideHeader
                    }
                    // 任务 F10-8: files 数量变化 或 分组维度变化 或 排序变化（顺序变化）时刷新
                    // - lastFilesCount 检测数量变化（导航/删除/新增）
                    // - 分组维度变化需刷新（displayRows 结构改变）
                    // - 排序变化虽数量不变但顺序变了，需刷新（applySort 仅在顺序变化时改 state.files，
                    //   但我们无法直接对比顺序，故 sortField/sortAscending 变化也触发刷新）
                    let refreshed = self.seenRevision != state.directoryRevision && !self.expandedFolders.isEmpty
                    self.seenRevision = state.directoryRevision
                    if refreshed {
                        self.treeTasks.values.forEach { $0.cancel() }
                        self.treeTasks.removeAll()
                        self.childListings.removeAll()
                    }
                    let needReload = refreshed || self.treeRoot != state.path || self.lastFilesCount != state.files.count
                        || self.currentGroupBy != state.groupBy
                        || self.currentSortField != state.sortField
                        || self.currentSortAscending != state.sortAscending
                    if needReload {
                        // C3 修复：内联重命名期间跳过 reloadData，防止编辑中的 cell 被重建、
                        // firstResponder 丢失。重命名完成后 renameFile 会再触发一次 reload，
                        // 届时 isRenaming=false，reload 正常执行。
                        guard !self.actionsController.isRenaming else {
                            FFDebug.log("[RENAME-DIAG] Combine sink: 跳过 reloadData（isRenaming=true）")
                            return
                        }
                        FFDebug.log("[RENAME-DIAG] Combine sink: 执行 reloadData（isRenaming=false, files=\(state.files.count)）")
                        // 大目录优化：检测是否为纯追加（分页追加批次），仅当无分组、
                        // 排序/分组维度未变、文件数增加时，使用增量 insertRows 避免全量重建
                        let delta = state.files.count - self.lastFilesCount
                        let isAppendOnly = delta > 0 && self.expandedFolders.isEmpty && self.temporaryFolders.isEmpty && self.treeRoot == state.path
                            && self.currentGroupBy == state.groupBy
                            && self.currentSortField == state.sortField
                            && self.currentSortAscending == state.sortAscending
                            && state.groupBy == "none"
                            // 表格当前一行都没有（首次加载 / 刚重建列）时不能走增量插入：
                            // insertRows 在「表里 0 行、数据源已报 N 行」的瞬间状态上不可靠，
                            // 实测会出现「列头在、行全空」。这种情况一律全量 reload。
                            && !self.displayRows.isEmpty

                        self.lastFilesCount = state.files.count
                        self.currentGroupBy = state.groupBy
                        self.currentSortField = state.sortField
                        self.currentSortAscending = state.sortAscending

                        if isAppendOnly {
                            self.appendDisplayRows(newCount: delta)
                        } else {
                            self.reloadData()
                        }
                    }
                }
                .store(in: &cancellables)
            reloadData()
            // 重命名等"数量不变"操作：state sink 只比较数量不刷新，需强制 reloadData
            // v0.7.4 修复：先移除旧 observer 再注册——viewModel 被多次赋值时，
            // 不加 token 释放会累积重复监听（noteTokens removeAll + contentChangedToken 复用），post 一次通知触发 N 次 forceReload
            // （实测日志出现 25 次重复 forceReload 风暴）。
            noteTokens.removeAll { $0 === contentChangedToken }
            contentChangedToken = ffObserveSelector(.fileListContentChanged, selector: #selector(forceReload(_:)))
            if let t = contentChangedToken { noteTokens.append(t) }
        }
    }

    /// 内容变更强制刷新（重命名等数量不变操作）。
    /// v0.7.4 修复 3：通知携带目录路径。若本面板显示的目录 = 变更目录，
    /// 说明数据可能过期（尤其对侧面板未随 renameFile 刷新），先 refresh() 重读磁盘再 reloadData。
    /// 若目录不同（如右面板显示别的目录），仅重渲染即可。
    @objc private func forceReload(_ notification: Notification) {
        let changedPath = (notification.userInfo?["path"] as? String) ?? ""
        if changedPath.isEmpty || changedPath == treeRoot {
            childListings.removeAll()
        } else {
            childListings[changedPath] = nil
        }
        if let vm = viewModel, !changedPath.isEmpty, vm.currentPath == changedPath {
            FFDebug.log("FileListView.forceReload: 目录匹配 \(changedPath)，refresh 重读磁盘")
            vm.refresh()
        } else {
            FFDebug.log("FileListView.forceReload")
            reloadData()
        }
    }

    // 任务 F10-8: 上次刷新时记录的分组/排序状态，用于检测变化决定是否刷新
    private var currentGroupBy: String = "none"
    private var currentSortField: SortField = .name
    private var currentSortAscending: Bool = true

    /// 根行按组映射模型下标，子行直接保留条目，不改变根目录或组内项目数。
    /// 大目录优化：使用字典预构建 path→index 映射，将 O(n²) 线性搜索降为 O(n)。
    private func rebuildDisplayRows() {
        guard let viewModel = viewModel else {
            displayRows = []
            return
        }
        if treeRoot != viewModel.currentPath {
            resetTree()
            treeRoot = viewModel.currentPath
        }
        let scope = viewModel.currentPath + "::" + viewModel.state.groupBy
        if scope != groupScope {
            groupScope = scope
            collapsedGroupKeys = viewModel.currentPath.isEmpty ? [] :
                viewModel.directoryPreferenceStore?.collapsedGroupIDs(for: viewModel.currentPath, groupBy: viewModel.state.groupBy) ?? []
        }
        var rows: [FFDisplayRow] = []
        let groups = viewModel.groupedFiles

        // 预构建 path → index 字典，避免循环内 firstIndex(where:) 的 O(n²) 搜索
        var pathToIndex: [String: Int] = [:]
        pathToIndex.reserveCapacity(viewModel.state.files.count)
        for (i, entry) in viewModel.state.files.enumerated() {
            pathToIndex[entry.path] = i
        }

        for group in groups {
            // 分组标题行（仅当不止一个分组时才显示标题；"全部" 单分组且 groupBy==none 时不显示）
            let showHeader = !(groups.count == 1 && viewModel.state.groupBy == "none")
            if showHeader {
                rows.append(FFDisplayRow(isHeader: true, key: group.key, fileIndex: -1))
            }
            // 组内文件行（fileIndex 指向 viewModel.files 中的下标）
            // M4（Plan 09）：已折叠的分组不铺文件行（只留上面那一行分组头）。
            if showHeader, collapsedGroupKeys.contains(group.key) { continue }
            // M4（Plan 09）：斑马纹按**组内序号**判奇偶，而不是表格行号 —— 否则每个
            // 分组头之后的奇偶都会重新对不齐（读作「一段一段的灰块」）。
            let groupStart = rows.count
            for entry in group.entries {
                let offset = rows.count - groupStart
                if let idx = pathToIndex[entry.path] {
                    // v0.6.9: 预计算标签状态，避免 heightOfRow 高频 I/O
                    // TagBridge 已有内存缓存，重复调用为 O(1)
                    // 2026-10-20 #4：只读缓存，不在渲染路径做 xattr I/O
                    let hasTags = !TagBridge.shared.cachedTags(path: entry.path).isEmpty
                    rows.append(FFDisplayRow(isHeader: false, key: group.key, fileIndex: idx,
                                             hasTags: hasTags, alternateShade: offset % 2 == 1))
                    appendBranch(entry, depth: 1, key: group.key, groupStart: groupStart, model: viewModel, rows: &rows)
                }
            }
        }
        displayRows = rows
    }

    /// 大目录优化：分页追加时的增量行构建，避免全量 rebuildDisplayRows + reloadData。
    /// 仅适用于 groupBy == "none"（无分组），新文件追加到 state.files 末尾的场景。
    /// - Parameter newCount: 新增的文件数量
    private func appendDisplayRows(newCount: Int) {
        guard let viewModel = viewModel, newCount > 0 else { return }
        let startIndex = viewModel.state.files.count - newCount
        guard startIndex >= 0 else { return }
        // 活体验收缺陷修复（列表重复行）防御层：仅当既有 displayRows 恰好映射
        // files[0..<startIndex]（displayRows.count == startIndex）时才允许增量插入。
        // 一旦失同步（视图重建/基准过期导致把旧数据再判为「新增」），回退全量
        // reloadData 重建映射，绝不把已有行再拼一遍（宁全量刷新，不重复渲染）。
        guard displayRows.count == startIndex else {
            reloadData()
            return
        }

        var newRows: [FFDisplayRow] = []
        newRows.reserveCapacity(newCount)
        for i in startIndex..<viewModel.state.files.count {
            let entry = viewModel.state.files[i]
            // P9：渲染路径只读缓存（同步 getxattr 会阻塞主线程，见 FileGridView.configureTagPills 注释）。
            let hasTags = !TagBridge.shared.cachedTags(path: entry.path).isEmpty
            // 增量追加也按组内序号的奇偶（这里恒为「全部」单分组，序号就是 i）
            newRows.append(FFDisplayRow(isHeader: false, key: "全部", fileIndex: i,
                                        hasTags: hasTags, alternateShade: i % 2 == 1))
        }

        let insertStart = displayRows.count
        displayRows.append(contentsOf: newRows)

        // 增量插入行，而非全量 reloadData
        isReloading = true
        let indexSet = IndexSet(integersIn: insertStart..<(insertStart + newRows.count))
        tableView.insertRows(at: indexSet, withAnimation: [])
        (tableView as? FFQuickLookTableView)?.invalidateAXRows()
        restoreSelectionFromViewModel()
        updateStickyHeader()
        DispatchQueue.main.async { [weak self] in
            self?.isReloading = false
            self?.updateStickyHeader()
        }
    }

    /// 任务 F10-7: 将 viewModel 的排序状态同步到 tableView.sortDescriptors
    ///
    /// NSTableView 依据 sortDescriptors 在对应列头绘制排序箭头（通过 indicatorImage）。
    /// 当外部（PaneToolbar 排序下拉框）或内部变更排序时，需同步 sortDescriptors，
    /// 否则列头箭头不会更新。本方法用 viewModel 的 sortField/sortAscending 构造描述符，
    /// 并匹配到对应列的 sortDescriptorPrototype 的 key。
    /// 注意：避免无限循环——仅当描述符确实不同时才 set，且 set 会触发
    /// tableView(_:sortDescriptorsDidChange:)，但该回调会调用 viewModel.setSortField，
    /// 此时 viewModel 状态与本方法构造的一致，applySort 不会触发 @Published 重新发射，
    /// 故不形成循环。
    private func applySortDescriptorsFromViewModel() {
        guard let vm = viewModel else { return }
        // 任务 F10-7: 使用与列 sortDescriptorPrototype 一致的 key
        // （列 prototype key：name/modifiedAt/type/size，与列 identifier 相同）
        // 注意：不能用 SortField.key（.type 返回 "extension"），否则与列 prototype 不匹配，
        // NSTableView 无法识别排序列，箭头不会显示。
        let key: String
        switch vm.state.sortField {
        case .name: key = "name"
        case .modifiedAt: key = "modifiedAt"
        // 2026-10-19 #11：大小 / 类型没有独立列头（四列合二），用不存在的 key
        // 让 NSTableView 找不到匹配列而不画箭头——否则箭头会画在元信息列上，
        // 看起来像「按修改时间排」，与真实排序状态不符。
        // 2026-10-20 #3：大小 / 类型重新有了独立列头，箭头可以直接标在对应列上；
        // 列被用户关掉时退回占位 key（找不到匹配列 → 不画箭头，也不误标）。
        case .size:
            key = FFListColumnsState.isVisible(.size) ? "size" : "__sort_size__"
        case .type:
            key = FFListColumnsState.isVisible(.kind) ? "type" : "__sort_type__"
        }
        let ascending = vm.state.sortAscending
        let current = tableView.sortDescriptors
        // 仅在变化时更新，避免重复 set 触发不必要的回调
        if current.first?.key != key || current.first?.ascending != ascending {
            tableView.sortDescriptors = [NSSortDescriptor(key: key, ascending: ascending)]
        }
    }

    /// 对侧面板的 ViewModel（由 MainWindowController 在 setupUI 中注入），
    /// 用于拖拽 undo/redo 后刷新对侧面板（跨面板拖拽时源面板需同步更新）
    weak var counterpartViewModel: PaneViewModel?

    public var onDoubleClick: ((FileEntry) -> Void)?
    public var onSelectionChanged: (([FileEntry]) -> Void)?
    public var onActivatePane: (() -> Void)?

    // Reuse identifiers
    // 2026-10-19 #11：四列合二后，类型 / 大小 / 修改日期三列的 cell 复用标识一并删除。
    // 文件行的 cell 标识由 viewFor 直接取列 identifier（"name" / "meta"）动态生成，
    // 复用池按 identifier 隔离，不再需要单独的常量。
    // 任务 F10-8: 分组标题行复用标识符
    private let sectionHeaderCellID = NSUserInterfaceItemIdentifier("SectionHeaderCell")

    /// 面板方向（由 MainWindowController 注入），用于右键菜单"移动/复制到另一面板"的箭头方向
    /// 注：PaneSide 为 internal 类型，故此属性为 internal（同模块内可访问）
    var panelSide: PaneSide?

    /// 当前面板方向（优先使用 panelSide，否则根据 identifier 推断）
    private var effectiveSide: PaneSide {
        if let panelSide = panelSide { return panelSide }
        return identifier?.rawValue == "right" ? .right : .left
    }

    /// 标签二级菜单（动态构建：每次显示前由控制器 menuNeedsUpdate 重建内容）
    lazy var tagsSubmenu: NSMenu = {
        let menu = NSMenu()
        menu.delegate = actionsController
        return menu
    }()

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        FFDebug.log("FileListView.init frame=\(frameRect)")
        setupUI()
        setupContextMenu()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
        setupContextMenu()
    }

    deinit {
        // 任务 F11-5: 移除 clipView 滚动观察者，防止悬空通知回调
        if let observer = clipViewObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        // G3: 移除 selector 版通知观察者（selector 观察者不会随 dealloc 自动移除，
        // 不清理则视图销毁后通知仍会向已释放对象发消息）
        // Wave4 Task 4: 移除列表密度变更观察者
    }

    // MARK: - UI Setup

    @objc private func refreshVisibleFolders(_ note: Notification) {
        let changedPath = note.userInfo?["path"] as? String
        guard window != nil, let viewModel, let tableView, tableView.editedRow < 0 else { return }
        let range = tableView.rows(in: tableView.visibleRect)
        let column = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier("name"))
        guard column >= 0, range.location != NSNotFound else { return }
        let rows = NSIntersectionRange(range, NSRange(location: 0, length: displayRows.count))
        guard let rows = Range(rows) else { return }
        let folders = IndexSet(rows.filter {
            guard let entry = displayRows[$0].entry(in: viewModel), entry.isDirectory else { return false }
            return changedPath == nil || changedPath == entry.path
        })
        if !folders.isEmpty { tableView.reloadData(forRowIndexes: folders, columnIndexes: IndexSet(integer: column)) }
    }

    private func setupUI() {
        NotificationCenter.default.addObserver(self, selector: #selector(refreshVisibleFolders),
            name: ThumbnailManager.workspaceIconsChanged, object: nil)
        // 任务 F11-1: 操作区实体背景（v0.6.7）
        // 此前为透明背景透出 NSVisualEffectView 玻璃态；现改为实体（日间#F5F5F5/夜间#2D2D2D），
        // 与 MainWindowController.createPaneContainer 的容器实体背景一致，
        // 实体背景上选中蓝色清晰可见（解决 v0.6.6 问题14 的最终方案）
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        // H05：改用 FFOverlayScrollView —— `scrollerStyle = .overlay` 只是偏好，
        // 外接鼠标时系统会把它切回 15pt 实底槽，把表头与最后一列顶开。
        // P1-4：列表专用子类（仍是 FFOverlayScrollView）：卡片接管态把横向双指滑动让给舞台翻卡。
        scrollView = FFListScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        // **W6-0A.6**：**启用薄悬浮横向滚动条**。
        //
        // 旧值 `false` 把横向滚动彻底关死：用户勾了 7 列、总列宽超出视口后，
        // 右侧列（连「修改日期」）被直接裁在视口外，**没有办法看到**。
        // 这里复用已挂载的 `FFOverlayScrollView` + `autohidesScrollers = true`：
        // 列宽放得下时自动隐藏，超出时自动浮现，不占实底槽。
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        // 任务 S1: 强制使用自定义细滚动条（显式传入方向，避免 .zero 被 AppKit 误判为竖向滚动条）
        scrollView.verticalScroller = FFScroller.vertical()
        scrollView.horizontalScroller = FFScroller.horizontal()
        scrollView.scrollerStyle = .overlay

        // 任务 T5: QuickLook 空格键修复。
        // first responder 是 NSTableView 时，空格事件被 tableView 的 keyDown/interpretKeyEvents 消耗，
        // 不会冒泡到 FileListView.keyDown → 改用 FFQuickLookTableView 子类在 keyDown 拦截空格并转发通知。
        // 注意：side 不能在此刻用 getSide() 固定——identifier 由 MainWindowController 在 init 之后才设置，
        // 故在 onSpaceKey 回调中动态取 self.getSide()。
        let qlTableView = FFQuickLookTableView()
        qlTableView.onSpaceKey = { [weak self] _ in
            guard let self = self else { return }
            FFDebug.log("FileListView onSpaceKey side=\(self.getSide()) -> posting notification")
            // object=self（本面板实例）：接收方 isOwnPaneNotification 据此过滤跨窗口请求，防双窗口 QL 双开（审查 Minor 3）
            NotificationCenter.default.post(name: .fileListRequestQuickLook, object: self, userInfo: ["side": self.getSide()])
        }
        // Enter 键 → 内联重命名（与 Finder 一致，委托给 actionsController）
        qlTableView.onEnterKey = { [weak self] in
            FFDebug.log("FFQuickLookTableView.onEnterKey 触发")
            self?.actionsController.beginInlineRename()
        }
        // Del 键 → 移到废纸篓（与 Finder 一致，委托给 actionsController）
        qlTableView.onDeleteKey = { [weak self] in
            FFDebug.log("FFQuickLookTableView.onDeleteKey 触发")
            self?.actionsController.deleteSelected(nil)
        }
        // Wave3 Task 1/2: 拖拽退出/结束/收尾经 tableView 子类转发，复位 Drop 高亮与驻留计时
        qlTableView.onDropDestinationReset = { [weak self] in
            self?.clearDragVisualState()
        }
        // Wave3 Task 2: 拖拽会话结束（落包/取消）额外清防重入集合，允许下次拖拽重新驻留展开
        qlTableView.onDropSessionEnded = { [weak self] in
            self?.endDragSession()
        }
        // P9：列头条改自绘（见 FFPillHeaderView），否则表头永远按系统外观画成浅灰带，
        // 深色下与卡片底割裂。menu 仍挂在 headerView 上（rebuildColumns 里设置）。
        qlTableView.headerView = FFPillHeaderView()
        tableView = qlTableView
        qlTableView.axDataSource = self
        // 问题 2 诊断：确认每个面板都创建了 FFQuickLookTableView 且 onSpaceKey 已就位
        FFDebug.log("FileListView setup tableView type=FFQuickLookTableView side=\(getSide()) onSpaceKeySet=\(qlTableView.onSpaceKey != nil)")
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        // 任务 F10-7: 启用列拖动重排（访达风格，用户可拖动列头调整列顺序）
        tableView.allowsColumnReordering = true
        tableView.allowsColumnResizing = true
        // 使用 NSTableView 标准选中绘制（.regular 默认值）。
        // 根因（systematic-debugging）：
        //   此前设置 selectionHighlightStyle = .none 禁用了标准绘制，转而用
        //   updateSelectionHighlight 手动设置 layer.backgroundColor。但手动方案在
        //   cellView 复用、layer 时序竞态、wantsLayer=true 等情况下失效。
        //   恢复标准绘制后，NSTableRowView.drawSelection 自动根据 isSelected 状态
        //   绘制选中色（key window + firstResponder 时为强调蓝色）。
        //   cellView.layer.backgroundColor 已在 tableView(_:viewFor:row:) 中设为 .clear，
        //   不会遮挡 rowView 的标准选中绘制。
        // 不显式赋值，使用 NSTableView 默认 selectionHighlightStyle = .regular
        // 列宽模式：sequentialColumnAutoresizingStyle（四列按比例伸缩，无横向滚动条）。
        // 用户仍可手动拖拽列头分隔条调整各列宽度。
        // Plan 10C · T5：表格样式必须**显式** `.plain`。
        //
        // 真机缺陷：不赋值时 NSTableView 的 `.automatic` 在本配置（列头 + 滚动视图 +
        // 非 source list）下解析成 **`.inset`** —— 系统会给首尾行各加一段垂直 padding、
        // 并把行内容整体内缩。它和卡片壳的 10pt 安全留白、自定义圆角斑马纹三层叠在一起，
        // 就是「表头下一条灰边、条纹两端被切半截、首行比后续行矮一截」（忽高忽低）。
        // 显式 `.plain` 之后行矩形严格等于卡片正文矩形，行高只由密度档位决定。
        tableView.style = .plain
        // Plan 10C · T5：**行间距显式清零**（旧值走 AppKit 默认 2pt）。
        //
        // 2pt 的行间距叠在密度档位行高（34 / 40）之上，会让「名义 34pt 的行」实际占
        // 36pt；而 zip 同一张卡里斑马纹按行矩形画、选中胶囊按行矩形画，两者都跟着那个
        // 隐式 2pt 漂移 —— 真机读作「行高忽高忽低、条纹与胶囊错开一条缝」。
        // 高度归零后行矩形严格等于 rowHeight，节奏只由密度档位决定。
        // 宽度保持默认 3pt：列与列之间仍要留分隔呼吸，
        // 且 `applyColumnFit()` 的可用宽度公式正是按这个值扣减的（改它会连带列宽重算）。
        tableView.intercellSpacing = NSSize(width: tableView.intercellSpacing.width, height: 0)
        tableView.usesAlternatingRowBackgroundColors = false
        // Wave4 Task 4: 行高走密度三档（紧凑 22 / 标准 26 / 宽松 32），默认标准；
        // 带标签行高在 heightOfRow 中按档位联动（42/48/56）
        tableView.rowHeight = FFListDensity.current.rowHeight(isSinglePane: isSinglePaneMode)
        // 设置页切换密度后广播刷新（重读档位 + 重算行高）
        noteTokens.append(ffObserveSelector(.listDensityChanged, selector: #selector(listDensityDidChange)))
        // 任务 F11-1: tableView 实体背景（v0.6.7）
        // 配合操作区容器实体背景，不再透明。实体背景上选中蓝色清晰可见（解决 v0.6.6 问题14 的最终方案）
        // 保留 selectionHighlightStyle = .regular（标准选中绘制，默认值，不显式赋值）
        // Wave4 Task 3：改读 FFDesign.operationAreaBackground 统一令牌（日间 #F5F5F5 / 夜间 #2D2D2D）
        // Q00 P0-3：底色由 `applyCardSurfaceBackground()` 统一决定 —— 在卡片里就透明，
        // 让卡片纸面承担底色（否则 #F5F5F5 与 #FFFFFF 在底坞背后形成灰白断层带）。
        applyCardSurfaceBackground()
        tableView.enclosingScrollView?.drawsBackground = false
        scrollView.drawsBackground = false
        scrollView.backgroundColor = NSColor.clear
        // NSClipView 默认绘制 controlBackgroundColor（浅灰），必须显式清除
        scrollView.contentView.drawsBackground = false
        scrollView.contentView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self

        // 2026-10-20 #3：列由 `FFListColumnsState` 决定（默认四列：名称/类型/大小/修改日期；
        // 可选列：创建日期/标签/说明）。三个入口（列头右键 / 显示菜单 / 工具栏工具菜单）
        // 都只是改状态并发通知，这里收到通知重建列。
        tableView.columnAutoresizingStyle = .sequentialColumnAutoresizingStyle
        rebuildColumns()

        // 标签缓存预热完成 → 刷新（标签色点此时才出现）
        noteTokens.append(ffObserveSelector(.ffTagCacheWarmed, selector: #selector(tagCacheWarmed(_:))))

        // 列可见性变化 → 重建列
        noteTokens.append(ffObserveSelector(FFListColumnsState.didChangeNotification, selector: #selector(listColumnsDidChange)))
        // 列宽变化 → 记忆（下次重建列时还原）
        noteTokens.append(ffObserveSelector(NSTableView.columnDidResizeNotification, selector: #selector(columnDidResize(_:)), object: tableView))

        // C12: 标签列已移除，改为在名称列内联显示标签药丸

        // Double-click
        tableView.target = self
        tableView.doubleAction = #selector(handleDoubleClick)

        scrollView.documentView = tableView

        // Wave 2 · W2-A6：底部 Scroll Edge 渐隐。
        //
        // 挂在 scrollView 之上、底坞之下，`hitTest` 恒 nil 完全穿透，
        // 只在「有底坞避让 + 内容真的溢出」时显形（见 update(dockBarHeight:hasOverflow:)）。
        // **W9-1.2（P0）**：z 序必须是「scrollView → scrollEdgeFade → stateOverlayView」。
        //
        // 旧实现先 `addSubview(scrollEdgeFade)` 再 `addSubview(scrollView)` —— 后加的在更上层，
        // 渐隐层被滚动视图整个盖住，用户永远看不到那条柔和过渡带（底部内容硬切在卡片边沿）。
        addSubview(scrollView)
        scrollEdgeFade.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollEdgeFade)
        NSLayoutConstraint.activate([
            scrollEdgeFade.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollEdgeFade.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollEdgeFade.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollEdgeFade.heightAnchor.constraint(equalToConstant: FFScrollEdgeFadeView.fadeHeight),
        ])

        // 使用 Auto Layout 约束确保 scrollView 正确填充
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        // 任务 T12: 状态浮层叠加在 scrollView 之上（独立叠加层，不参与列表布局）
        stateOverlayView.translatesAutoresizingMaskIntoConstraints = false
        stateOverlayView.onCreateFolder = { [weak self] in
            self?.actionsController.createDirectory(nil)
        }
        addSubview(stateOverlayView)
        NSLayoutConstraint.activate([
            stateOverlayView.topAnchor.constraint(equalTo: topAnchor),
            stateOverlayView.leadingAnchor.constraint(equalTo: leadingAnchor),
            stateOverlayView.trailingAnchor.constraint(equalTo: trailingAnchor),
            stateOverlayView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        // 注意：不调用 sizeToFit()，避免它压缩列宽导致第 5 列不可见。
        // columnAutoresizingStyle = .none 时，各列保持 width 设定的固定宽度，
        // 用户可通过列分隔条手动拖宽（userResizingMask 已启用）。

        // 任务 F11-5: 粘性分组标题浮层。
        // 添加为 clipView 的子视图并置于最前（覆盖在 tableView 行之上），
        // 通过监听 clipView.boundsDidChange 滚动通知动态更新位置与内容。
        let sticky = FFStickySectionHeaderView()
        sticky.translatesAutoresizingMaskIntoConstraints = false
        sticky.isHidden = true
        scrollView.contentView.addSubview(sticky)
        NSLayoutConstraint.activate([
            sticky.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            sticky.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            sticky.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            sticky.heightAnchor.constraint(equalToConstant: 24),
        ])
        self.stickyHeader = sticky

    // 任务 F11-5: 监听 clipView 滚动，刷新粘性标题
        let clipView = scrollView.contentView
        clipView.postsBoundsChangedNotifications = true
        clipViewObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            self?.syncFrozenColumn()
            self?.updateStickyHeader()
            self?.reportVerticalScrollOffset()
        }

        // 注册 tableView 为拖拽目标（NSTableViewDataSource 的 validateDrop/acceptDrop
        // 方法要求 tableView 自身注册拖拽类型，在父 NSView 上注册不会触发回调）
        tableView.registerForDraggedTypes([.fileURL])

        // 启用拖拽源（通过 tableView）
        tableView.setDraggingSourceOperationMask([.copy, .move, .delete], forLocal: false)
    }

    // MARK: - 列管理（2026-10-20 #3）

    /// 按当前可见性重建列（顺序固定为 `FFListColumn.allCases`，与勾选顺序无关）
    private func rebuildColumns() {
        // 记住当前选中，重建列会清空选择
        let selected = tableView.selectedRowIndexes
        for col in tableView.tableColumns {
            tableView.removeTableColumn(col)
        }
        let columns: [FFListColumn] = columnParent != nil ? [.name] : (adaptiveColumns ?? viewModel?.state.directory.orderedColumns ?? FFListColumnsState.visibleColumns())
        for column in columns where !fittedOutColumns.contains(column.rawValue) {
            let initialWidth = (column == .modified && combinesSizeAndDate)
                ? FFColumnAdaptivePolicy.combinedMetaWidth(isSinglePane: isSinglePaneMode)
                : FFListColumnsState.width(for: column, default: column.defaultWidth)
            let col = column.makeColumn(width: initialWidth)
            if column == .modified && combinesSizeAndDate {
                col.title = "大小 · 日期"
                col.headerCell.stringValue = "大小 · 日期"
            }
            tableView.addTableColumn(col)
        }
        // 列头右键菜单：三个入口共用同一份菜单
        let headerMenu = FFListColumnMenu.build(target: self,
                                                action: #selector(columnMenuItemSelected(_:)))
        tableView.headerView?.menu = viewModel.map { FFListColumnMenu.directoryMenu($0) } ?? headerMenu
        // 列变了，排序箭头需要重新对齐到新的列
        applySortDescriptorsFromViewModel()
        // 增删列不会自动让 NSTableView 重新取 cell（它只重画已有行视图）——
        // 不 reload 的表现是「列头在、行全空」（2026-10-20 实测踩到）。
        tableView.reloadData()
        if selected.count > 0, selected.max() ?? 0 < tableView.numberOfRows {
            tableView.selectRowIndexes(selected, byExtendingSelection: false)
        }
        clampHorizontalScrollOffset()
    }

    /// 名称列的图标与文字是否共用行中线（2026-10-20 #10，自检用）
    var usesSharedRowMidline: Bool {
        guard let cell = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("name"),
                                            owner: self) as? FFTableCellView,
              let icon = cell.imageView else {
            // 还没渲染出 cell 时按实现约定返回 true（约束在建 cell 时就设成 centerY）
            return true
        }
        return cell.constraints.contains {
            ($0.firstItem as? NSView) === icon && $0.firstAttribute == .centerY
        }
    }

    /// 取某列在指定行的单元格文本（自检用）。列未显示时临时造一个列对象，
    /// 直接走 `viewFor` 真实渲染路径——这样可选列的渲染也能被断言到。
    func debugCellText(for column: FFListColumn, row: Int) -> String? {
        let tableColumn = tableView.tableColumns.first { $0.identifier.rawValue == column.rawValue }
            ?? column.makeColumn()
        guard let cell = self.tableView(tableView, viewFor: tableColumn, row: row) as? NSTableCellView
        else { return nil }
        return cell.textField?.stringValue
    }

    /// 当前表格行数（自检用；tableView 是 private，外部拿不到）
    var tableRowCount: Int { tableView.numberOfRows }

    /// 当前表格里真实存在的列 identifier（自检用）
    var visibleColumnIDs: [String] {
        tableView.tableColumns.map { $0.identifier.rawValue }
    }

    /// 因面板太窄被**临时**收起的列（不写进用户设置，窗口变宽会自动回来）
    private var fittedOutColumns: [String] = []
    /// B2 自适应列结果；nil = 用用户可见列（锁定/初次）
    private var adaptiveColumns: [FFListColumn]?
    private var combinesSizeAndDate = false
    private var isApplyingColumnFit = false
    /// 上次触发列宽重算时的可用宽度。宽度没变就不重算，避免拖动/布局抖动级联到列重建。
    private var lastColumnFitWidth: CGFloat = -1

    /// 按面板可用宽度分配列宽：先压到最小宽，仍放不下才整列收起。
    ///
    /// 顺序很重要：**先缩后排**。早先直接按 `fitPriority` 收起，默认窗口下
    /// 双栏各 ~560pt 时「类型」列会被直接丢掉——四列变三列，等于需求没做。
    /// 现在先把各列压到 `minWidth`，只有压到最小仍放不下才收起。
    private func applyColumnFit() {
        defer { syncFrozenColumn() }
        guard tableView.numberOfColumns > 0 else { return }
        // B2：先按可用宽度定自适应列（≥520 三列；<520 名称 + 合并大小·日期）。
        if columnParent != nil, let name = tableView.tableColumns.first {
            let available = scrollView.contentSize.width
            guard available > 0 else { return }
            tableView.columnAutoresizingStyle = .noColumnAutoresizing
            name.minWidth = 60
            name.maxWidth = 800
            name.width = max(60, available - tableView.intercellSpacing.width)
            tableView.setFrameSize(NSSize(width: available, height: tableView.frame.height))
            tableView.tile()
            return
        }
        let rawWidth = scrollView.contentSize.width - 2
        let layout = FFColumnAdaptivePolicy.layout(
            availableWidth: rawWidth,
            isLocked: FFListColumnsState.isLocked,
            userVisible: viewModel?.state.directory.orderedColumns ?? FFListColumnsState.visibleColumns())
        if adaptiveColumns != layout.columns || combinesSizeAndDate != layout.combinesSizeAndDate {
            adaptiveColumns = layout.columns
            combinesSizeAndDate = layout.combinesSizeAndDate
            fittedOutColumns = []
            FFListColumnsState.setFittedOut([], for: effectiveSide)
            rebuildColumns()
            DispatchQueue.main.async { [weak self] in self?.applyColumnFit() }
            return
        }

        // NSTableView 每列之间有 intercellSpacing（默认 3pt），算可用宽度时必须扣掉，
        // 否则最后一列会超出边界、列头被裁（表现是「修改日期」显示成「修改日」）
        let spacing = tableView.intercellSpacing.width
        let available = rawWidth - spacing * CGFloat(layout.columns.count + 1)
        let nameFloor = FFColumnFitPolicy.nameFloor(available: available)
        guard available > nameFloor else { return }

        func preferred(_ c: FFListColumn) -> CGFloat {
            if c == .modified && combinesSizeAndDate {
                return FFColumnAdaptivePolicy.combinedMetaWidth(isSinglePane: isSinglePaneMode)
            }
            return viewModel?.state.directory.columnWidths[c.rawValue] ?? c.defaultWidth
        }

        let columns = layout.columns
        var widths: [FFListColumn: CGFloat] = [:]
        for c in columns { widths[c] = preferred(c) }

        func othersTotal() -> CGFloat {
            columns.filter { $0 != .name }.reduce(0) { $0 + (widths[$1] ?? 0) }
        }

        // ① 收缩：从最宽的列开始往 minWidth 压，直到放得下
        var guardCount = 0
        while othersTotal() + nameFloor > available, guardCount < 40 {
            guardCount += 1
            guard let widest = columns.filter({ $0 != .name && (widths[$0] ?? 0) > $0.minWidth })
                .max(by: { (widths[$0] ?? 0) < (widths[$1] ?? 0) }) else { break }
            let current = widths[widest] ?? widest.minWidth
            let need = othersTotal() + nameFloor - available
            widths[widest] = max(widest.minWidth, current - need)
        }

        // **W6-0A.6（用户实测 P0）**：② 改为「放不下就横滚，绝不吞列」。
        //
        // 旧实现在收缩到 `minWidth` 后仍放不下时，按 `fitPriority` **整列删除**
        // （说明 → 标签 → 创建日期 → 类型 → 大小 → 修改日期）。用户勾了 7 列、屏幕上只剩 3 列，
        // 而且被删的列只在一个菜单里标灰 —— 这就是「勾了等于没勾」。
        //
        // 新语义：
        //   · `requiredTotal <= available`（放得下）→ 名称列吃掉剩余宽度，无横向滚动条；
        //   · `requiredTotal > available`（放不下）→ 切 `.noColumnAutoresizingStyle`，
        //     每列按用户记忆宽 / defaultWidth 完整渲染，名称列保底 `nameFloor`，
        //     溢出交给 `FFOverlayScrollView` 的触控板横滑 + 悬浮横向滚动条。
        let othersMinTotal = columns.filter { $0 != .name }
            .reduce(CGFloat(0)) { $0 + max($1.minWidth, widths[$1] ?? $1.minWidth) }
        let requiredTotal = nameFloor + othersMinTotal

        if requiredTotal > available {
            // 放不下：保持全部列，改为固定宽度 + 横向滚动。
            if fittedOutColumns.isEmpty == false {
                fittedOutColumns = []
                FFListColumnsState.setFittedOut([], for: effectiveSide)
                rebuildColumns()
                DispatchQueue.main.async { [weak self] in self?.applyColumnFit() }
                return
            }
            tableView.columnAutoresizingStyle = .noColumnAutoresizing
            widths[.name] = min(max(120, available * 0.58), max(nameFloor, widths[.name] ?? nameFloor))
            for col in tableView.tableColumns {
                guard let c = FFListColumn(rawValue: col.identifier.rawValue),
                      let target = widths[c], abs(col.width - target) > 0.5 else { continue }
                col.width = target
            }
            tableView.tile()
            clampHorizontalScrollOffset()
            return
        }

        // 放得下：回到弹性铺满（名称列吃剩余宽度），并确保不再残留「被挤掉」记录。
        if tableView.columnAutoresizingStyle != .sequentialColumnAutoresizingStyle {
            tableView.columnAutoresizingStyle = .sequentialColumnAutoresizingStyle
        }
        if !fittedOutColumns.isEmpty {
            fittedOutColumns = []
            FFListColumnsState.setFittedOut([], for: effectiveSide)
        }

        // ③ 名称列吃掉剩余空间
        let others = columns.filter { $0 != .name }.reduce(0) { $0 + (widths[$1] ?? 0) }
        widths[.name] = max(nameFloor, available - others)

        for col in tableView.tableColumns {
            guard let c = FFListColumn(rawValue: col.identifier.rawValue),
                  let target = widths[c], abs(col.width - target) > 0.5 else { continue }
            col.width = target
        }
        tableView.tile()
        clampHorizontalScrollOffset()
    }

    /// 夹紧横向滚动偏移：列宽收拢或窗口变宽后，防止 `contentView.bounds.origin.x`
    /// 停留在有效范围之外导致名称列被永久裁切在左边界外。
    private func clampHorizontalScrollOffset() {
        guard let scrollView, let tableView else { return }
        let clip = scrollView.contentView.bounds
        guard clip.width > 0 else { return }
        let maxOriginX: CGFloat
        if tableView.columnAutoresizingStyle == .sequentialColumnAutoresizingStyle {
            maxOriginX = 0
        } else {
            maxOriginX = max(0, tableView.bounds.width - clip.width)
        }
        let clampedX = max(0, min(maxOriginX, clip.minX))
        guard abs(clampedX - clip.minX) > 0.5 else { return }
        scrollView.contentView.scroll(to: NSPoint(x: clampedX, y: clip.minY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// 标签缓存预热完成：整表刷新一次（此时 getTags 全部命中缓存，不再有 I/O）
    @objc private func tagCacheWarmed(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // C3 修复：内联重命名期间跳过 reloadData，防止编辑中的 cell 被重建
            guard !self.actionsController.isRenaming else { return }
            self.reloadData()
        }
    }

    @objc private func listColumnsDidChange() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // C3 修复：内联重命名期间跳过 reloadData
            guard !self.actionsController.isRenaming else { return }
            // 可见列变了：即使宽度没变也要重新 fit 一次。
            self.lastColumnFitWidth = -1
            self.adaptiveColumns = nil
            self.rebuildColumns()
            self.tableView.reloadData()
            self.clampHorizontalScrollOffset()
            self.needsLayout = true
        }
    }

    @objc private func columnMenuItemSelected(_ sender: NSMenuItem) {
        FFListColumnMenu.handleSelection(sender)
    }

    @objc private func columnDidResize(_ note: Notification) {
        guard let table = note.object as? NSTableView, table === tableView else { return }
        syncFrozenColumn()
        guard let vm = viewModel, let col = note.userInfo?["NSTableColumn"] as? NSTableColumn,
              let event = NSApp.currentEvent, [.leftMouseDragged, .leftMouseUp, .leftMouseDown].contains(event.type),
              table.headerView?.resizedColumn != -1 || event.clickCount == 2 else { return }
        vm.changeDirectory(.init(columnWidths: [col.identifier.rawValue: col.width]))
    }

    /// 元信息列文字色：隐藏文件用 tertiary，与名称列语义一致
    /// T09（Plan 07）· 目录大小列的取值入口。
    ///
    /// 开关关闭 → 恒 `--`，一次计算请求都不发（这是默认态，也是性能底线）。
    /// 开关打开 → 先查缓存（目录 mtime 未变即命中），未命中发异步请求并先返回 `--`。
    private func directorySizeText(for entry: FileEntry) -> String {
        guard FFAppSettings.calculateFolderSize() else { return "--" }
        let mtime = entry.modificationDate.timeIntervalSince1970
        if let cached = FFFolderSizeCalculator.shared.cachedSize(for: entry.path, mtime: mtime) {
            return FFFolderSizeCalculator.displayText(for: cached)
        }
        requestDirectorySize(for: entry, mtime: mtime)
        return "--"
    }

    /// 发起一次目录大小计算，回调后按「路径仍在列表中」校验再局部刷新。
    private func requestDirectorySize(for entry: FileEntry, mtime: TimeInterval?) {
        let path = entry.path
        guard !pendingFolderSizes.contains(path) else { return }
        pendingFolderSizes.insert(path)
        FFFolderSizeCalculator.shared.requestSize(for: path,
                                                 mtime: mtime,
                                                 paneToken: folderSizeToken) { [weak self] bytes in
            guard let self else { return }
            self.pendingFolderSizes.remove(path)
            // displayRows 只存 (是否分组头, key, files 下标)；用下标回查 files 校验路径，
            // 这是「这一行还显示着同一个文件」的唯一可靠判据。
            guard let vm = self.viewModel,
                  let row = self.displayRows.firstIndex(where: { displayRow in
                      displayRow.entry(in: vm)?.path == path
                  }) else { return }
            let column = self.tableView.column(withIdentifier: NSUserInterfaceItemIdentifier("size"))
            guard column >= 0 else { return }
            self.tableView.reloadData(forRowIndexes: IndexSet(integer: row),
                                      columnIndexes: IndexSet(integer: column))
            _ = bytes
        }
    }

    /// T09：切目录 / 关开关时取消本面板全部在途计算。
    func cancelFolderSizeRequests() {
        FFFolderSizeCalculator.shared.cancelAll(for: folderSizeToken)
        pendingFolderSizes.removeAll()
    }

    private func metaColor(_ entry: FileEntry) -> NSColor {
        entry.isHidden ? NSColor.tertiaryLabelColor : NSColor.secondaryLabelColor
    }

    /// 把一个「纯文本」单元格配置好（元信息列共用）
    private func configureTextCell(_ cellView: FFTableCellView,
                                   text: String,
                                   alignment: NSTextAlignment,
                                   color: NSColor) {
        guard let tf = cellView.textField else { return }
        tf.font = FFDesign.Text.sm
        tf.alignment = alignment
        tf.stringValue = text
        tf.textColor = color
    }

    // MARK: - Context Menu (in-app dialog, no NSOpenPanel/NSSavePanel)

    private func setupContextMenu() {
        // 统一由 FFPaneMenuBuilder 构建，target 为 actionsController（操作逻辑由控制器统一处理）
        let menu = FFPaneMenuBuilder.buildMenu(for: actionsController, isLeft: effectiveSide == .left, tagsSubmenu: tagsSubmenu)
        menu.delegate = actionsController
        tableView.menu = menu
    }

    // MARK: - Keyboard / External Entry（委托给 actionsController）

    /// 统一键盘入口（MainWindowController 全局 keyDown monitor 调用）：
    /// 委托给 actionsController 统一处理（QuickLook/重命名/删除，键位经 ShortcutCenter 读设置）。
    func handlePaneKey(_ event: NSEvent) -> Bool {
        return actionsController.handlePaneKey(event)
    }

    // 所有右键菜单 @objc action 方法（renameSelected / deleteSelected / createDirectory /
    // addToFavorites / showInfoMenu / duplicateScan / generateAITags / copyToOtherPane /
    // moveToOtherPane / openInOtherPane / addTagMenu）已迁移至 FFPaneActionsController。
    // 菜单 target 设为 actionsController，无需在此重复实现。

    /// AI 自动打标签入口（供 MainWindowController 侧边栏工具面板调用）
    public func triggerAITagGeneration() {
        actionsController.triggerAITagGeneration()
    }

    // MARK: - Drag Source

    /// 开始拖拽（在 tableView 的 mouseDown 中触发）
    @objc private func handleTableDrag() {
        // 任务 F10-8: 通过 displayRows 映射 selectedRow -> viewModel.files 下标
        guard let viewModel = viewModel,
              let selectedRow = tableView.selectedRow as Int?,
              selectedRow >= 0, selectedRow < displayRows.count else { return }
        let displayRow = displayRows[selectedRow]
        guard let entry = displayRow.entry(in: viewModel) else { return }
        let url = URL(fileURLWithPath: entry.path)

        let draggingItem = NSDraggingItem(pasteboardWriter: url as NSURL)
        draggingItem.setDraggingFrame(tableView.rect(ofRow: selectedRow), contents: nil)

        beginDraggingSession(with: [draggingItem], event: NSApp.currentEvent!, source: self)
    }

    // MARK: - 图标视觉尺寸（2026-11-26 归一化）

    /// 列表行图标槽位边长（pt）。文件夹、标准位置、文档图标共用这一个槽位，
    /// 保证同一列的视觉重心在同一垂线上。
    static let listIconSide: CGFloat = 16
    static let iconNameGap: CGFloat = 7

    /// 文档类 SF Symbol 的「可见高度」（pt）。比槽位小 2pt，用来抵消 SF Symbol
    /// 自身留白造成的视觉放大；实测 16pt 可见高与 18pt 槽位内的文件夹墨迹（13.75pt 高）
    /// 在行内看起来齐平，而按 18pt pointSize 直接画会明显偏大。
    static let listDocIconVisualHeight: CGFloat = 14

    // MARK: - Helpers

    var clickedEntry: FileEntry? {
        // 任务 F10-8: 通过 displayRows 映射 clickedRow -> viewModel.files 下标
        guard let viewModel = viewModel,
              let row = tableView.clickedRow as Int?,
              row >= 0, row < displayRows.count else { return nil }
        let displayRow = displayRows[row]
        return displayRow.entry(in: viewModel)
    }

    private func getSide() -> String {
        // 修复问题 2（右操作区 QuickLook 不可用根因）：此前用 identifier?.rawValue，
        // 但 identifier 在 setup 时尚未注入（MainWindowController 在 init 后才设），
        // 导致右面板 getSide() 也返回 "left"。改用已注入的 panelSide（line 619 设）。
        if let panelSide = panelSide {
            return panelSide == .right ? "right" : "left"
        }
        return identifier?.rawValue ?? "left"
    }

    // MARK: - 拖拽撤销辅助（无限撤销/重做闭环）

    /// 撤销"拖拽移动"：把文件移回源位置，并同步注册 redo（redoDragMove）。
    /// redoDragMove 处理器内又会注册反向 undo（= undoDragMove），从而形成无限撤销/重做闭环：
    /// 撤销→重做→撤销→重做…可无限进行。文件操作经 undoRedoQueue 串行化，排队在上一操作之后，避免竞态。
    func undoDragMove(pairs: [(src: String, dst: String)], counterpart: PaneViewModel?, actionName: String) {
        replayTransfer(FFMoveReplay(pairs), undo: true, counterpart: counterpart, actionName: actionName)
    }

    private func replayTransfer(_ replay: FFFileReplay, undo: Bool, counterpart: PaneViewModel?, actionName: String) {
        // Register synchronously with NSUndoManager; the serial queue owns the surviving pairs.
        undoManager?.registerUndo(withTarget: self) { [weak counterpart] owner in
            owner.replayTransfer(replay, undo: !undo, counterpart: counterpart, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
        MainWindowController.undoRedoQueue.async { [weak self, weak counterpart] in
            let failures = replay.perform(undo: undo)
            DispatchQueue.main.async {
                self?.viewModel?.refresh()
                counterpart?.refresh()
                if !failures.isEmpty {
                    FFGlassDialogHost.presentAlert(title: "部分项目已跳过或操作失败",
                                                   message: failures.prefix(4).joined(separator: "\n"))
                }
            }
        }
    }

    func undoDragCopy(pairs: [(src: String, dst: String)], receipts: FFCopyReceiptBox, counterpart: PaneViewModel?, actionName: String) {
        replayTransfer(FFCopyReplay(pairs, receipts: receipts), undo: true,
                       counterpart: counterpart, actionName: actionName)
    }

    private func showError(error: Error) {
        // Wave 4A · W4A-2.2：列表/网格的错误都是**单次操作失败**，
        // 用户要的是「知道失败了、原因是什么」，而不是被一个模态挡住不能继续选文件。
        FFGlassToast.show(kind: .error,
                                        title: "操作失败",
                                        message: error.localizedDescription,
                                        scope: .window)
    }

    // MARK: - C12: Inline Tag Pills（名称列双行标签药丸）

    /// 名称列 cell 双行标签药丸配置：
    /// - 名称列 cell 结构（双行）：
    ///   上行：[文件图标] [文件名]
    ///   下行：[标签药丸容器]（横向排列，最多 3 个药丸 + "+N"）
    /// - 无标签时药丸容器隐藏，行高保持基础单行高度（22/26/32，随密度档位，Wave4 Task 4）
    /// - 有标签时药丸容器显示在文件名下方，行高增加（42/48/56 随档位联动）
    /// - 药丸不响应左键点击（仅显示），右键可弹出移除标签菜单
    private func configureInlineTagPills(in cellView: NSTableCellView, entry: FileEntry) {
        guard let textField = cellView.textField else { return }
        // v0.6.9: 根据 showFileTags 设置决定是否显示标签药丸
        let showTags = Defaults[.showFileTags]
        let containerID = "inlineTagPillContainer"
        // 复用已存在的容器（cell 复用时避免重复创建）
        var pillContainer: NSStackView? = nil
        for sv in cellView.subviews {
            if let stack = sv as? NSStackView, stack.identifier?.rawValue == containerID {
                pillContainer = stack
                break
            }
        }
        // v0.6.9: 若关闭标签显示，隐藏药丸容器并返回
        if !showTags {
            pillContainer?.isHidden = true
            return
        }
        // **W6-0A.7**：已显示独立 `标签` 列时，名称列**不再重复渲染内联标签**。
        //
        // 旧实现两处都画：独立列一份、名称列内联再一份 —— 同一个标签在一行里出现两次，
        // 既占宽又容易让人以为「有两个标签」。
        if adaptiveColumns?.contains(.tags) == true {
            pillContainer?.isHidden = true
            return
        }
        if pillContainer == nil {
            // 双行布局：药丸容器位于文件名下方（而非右侧）
            let stack = NSStackView()
            stack.identifier = NSUserInterfaceItemIdentifier(containerID)
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = 4
            stack.translatesAutoresizingMaskIntoConstraints = false
            stack.setHuggingPriority(.defaultLow, for: .horizontal)
            stack.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            cellView.addSubview(stack)
            NSLayoutConstraint.activate([
                // 色点靠名称列右缘、垂直居中（需求 #11：单行 30pt，标签不撑高行）
                stack.trailingAnchor.constraint(equalTo: cellView.trailingAnchor, constant: -4),
                stack.centerYAnchor.constraint(equalTo: cellView.centerYAnchor),
                // 名称过长时先省略名称，色点不被挤压
                stack.leadingAnchor.constraint(greaterThanOrEqualTo: textField.trailingAnchor, constant: 6),
            ])
            pillContainer = stack
        }

        // 清除旧药丸
        pillContainer?.arrangedSubviews.forEach { $0.removeFromSuperview() }

        // 获取文件标签并填充药丸
        // 2026-10-20 #4：只读缓存（渲染路径不做 xattr I/O），预热完成后由通知触发刷新
        let tags = TagBridge.shared.cachedTags(path: entry.path)
        if tags.isEmpty {
            pillContainer?.isHidden = true
        } else {
            pillContainer?.isHidden = false
            // 最多显示 3 个药丸，超出显示 "+N"
            for tag in tags.prefix(4) {
                if let pill = makeTagPill(tag: tag) {
                    // 每个药丸独立右键菜单：右键任意位置 → "移除标签"（仅移除该文件的此标签）
                    let menu = NSMenu()
                    menu.autoenablesItems = false
                    let item = NSMenuItem(title: "移除标签", action: #selector(removeTagByNameFromPill(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = ["tagName": tag.name, "path": entry.path]
                    menu.addItem(item)
                    pill.menu = menu
                    pillContainer?.addArrangedSubview(pill)
                }
            }
            if tags.count > 4 {
                if let countPill = makeCountPill(count: tags.count - 4) {
                    pillContainer?.addArrangedSubview(countPill)
                }
            }
        }
    }

    /// 需求 #11：名称后最多 4 个 6pt 色点（不再用药丸，也不撑高行）
    private func makeTagPill(tag: Tag) -> NSView? { FFTagChipView(tag: tag) }

    /// 超出 4 个时右侧的 "+N"（11pt secondary，不占行高）
    private func makeCountPill(count: Int) -> NSView? {
        let label = NSTextField(labelWithString: "+\(count)")
        label.font = FFDesign.Text.xs
        label.textColor = NSColor.secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    /// 任务 F10-8 / F11-5: 创建分组标题行的 cell。
    ///
    /// 任务 F11-5 重叠 bug 修复：标题文字（分组名 + 计数）完全由 FFSectionHeaderRowView.draw()
    /// 统一绘制，cell 仅作为 NSTableView 列填充的透明占位（避免列错位），不显示任何文本。
    /// 此前 cell 内的 NSTextField 与 rowView.draw 同时绘制标题，造成重影（问题14）。
    private func makeSectionHeaderCell(tableView: NSTableView, tableColumn: NSTableColumn?, key: String) -> NSView? {
        let cellView = tableView.makeView(withIdentifier: sectionHeaderCellID, owner: self) as? NSTableCellView
            ?? NSTableCellView()
        cellView.identifier = sectionHeaderCellID
        cellView.wantsLayer = true
        cellView.layer?.backgroundColor = NSColor.clear.cgColor
        // 透明占位：不添加 textField，不清空已存在的 textField（复用时可能残留旧 cellView，
        // 但 makeView(withIdentifier:) 在我们未设置 textField 的前提下不会创建文本视图）。
        // 显式置空以防复用残留导致重影。
        cellView.textField?.stringValue = ""
        return cellView
    }

    private var renderedRoot = ""
    public func reloadData() {
        defer { (window?.windowController as? MainWindowController)?.restoreVisibleAnchors() }
        let signpost = FFPerf.begin("Render.list")
        defer { FFPerf.end("Render.list", signpost) }
        // T09（Plan 07）：切目录立刻取消本面板全部在途的目录大小计算。
        // 不取消的话，旧目录的递归统计会继续吃磁盘 IO，而新目录的请求排在它们后面。
        // 只读 path 与一个 Set，不碰任何布局，因此放在 reloadData 最前面是安全的。
        let currentDir = viewModel?.currentPath ?? ""
        if currentDir != lastFolderSizePath {
            lastFolderSizePath = currentDir
            cancelFolderSizeRequests()
        }
        if actionsController.isRenaming {
            FFDebug.log("[RENAME-DIAG] reloadData: WARN 被调用但 isRenaming=true！调用栈：")
            FFDebug.log("[RENAME-DIAG] reloadData: \(Thread.callStackSymbols.prefix(5).joined(separator: "\n"))")
        }
        // Wave3 Task 1/2: reload 后行视图全部重建，Drop 高亮与驻留计时一并复位
        clearDragVisualState()
        // 任务 F10-8: 重建分组显示行映射后再 reload tableView
        rebuildDisplayRows()
        // 活体验收缺陷修复（列表重复行）：reloadData 已按「当前完整 state」全量重建
        // displayRows，追加检测基准必须随之同步——否则 viewModel didSet / 外部 reloadData
        // 把 displayRows 重建到 N 行后 lastFilesCount 仍是旧值（如 0），下一个 state 发射
        // 会被 sink 的 needReload 判为「数量增加」且满足 isAppendOnly（排序/分组未变），
        // 走 appendDisplayRows 把整表再拼一遍（实测：9 项列表显示 18 行、9 条目恰好重复两遍，
        // 而状态栏仍按 state.files 显示「9 项」）。
        syncTrackersWithCurrentState()
        // Bug 9 修复：reloadData 可能引起 selectionDidChange 回调（行被清空/重建），
        // 若不抑制则会触发 viewModel.state.selectedFiles 变更 -> @Published 发射 ->
        // 上游 sink 再次 reloadData，形成循环。设置标志位并在下一 runloop 复位，
        // 既能覆盖同步触发的回调，也能覆盖同 runloop 内异步派发的回调。
        isReloading = true
        let origin = scrollView.contentView.bounds.origin
        let sameRoot = !currentDir.isEmpty && currentDir == renderedRoot
        renderedRoot = currentDir
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            tableView.reloadData()
            if sameRoot && origin != .zero {
                let clip = scrollView.contentView
                clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
                scrollView.reflectScrolledClipView(clip)
            }
        }
        // 任务 F10-8: 分组渲染后恢复选中行的显示（基于 viewModel.state.selectedFiles 的路径）
        restoreSelectionFromViewModel()
        // 任务 F11-5: 数据变更后刷新粘性标题（分组维度/内容可能变化）
        updateStickyHeader()
        DispatchQueue.main.async { [weak self] in
            self?.isReloading = false
            // reload 后行视图坐标可能尚未更新，下一 runloop 再刷新一次粘性标题
            self?.updateStickyHeader()
            // T00b（Plan 07）：下一次 runloop 再补报一次滚动度量 ——
            // reload 后行数/内容变了，滚动空间随之变化（删文件、拉大窗口都会让滚动条消失），
            // 卡头若停在上一个目录的 36pt 紧凑态就再也唤不回来。
            // 为什么再嵌一层 async：本次 reload 的布局还没落定，同一轮里读 clipView 拿到的是旧几何；
            // 也不能在这里调 layoutSubtreeIfNeeded（测试里无 window，会强制一次同步布局，
            // 打断 appendDisplayRows 的既有时序）。
            DispatchQueue.main.async { [weak self] in
                self?.reportVerticalScrollOffset()
            }
        }
    }

    /// 活体验收缺陷修复（列表重复行）：把追加检测基准同步为当前 state。
    /// reloadData 走全量重建，displayRows 与「当前完整 state.files」严格一一对应，
    /// 因此 lastFilesCount / 分组 / 排序基准必须取当前值——sink 的下一个发射只需
    /// 关心「之后的真实变化」。didSet 重绑订阅与外部 reloadData 均经由此方法对齐。
    private func syncTrackersWithCurrentState() {
        guard let viewModel = viewModel else {
            lastFilesCount = -1
            currentGroupBy = "none"
            currentSortField = .name
            currentSortAscending = true
            return
        }
        lastFilesCount = viewModel.state.files.count
        currentGroupBy = viewModel.state.groupBy
        currentSortField = viewModel.state.sortField
        currentSortAscending = viewModel.state.sortAscending
    }

    /// 当前表格实际显示的行数（internal 只读，供单元测试断言「无重复行」）。
    var numberOfDisplayedRows: Int {
        return tableView?.numberOfRows ?? 0
    }

    /// 任务 F11-5: 更新粘性分组标题（仿访达）。
    ///
    /// 算法：根据 clipView 当前可见区域的顶部 Y（document 坐标系），找到该位置所属的分组
    /// （向上回溯最近的 header 行）。若顶部正好压在某个 header 行的可见区域内，则让粘性标题
    /// "贴住"该 header 行顶部（视差上推），实现下一分组顶上来时粘性标题被平滑顶替的访达效果。
    /// groupBy == "none" 时隐藏粘性标题。
    private func updateStickyHeader() {
        guard let tableView = tableView, let viewModel = viewModel else { return }
        // 分组关闭：隐藏粘性标题
        guard viewModel.state.groupBy != "none" else {
            stickyHeader?.isHidden = true
            return
        }
        guard !displayRows.isEmpty else {
            stickyHeader?.isHidden = true
            return
        }

        let clipView = scrollView.contentView
        // clipView 的 bounds.origin.y 是 document 坐标系下可见区域顶部的 Y（NSTableView isFlipped=true）
        let visibleTopY = clipView.bounds.origin.y

        // 定位可见区域顶部落在哪一行
        guard visibleTopY >= 0,
              let topRow = tableView.row(at: NSPoint(x: 0, y: visibleTopY + 1)) as Int?,
              topRow >= 0, topRow < displayRows.count else {
            // 顶部点未命中任何行（如表格尚未布局完成或行高未就绪）：保守隐藏，避免显示错误分组
            stickyHeader?.isHidden = true
            return
        }

        // 从 topRow 向上找最近的 header 行（当前所属分组）
        var headerRow = topRow
        while headerRow > 0 && !displayRows[headerRow].isHeader {
            headerRow -= 1
        }
        guard displayRows[headerRow].isHeader else {
            stickyHeader?.isHidden = true
            return
        }

        // 当前粘性分组信息
        let currentKey = displayRows[headerRow].key
        let currentCount = sectionCount(forKey: currentKey)

        // 判断当前 header 行是否已被顶部完全裁切：
        // - 若 header 仍有部分处于可见区顶部（headerBottomInDoc > visibleTopY 且 headerTopInDoc <= visibleTopY），
        //   则隐藏粘性标题，让行内标题显示（避免重影）；
        // - 若 header 已完全滚出顶部（headerBottomInDoc <= visibleTopY），显示粘性标题。
        let headerRect = tableView.rect(ofRow: headerRow)
        let headerTopInDoc = headerRect.origin.y
        let headerBottomInDoc = headerTopInDoc + headerRect.height

        if headerBottomInDoc > visibleTopY && headerTopInDoc <= visibleTopY {
            // header 仍部分可见：隐藏粘性标题，让行内标题显示
            stickyHeader?.isHidden = true
            return
        }
        // header 已完全滚出顶部：显示粘性标题
        applySticky(title: currentKey, count: currentCount)
        let next = displayRows[(topRow + 1)...].firstIndex { $0.isHeader }
        let gap = next.map { tableView.rect(ofRow: $0).minY - visibleTopY } ?? 24
        stickyHeader?.layer?.setAffineTransform(CGAffineTransform(translationX: 0, y: min(0, gap - 24)))
    }

    /// 取指定分组键的文件数量
    private func sectionCount(forKey key: String) -> Int {
        return viewModel?.groupedFiles.first(where: { $0.key == key })?.entries.count ?? 0
    }

    /// 应用粘性标题内容（统一入口，便于未来扩展）
    private func attachGroup(to view: NSView, key: String) {
        guard let vm = viewModel else { return }
        FFGroupHitView.attach(to: view, model: vm, key: key, toggle: { [weak self] in
            self?.toggleGroupCollapse(key: key)
        }, select: { [weak self] entries in
            guard let self else { return }
            self.tableView.deselectAll(nil)
            self.viewModel?.state.selectedFiles = entries
            self.restoreSelectionFromViewModel()
            self.onSelectionChanged?(entries)
        })
    }

    private func applySticky(title: String, count: Int) {
        guard let sticky = stickyHeader else { return }
        sticky.configure(title: (collapsedGroupKeys.contains(title) ? "▸  " : "▾  ") + title, count: count)
        attachGroup(to: sticky, key: title)
        sticky.needsDisplay = true
    }

    /// 任务 F10-8: 根据 viewModel.state.selectedFiles 恢复 tableView 的选中行。
    /// 分组渲染后行号与 viewModel.files 下标不再一一对应，reload 会清空选中，
    /// 需通过路径匹配找到对应的显示行号并重新选中。
    func selectDisplayedFiles() {
        if let pane = millerPanes.first(where: { ($0.window?.firstResponder as? NSView)?.isDescendant(of: $0) == true }) ?? millerPanes.first {
            pane.selectDisplayedFiles()
            return
        }
        guard let viewModel else { return }
        let rows = IndexSet(displayRows.indices.filter { !displayRows[$0].isHeader })
        let files = rows.compactMap { displayRows[$0].entry(in: viewModel) }
        let prior = isReloading
        isReloading = true
        tableView.selectRowIndexes(rows, byExtendingSelection: false)
        isReloading = prior
        viewModel.state.selectedFiles = files
        onSelectionChanged?(files)
        tableView.needsDisplay = true
    }

    private func restoreSelectionFromViewModel() {
        guard let viewModel = viewModel else { return }
        let selectedPaths = Set(viewModel.state.selectedFiles.map { $0.path })
        guard !selectedPaths.isEmpty else { return }
        var indices: [Int] = []
        for (rowNum, row) in displayRows.enumerated() where !row.isHeader {
            if let entry = row.entry(in: viewModel), selectedPaths.contains(entry.path) {
                indices.append(rowNum)
            }
        }
        if !indices.isEmpty {
            // 使用 IndexSet 选中多行（不触发 selectionDidChange 循环：isReloading 仍为 true）
            tableView?.selectRowIndexes(IndexSet(indices), byExtendingSelection: false)
        }
    }

    // MARK: - Layout

    // 任务 F7: 显式同步 appearance，确保选中色解析正确（v0.6.5）
    // FileListView 是 NSView（非 NSViewController），无 viewDidLayout；改用 layout()。
    // layout() 在布局变更时被频繁调用，appearance 赋值是轻量指针赋值，开销可忽略。
    public override func layout() {
        super.layout()
        tableView.appearance = NSApp.appearance
        layoutDirectoryColumns()
        // 任务 F11-5: 布局变化（列宽/窗口尺寸）后刷新粘性标题宽度与位置
        updateStickyHeader()
        // 2026-10-20 #3：列宽要在布局稳定后才算得准，且改列会再触发布局
        // —— 用异步 + 标志位断开递归。
        // 2026-10-20 第七轮：只有宽度真正变化才重算；插入线/拖动不再触发列重建。
        guard !isApplyingColumnFit,
              FFColumnFitPolicy.shouldFit(previousWidth: lastColumnFitWidth,
                                          currentWidth: bounds.width) else { return }
        lastColumnFitWidth = bounds.width
        isApplyingColumnFit = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isApplyingColumnFit = false
            self.applyColumnFit()
        }
    }

    /// Q00 P0-3（2026-12-03 用户裁定·底部灰白断层带）：按「是否在卡片里」决定表格底色。
    ///
    /// 卡片流接管时整块列表被搬进卡片纸面，此时表格必须透明（纸面才是底色）；
    /// 非接管态（旧分栏骨架）仍要铺 `operationAreaBackground`，否则选中蓝失去承载底。
    private func applyCardSurfaceBackground() {
        tableView.backgroundColor = FFCardSurfaceContext.isInsideCard(self)
            ? .clear
            : FFDesign.operationAreaBackground
    }

    /// 搬进/搬出卡片时立刻重算底色 —— 换绑不会触发表格自己的外观回调，
    /// 不在这里补一刀，卡片正文会保留上一轮的 #F5F5F5 死值。
    public override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        applyCardSurfaceBackground()
        tableView.headerView?.needsDisplay = true
    }

    /// 任务 F7: 供外部（MainWindowController 主题监听）显式刷新 appearance（v0.6.5）
    /// 任务 F11-1: 同时刷新 tableView 实体背景色（日间/夜间切换，v0.6.7）
    public func refreshAppearance() {
        tableView.appearance = NSApp.appearance
        // 列头条的主题跟随在 FFPillHeaderView.draw 里做（见该类注释）。
        // 这里不再改 headerView.appearance：反证实测它会把整块卡头也带成深色。
        tableView.headerView?.needsDisplay = true
        // 任务 F11-1: 主题切换时同步刷新 tableView 实体背景色
        // T01（2026-11-26）：令牌已改为动态 NSColor provider，按**当前外观**解析，
        // 这里显式按视图有效外观再解析一次，确保切主题后 layer 立即跟上。
        // 动态 NSColor provider 会按控件当前外观自行解析，直接赋值即可（不要 .cgColor 拍快照）。
        applyCardSurfaceBackground()
        // 任务 F11-5: 主题切换时刷新粘性标题重绘（语义色自动解析，需触发 needsDisplay）
        stickyHeader?.needsDisplay = true
        updateStickyHeader()
    }

    /// T01（2026-11-26）：外观变化时重刷实体底色与列头。
    /// 此前**没有**这个覆写——动态色自己不会推动 NSTableView 重绘，
    /// 冷启动浅色后切深色时，列表正文会停在 #F5F5F5 的旧像素上。
    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    // MARK: - Double Click

    @objc private func handleDoubleClick() {
        // 任务 F10-8: 通过 displayRows 映射 clickedRow -> viewModel.files 下标
        guard let viewModel = viewModel,
              let row = tableView.clickedRow as Int?,
              row >= 0, row < displayRows.count else { return }
        let displayRow = displayRows[row]
        guard let entry = displayRow.entry(in: viewModel) else { return }
        onDoubleClick?(entry)
    }
}

// MARK: - NSTableViewDataSource

extension FileListView: NSTableViewDataSource {
    public func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                          willBeginAt point: NSPoint, forRowIndexes rows: IndexSet) {
        FFDirectoryDrag.style(session, source: tableView, entries: rows.compactMap { displayRows.indices.contains($0) ? displayRows[$0].entry(in: viewModel) : nil })
        FFWorkspaceCardView.fileDrag(in: window, active: true)
    }

    public func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                          endedAt point: NSPoint, operation: NSDragOperation) {
        FFWorkspaceCardView.fileDrag(in: window, active: false)
        endDragSession()
        if operation.contains(.move) || operation.contains(.delete) { viewModel?.refresh() }
    }

    public func numberOfRows(in tableView: NSTableView) -> Int {
        // 任务 F10-8: 返回显示行数（含分组标题行）
        return displayRows.count
    }

    public func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let descriptor = tableView.sortDescriptors.first,
              let viewModel = viewModel else { return }
        let key = descriptor.key ?? "name"
        let field: SortField
        switch key {
        case "name": field = .name
        case "modifiedAt": field = .modifiedAt
        case "type": field = .type
        case "size": field = .size
        default:
            // 占位 key（用户关掉了大小/类型列时产生）不能回落成 .name，
            // 否则排序会被悄悄改掉——直接忽略。
            return
        }
        // G3: 显式 reloadData 删除——setSortField → applySort → state.files @Published
        // sink 已触发 reloadData，保留此处会每次排序双重全量 reload。
        viewModel.setSortField(field, ascending: descriptor.ascending)
    }
}

// MARK: - NSTableViewDelegate

extension FileListView: NSTableViewDelegate {
    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        // 任务 F10-8: 分组标题行单独渲染
        guard row < displayRows.count else { return nil }
        let displayRow = displayRows[row]

        if displayRow.isHeader {
            // 分组标题行：仅名称列渲染标题文本（跨列视觉效果由 rowView 背景实现）
            // 其他列返回空 cell，保持列对齐
            return makeSectionHeaderCell(tableView: tableView, tableColumn: tableColumn, key: displayRow.key)
        }

        guard let viewModel, let entry = displayRow.entry(in: viewModel) else { return nil }

        let cellID = NSUserInterfaceItemIdentifier(tableColumn?.identifier.rawValue ?? "")
        // 使用 FFTableCellView：背景保持透明（.clear），让 NSTableRowView 的标准
        // drawSelection 选中绘制可见。cellView 自身不参与选中绘制。
        let cellView = tableView.makeView(withIdentifier: cellID, owner: self) as? FFTableCellView
            ?? FFTableCellView()
        cellView.identifier = cellID
        cellView.wantsLayer = true
        cellView.layer?.backgroundColor = NSColor.clear.cgColor

        // Ensure text field exists (NSTableCellView handles layout)
        if cellView.textField == nil {
            let tf = NSTextField(labelWithString: "")
            tf.font = FFDesign.Font.system(12)
            tf.lineBreakMode = .byTruncatingTail
            // 任务 F5: 文件名截断不换行，不挤压药丸
            tf.cell?.truncatesLastVisibleLine = true
            tf.cell?.wraps = false
            tf.translatesAutoresizingMaskIntoConstraints = false
            cellView.addSubview(tf)
            cellView.textField = tf
            let end = tf.trailingAnchor.constraint(equalTo: cellView.trailingAnchor, constant: columnParent == nil ? -4 : -22)
            if tableColumn?.identifier.rawValue == "name" {
                // 内联标签出现时让出空间，标签压缩阻力高于文件名填满列的偏好。
                end.priority = NSLayoutConstraint.Priority(749)
                tf.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(748), for: .horizontal)
            }
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: cellView.leadingAnchor, constant: 4),
                end,
                tf.centerYAnchor.constraint(equalTo: cellView.centerYAnchor),
            ])
        }

        switch tableColumn?.identifier.rawValue {
        case "name":
            // v0.6.9: 根据 showFileExtensions 设置决定是否显示文件后缀
            let showExtensions = viewModel.state.directory.showExtensions
            let displayName = showExtensions ? entry.name : entry.displayName
            cellView.textField?.stringValue = displayName
            cellView.textField?.toolTip = entry.name
            cellView.toolTip = entry.name
            // T13: 无障碍标签：文件名 + 类型 + 大小（VoiceOver 可读）
            cellView.setAccessibilityLabel(FileEntryAccessibility.label(for: entry))
            // v0.7.4 决定性诊断：打印实际渲染到 cell 的文件名（仅 row 0 和包含改名关键词时）
            if row < 3 || entry.name.contains("logo") || entry.name.contains("测试") {
                FFDebug.log("[RENDER-DIAG] viewFor row=\(row) entry.name=\(entry.name) displayAs=\(displayName) path=\(entry.path)")
            }
            // 隐藏文件灰色，系统保护文件红色
            if entry.isSystemProtected {
                cellView.textField?.textColor = NSColor.systemRed

            } else {
                cellView.textField?.textColor = NSColor.labelColor
            }
            // 使用 Auto Layout 约束布局 imageView，避免手动 frame 冲突
            // 双行布局：图标和文件名在上方行，标签药丸在下方行
            if cellView.imageView == nil {
                let iv = FFDirectoryImageView()
                iv.imageScaling = .scaleProportionallyDown
                iv.translatesAutoresizingMaskIntoConstraints = false
                cellView.imageView = iv
                cellView.addSubview(iv)
                // 任务 F11-5: 基础 leading constant 4，分组开启时由下方缩进逻辑动态调整。
                // 保存约束引用到 cellView，便于复用时按分组状态调整 constant。
                let leadingC = iv.leadingAnchor.constraint(equalTo: cellView.leadingAnchor, constant: 4)
                NSLayoutConstraint.activate([
                    leadingC,
                    // 2026-10-20 #10：图标与文字共用行中线（不再是顶部对齐）。
                    // 顶部对齐只在 26pt 行高下恰好等于居中，换密度档位就偏了。
                    iv.centerYAnchor.constraint(equalTo: cellView.centerYAnchor),
                    iv.widthAnchor.constraint(equalToConstant: FileListView.listIconSide),
                    iv.heightAnchor.constraint(equalToConstant: FileListView.listIconSide),
                ])
                cellView.nameLeadingConstraint = leadingC
                // 更新 textField 的 leading 和垂直约束
                if let tf = cellView.textField {
                    // 移除旧的 leading 和 centerY 约束，改为双行布局
                    cellView.removeConstraints(cellView.constraints.filter {
                        $0.firstItem === tf && ($0.firstAttribute == .leading
                                                 || $0.firstAttribute == .centerY
                                                 || $0.firstAttribute == .top)
                    })
                    tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: FileListView.iconNameGap).isActive = true
                    // 2026-10-20 #10：文字与图标共用同一条水平中线
                    tf.centerYAnchor.constraint(equalTo: cellView.centerYAnchor).isActive = true
                }
            }
            // 任务 F11-5: 分组内文件缩进（仿访达）。
            // groupBy != "none" 时文件行图标整体右移 16pt，对齐访达分组内文件的缩进层级。
            // groupBy == "none" 时恢复无缩进（base constant 4），保证非分组视图不受影响。
            let isGrouped = (viewModel.state.groupBy != "none")
            let base: CGFloat = isGrouped ? 20 : 4
            let depth = min(displayRow.depth, max(0, Int(((tableColumn?.width ?? 160) - 116) / 18)))
            cellView.nameLeadingConstraint?.constant = base + (columnParent == nil ? 24 : 0) + CGFloat(depth) * 18
            cellView.guideDepth = depth
            cellView.guideOrigin = base + 9
            cellView.needsDisplay = true
            if columnParent != nil {
                if cellView.columnArrow == nil {
                    let arrow = NSImageView()
                    arrow.image = FFIcon.template(.chevronRight, size: 10)
                    arrow.contentTintColor = .secondaryLabelColor
                    arrow.translatesAutoresizingMaskIntoConstraints = false
                    cellView.addSubview(arrow)
                    arrow.trailingAnchor.constraint(equalTo: cellView.trailingAnchor, constant: -6).isActive = true
                    arrow.centerYAnchor.constraint(equalTo: cellView.centerYAnchor).isActive = true
                    cellView.columnArrow = arrow
                }
                cellView.columnArrow?.isHidden = !entry.isDirectory || entry.isSymlink || entry.fileExtension == "app"
            }
            let expandable = columnParent == nil && entry.isDirectory && !entry.isSymlink && entry.fileExtension != "app"
            cellView.disclosure?.isHidden = !expandable
            if expandable, let iv = cellView.imageView {
                let button: NSButton
                if let existing = cellView.disclosure {
                    button = existing
                } else {
                    button = NSButton(title: "", target: self, action: #selector(toggleBranch(_:)))
                    button.translatesAutoresizingMaskIntoConstraints = false
                    button.isBordered = false
                    button.imagePosition = .imageOnly
                    button.contentTintColor = .secondaryLabelColor
                    cellView.addSubview(button)
                    NSLayoutConstraint.activate([
                        button.trailingAnchor.constraint(equalTo: iv.leadingAnchor, constant: -4),
                        button.centerYAnchor.constraint(equalTo: iv.centerYAnchor),
                        button.widthAnchor.constraint(equalToConstant: 20),
                        button.heightAnchor.constraint(equalToConstant: 22)
                    ])
                    cellView.disclosure = button
                }
                let open = expandedFolders.contains(entry.path) || temporaryFolders.contains(entry.path)
                button.identifier = NSUserInterfaceItemIdentifier(entry.path)
                button.image = FFIcon.image(open ? .chevronDown : .chevronRight, size: 12, color: .secondaryLabelColor)
                let label = (open ? "收起" : "展开") + entry.name
                button.toolTip = treeErrors[entry.path] ?? label
                button.setAccessibilityLabel(label)
            }

            // 任务 F11-7: 卡顿修复 - NSWorkspace.shared.icon 异步化 + 应用层缓存。
            // 原实现每次 viewFor 都在主线程同步调用 NSWorkspace.shared.icon(forFile:)，
            // 大目录（数百文件）下叠加 LaunchServices 同步查询造成明显卡顿。
            // 现改为：
            // 1) 先查应用层缓存（workspaceIconCache），命中则同步显示（O(1) 内存查找）
            // 2) 未命中先显示通用占位图标（folder/doc），再后台异步获取真实图标
            // 3) 回调主线程更新 imageView，校验 cell 仍显示同一文件（复用安全）
            // 目录用 folder 占位，文件用 doc 占位（与 FileGridView 一致）
            // 2026-11-26：图标统一到 18pt 槽位，但"可见高度"分两档——
            // 文件夹/标准位置图标按墨迹盒铺满 18pt，文档类 SF Symbol 按 16pt 可见高居中，
            // 保证同一列里文件与文件夹的视觉重心一致（原先两者 pointSize 相同、
            // 实际墨迹高差 1.4pt，且宽高比不同，看起来文件偏小）。
            let iconPointSize: CGFloat = FileListView.listIconSide
            let path = entry.path
            // 先更新 iconPath 标记并复位缩略图标志（cell 重新绑定文件）
            cellView.iconPath = path
            cellView.didReceiveThumbnail = false
            if let cached = ThumbnailManager.shared.cachedWorkspaceIcon(for: path, pointSize: iconPointSize, directoryCard: true) {
                cellView.imageView?.image = cached
            } else {
                cellView.imageView?.image = FFIcon.directoryArtwork(folder: entry.isDirectory, side: iconPointSize, filled: false)
                // 后台异步获取真实工作区图标
                ThumbnailManager.shared.fetchWorkspaceIcon(for: path, pointSize: iconPointSize, directoryCard: true) { [weak cellView] image in
                    guard let image = image else { return }
                    // 校验 cell 仍显示同一文件（含目录，复用安全，避免旧请求覆盖新 cell）
                    guard let cell = cellView, cell.iconPath == path else { return }
                    // 缩略图优先级更高：若缩略图已返回则不覆盖（避免用工作区图标盖掉缩略图）
                    guard !cell.didReceiveThumbnail else { return }
                    cell.imageView?.image = image
                }
            }

            // 任务 F8: 缩略图加载层修复（v0.6.5）
            // 1) 取消该 cell 上一次的缩略图请求（避免旧请求覆盖新 cell）
            // 2) 回调校验改为完整路径（避免同名文件误覆盖）
            // 3) 先显示文件类型图标作为占位，缩略图返回后再替换
            // 注意：路径校验用 cellView.currentFilePath 而非 cellView.identifier，
            // 因为 identifier 被 NSTableView 的复用机制依赖（见 makeView(withIdentifier:)）。
            // 纯文本用纸面，应用保留原图；含图文内容的文件继续请求真实缩略图。
            if !entry.isDirectory, FFListTextDocumentIconPolicy.iconName(forPath: path) != nil || entry.fileExtension.lowercased() == "app" {
                cellView.currentFilePath = nil
            } else if !entry.isDirectory {
                let path = entry.path
                // 取消旧请求（用 cell 的 currentFilePath 记录上一次路径）
                if let oldPath = cellView.currentFilePath, oldPath != path {
                    ThumbnailManager.shared.cancelGeneration(for: oldPath)
                }
                // 更新 cell 的当前路径标记
                cellView.currentFilePath = path

                // ThumbnailManager 的 completion 已在主线程回调，
                // 此处无需再包 DispatchQueue.main.async。
                ThumbnailManager.shared.generateThumbnail(path: path, size: CGSize(width: 32, height: 32)) { [weak cellView] image in
                    guard let image = image else { return }
                    // 校验 cell 仍显示同一文件（用完整路径而非文件名）
                    guard let cell = cellView,
                          cell.currentFilePath == path else { return }
                    // 任务 F11-7: 标记已收到缩略图，阻止后续工作区图标回调覆盖
                    cell.didReceiveThumbnail = true
                    cell.imageView?.image = image
                }
            } else {
                // 目录不加载缩略图：workspaceIcon 已在上方设置（文件夹图标），
                // 此处仅清除路径标记，避免旧回调误覆盖目录图标。
                cellView.currentFilePath = nil
            }

            // C12: 内联标签药丸容器（位于文件名右侧、cell 右侧）
            // 名称列 cell 结构：[文件图标] [文件名] [标签药丸容器]
            configureInlineTagPills(in: cellView, entry: entry)

        case "kind":
            configureTextCell(cellView, text: entry.kindDescription, alignment: .left,
                              color: metaColor(entry))

        case "size":
            // T09（Plan 07）· 目录大小默认显示 `--`，开关打开后才后台异步算。
            //
            // 为什么必须默认关：递归统计十万级文件的目录会让列表翻页直接卡死。
            // 打开后先查缓存（命中即显示真值），未命中先显示 `--` 并异步请求，
            // 回调回来时**先校验列表里仍含该路径**再局部刷新该行 —— 否则切目录的瞬间
            // 迟到的回调会把新目录的行刷成旧目录的大小。
            if entry.isDirectory {
                configureTextCell(cellView, text: directorySizeText(for: entry),
                                  alignment: .right, color: metaColor(entry))
            } else {
                configureTextCell(cellView, text: entry.formattedSize, alignment: .right,
                                  color: metaColor(entry))
            }

        case "modified":
            let text = combinesSizeAndDate
                ? "\(entry.formattedSize) · \(entry.formattedListModificationDate)"
                : entry.formattedListModificationDate
            configureTextCell(cellView, text: text, alignment: .left,
                              color: metaColor(entry))

        case "created":
            configureTextCell(cellView, text: entry.formattedCreationDate, alignment: .left,
                              color: metaColor(entry))

        case "tags":
            // 标签列：色点用「●」+ 名称，多个标签以「、」分隔；无标签显示空
            // P9：标签列同样只读缓存。
            let tags = TagBridge.shared.cachedTags(path: entry.path)
            configureTextCell(cellView,
                              text: tags.map { $0.name }.joined(separator: "、"),
                              alignment: .left,
                              color: metaColor(entry))

        case "comment":
            // 说明列：走 Spotlight 元数据（有缓存先显示，未命中异步补）
            if let cached = FFFinderCommentCache.shared.cachedComment(for: entry.path) {
                configureTextCell(cellView, text: cached, alignment: .left, color: metaColor(entry))
            } else {
                configureTextCell(cellView, text: "—", alignment: .left,
                                  color: NSColor.tertiaryLabelColor)
                let path = entry.path
                FFFinderCommentCache.shared.fetchComment(for: path) { [weak self, weak cellView] comment in
                    guard let self, let comment, let cellView,
                          cellView.textField?.stringValue == "—" else { return }
                    // 复用安全：只有仍显示该文件时才刷新（用 iconPath 作为绑定标记）
                    guard cellView.iconPath == nil || cellView.iconPath == path else { return }
                    self.configureTextCell(cellView, text: comment, alignment: .left,
                                           color: self.metaColor(entry))
                }
            }

        default:
            break
        }

        return cellView
    }

    public func tableView(_ tableView: NSTableView, shouldReorderColumn column: Int, toColumn newColumn: Int) -> Bool {
        column > 0 && newColumn > 0
    }

    public func tableViewColumnDidMove(_ notification: Notification) {
        guard let table = notification.object as? NSTableView, table === tableView,
              table.tableColumns.first?.identifier.rawValue == "name" else { return }
        let order = table.tableColumns.map { $0.identifier.rawValue }
        if order != viewModel?.state.directory.orderedColumns.map({ $0.rawValue }) {
            viewModel?.changeDirectory(.init(columnOrder: order))
        }
    }

    public func tableView(_ tableView: NSTableView, sizeToFitWidthOfColumn column: Int) -> CGFloat {
        guard tableView.tableColumns.indices.contains(column) else { return 100 }
        let col = tableView.tableColumns[column]
        var width: CGFloat = 70
        for row in displayRows.prefix(2000) {
            guard let entry = row.entry(in: viewModel) else { continue }
            let title: String
            switch col.identifier.rawValue {
            case "name": title = entry.name
            case "kind": title = entry.kindDescription
            case "size": title = ByteCountFormatter.string(fromByteCount: Int64(clamping: entry.size), countStyle: .file)
            case "comment": title = FFFinderCommentCache.shared.cachedComment(for: entry.path) ?? ""
            case "tags": title = entry.tags.map { $0.name }.joined(separator: " ")
            default: title = "2026年12月26日 12:00"
            }
            let padding: CGFloat = column == 0 ? 68 + CGFloat(row.depth) * 18 : 22
            width = max(width, (title as NSString).size(withAttributes: [.font: FFDesign.Font.system(12)]).width + padding)
        }
        return min(col.maxWidth, max(col.minWidth, min(ceil(width), column == 0 ? tableView.visibleRect.width * 0.62 : col.maxWidth)))
    }

    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        // 任务 F10-8 / F11-5: 分组标题行高度 24（仿访达，留出标题+计数徽章+底部分隔线空间）
        // 需求 #11：标签改为名称后的色点，不再撑高行——所有文件行统一走密度档位（26/30/36）
        guard displayRows.indices.contains(row) else { return tableView.rowHeight }
        let displayRow = displayRows[row]
        if displayRow.isHeader { return 24 }
        return tableView.rowHeight
    }

    private func updateRowHeight() {
        let height: CGFloat
        if let vm = viewModel, !vm.state.path.isEmpty, vm.state.smartFolder == nil {
            height = CGFloat(vm.state.rowDensity.rowHeight)
        } else {
            height = FFListDensity.current.rowHeight(isSinglePane: isSinglePaneMode)
        }
        guard tableView.rowHeight != height else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            tableView.rowHeight = height
            tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<tableView.numberOfRows))
        }
    }

    // MARK: - Wave4 Task 4: 列表密度切换

    /// 设置页（或将来其他入口）切换密度后：重读档位并整表刷新行高
    @objc private func listDensityDidChange() {
        if let vm = viewModel, !vm.state.path.isEmpty, vm.state.smartFolder == nil,
           let store = vm.directoryPreferenceStore {
            let density = store.resolvedConfig(for: vm.state.path).rowDensity
            if vm.state.rowDensity != density { vm.state.rowDensity = density }
        }
        updateRowHeight()
        reloadData()
    }

    /// 单/双栏模式由控制器同步；行高按确认稿取 40（单）或 34（双）。
    func setSinglePaneMode(_ single: Bool) {
        guard isSinglePaneMode != single else { return }
        isSinglePaneMode = single
        syncColumnBrowser()
        updateRowHeight()
        reloadData()
        DispatchQueue.main.async { [weak self] in self?.applyColumnFit() }
    }

    /// 返回自定义 FFTableRowView。标准 NSTableRowView.drawSelection 已能正确绘制
    /// 选中高亮（key window + firstResponder 时为强调蓝色），FFTableRowView 当前
    /// 仅作为扩展点保留（如将来添加 hover 效果），不覆盖任何绘制方法。
    /// 任务 F10-8: 分组标题行返回 FFSectionHeaderRowView（绘制浅灰背景 + 标题）。

    /// Wave 3 · W3-2.1：按「焦点 / 选中」刷新该行名称列的字重。
    ///
    /// 规则（SSOT 终稿）：非焦点但**选中**的行，名称加粗（`.baseEmphasis`）；
    /// 其余一律常规。焦点行不加粗 —— 它有强调色实底 + 白字，再加粗会读成「标题」。
    private func applyNameEmphasis(rowView: NSTableRowView) {
        let tf = nameTextField(in: rowView)
        guard let tf else { return }
        let active = (rowView as? FFTableRowView)?.columnActive
        let emphasized = (active ?? rowView.isEmphasized) && rowView.isSelected
        if active != nil {
            let index = tableView.row(for: rowView)
            let protected = displayRows.indices.contains(index) && displayRows[index].entry(in: viewModel)?.isSystemProtected == true
            tf.textColor = emphasized ? .white : (protected ? .systemRed : .labelColor)
        }
        tf.font = (rowView.isSelected && !emphasized) ? FFDesign.Font.system(12, weight: .medium) : FFDesign.Font.system(12)
    }

    /// 在行视图里找名称列文本框（列 identifier 是 "name"）。
    private func nameTextField(in rowView: NSTableRowView) -> NSTextField? {
        for sub in rowView.subviews {
            guard let cell = sub as? FFTableCellView else { continue }
            if cell.identifier?.rawValue == "name" { return cell.textField }
        }
        return nil
    }

    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        guard row < displayRows.count else { return FFTableRowView() }
        if displayRows[row].isHeader {
            let hv = FFSectionHeaderRowView()
            hv.sectionTitle = displayRows[row].key
            // 任务 F11-5: 传入分组内文件数量，用于绘制计数徽章
            hv.sectionCount = viewModel?.groupedFiles.first(where: { $0.key == displayRows[row].key })?.entries.count ?? 0
            // M4（Plan 09）：单击分组头 → 折叠 / 展开（访达语义）。
            let key = displayRows[row].key
            hv.isCollapsed = collapsedGroupKeys.contains(key)
            hv.onToggle = { [weak self] in self?.toggleGroupCollapse(key: key) }
            attachGroup(to: hv, key: key)
            return hv
        }
        // 修复 Issue 3：改用 .none——系统不画满宽选中高亮，完全由 draw(_:) 内
        // 手动调用 drawSelection(in:) 绘制 inset 高亮。super.draw(dirtyRect) 内部
        // 会调用 drawSelection(in:)，但我们先在 draw(_:) 里画一次确保选中底色
        // 在 cell 内容之下；super.draw 再调一次 drawSelection(in:) 时 isSelected
        // 已绘制过，效果叠加无副作用。
        let rowView = FFTableRowView()
        rowView.selectionHighlightStyle = .none
        // M4（Plan 09）· 访达斑马纹：按「分组内的文件序号」而不是表格行号判奇偶。
        // 用行号会让每个分组头之后的奇偶重新对不齐（分组头占一行，下一组首行的
        // 底色就反了）。这里读 displayRows[row] 里的文件在组内的序号。
        rowView.columnActive = columnParent.map { $0.selectedColumn == columnIndex }
        rowView.isAlternateRow = columnParent == nil && displayRows[row].alternateShade
        // Wave 3 · W3-2.1：焦点/选中变化时刷新名称列字重。
        // 非焦点选中行加粗名称（`.baseEmphasis` = 13pt medium），
        // 让「我在这张卡里选了什么」在失焦后仍然一眼可辨。
        rowView.onEmphasisChanged = { [weak self, weak rowView] in
            guard let self, let rowView else { return }
            self.applyNameEmphasis(rowView: rowView)
        }
        rowView.onEmphasisChanged?()
        return rowView
    }

    public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        FFDebug.log("shouldSelectRow row=\(row) firstResponder=\(tableView.window?.firstResponder === tableView)")
        // 任务 F10-8: 分组标题行不可选
        guard row < displayRows.count else { return true }
        return !displayRows[row].isHeader
    }

    // Bug #2 修复：实现拖拽源方法，使表格行可作为拖拽提供者
    // 此前 handleTableDrag() 为死代码，NSTableViewDelegate 未实现 pasteboardWriterForRowAt:，
    // 导致拖拽完全不生效。现在由 NSTableView 标准机制驱动拖拽。
    public func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard row < displayRows.count else { return nil }
        let displayRow = displayRows[row]
        guard let entry = displayRow.entry(in: viewModel) else { return nil }
        if let selected = viewModel?.state.selectedFiles, selected.count > 1,
           selected.contains(where: { $0.isDirectory && !$0.isSymlink && entry.path.hasPrefix($0.path + "/") }) { return nil }
        return NSURL(fileURLWithPath: entry.path)
    }

    // MARK: - Drag & Drop Destination

    /// Wave3 Task 1: 更新 Drop 目标行高亮（换行先清旧行，再设新行；nil = 清除）。
    /// 通过 rowView 状态位 + needsDisplay 重绘（invalidateRow 语义），不做动画堆叠。
    private func updateDropHighlight(row: Int?) {
        guard dropHighlightRow != row else { return }
        if let oldRow = dropHighlightRow,
           let oldView = tableView.rowView(atRow: oldRow, makeIfNecessary: false) as? FFTableRowView {
            oldView.isDropTarget = false  // didSet 内自动置 needsDisplay
        }
        dropHighlightRow = row
        if let newRow = row,
           let newView = tableView.rowView(atRow: newRow, makeIfNecessary: false) as? FFTableRowView {
            newView.isDropTarget = true
        }
    }

    /// Wave3 Task 1: 清除 Drop 目标行高亮（换目标/退出/落包/会话结束四路复位共用）。
    private func clearDropHighlight() {
        guard let row = dropHighlightRow else { return }
        dropHighlightRow = nil
        if let rowView = tableView.rowView(atRow: row, makeIfNecessary: false) as? FFTableRowView {
            rowView.isDropTarget = false
        }
    }

    /// Wave3 Task 2: 更新 Spring Loading 驻留计时。
    /// 目标文件夹变化时重启 1.0s 计时（DispatchWorkItem 可取消）；目标变化/退出立即取消；
    /// 同一文件夹在一次拖拽会话内只触发一次（防重入）。
    private func updateSpringLoading(folderPath: String?) {
        guard let folderPath = folderPath, !springFiredPaths.contains(folderPath) else {
            cancelSpringLoading()
            return
        }
        // 同一文件夹已在计时中：不重复启动
        if springTargetPath == folderPath, springLoadingWorkItem != nil { return }
        cancelSpringLoading()
        springTargetPath = folderPath
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            // 到期校验：悬停目标仍是该文件夹（中途换行/退出会清掉对应状态）才展开
            guard self.springTargetPath == folderPath,
                  self.springTargetPath == self.springHoveredFolderPath() else { return }
            self.expandDropBranch(folderPath)
        }
        springLoadingWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + FFDragBehaviorPolicy.springLoadDelay, execute: item)
    }

    /// Wave3 Task 2: 当前悬停的文件夹路径（到期校验用）——以当前高亮行反查条目路径，
    /// reload 后行下标指向其他条目时自动失配取消，无需额外 stat。
    private func springHoveredFolderPath() -> String? {
        guard let row = dropHighlightRow, row >= 0, row < displayRows.count else { return nil }
        let displayRow = displayRows[row]
        guard let entry = displayRow.entry(in: viewModel) else { return nil }
        return entry.isDirectory ? entry.path : nil
    }

    /// Wave3 Task 2: 取消 Spring Loading 驻留计时
    private func cancelSpringLoading() {
        springLoadingWorkItem?.cancel()
        springLoadingWorkItem = nil
        springTargetPath = nil
    }

    /// Wave3 Task 2: 清除拖拽进行中的全部视觉状态（高亮 + 驻留计时）。
    /// 换目标/退出/落包三路复位共用；会话结束另需 endDragSession 清防重入集合。
    private func clearDragVisualState() {
        edgeScroll.stop()
        clearDropHighlight()
        cancelSpringLoading()
    }

    /// Wave3 Task 2: 拖拽会话结束（落包或取消）——复位全部视觉状态 + 防重入集合
    func endDragSession() {
        clearDragVisualState()
        springFiredPaths.removeAll()
        if let parent = columnParent, let cutoff = parent.transientColumn {
            parent.transientColumn = nil
            parent.trimColumns(cutoff)
        }
        guard !temporaryFolders.isEmpty else { return }
        for path in temporaryFolders {
            treeTasks.removeValue(forKey: path)?.cancel()
            childListings[path] = nil
        }
        temporaryFolders.removeAll()
        reloadData()
    }

    func expandDropBranch(_ path: String) {
        guard let vm = viewModel, let entry = displayRows.lazy.compactMap({ $0.entry(in: vm) })
            .first(where: { $0.path == path }), entry.isDirectory, !entry.isSymlink,
            entry.fileExtension != "app", springFiredPaths.insert(path).inserted,
            !expandedFolders.contains(path) else { return }
        if let columnParent {
            if columnParent.transientColumn == nil { columnParent.transientColumn = columnIndex + 1 }
            columnParent.showDirectoryColumn(path, at: columnIndex + 1)
            return
        }
        temporaryFolders.insert(path)
        clearDragVisualState()
        reloadData()
    }

    /// 拖拽目标校验：决定是否接受拖拽及操作类型（move/copy）。
    /// 问题1 修复：通过 NSTableViewDataSource 标准方法接管拖放目标，
    /// 替代被 tableView 子视图拦截、永不触发的 NSView 层
    /// draggingEntered/draggingUpdated/performDragOperation。
    public func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        // B3 SF-4：智能文件夹是只读虚拟目录，没有可拖入的真实目标目录。
        if !SmartFolderActionPolicy.isAllowed(.dropIn, isSmartFolder: viewModel?.isSmartFolder == true) {
            clearDragVisualState()
            return []
        }
        // 双保险：tableView 是实际注册的拖拽目标，validateDrop 回调的 NSApp.currentEvent
        // 通常就是拖拽事件，将其修饰键写入 lastDragModifierFlags（与 draggingUpdated 双写）
        if let event = NSApp.currentEvent {
            lastDragModifierFlags = event.modifierFlags
        }
        // 检查拖拽内容是否包含文件 URL
        guard let items = info.draggingPasteboard.pasteboardItems, !items.isEmpty else { return [] }
        let hasFileURL = items.contains { $0.types.contains(.fileURL) }

        // 同目录 / 文件夹拖进自身或子目录 → 整次拖放无操作，连高亮都不出现。
        let draggedURLs = (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]) ?? []
        var validationDest = viewModel?.currentPath ?? ""
        if dropOperation == .on, row >= 0, row < displayRows.count {
            let rowData = displayRows[row]
            if let entry = rowData.entry(in: viewModel) {
                if entry.isDirectory { validationDest = entry.path }
            }
        }
        if !draggedURLs.isEmpty,
           FFFileDropPolicy.validSources(draggedURLs.map { $0.path }, destination: validationDest).isEmpty {
            clearDragVisualState()
            return []
        }
        // Wave3 Task 1: 计算 Drop 目标高亮行——仅当提案为 .on 且命中文件夹行时高亮该行；
        // 行间（.above，系统插入线）/文件行/标题行不高亮。无 fileURL 内容时清除高亮。
        // Wave3 Task 2: 同时解析驻留展开目标（命中文件夹行时启动 1.0s 驻留计时）。
        var targetRow: Int? = nil
        var targetFolderPath: String? = nil
        if hasFileURL, dropOperation == .on, row >= 0, row < displayRows.count {
            let displayRow = displayRows[row]
            if let entry = displayRow.entry(in: viewModel), entry.isDirectory {
                targetRow = row
                targetFolderPath = entry.path
            }
        }
        updateDropHighlight(row: targetRow)
        updateSpringLoading(folderPath: hasFileURL ? targetFolderPath : nil)
        edgeScroll.update(scrollView, location: info.draggingLocation, paused: springLoadingWorkItem != nil)
        for item in items {
            guard item.types.contains(.fileURL) else { continue }
            // 计算本次判定使用的目标路径（拖到文件夹行上 → 该文件夹；否则 → 当前目录）
            var destPath = viewModel?.currentPath ?? ""
            if dropOperation == .on, displayRows.indices.contains(row) {
                let displayRow = displayRows[row]
                if let entry = displayRow.entry(in: viewModel) {
                    if entry.isDirectory {
                        destPath = entry.path
                    }
                }
            }
            // 判断目标位置：.on 拖到文件夹行上 → 移入文件夹；.above 拖到行间/空白 → 移到当前目录
            if dropOperation == .on, displayRows.indices.contains(row) {
                let displayRow = displayRows[row]
                if let entry = displayRow.entry(in: viewModel) {
                    // 仅文件夹行允许 .on（移入文件夹）；文件行/标题行回退为 .above
                    if entry.isDirectory {
                        return dragOperationPlan(info, destPath: destPath).dragOperation
                    }
                }
                // 拖到文件行/标题行上 → 改为 .above，避免歧义
                tableView.setDropRow(row, dropOperation: .above)
                return dragOperationPlan(info, destPath: destPath).dragOperation
            }
            return dragOperationPlan(info, destPath: destPath).dragOperation
        }
        return []
    }

    /// 接受拖拽并执行文件操作（move/copy）。
    /// 保留原 performDragOperation 的异步执行 / 撤销注册 / 跨面板刷新 / 部分失败提示逻辑，
    /// 并新增“拖到文件夹行上 → 移入该文件夹”的目标判定。
    public func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        // 双保险：与 validateDrop 一致，落下前再捕获一次最新修饰键
        if let event = NSApp.currentEvent {
            lastDragModifierFlags = event.modifierFlags
        }
        // Wave3 Task 1: 落包即清除 Drop 高亮等视觉状态（松手后无残留）
        clearDragVisualState()
        guard let viewModel = viewModel,
              SmartFolderActionPolicy.isAllowed(.dropIn, isSmartFolder: viewModel.isSmartFolder)
        else { return false }

        // 解析拖拽的文件路径
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
              !urls.isEmpty else {
            return false
        }

        // 确定目标路径：拖到文件夹行上 → 移入该文件夹；否则 → 当前目录
        var destPath = viewModel.currentPath
        if dropOperation == .on, displayRows.indices.contains(row) {
            let displayRow = displayRows[row]
            if let entry = displayRow.entry(in: viewModel) {
                if entry.isDirectory {
                    destPath = entry.path
                }
            }
        }
        return acceptDirectoryDrop(urls, into: destPath, command: lastDragModifierFlags.contains(.command))
    }

    /// 卡头路径和列表共用冲突处理、分卷计划、撤销和刷新。
    func acceptDirectoryDrop(_ urls: [URL], into destPath: String, command: Bool) -> Bool {
        guard !destPath.isEmpty, let viewModel, !viewModel.isSmartFolder,
              urls.allSatisfy({ $0.isFileURL }) else { return false }
        let validURLs = urls.filter {
            !FFFileDropPolicy.isNoOp(source: $0.path, destination: destPath)
        }
        guard !validURLs.isEmpty else { return false }

        let validPaths = validURLs.map { $0.path }
        let plan = FFDragBehaviorPolicy.plan(
            paths: validPaths,
            destPath: destPath,
            behavior: FFAppSettings.dragBehavior(),
            commandPressed: command
        )
        guard !plan.isEmpty else { return false }

        // 任务 10：冲突预检与解决（替换/保留两者/跳过）
        let conflictPlan = ConflictResolver.resolveConflicts(
            srcPaths: validPaths,
            destDir: destPath,
            window: window
        )
        guard !conflictPlan.isEmpty else { return true }

        // 06-T01：冲突处理后按实际存活路径重算有效计划，确保确认框、进度、文案与实际执行严格一致。
        let survivingPaths = Set(conflictPlan.normalSrcs + conflictPlan.keepBoth.map { $0.src })
        let effectivePlan = plan.filtered(to: survivingPaths)
        guard !effectivePlan.isEmpty else { return true }

        // 批次 1 B1-05：移动前确认（开关默认关闭；仅针对冲突后实际移动项询问）
        if MoveConfirmation.shouldAsk(enabled: FFAppSettings.confirmMove(), isMove: effectivePlan.hasMove),
           !MoveConfirmation.confirmSynchronously(count: effectivePlan.movePaths.count,
                                                  destination: destPath,
                                                  window: window) {
            return true
        }

        let movePathSet = Set(effectivePlan.movePaths)
        let operationName = effectivePlan.operationLabel
        let progressBar = viewModel.taskProgressBar
        let collapsed = viewModel.progressBarsCollapsed
        progressBar?.startDirectProgress(operation: operationName,
                                         totalCount: conflictPlan.count,
                                         destinationPath: destPath)
        viewModel.progressBarsExpanded?()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let moveNormalSrcs = conflictPlan.normalSrcs.filter { movePathSet.contains($0) }
            let copyNormalSrcs = conflictPlan.normalSrcs.filter { !movePathSet.contains($0) }
            let allSrcs = conflictPlan.normalSrcs + conflictPlan.keepBoth.map { $0.src }
            let totalCountForProgress = allSrcs.count

            let moveReport = FFTransferReport()
            let copyReport = FFTransferReport()
            let execResult = FFDragTransferExecutor.execute(
                moveNormalSrcs: moveNormalSrcs,
                copyNormalSrcs: copyNormalSrcs,
                keepBoth: conflictPlan.keepBoth,
                movePathSet: movePathSet,
                destPath: destPath,
                moveBatch: { srcs, dst in
                    _ = try CoreBridge.shared.parallelMove(srcs: srcs, dstDir: dst, report: moveReport) { completed, _ in
                        DispatchQueue.main.async {
                            progressBar?.updateDirectProgress(
                                operation: operationName,
                                currentFileName: nil,
                                completed: completed,
                                total: totalCountForProgress
                            )
                        }
                    }
                    return moveReport.completed
                },
                copyBatch: { srcs, dst in
                    let base = moveReport.completed.count
                    _ = try CoreBridge.shared.parallelCopy(srcs: srcs, dstDir: dst, report: copyReport) { completed, _ in
                        DispatchQueue.main.async {
                            progressBar?.updateDirectProgress(
                                operation: operationName,
                                currentFileName: nil,
                                completed: base + completed,
                                total: totalCountForProgress
                            )
                        }
                    }
                    return copyReport.completed
                },
                moveSingle: { src, dst in
                    try CoreBridge.shared.moveFile(src: src, dst: dst)
                },
                copySingle: { src, dst in
                    try CoreBridge.shared.copyFile(src: src, dst: dst)
                },
                batchFailureDetail: {
                    [moveReport.failure, copyReport.failure].filter { !$0.isEmpty }.joined(separator: "；")
                }
            )

            let movedUndoPairs = execResult.movedUndoPairs
            let copiedUndoPairs = execResult.copiedUndoPairs
            let success = execResult.successCount
            let total = execResult.totalCount
            let partialDetail = execResult.failureMessages.isEmpty
                ? (success < total ? "部分项目未能移动或复制" : "")
                : execResult.failureMessages.joined(separator: "；")

            // I2: 目标目录在任一成功时失效；已成功的 move 项源父目录必须失效（即使 copy 批次抛错）。
            if success > 0 {
                try? CoreBridge.shared.invalidateCache(path: destPath)
                let movedSourceDirs = Set(movedUndoPairs.map { ($0.src as NSString).deletingLastPathComponent })
                for dir in movedSourceDirs where !dir.isEmpty {
                    try? CoreBridge.shared.invalidateCache(path: dir)
                }
            }

            // 复制凭证：仅对本次实际复制的目标读取快照
            let copyReceipts: FFCopyReceiptBox? = !copiedUndoPairs.isEmpty
                && FFCopyCaptureGate.shouldCapture(success: copiedUndoPairs.count, total: copiedUndoPairs.count)
                ? FFCopyReceiptBox(FFCopyReceipt.readAll(paths: copiedUndoPairs.map { $0.dst }))
                : nil

            DispatchQueue.main.async {
                self?.viewModel?.refresh()

                if success > 0 {
                    progressBar?.completeDirectProgress(operation: operationName, count: success)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                        progressBar?.hide()
                        collapsed?()
                    }
                } else {
                    progressBar?.hide()
                    collapsed?()
                }

                // 跨面板拖拽时，若已成功移动或涉及对侧目录，刷新对侧面板
                if let counterpartPath = self?.counterpartViewModel?.currentPath,
                   !counterpartPath.isEmpty,
                   allSrcs.contains(where: { ($0 as NSString).deletingLastPathComponent == counterpartPath }) {
                    self?.counterpartViewModel?.refresh()
                }

                // 注册撤销（即使另一批抛错，已成功子批仍完整可撤销/重做）
                if success > 0, let view = self, let vm = view.viewModel, let undoManager = vm.undoManager {
                    let counterpart = view.counterpartViewModel
                    let actionName = FFDragOperationPlan.undoActionName(
                        movedCount: movedUndoPairs.count,
                        copiedCount: copiedUndoPairs.count
                    )
                    if !movedUndoPairs.isEmpty && !copiedUndoPairs.isEmpty {
                        let mPairs = movedUndoPairs
                        let cPairs = copiedUndoPairs
                        let receipts = copyReceipts ?? FFCopyReceiptBox()
                        undoManager.registerUndo(withTarget: view) { [weak counterpart] targetView in
                            targetView.undoDragMove(pairs: mPairs, counterpart: counterpart, actionName: actionName)
                            targetView.undoDragCopy(pairs: cPairs, receipts: receipts, counterpart: counterpart, actionName: actionName)
                        }
                        undoManager.setActionName(actionName)
                    } else if !movedUndoPairs.isEmpty {
                        let pairs = movedUndoPairs
                        undoManager.registerUndo(withTarget: view) { [weak counterpart] targetView in
                            targetView.undoDragMove(pairs: pairs, counterpart: counterpart, actionName: actionName)
                        }
                        undoManager.setActionName(actionName)
                    } else if !copiedUndoPairs.isEmpty {
                        let pairs = copiedUndoPairs
                        let receipts = copyReceipts ?? FFCopyReceiptBox()
                        undoManager.registerUndo(withTarget: view) { [weak counterpart] targetView in
                            targetView.undoDragCopy(pairs: pairs, receipts: receipts, counterpart: counterpart, actionName: actionName)
                        }
                        undoManager.setActionName(actionName)
                    }
                }

                if success < total || !execResult.failureMessages.isEmpty {
                    FFDebug.log("拖拽\(operationName)部分失败: \(total - success)/\(total) 失败, 详情: \(partialDetail)")
                    self?.showError(error: NSError(
                        domain: "FlowFinder", code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "\(total - success) 个项目操作失败：\(partialDetail)"])
                    )
                }
            }
        }

        return true
    }

    // 选择变更时才执行选择逻辑（单击选中、Cmd+点击多选、Shift+范围选）
    public func tableViewSelectionDidChange(_ notification: Notification) {
        FFDebug.log("selectionDidChange selectedRows=\(tableView.selectedRowIndexes) isReloading=\(isReloading) filesCount=\(viewModel?.files.count ?? -1)")
        // Bug 9 修复：reloadData 期间触发的 selectionDidChange 应忽略，
        // 避免与 reload 形成循环（reload → selectionDidChange → state 变更 → reload）
        if isReloading { return }

        guard let viewModel = viewModel else { return }
        // 点击行时激活当前面板（tableView 作为子视图拦截了 mouseDown，
        // FileListView.mouseDown 不会触发，需在此补充激活）
        onActivatePane?()
        // 问题2 修复：移除选中变更时的 makeKey + makeFirstResponder 调用。
        // 透明窗口的 key 状态切换会触发系统重绘导致可见抖动/跳动。
        // 选中变更不应改变窗口层级或第一响应者，key 状态与 firstResponder
        // 应在 mouseDown 或 windowDidBecomeKey 时处理。
        let selectedRows = tableView.selectedRowIndexes
        // 任务 F10-8: 通过 displayRows 映射显示行号 -> viewModel.files 下标
        let entries = selectedRows.compactMap { rowNum -> FileEntry? in
            guard rowNum >= 0, rowNum < displayRows.count else { return nil }
            let displayRow = displayRows[rowNum]
            return displayRow.entry(in: viewModel)
        }
        // 同步更新 viewModel 的选择状态
        viewModel.state.selectedFiles = entries

        // 任务 L1: 移除自定义文字色切换，恢复 NSTableView 标准选中绘制
        // 标准行为：选中行背景为 systemBlue（window key 状态）+ 白色文字（由 NSTableRowView.drawSelection 自动处理）
        // 失焦时：选中为灰色（de-emphasized）+ 黑色文字
        // 这正是 Finder 的标准行为，无需任何自定义

        // 异步触发回调，避免阻塞双击事件
        DispatchQueue.main.async { [weak self] in
            self?.onSelectionChanged?(entries)
        }
    }
}

// MARK: - R-26: AX 行数据源

extension FileListView: FFAXRowDataSource {
    var axRowCount: Int { displayRows.count }

    func axLabel(forRow row: Int) -> String? {
        guard row >= 0, row < displayRows.count else { return nil }
        let displayRow = displayRows[row]
        if displayRow.isHeader {
            let count = viewModel?.groupedFiles
                .first(where: { $0.key == displayRow.key })?.entries.count ?? 0
            return "分组 \(displayRow.key)，\(count) 项"
        }
        guard let entry = displayRow.entry(in: viewModel) else { return nil }
        return FileEntryAccessibility.label(for: entry)
    }

    func axSelect(row: Int) -> Bool {
        guard row >= 0, row < displayRows.count, !displayRows[row].isHeader else { return false }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
        window?.makeFirstResponder(tableView)
        return true
    }

    /// J03：按路径选中某一行（胶片条 / ←→ 切换图片后反向同步源列表）。
    /// 不抢 firstResponder —— 焦点可能还在预览卡片上，抢走会让下一次 ←→ 落到列表。
    @discardableResult
    func selectPath(_ path: String) -> Bool {
        guard let viewModel,
              let row = displayRows.firstIndex(where: {
                  $0.entry(in: viewModel)?.path == path
              }) else { return false }
        if let entry = displayRows[row].entry(in: viewModel), viewModel.state.selectedFiles.map(\.path) != [path] {
            viewModel.state.selectedFiles = [entry]
        }
        guard tableView.selectedRowIndexes != IndexSet(integer: row) else { return true }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
        return true
    }
}

// MARK: - Keyboard Events

extension FileListView {
    /// 重写 mouseDown，先激活面板再传递事件给 tableView 处理选中
    /// G3: 激活已由 tableViewSelectionDidChange 统一处理，此处不再重复触发（单次点击曾激活两次）
    public override func mouseDown(with event: NSEvent) {
        FFDebug.log("FileListView.mouseDown hit=\(hitTest(event.locationInWindow))")
        super.mouseDown(with: event)
    }

    /// Wave3 Task 5: 触控板两指轻扫 = 前进/后退（对齐 Finder，左右面板各自响应）。
    /// 方向判定与「自然滚动」设置一致：isDirectionInvertedFromDevice == true 表示事件方向
    /// 已相对物理方向反转，先归一化回物理方向再判定——手指右滑 = 后退，手指左滑 = 前进。
    /// 轻扫事件经 responder chain 从 tableView 冒泡到本视图（中间视图不实现 swipe 方法）。
    /// 注：新 SDK 中 swipeWithEvent(_:) 的 Swift 名已改为 swipe(with:)，同一 ObjC selector。
    public override func swipe(with event: NSEvent) {
        // 防抖：动画进行中忽略重复轻扫（500ms 节流）
        guard swipeThrottler.shouldAccept() else { return }
        var dx = event.deltaX
        if event.isDirectionInvertedFromDevice { dx = -dx }
        if dx > 0 {
            _ = viewModel?.goBack()
        } else if dx < 0 {
            _ = viewModel?.goForward()
        }
    }

    /// 重写 keyDown：Enter/Return 触发内联重命名，空格触发 QuickLook 预览，
    /// Cmd+Down/Cmd+O 打开选中项，Cmd+Up 上级目录（macOS Finder 风格）。
    /// 空格/Enter/Del 由 actionsController 统一处理，其他快捷键保留视图内兜底。
    public override func keyDown(with event: NSEvent) {
        // Wave2 P0-3：QuickLook/重命名/删除委托给 actionsController（键位经 ShortcutCenter 读设置）
        if actionsController.handlePaneKey(event) {
            return
        }

        // Bug 5 修复：⌘O / ⌘↓（shortcut_open_file）打开选中项（Finder 风格）
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutOpenFile, event: event) {
            actionsController.openSelectedEntry()
            return
        }

        // Bug 5 修复：⌘↑（shortcut_go_up）上级目录（Finder 风格）
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutGoUp, event: event) {
            viewModel?.goUp()
            return
        }

        // 其他键传给 nextResponder（沿响应链传递到 MainWindowController）
        super.keyDown(with: event)
    }

    // openSelectedEntry / beginInlineRename / endInlineRename 已迁移至 FFPaneActionsController。
    // keyDown 统一委托 actionsController.handlePaneKey 处理空格/Enter/Del（与 FileGridView 对齐）。
}

// MARK: - Drag and Drop

extension FileListView: NSDraggingSource {
    public func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return [.copy, .move, .delete]
    }
}

extension FileListView {
    /// 拖拽进行中捕获修饰键（见 isMoveOperation）。注意：FileListView 本身可能收不到
    /// draggingUpdated（tableView 才是实际注册的拖拽目标），因此 validateDrop/acceptDrop
    /// 中也会双保险写入 lastDragModifierFlags。
    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let event = NSApp.currentEvent {
            lastDragModifierFlags = event.modifierFlags
        }
        return []
    }

    public override func draggingEnded(_ sender: NSDraggingInfo) {
        lastDragModifierFlags = []
        // Wave3 Task 1/2: 兜底复位（实际注册目标是 tableView，正常路径经其转发回调复位）
        endDragSession()
    }

    /// 06-T01：逐项按源卷与目标卷判定移动/复制（同卷移、跨卷拷、⌘ 反转、⌥ 单独不改操作）。
    /// - Parameter destPath: 真实拖放目标路径（拖到文件夹行时为该文件夹路径，否则当前目录）
    private func dragOperationPlan(_ sender: NSDraggingInfo, destPath: String? = nil) -> FFDragOperationPlan {
        let commandPressed = lastDragModifierFlags.contains(.command)
        guard let dest = destPath ?? viewModel?.currentPath, !dest.isEmpty else {
            return FFDragOperationPlan(movePaths: [], copyPaths: [])
        }
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] else {
            return FFDragOperationPlan(movePaths: [], copyPaths: [])
        }
        let validPaths = FFFileDropPolicy.validSources(urls.map { $0.path }, destination: dest)
        return FFDragBehaviorPolicy.plan(
            paths: validPaths,
            destPath: dest,
            behavior: FFAppSettings.dragBehavior(),
            commandPressed: commandPressed
        )
    }

    /// 检查两个路径是否在同一卷。
    /// K02②：改走 `FFVolumeIdentity`（volumeIdentifier + 缓存），不再在主线程连打两次
    /// `statfs`——`f_fsid` 在同一 APFS 容器的不同挂载点上取值不同，会把同盘拖放误判成跨盘。
    private func isSameVolume(srcPath: String, destPath: String) -> Bool {
        FFVolumeIdentity.isSameVolume(srcPath, destPath)
    }
}

// MARK: - Tag Pill Context Menu（列表视图特有：标签药丸右键菜单）

extension FileListView {

    /// 右键药丸移除标签（按名称移除，兼容原生标签随机 id）。
    /// 此方法为列表视图特有——标签药丸的右键菜单仅列表视图有（网格视图无内联药丸）。
    @objc private func removeTagByNameFromPill(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: String],
              let tagName = info["tagName"],
              let path = info["path"] else { return }
        _ = TagBridge.shared.removeTagByName(tagName, path: path)
        reloadData()
        // 通知侧边栏刷新，携带文件当前标签以同步侧边栏
        let updatedTags = TagBridge.shared.getTags(path: path)
        NotificationCenter.default.post(name: NSNotification.Name("FileTagsDidChange"), object: nil, userInfo: ["tags": updatedTags])
    }
}

// MARK: - FFPaneViewHost 协议实现

extension FileListView: FFPaneViewHost {

    public var hostWindow: NSWindow? { window }
    public var selectedEntries: [FileEntry] { viewModel?.selectedFiles ?? [] }
    public var doubleClickHandler: ((FileEntry) -> Void)? { onDoubleClick }

    func renameTextFieldForSelection() -> NSTextField? {
        guard let viewModel = viewModel else {
            FFDebug.log("[RENAME-DIAG] renameTextFieldForSelection: 跳过（无 viewModel）")
            return nil
        }
        let selectedRows = tableView.selectedRowIndexes
        guard selectedRows.count == 1, let row = selectedRows.first,
              row >= 0, row < displayRows.count else {
            FFDebug.log("[RENAME-DIAG] renameTextFieldForSelection: 跳过（selectedRows=\(selectedRows), displayRows.count=\(displayRows.count)）")
            return nil
        }
        let displayRow = displayRows[row]
        guard displayRow.entry(in: viewModel) != nil else {
            FFDebug.log("[RENAME-DIAG] renameTextFieldForSelection: 跳过（isHeader=\(displayRow.isHeader), fileIndex=\(displayRow.fileIndex), files.count=\(viewModel.files.count)）")
            return nil
        }
        let rawView = tableView.view(atColumn: 0, row: row, makeIfNecessary: false)
        guard let cellView = rawView as? NSTableCellView else {
            FFDebug.log("[RENAME-DIAG] renameTextFieldForSelection: 跳过（rawView=\(rawView == nil ? "nil" : "non-NSTableCellView"), row=\(row)）")
            return nil
        }
        guard let textField = cellView.textField else {
            FFDebug.log("[RENAME-DIAG] renameTextFieldForSelection: 跳过（cellView.textField=nil, row=\(row)）")
            return nil
        }
        return textField
    }

    func selectClickedItemForRename() {
        let row = tableView.clickedRow
        if row >= 0 {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
    }

    /// 选中行滚入可视区（R4-18）。scrollRowToVisible 会顺带实例化该行 cell，
    /// 紧接着 renameTextFieldForSelection() 才拿得到文本框。
    func revealSelection() {
        guard let row = tableView.selectedRowIndexes.min() else { return }
        tableView.scrollRowToVisible(row)
        tableView.layoutSubtreeIfNeeded()
    }

    var focusRestoreTarget: NSResponder? { tableView }

    func reloadPaneData() { reloadData() }

    /// V0.8.0：详情栏浮层遮挡补偿。
    ///
    /// 详情栏以浮层形式覆盖在列表底部（v0.6.9 决策），列表本身始终延伸到容器底部。
    /// 副作用是最后一行被浮层盖住，必须盲滚才能点到。此处按浮层高度在滚动内容底部
    /// 预留同等空白（额外 +8pt 对应浮层距容器底部的边距），使列表能滚出遮挡区。
    ///
    /// - Parameter height: 详情栏当前高度（收起 54 / 展开为可调高度）
    var bottomOverlayInsetForTesting: CGFloat {
        scrollView?.contentInsets.bottom ?? 0
    }

    /// QA 末行可见性：滚到真实最底部（不触发任何选择/快捷键）。
    func scrollToBottomForTesting() {
        layoutSubtreeIfNeeded()
        guard let sv = scrollView, let table = tableView, table.numberOfRows > 0 else { return }
        table.scrollRowToVisible(table.numberOfRows - 1)
        if let doc = sv.documentView {
            let maxY = max(0, doc.bounds.height - sv.contentView.bounds.height)
            sv.contentView.scroll(to: NSPoint(x: sv.contentView.bounds.origin.x, y: maxY))
            sv.reflectScrolledClipView(sv.contentView)
        }
        layoutSubtreeIfNeeded()
    }

    /// 最后一行完整行矩形（窗口坐标）；用于验证文件列表滚到底后不被底坞遮挡。
    var lastRowRectInWindowForTesting: NSRect? {
        guard let sv = scrollView, let table = tableView, table.numberOfRows > 0 else { return nil }
        let rowRect = table.rect(ofRow: table.numberOfRows - 1)
        let inWindow = table.convert(rowRect, to: nil)
        let clipInWindow = sv.contentView.convert(sv.contentView.bounds, to: nil)
        return inWindow.intersection(clipInWindow)
    }

    var lastRowFullHeightForTesting: CGFloat {
        guard let table = tableView, table.numberOfRows > 0 else { return 0 }
        return table.rect(ofRow: table.numberOfRows - 1).height
    }

    /// Plan 10C · T8 · 查重卡（及任何「内容底部压着一枚操作条」的工具卡）的末行避让。
    ///
    /// 缺陷现场：查重卡底部有一条常驻的玻璃操作条（「待清理 N 项 · 移入废纸篓」），
    /// 它压在列表最后一行文件上 —— 用户滚到底也点不到最后那条重复文件，
    /// 必须先盲滚一段。根因是列表只让开了**底坞**（`applyDockBottomAvoidance`），
    /// 完全不知道卡片自己还挂了一条操作条。
    ///
    /// 修法：在底坞避让之上**叠加**操作条高度，两者取和（操作条与底坞在真机上可以同时
    /// 出现：查重卡里既可展开底坞、也可展开终端抽屉）。纯加法、幂等、可重复调用。
    ///
    /// - Parameter barHeight: 卡内操作条自身高度（含其到卡底的边距）。
    func applyToolCardBottomAvoidance(barHeight: CGFloat) {
        toolCardBarHeight = max(0, barHeight)
        refreshToolCardAvoidance()
    }

    /// 卡内操作条高度变化后重算避让（底坞侧状态不变，走同一个唯一出口）。
    private func refreshToolCardAvoidance() {
        applyDockBottomAvoidance(barHeight: dockBarHeight, terminalOpen: dockTerminalOpen,
                                 terminalHeight: dockTerminalHeight)
    }

    /// 测试钩子：卡内操作条避让高度。
    var toolCardBarHeightForTesting: CGFloat { toolCardBarHeight }

    /// v0.8.1 Task 2.2：唯一避让入口——高度走 `FFDockLayoutContract` 契约真源，
    /// 不再在列表内写「+8」硬编码（那样终端抽屉维度永远接不上）。

    /// Wave 2 · W2-A6：内容是否真的超出可视区（决定底部渐隐该不该出现）。
    ///
    /// 判据取「文档高度 > 可视高度」。不能只看 `dockBarHeight > 0`：
    /// 空目录或只有两三行时列表根本没得滚，这时在底部压一条渐隐，
    /// 读起来像「下面还有内容被挡住了」。
    var hasScrollableOverflow: Bool {
        guard let sv = scrollView, let doc = sv.documentView else { return false }
        return doc.frame.height > sv.contentView.bounds.height + 1
    }
    func applyDockBottomAvoidance(barHeight: CGFloat,
                                  terminalOpen: Bool,
                                  terminalHeight: CGFloat = FFDockLayoutContract.terminalDrawerHeight) {
        for pane in millerPanes {
            pane.applyDockBottomAvoidance(barHeight: barHeight, terminalOpen: terminalOpen, terminalHeight: terminalHeight)
        }
        dockBarHeight = barHeight
        dockTerminalOpen = terminalOpen
        dockTerminalHeight = terminalHeight
        if columnPreview != nil { layoutDirectoryColumns() }
        // Plan 10C · T8：底坞避让 + 卡内操作条避让的唯一合成点。
        // 两者真机上可以同时存在（查重卡既有底部玻璃操作条，也能展开终端抽屉），
        // 因此必须**相加**而不是互相覆盖；`toolCardBarHeight` 为 0 时退化为旧行为。
        // P2-9：终端高度可被用户拖拽调整，按实际高度避让。
        let inset = FFDockLayoutContract.bottomOverlayInset(barHeight: barHeight,
                                                            terminalOpen: terminalOpen,
                                                            terminalHeight: terminalHeight)
            + toolCardBarHeight
        guard let sv = scrollView else { return }
        // **W8-6（P0 · FB-011）**：横向滚动条归底 —— `scrollerInsets.bottom` 恒为 **0**，
        // 只通过 `verticalScrollerBottomInset` 让**竖**滚动条避让底坞。
        //
        // 旧实现在这里把 `scrollerInsets.bottom = inset`，于是横向滚动条被一起推到底坞
        // 上方悬着 —— 用户看到的是一条滑轨浮在卡片中下部，而不是贴着卡片最底边。
        sv.scrollerInsets = NSEdgeInsets(top: sv.scrollerInsets.top,
                                         left: sv.scrollerInsets.left,
                                         bottom: 0,
                                         right: sv.scrollerInsets.right)
        (sv as? FFOverlayScrollView)?.verticalScrollerBottomInset = inset
        guard abs(sv.contentInsets.bottom - inset) > 0.5 else { return }
        // 关闭自动调整，否则 AppKit 会在滚动条出现/消失时覆盖我们设的值
        sv.automaticallyAdjustsContentInsets = false
        sv.contentInsets = NSEdgeInsets(
            top: sv.contentInsets.top,
            left: sv.contentInsets.left,
            bottom: inset,
            right: sv.contentInsets.right
        )
        FFDebug.log("FileListView.applyDockBottomAvoidance side=\(getSide()) barHeight=\(barHeight) terminal=\(terminalOpen) toolBar=\(toolCardBarHeight) inset=\(inset)")
        // Wave 2 · W2-A6：把「底坞避让高度 + 内容是否溢出」交给底部渐隐层。
        scrollEdgeFade.update(dockBarHeight: dockBarHeight, hasOverflow: hasScrollableOverflow)
    }

    /// 终端抽屉开合：沿用当前栏高重算避让（184 / 312 两档由此进入）。
    func setDockTerminalOpen(_ open: Bool) {
        applyDockBottomAvoidance(barHeight: dockBarHeight, terminalOpen: open,
                                 terminalHeight: dockTerminalHeight)
    }

    /// 兼容入口：只给栏高，终端状态沿用当前值。
    func setBottomOverlayInset(_ height: CGFloat) {
        applyDockBottomAvoidance(barHeight: height, terminalOpen: dockTerminalOpen)
    }
    /// 测试访问：滚动条轨道底部让开量
    /// **W8-6**：竖滚动条的底部避让（`scrollerInsets.bottom` 已按 W8-6 恒为 0，
    /// 真正的避让值搬到了 `FFOverlayScrollView.verticalScrollerBottomInset`）。
    ///
    /// 语义没变 —— 仍是「滚动条轨道要避开底坞多少」，只是载体换了：
    /// 原来靠 `scrollerInsets.bottom`（会连带把横向条也顶上去），现在只缩竖向那条。
    var scrollerBottomInsetForTesting: CGFloat {
        (scrollView as? FFOverlayScrollView)?.verticalScrollerBottomInset ?? 0
    }
}

// MARK: - FFCreateTagColorHolder（新建标签对话框颜色选择辅助类）

/// 颜色选择 holder：与 SidebarView.TagColorHolder 同结构，但 FileListView 不能引用 private 类，
/// 故在此单独定义（仅在 FileListView 内部使用）
final class FFCreateTagColorHolder: NSObject {
    private let colors: [String]
    private(set) var selectedHex: String
    /// 颜色圆点引用数组（纯视图无 tag，用数组下标定位点击的 dot）
    var dotDots: [NSView] = []

    init(colors: [String]) {
        self.colors = colors
        self.selectedHex = colors.first ?? "#007AFF"
        super.init()
    }

    @objc func selectDot(_ sender: NSClickGestureRecognizer) {
        guard let dot = sender.view, let idx = dotDots.firstIndex(of: dot), idx < colors.count else { return }
        selectedHex = colors[idx]
        // 更新选中边框
        for (i, d) in dotDots.enumerated() {
            d.layer?.borderWidth = (i == idx) ? 2 : 0
        }
    }
}

// MARK: - Notification Names

extension FileListView {
    func overviewAnchor() -> (path: String, offset: CGFloat)? {
        guard let tableView, let viewModel else { return nil }
        let top = tableView.rows(in: tableView.visibleRect).location
        guard displayRows.indices.contains(top) else { return nil }
        for i in top..<displayRows.count {
            let row = displayRows[i]
            guard let entry = row.entry(in: viewModel) else { continue }
            return (entry.id, tableView.visibleRect.minY - tableView.rect(ofRow: i).minY)
        }
        return nil
    }

    func restoreOverviewAnchor(_ path: String, offset: CGFloat) -> Bool {
        guard let tableView, let viewModel,
              let row = displayRows.firstIndex(where: { $0.entry(in: viewModel)?.path == path }),
              row < tableView.numberOfRows else { return false }
        tableView.scroll(NSPoint(x: 0, y: max(0, tableView.rect(ofRow: row).minY + offset)))
        return true
    }
}
