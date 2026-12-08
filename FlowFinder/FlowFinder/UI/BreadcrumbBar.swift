import AppKit

// MARK: - BreadcrumbBarDelegate

/// 路径栏委托协议（MainWindowController 依赖，保持不变）
/// 点击路径段或同级目录菜单项时回调，path 始终为绝对路径（以 "/" 开头）
protocol BreadcrumbBarDelegate: AnyObject {
    func breadcrumbBar(_ bar: BreadcrumbBar, didSelectPath path: String)
}

// MARK: - 分段构建（纯函数）

/// 路径栏分段构建。
///
/// 独立成纯函数的原因：首段必须是「路径所属的卷」而不是固定的根卷。
/// 挂载卷 `/Volumes/Studio` 并不在根卷之下，此前一律把根卷名拼在最前面，
/// 渲染成「Macintosh HD > Volumes > Studio」——既多出一层不存在的 `Volumes`，
/// 又把根卷名挂到了外接盘路径上（Finder 只显示盘符本身）。
enum FFBreadcrumbSegments {

    struct Segment: Equatable {
        let name: String
        let path: String
    }

    /// 路径所属卷的挂载点：`/Volumes/<卷名>` 取该卷，其余归到 `/`。
    static func volumeRoot(of path: String) -> String {
        let prefix = "/Volumes/"
        guard path.hasPrefix(prefix) else { return "/" }
        guard let first = path.dropFirst(prefix.count).split(separator: "/").first else { return "/" }
        return prefix + first
    }

    /// 智能文件夹（虚拟源）的面包屑：单段「名称 · 智能」，绝不显示 `.savedSearch` 文件名（I5）。
    /// 段路径仍是 `.savedSearch` 路径，仅用于点击回到同一唯一来源。
    static func makeSmartFolder(name: String, path: String) -> [Segment] {
        guard !path.isEmpty else { return [] }
        return [Segment(name: SmartFolderDisplay.headerTitle(name: name), path: path)]
    }

    /// - Parameters:
    ///   - absolutePath: 绝对路径
    ///   - volumeName: 给定挂载点返回显示名（注入以便单测，不必真的读盘）
    static func make(for absolutePath: String, volumeName: (String) -> String) -> [Segment] {
        let standardized = (absolutePath as NSString).standardizingPath
        guard !standardized.isEmpty else { return [] }

        let root = volumeRoot(of: standardized)
        var segments = [Segment(name: volumeName(root), path: root)]

        let relative = root == "/" ? standardized : String(standardized.dropFirst(root.count))
        let trimmed = relative.hasPrefix("/") ? String(relative.dropFirst()) : relative
        guard !trimmed.isEmpty else { return segments }

        var acc = root == "/" ? "" : root
        for comp in trimmed.split(separator: "/").map(String.init) {
            acc += "/" + comp
            segments.append(Segment(name: comp, path: acc))
        }
        return segments
    }
}

// MARK: - BreadcrumbBar

/// 仿访达路径栏（任务 F11-4：完全重写，修复问题12）
///
/// 设计要点：
/// 1. 固定位置：由 PaneToolbar.setBreadcrumbBar 嵌入 Row1（刷新按钮后），位置稳定
///    不使用 NSScrollView 水平滚动（避免路径栏位置漂移），改用固定裁剪容器
/// 2. 每段路径为可点击按钮，点击跳转到对应层级（绝对路径）
/// 3. 段间 chevron 分隔符可点击，弹出该层级同级目录下拉菜单（仅目录）
/// 4. 当前位置（最后一段）加粗 + accent 色 + 圆角胶囊高亮
/// 5. 路径溢出时左侧显示省略号按钮（访达行为）：点击展开隐藏的左侧路径段下拉菜单
class BreadcrumbBar: NSView, FFRegionAware {

    /// 面包屑属于面板区：按下不产生任何拖动
    var ffRegion: FFRegion { .panel }

    /// 2026-10-20 #1：面包屑不参与窗口拖动（它的空白处应留给工具栏的拖面板手势）
    override var mouseDownCanMoveWindow: Bool { false }

    /// M4（Plan 09）· 双击空白处 → 请求把面包屑换成路径输入框。
    /// 由卡片上抛给控制器，控制器再走既有的「前往文件夹」入口（`~` 展开、
    /// 不存在目录提示、历史写入都在那条链里，这里不重复实现）。
    var onRequestPathEdit: (() -> Void)?

    /// 双击空白处才触发 —— 落点在某个分段按钮上方时由按钮自己吃掉事件，不会到这里。
    override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 2, let onRequestPathEdit else {
            super.mouseDown(with: event)
            return
        }
        onRequestPathEdit()
    }

    weak var delegate: BreadcrumbBarDelegate?

    /// 当前路径（绝对路径）。set 后触发重建分段。
    private(set) var path: String = ""

    /// E00（2026-11-27）：卡头轻量样式。
    ///
    /// 面板工具栏那套是「主路径导航」——根段带整机/磁盘图标、当前目录高亮成 accent 药丸。
    /// 搬进卡片头部后会跟大标题抢注意力，还把 58pt 头挤成两层三种字号。
    /// 卡头要的是安静的辅助信息：无根图标、11.5pt 次级文字、当前目录只用略深文字区分。
    var isCardHeaderStyle: Bool = false {
        didSet {
            guard oldValue != isCardHeaderStyle else { return }
            applyAlignment()
            rebuildSegments()
        }
    }

    /// 当前为智能文件夹结果页时的文件夹名（I5）。非 nil 时面包屑显示「名称 · 智能」，
    /// 而不是 `.savedSearch` 路径。
    private(set) var smartFolderName: String?

    // MARK: 视图层级

    /// 内容容器（固定裁剪，不滚动）。所有分段按需从右向左裁剪。
    private let clipContainer = NSView()
    /// 横向堆叠所有分段（路径按钮 + chevron 分隔符），靠右对齐
    private let contentStack = NSStackView()
    /// 左侧溢出省略号按钮（仅当内容超出可见区域时显示）
    private let overflowButton = BreadcrumbOverflowButton()

    /// 卡头靠左 / 面板靠右（E00）：两条互斥约束，按样式切换。
    private var contentStackLeading: NSLayoutConstraint!
    private var contentStackTrailing: NSLayoutConstraint!

    /// 溢出状态计算中的重入标记（见 updateOverflowState）
    private var isUpdatingOverflow = false

    /// 记录当前是否处于溢出状态（用于省略号显隐 + 渐变蒙层）
    private var isOverflowing = false {
        didSet {
            guard oldValue != isOverflowing else { return }
            overflowButton.isHidden = !isOverflowing
            needsDisplay = true
        }
    }

    // MARK: 数据

    /// 当前路径的全部分段：[(显示名, 绝对路径)]，按从根到当前顺序
    private var segments: [(name: String, absolutePath: String)] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    // MARK: - 布局

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        // 裁剪超出部分（左侧路径段被裁掉时显示省略号）
        layer?.masksToBounds = true

        // 内容裁剪容器：固定充满本视图，内部内容靠右对齐
        clipContainer.translatesAutoresizingMaskIntoConstraints = false
        clipContainer.wantsLayer = true
        clipContainer.layer?.backgroundColor = NSColor.clear.cgColor
        clipContainer.layer?.masksToBounds = true
        addSubview(clipContainer)

        contentStack.orientation = .horizontal
        contentStack.alignment = .centerY
        contentStack.spacing = 2
        contentStack.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        // 靠右对齐：高水平拥抱优先级使堆栈保持内容宽度（不拉伸填充），
        // 高压缩阻力使分段不被压缩（溢出时整体向左溢出被裁剪，而非截断文字）
        // 叠加 trailing 固定约束后内容贴右排列；溢出时左端被裁剪（访达行为）
        contentStack.setContentHuggingPriority(.required, for: .horizontal)
        contentStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        clipContainer.addSubview(contentStack)

        // 溢出省略号按钮（默认隐藏）
        overflowButton.translatesAutoresizingMaskIntoConstraints = false
        overflowButton.isHidden = true
        overflowButton.target = self
        overflowButton.action = #selector(overflowClicked(_:))
        addSubview(overflowButton)

        NSLayoutConstraint.activate([
            // clipContainer 充满本视图
            clipContainer.topAnchor.constraint(equalTo: topAnchor),
            clipContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            clipContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            clipContainer.trailingAnchor.constraint(equalTo: trailingAnchor),

            // contentStack 在 clipContainer 内靠右对齐（访达行为）：
            // - trailing 固定 → 溢出时裁剪的是左侧，当前目录始终可见
            // - top/bottom 固定 → 垂直充满
            // - 不约束 leading → 由 intrinsicContentSize 决定宽度，向左生长
            //   当内容宽度 > 容器宽度时，溢出部分（更浅的祖先路径）被 clipContainer 裁剪，
            //   左侧省略号按钮显示被隐藏的段数
            // 注意：此前约束的是 leading，与注释「靠右对齐」相反，导致溢出时裁掉当前目录，
            // 路径长时只能看到「磁盘 > 用户」这类前缀。改为 trailing 后恢复访达行为。
            contentStack.topAnchor.constraint(equalTo: clipContainer.topAnchor),
            contentStack.bottomAnchor.constraint(equalTo: clipContainer.bottomAnchor),

            // 溢出按钮贴左
            overflowButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 0),
            overflowButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            overflowButton.widthAnchor.constraint(equalToConstant: 20),
            overflowButton.heightAnchor.constraint(equalToConstant: 18),
        ])
        // E00：面板工具栏要「靠右贴当前目录」，卡片头部要「靠左对齐图标与大标题」。
        // 两条互斥约束按 isCardHeaderStyle 切换 —— 同一套分段渲染，两种对齐。
        contentStackTrailing = contentStack.trailingAnchor.constraint(
            equalTo: clipContainer.trailingAnchor, constant: 0)
        contentStackLeading = contentStack.leadingAnchor.constraint(
            equalTo: clipContainer.leadingAnchor, constant: 0)
        contentStackLeading.priority = .defaultHigh
        contentStackTrailing.isActive = true
    }

    /// 把对齐方式切到当前样式：面板靠右（访达行为），卡头靠左（对齐图标与标题）。
    private func applyAlignment() {
        guard contentStackLeading != nil, contentStackTrailing != nil else { return }
        contentStackTrailing.isActive = !isCardHeaderStyle
        contentStackLeading.isActive = isCardHeaderStyle
    }

    // MARK: - 公共 API（保留，MainWindowController 依赖）

    /// 设置当前路径（绝对路径）。空字符串清空分段。
    func setPath(_ path: String) {
        let changed = self.path != path || smartFolderName != nil
        self.path = path
        smartFolderName = nil
        if changed { rebuildSegments() }
    }

    /// 设置智能文件夹来源：面包屑显示「名称 · 智能」，路径仅作为会话标识。
    func setSmartFolder(_ folder: SmartFolder) {
        let changed = path != folder.url.path || smartFolderName != folder.name
        path = folder.url.path
        smartFolderName = folder.name
        if changed { rebuildSegments() }
    }

    // MARK: - 路径分段构建

    /// 解析绝对路径为分段列表。
    /// 首段为路径所属的卷（根卷或挂载卷），每段 absolutePath 为该层级的绝对路径。
    private func parseSegments(from absolutePath: String) -> [(name: String, absolutePath: String)] {
        if let smartFolderName {
            return FFBreadcrumbSegments
                .makeSmartFolder(name: smartFolderName, path: absolutePath)
                .map { (name: $0.name, absolutePath: $0.path) }
        }
        return FFBreadcrumbSegments
            .make(for: absolutePath, volumeName: { self.volumeName(at: $0) })
            .map { (name: $0.name, absolutePath: $0.path) }
    }

    /// 挂载点显示名：优先卷名（如 "Macintosh HD" / "Studio"），回退主机名，再回退字面量。
    private func volumeName(at mountPoint: String) -> String {
        // 1. 优先读取该挂载点的卷名（与 Finder 侧边栏一致）
        if let volName = try? URL(fileURLWithPath: mountPoint)
            .resourceValues(forKeys: [.volumeNameKey]).volumeName,
           !volName.isEmpty {
            return volName
        }
        // 2. 回退到主机名
        if let name = Host.current().name {
            let short = name.split(separator: ".").first.map(String.init) ?? name
            if !short.isEmpty { return short }
        }
        // 3. 最终回退：与卡片头/侧栏/标签页共用同一出口（N00 统一根卷名）。
        return FFVolumeDisplayName.fallbackRoot
    }

    /// 重建全部分段视图（路径按钮 + chevron 分隔符）
    private func rebuildSegments() {
        // 清空旧分段
        contentStack.arrangedSubviews.forEach {
            contentStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        segments = parseSegments(from: path)
        guard !segments.isEmpty else {
            isOverflowing = false
            return
        }

        let lastIndex = segments.count - 1

        for (index, seg) in segments.enumerated() {
            // 在每一段之前（除了第一段）插入 chevron 分隔符
            if index > 0 {
                let chevron = BreadcrumbChevronButton(isCardHeaderStyle: isCardHeaderStyle)
                chevron.target = self
                chevron.action = #selector(chevronClicked(_:))
                // chevron 标识：其左侧段（上一段）的父目录路径
                // 点击时弹出"上一段的同级目录"下拉
                let previousSegment = segments[index - 1]
                chevron.representedPath = previousSegment.absolutePath
                contentStack.addArrangedSubview(chevron)
            }

            let isCurrent = (index == lastIndex)
            let isRoot = (index == 0)
            let button = BreadcrumbSegmentButton(name: seg.name, absolutePath: seg.absolutePath, isCurrent: isCurrent, isRoot: isRoot, isCardHeaderStyle: isCardHeaderStyle)
            button.target = self
            button.action = #selector(segmentClicked(_:))
            contentStack.addArrangedSubview(button)
        }

        // 分段自身的固有宽度不依赖布局，立刻量一次，保证首轮 intrinsicContentSize 就正确；
        // 控件内部（字体/图标）就绪后再补量一次。
        measureFullContentWidth()
        invalidateIntrinsicContentSize()
        // 同步先算一次：宽度只依赖 intrinsicContentSize，不依赖布局完成，
        // 这样 setPath 返回时溢出态就已就绪（不再依赖 async 时序）。
        updateOverflowState()

        // 延迟到下一轮布局后再补算一次（控件内部字体/图标就绪后宽度可能微调）
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.measureFullContentWidth()
            self.invalidateIntrinsicContentSize()
            self.updateOverflowState()
        }
    }

    /// 全部分段（含被收起的左侧段）铺开的宽度。
    /// 单独存一份而不是读 `contentStack.fittingSize`：收起左侧段后 fittingSize 会变小，
    /// 面包屑随之变窄、行尾占位又变宽，可见区跟着缩小 → 再收一段，一路级联到只剩当前目录。
    private var fullContentWidth: CGFloat = 0

    private func measureFullContentWidth() {
        let views = contentStack.arrangedSubviews
        guard !views.isEmpty else {
            fullContentWidth = 0
            return
        }
        let widths = views.map { $0.intrinsicContentSize.width }
        fullContentWidth = contentStack.edgeInsets.left + contentStack.edgeInsets.right
            + widths.reduce(0, +)
            + contentStack.spacing * CGFloat(max(0, widths.count - 1))
    }

    // MARK: - 固有宽度

    /// 按**全部**分段参与布局，不吸收行内剩余空白。
    /// Row1 是「导航组 → 面包屑 → 弹性空白」，面包屑必须紧贴刷新按钮（规格 T-04）；
    /// 此前没有 intrinsicContentSize，栈视图只能靠 hugging 分配宽度，结果面包屑
    /// 被拉满整行、内部又靠右对齐，视觉上飘到了行尾。
    /// 行宽不足时本视图被压缩（抗压缩优先级 defaultLow），左侧整段收起并显示省略号。
    override var intrinsicContentSize: NSSize {
        guard fullContentWidth > 0 else {
            return NSSize(width: NSView.noIntrinsicMetric, height: 24)
        }
        return NSSize(width: fullContentWidth, height: 24)
    }

    // MARK: - 溢出检测

    /// 溢出时**整段**收起左侧分段（R4-03）。
    ///
    /// 旧实现只靠裁剪：靠右对齐的内容被行宽切在最左一段的中间，
    /// 半截文字（实测「Iris」显示成「ris」）压在省略号按钮下面。
    /// 现在按可见区宽度从右往左累加，放不下的整段隐藏，并给省略号预留位置。
    private func updateOverflowState() {
        // 防重入：本方法会改分段 isHidden，可能触发新一轮布局再回调 layout()
        guard !isUpdatingOverflow else { return }
        isUpdatingOverflow = true
        defer { isUpdatingOverflow = false }

        let views = contentStack.arrangedSubviews
        guard !views.isEmpty else {
            isOverflowing = false
            return
        }
        let available = clipContainer.bounds.width
        guard available > 0 else { return }

        let insets = contentStack.edgeInsets.left + contentStack.edgeInsets.right
        let gap = contentStack.spacing
        guard fullContentWidth > available else {
            if isOverflowing {
                for view in views { view.isHidden = false }
                isOverflowing = false
            }
            return
        }

        // 省略号也要占位，否则收起后仍会压在它下面
        let budget = available - insets - (overflowButton.intrinsicContentSize.width > 0
            ? overflowButton.frame.width + gap : 0)
        let widths = views.map { $0.intrinsicContentSize.width }
        var used: CGFloat = 0
        var firstVisible = views.count
        var index = views.count - 1
        while index >= 0 {
            let addition = widths[index] + (index == views.count - 1 ? 0 : gap)
            guard used + addition <= budget else { break }
            used += addition
            firstVisible = index
            index -= 1
        }
        // 当前目录（最后一段）永远保留，哪怕已经放不下
        if firstVisible >= views.count { firstVisible = views.count - 1 }

        for (position, view) in views.enumerated() {
            view.isHidden = position < firstVisible
        }
        isOverflowing = firstVisible > 0
    }

    override func layout() {
        super.layout()
        // 布局变化后重新检测溢出（窗口缩放等场景）。
        // 必须同步执行：async 版本在测试宿主/其它类已排满主队列时会被推迟到
        // 断言之后（跨类混跑时 284pt 溢出用例假红），且窗口缩放要求当拍就位。
        updateOverflowState()
    }

    // MARK: - 测试缝隙

    var segmentButtonsForTesting: [NSButton] {
        contentStack.arrangedSubviews.compactMap { $0 as? NSButton }
            .filter { !($0 is BreadcrumbChevronButton) }
    }
    var overflowButtonForTesting: NSButton { overflowButton }
    var isOverflowingForTesting: Bool { isOverflowing }

    // MARK: - 点击事件

    /// 点击路径段：跳转到该层级
    @objc private func segmentClicked(_ sender: NSButton) {
        guard let path = (sender as? BreadcrumbSegmentButton)?.absolutePath else { return }
        delegate?.breadcrumbBar(self, didSelectPath: path)
    }

    /// 点击 chevron 分隔符：弹出该层级同级目录下拉菜单
    /// chevron.representedPath = 其左侧段（上一段）的绝对路径
    /// 弹出的是"上一段所在父目录"下的同级目录列表（即上一段及其兄弟目录）
    @objc private func chevronClicked(_ sender: BreadcrumbChevronButton) {
        guard let segmentPath = sender.representedPath else { return }
        showSiblingMenu(for: segmentPath, anchorView: sender)
    }

    /// 点击左侧溢出省略号：弹出被裁剪掉的左侧路径段下拉菜单
    @objc private func overflowClicked(_ sender: BreadcrumbOverflowButton) {
        showOverflowMenu(anchorView: sender)
    }

    // MARK: - 同级目录下拉菜单

    /// 弹出同级目录下拉菜单。
    /// - Parameter segmentPath: 某层级的绝对路径
    /// - Parameter anchorView: 弹出锚点视图
    /// 菜单内容：segmentPath 所在父目录下的所有子目录（兄弟目录）。
    /// 当前 segmentPath 项标记为选中态。
    ///
    /// N01：目录枚举原本在点击瞬间同步读盘（网络卷 / 大目录会把主线程卡住），
    /// 现在父目录存在性判断留在主线程（一次 stat，毫秒级），
    /// 枚举与 isDirectory 探测全部下后台，回主线程才建菜单并弹出。
    /// 用 `siblingMenuGeneration` 防止连点时旧结果盖掉新菜单。
    private var siblingMenuGeneration = 0

    private func showSiblingMenu(for segmentPath: String, anchorView: NSView) {
        let url = URL(fileURLWithPath: segmentPath)
        let parentPath = url.deletingLastPathComponent().path
        let standardizedParent = (parentPath as NSString).standardizingPath

        // 父目录不存在或不可读则不弹
        guard FileManager.default.fileExists(atPath: standardizedParent) else { return }

        siblingMenuGeneration += 1
        let generation = siblingMenuGeneration
        weak var weakAnchor = anchorView

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let items = BreadcrumbBar.siblingDirectoriesSync(at: standardizedParent)
            DispatchQueue.main.async {
                guard let self, self.siblingMenuGeneration == generation,
                      let anchor = weakAnchor, anchor.window != nil else { return }
                self.presentSiblingMenu(items: items,
                                        parentPath: standardizedParent,
                                        segmentPath: segmentPath,
                                        anchorView: anchor)
            }
        }
    }

    /// 主线程建菜单并弹出（数据已就绪）。
    private func presentSiblingMenu(items: [String],
                                    parentPath: String,
                                    segmentPath: String,
                                    anchorView: NSView) {
        let menu = NSMenu()
        menu.autoenablesItems = false

        if items.isEmpty {
            let emptyItem = NSMenuItem(title: "无同级目录", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            for dirName in items {
                let fullPath = (parentPath as NSString).appendingPathComponent(dirName)
                let menuItem = NSMenuItem(title: dirName, action: #selector(siblingItemClicked(_:)), keyEquivalent: "")
                menuItem.target = self
                menuItem.representedObject = fullPath
                if fullPath == segmentPath {
                    menuItem.state = .on
                }
                menu.addItem(menuItem)
            }
        }

        // 在锚点视图下方弹出
        let location = NSPoint(x: 0, y: anchorView.bounds.height + 2)
        menu.popUp(positioning: nil, at: location, in: anchorView)
    }

    /// 获取指定目录下的子目录名（已排序，仅目录）。**阻塞读盘，必须在后台线程调用。**
    static func siblingDirectoriesSync(at dirPath: String) -> [String] {
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: dirPath) else { return [] }
        return contents.sorted().filter { name in
            let full = (dirPath as NSString).appendingPathComponent(name)
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: full, isDirectory: &isDir) && isDir.boolValue
        }
    }

    /// 测试钩子：直接暴露同步版本，便于断言排序与仅目录语义。
    func siblingDirectoriesForTesting(at dirPath: String) -> [String] {
        BreadcrumbBar.siblingDirectoriesSync(at: dirPath)
    }

    /// 选中同级目录菜单项：跳转
    @objc private func siblingItemClicked(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        delegate?.breadcrumbBar(self, didSelectPath: path)
    }

    // MARK: - 溢出菜单

    /// 弹出溢出菜单：显示被裁剪掉的左侧路径段（从根到当前层级的完整列表）
    private func showOverflowMenu(anchorView: NSView) {
        guard !segments.isEmpty else { return }

        let menu = NSMenu()
        menu.autoenablesItems = false

        // 列出所有分段（根 + 中间段），当前段（最后一段）也列出以便跳转
        for (index, seg) in segments.enumerated() {
            let isCurrent = (index == segments.count - 1)
            let menuItem = NSMenuItem(title: seg.name, action: #selector(overflowItemClicked(_:)), keyEquivalent: "")
            menuItem.target = self
            menuItem.representedObject = seg.absolutePath
            if isCurrent {
                menuItem.state = .on
            }
            menu.addItem(menuItem)
            // 段间加分隔符（除最后一段外）
            if index < segments.count - 1 {
                menu.addItem(.separator())
            }
        }

        let location = NSPoint(x: 0, y: anchorView.bounds.height + 2)
        menu.popUp(positioning: nil, at: location, in: anchorView)
    }

    /// 选中溢出菜单项：跳转
    @objc private func overflowItemClicked(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        delegate?.breadcrumbBar(self, didSelectPath: path)
    }

    // MARK: - 自定义绘制：溢出渐变蒙层（仿访达左端淡出效果）

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        super.updateLayer()
        guard let layer = layer else { return }
        // 溢出时在左端绘制渐变蒙层（从背景色到透明），让裁剪边界更自然
        if isOverflowing {
            let grad = CAGradientLayer()
            grad.frame = NSRect(x: 0, y: 0, width: 24, height: bounds.height)
            // 适配明暗模式：使用 windowBackgroundColor
            let bg = NSColor.windowBackgroundColor.usingColorSpace(.deviceRGB) ?? NSColor.white
            grad.colors = [ffLayerColor(bg, in: effectiveAppearance),
                           ffLayerColor(bg.withAlphaComponent(0), in: effectiveAppearance)]
            grad.startPoint = CGPoint(x: 0, y: 0.5)
            grad.endPoint = CGPoint(x: 1, y: 0.5)
            // 替换已有蒙层（避免叠加）
            layer.mask = nil
            // 注意：直接设 layer.mask 会裁掉整层；改用子层叠加渐变在省略号右侧
            // 此处简化：不设 mask，靠省略号按钮自身不透明背景遮挡即可
            _ = grad
        } else {
            layer.mask = nil
        }
    }

    // MARK: - 右键菜单（任务 B3 保留：复制路径/粘贴路径跳转/在访达中打开/在终端中打开）

    /// 面包屑右键（v0.8.1 Task 3.2 · C-03 场景）：仅路径级操作。
    /// 骨架与文案取自 `FFDynamicContextMenuBuilder.items(for: .breadcrumbBar)`，
    /// 顺序（复制路径 → 粘贴路径跳转 → 在访达中打开 → 在终端中打开）在那一处维护。
    override func menu(for event: NSEvent) -> NSMenu? {
        let titles = FFDynamicContextMenuBuilder.Titles.self
        let menu = NSMenu()
        for item in FFDynamicContextMenuBuilder.items(for: .breadcrumbBar(folderURL: URL(fileURLWithPath: path))) {
            if item.role == .separator {
                menu.addItem(.separator())
                continue
            }
            let selector: Selector?
            switch item.title {
            case titles.copyPath: selector = #selector(copyPathToClipboard)
            case titles.pastePathJump: selector = #selector(pastePathAndNavigate)
            case titles.revealInFinder: selector = #selector(openInFinder)
            case titles.openInTerminal: selector = #selector(openInTerminal)
            default: selector = nil
            }
            guard let selector else { continue }
            let menuItem = NSMenuItem(title: item.title, action: selector, keyEquivalent: "")
            menuItem.target = self
            switch item.title {
            case titles.copyPath: menuItem.image = FFIcon.template(.copy, size: FFIcon.Metrics.menu)
            case titles.pastePathJump: menuItem.image = FFIcon.template(.clipboardPaste, size: FFIcon.Metrics.menu)
            case titles.revealInFinder: menuItem.image = FFIcon.template(.folder, size: FFIcon.Metrics.menu)
            case titles.openInTerminal: menuItem.image = FFIcon.template(.terminal, size: FFIcon.Metrics.menu)
            default: break
            }
            menu.addItem(menuItem)
        }
        return menu
    }

    @objc private func copyPathToClipboard() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(path, forType: .string)
    }

    @objc private func pastePathAndNavigate() {
        guard let clipped = NSPasteboard.general.string(forType: .string) else { return }
        let trimmed = clipped.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // 验证路径存在
        if FileManager.default.fileExists(atPath: trimmed) {
            delegate?.breadcrumbBar(self, didSelectPath: trimmed)
        }
    }

    @objc private func openInFinder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    @objc private func openInTerminal() {
        // 批次 1 B1-09：用 NSWorkspace 打开 Terminal，避免 AppleEvents 自动化授权。
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            NSWorkspace.shared.open(folder)
            return
        }
        NSWorkspace.shared.open([folder], withApplicationAt: terminal,
                                configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }
}

// MARK: - BreadcrumbSegmentButton（路径分段按钮）

/// 路径分段按钮：透明背景，悬停显示圆角胶囊背景。
/// - 普通分段：secondaryLabelColor，12pt regular
/// - 当前分段（最后一段）：labelColor + accent 色文字，12pt semibold，带圆角胶囊背景
/// - 根分段：显示计算机图标（macpro/电脑 图标）+ 名称
private class BreadcrumbSegmentButton: NSButton {
    private var hoverTrackingArea: NSTrackingArea?
    private var isHovering = false {
        didSet { needsDisplay = true }
    }
    private let isCurrent: Bool
    private let isRoot: Bool
    /// E00：卡头轻量样式（无根图标、11.5pt 次级文字、当前段不上 accent 药丸）。
    private let isCardHeaderStyle: Bool
    /// 该分段对应的绝对路径（点击时回传）
    let absolutePath: String
    private let displayName: String

    init(name: String, absolutePath: String, isCurrent: Bool, isRoot: Bool, isCardHeaderStyle: Bool = false) {
        self.displayName = name
        self.absolutePath = absolutePath
        self.isCurrent = isCurrent
        self.isRoot = isRoot
        self.isCardHeaderStyle = isCardHeaderStyle
        super.init(frame: .zero)
        self.isBordered = false
        self.bezelStyle = .inline
        self.imagePosition = (isRoot && !isCardHeaderStyle) ? .imageLeading : .imageOnly
        self.translatesAutoresizingMaskIntoConstraints = false
        self.wantsLayer = true
        self.applyContinuousCorner(4)
        // Wave2 P0-3：恢复默认焦点环（原 .none 致键盘焦点完全不可见——审计焦点环 §4）
        self.focusRingType = .default
        self.toolTip = absolutePath

        configureAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 配置外观（标题颜色/字重 + 根图标）。响应明暗模式切换时也会调用。
    private func configureAppearance() {
        // E00：卡头样式改用低一档的灰阶，避免路径栏跟大标题抢主色。
        let color: NSColor = isCardHeaderStyle
            ? NSColor.secondaryLabelColor
            : (isCurrent ? FFAccent.current : NSColor.secondaryLabelColor)
        let weight: NSFont.Weight = (isCurrent && !isCardHeaderStyle) ? .semibold : .regular
        let font = FFDesign.Font.system(isCardHeaderStyle ? 11.5 : 12, weight: weight)

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center

        let attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: color,
            .font: font,
            .paragraphStyle: paragraph,
        ]
        self.attributedTitle = NSAttributedString(string: displayName, attributes: attrs)

        // 根分段显示图标：根卷用电脑图标，挂载卷用磁盘图标
        if isRoot && !isCardHeaderStyle {
            // 根卷用显示器、挂载卷用硬盘：Lucide 模板图，contentTintColor 负责染色
            let icon: FFIconName = absolutePath == "/" ? .monitor : .hardDrive
            self.image = FFIcon.template(icon, size: 13)
            self.contentTintColor = color
        }
    }

    // 增加 padding：水平 6pt 左右，垂直 2pt 上下
    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        size.width += 12
        size.height = max(size.height, 18)
        return size
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = hoverTrackingArea {
            removeTrackingArea(area)
        }
        let newArea = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(newArea)
        hoverTrackingArea = newArea
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        if isCurrent {
            // 当前分段：accent 色淡背景胶囊
            // E00：卡头当前段不上 accent 药丸（大标题已经强调过）。
            layer?.backgroundColor = isCardHeaderStyle
                ? NSColor.clear.cgColor
                : FFAccent.current.withAlphaComponent(0.12).cgColor
        } else if isHovering {
            layer?.backgroundColor = ffLayerColor(NSColor.controlBackgroundColor, in: effectiveAppearance)
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
    }

    /// 明暗模式切换时刷新外观
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        configureAppearance()
    }
}

// MARK: - BreadcrumbChevronButton（chevron 分隔符按钮）

/// 路径分段间的 chevron 分隔符按钮。
/// 点击弹出其左侧段所在父目录的兄弟目录下拉菜单。
/// 悬停时显示圆角背景 + 加深图标。
private class BreadcrumbChevronButton: NSButton {
    private var hoverTrackingArea: NSTrackingArea?
    private var isHovering = false {
        didSet { needsDisplay = true }
    }

    /// 该 chevron 左侧段的绝对路径（点击时弹出其兄弟目录）
    var representedPath: String?
    /// E00：卡头轻量样式（更小更淡的 chevron）。
    private var isCardHeaderStyle: Bool = false

    convenience init(isCardHeaderStyle: Bool) {
        self.init(frame: .zero)
        self.isCardHeaderStyle = isCardHeaderStyle
        self.contentTintColor = isCardHeaderStyle ? NSColor.quaternaryLabelColor : NSColor.tertiaryLabelColor
        // 宽度仍用 14pt 命中区（不再叠一条 10pt 约束，否则与 init(frame:) 的 14 冲突）。
        self.image = FFIcon.template(.chevronRight, size: isCardHeaderStyle ? 9 : 12)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.isBordered = false
        self.bezelStyle = .inline
        self.imagePosition = .imageOnly
        self.translatesAutoresizingMaskIntoConstraints = false
        self.wantsLayer = true
        self.applyContinuousCorner(3)
        // Wave2 P0-3：恢复默认焦点环（原 .none 致键盘焦点完全不可见——审计焦点环 §4）
        self.focusRingType = .default
        self.contentTintColor = NSColor.tertiaryLabelColor
        self.image = FFIcon.template(.chevronRight, size: 12)
        self.toolTip = "点击查看同级目录"

        // 固定尺寸（14x14，略大于原 12 以提高点击命中率）
        self.widthAnchor.constraint(equalToConstant: 14).isActive = true
        self.heightAnchor.constraint(equalToConstant: 14).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = hoverTrackingArea {
            removeTrackingArea(area)
        }
        let newArea = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(newArea)
        hoverTrackingArea = newArea
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        contentTintColor = NSColor.secondaryLabelColor
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        contentTintColor = NSColor.tertiaryLabelColor
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = isHovering
            ? ffLayerColor(NSColor.controlBackgroundColor, in: effectiveAppearance)
            : NSColor.clear.cgColor
    }
}

// MARK: - BreadcrumbOverflowButton（左侧溢出省略号按钮）

/// 左侧溢出省略号按钮（仿访达）。
/// 仅当路径内容超出可见宽度时显示。
/// 点击弹出完整路径分段下拉菜单（可跳转到任意被裁剪的层级）。
private class BreadcrumbOverflowButton: NSButton {
    private var hoverTrackingArea: NSTrackingArea?
    private var isHovering = false {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.isBordered = false
        self.bezelStyle = .inline
        self.imagePosition = .imageOnly
        self.translatesAutoresizingMaskIntoConstraints = false
        self.wantsLayer = true
        self.applyContinuousCorner(3)
        // Wave2 P0-3：恢复默认焦点环（原 .none 致键盘焦点完全不可见——审计焦点环 §4）
        self.focusRingType = .default
        self.contentTintColor = NSColor.secondaryLabelColor
        // 使用 ellipsis 图标（...）
        self.image = FFIcon.template(.ellipsis, size: 14)
        self.toolTip = "点击查看完整路径"

        self.widthAnchor.constraint(equalToConstant: 20).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = hoverTrackingArea {
            removeTrackingArea(area)
        }
        let newArea = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(newArea)
        hoverTrackingArea = newArea
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        contentTintColor = NSColor.labelColor
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        contentTintColor = NSColor.secondaryLabelColor
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = isHovering
            ? ffLayerColor(NSColor.controlBackgroundColor, in: effectiveAppearance)
            : NSColor.clear.cgColor
    }
}
