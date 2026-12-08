import AppKit

/// v0.8.1 Task 1.2 · 总览浮层（设计系统 .expose-overlay / .expose-grid）。
///
/// 右上角 ⊞ 按钮或悬停 350ms 展开：把全部卡片排成网格，点任一格回到该卡。
/// 只做展示与回调，不持有卡片数据源。
final class FFCardOverviewOverlayView: NSView, NSSearchFieldDelegate {

    /// 一格的展示数据。
    struct Tile: Equatable {
        let id: UUID
        let title: String
        let subtitle: String
        let isFocused: Bool
        let isLocked: Bool

        init(id: UUID, title: String, subtitle: String = "", isFocused: Bool = false, isLocked: Bool = false) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.isFocused = isFocused
            self.isLocked = isLocked
        }
    }

    static let tileHeight: CGFloat = 198
    static let minTileWidth: CGFloat = 220
    static let gridGap: CGFloat = 12
    static let cornerRadius: CGFloat = 14

    var onSelect: ((UUID) -> Void)?
    var onClose: (() -> Void)?

    private let searchField = NSSearchField()
    private let closeButton = FFCircleIconButton()
    private let scrollView = NSScrollView()
    private let rowsStack = NSStackView()
    /// 当前列数（测试用；由 rebuildGrid 计算后写入）。
    private var columnCount = 1
    private var tiles: [Tile] = []
    /// B20（Plan 08 · M4）：搜索框当前的过滤词 —— rebuildGrid 按它过滤后上屏。
    private var filterQuery: String = ""
    /// B20：上一次 rebuild 用的列数，layout 里只在列数真的变了才重建（避免抖动）。
    private var tileViews: [FFOverviewTileView] = []

    var tileCount: Int { tileViews.count }
    var currentTiles: [Tile] { tiles }
    var searchText: String { searchField.stringValue }

    /// B20 测试钩子：模拟用户在搜索框里打字 —— 走与真实输入**同一条** searchChanged 路径，
    /// 不另写一份过滤逻辑（否则测试守的是钩子，不是产品行为）。
    func setSearchTextForTesting(_ text: String) {
        searchField.stringValue = text
        searchChanged(searchField)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    override var isOpaque: Bool { false }

    private func setupUI() {
        wantsLayer = true
        layer?.ff_applyContinuousCorner(Self.cornerRadius)
        layer?.masksToBounds = true
        // P7：动态色必须按当前外观解析，并在外观切换时重刷（否则深色下浮层仍是浅底）。
        layer?.backgroundColor = ffLayerColor(NSColor.controlBackgroundColor, in: effectiveAppearance)
        layer?.borderWidth = 0.5
        layer?.borderColor = ffLayerColor(NSColor.separatorColor, in: effectiveAppearance)
        translatesAutoresizingMaskIntoConstraints = false

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = "搜索卡片"
        searchField.font = FFDesign.Font.system(11.5)
        // B20（Plan 08 · M4 · P1）：这个搜索框以前只被 addSubview 进来，
        // **从未设 delegate、从未参与 rebuildGrid** —— 打字毫无反应，纯装饰。
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchChanged(_:))
        searchField.sendsSearchStringImmediately = true
        addSubview(searchField)

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.setIcon(.x)
        closeButton.tooltipText = "收起总览 (Esc)"
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        addSubview(closeButton)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        // B21：总览网格同样走 overlay 细滚动条（传统常驻粗槽会横穿玻璃浮层）。
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        // P6：总览网格必须挂在翻转容器里，否则卡片少于 4 张时会沉到浮层底部。
        let flippedHost = FFFlippedDocumentView()
        flippedHost.translatesAutoresizingMaskIntoConstraints = false
        flippedHost.addSubview(rowsStack)
        scrollView.documentView = flippedHost
        addSubview(scrollView)

        // 第一百四十九轮：网格从 NSGridView 换成「纵向 NSStackView 套横向 NSStackView」。
        //
        // 为什么必须换：NSGridView 的列宽按内容内在尺寸分配，格子视图没有 intrinsic
        // 宽度时会把剩余空间全塞给第一列 —— 真机 1400×900、2 张卡实测成
        // 「第一格 1093pt + 第二格 218pt」的畸形行（列数已经收敛到 2 也没救）。
        // 横向 NSStackView 用 `distribution = .fillEqually` 才是真正的等分，
        // 与「总览＝全部卡片等权平铺」的语义一致。
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.distribution = .fill
        rowsStack.spacing = Self.gridGap

        // 翻转容器里把网格四边钉满并跟内容宽度走，滚动高度由网格自身撑开。
        NSLayoutConstraint.activate([
            flippedHost.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            flippedHost.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            flippedHost.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            flippedHost.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            rowsStack.topAnchor.constraint(equalTo: flippedHost.topAnchor, constant: 4),
            rowsStack.leadingAnchor.constraint(equalTo: flippedHost.leadingAnchor),
            rowsStack.trailingAnchor.constraint(equalTo: flippedHost.trailingAnchor),
            rowsStack.bottomAnchor.constraint(equalTo: flippedHost.bottomAnchor, constant: -4)
        ])

        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            searchField.widthAnchor.constraint(equalToConstant: 200),
            searchField.heightAnchor.constraint(equalToConstant: 26),

            closeButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),

            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        ])
    }

    /// P7：外观切换重刷浮层底色与描边。
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        wantsLayer = true
        layer?.backgroundColor = ffLayerColor(NSColor.controlBackgroundColor, in: effectiveAppearance)
        layer?.borderColor = ffLayerColor(NSColor.separatorColor, in: effectiveAppearance)
    }

    @objc private func closeTapped() {
        onClose?()
    }

    /// 供测试：模拟点击某一格（走与真实点击相同的回调路径）。
    func selectTileForTesting(_ id: UUID) {
        guard tiles.contains(where: { $0.id == id }) else { return }
        onSelect?(id)
    }

    /// 外观显式传入（与 `FFWorkspaceCardView.refreshAppearance(in:)` 同一套约定）。
    ///
    /// 为什么必须显式传：浮层是纯代码 `addSubview` 加进容器的，切主题时
    /// `viewDidChangeEffectiveAppearance` 在这条路径上不保证触发（P9 已实证），
    /// 而格子自己的 `effectiveAppearance` 会滞后一轮 —— 无参刷新会把新主题
    /// 按旧外观画一遍。
    func refreshAppearance(in appearance: NSAppearance?) {
        guard let appearance else { return }
        self.appearance = appearance
        layer?.backgroundColor = ffLayerColor(NSColor.controlBackgroundColor, in: appearance)
        layer?.borderColor = ffLayerColor(NSColor.separatorColor, in: appearance)
        for tile in tileViews { tile.refreshAppearance(in: appearance) }
    }

    /// 每格当前的 layer 底色（测试读真实渲染层，不看数据模型）。
    var tileBackgroundColorsForTesting: [CGColor] {
        tileViews.map { $0.layer?.backgroundColor ?? NSColor.clear.cgColor }
    }

    /// 网格实际列数（测试钉住「列数不得超过格子数」）。
    var gridColumnCountForTesting: Int { columnCount }

    /// 每格实际宽度（测试钉住「同行等宽」，NSGridView 的畸形行只有量宽度才抓得到）。
    var tileWidthsForTesting: [CGFloat] { tileViews.map { $0.frame.width } }

    /// 全量重建（卡片数量变化时才走这里）。
    func update(tiles: [Tile]) {
        self.tiles = tiles
        rebuildGrid()
    }

    /// B20：按搜索词过滤（标题 / 副标题，大小写不敏感；空词还原全部）。
    private func filteredTiles() -> [Tile] {
        let q = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return tiles }
        return tiles.filter { tile in
            tile.title.range(of: q, options: .caseInsensitive) != nil
                || tile.subtitle.range(of: q, options: .caseInsensitive) != nil
        }
    }

    @objc private func searchChanged(_ sender: NSSearchField) {
        filterQuery = sender.stringValue
        rebuildGrid()
    }

    /// B20：窗口调宽必须重排列数 —— 旧实现只在 update(tiles:) 时算过一次，
    /// 拉到全屏后仍是两列、右侧空一大块。这里只在「列数真的变了」时才重建。
    override func layout() {
        super.layout()
        guard !tiles.isEmpty, bounds.width > 0 else { return }
        let capacity = max(1, Int(bounds.width / (Self.minTileWidth + Self.gridGap)))
        let columns = max(1, min(capacity, filteredTiles().count))
        guard columns != columnCount else { return }
        rebuildGrid()
    }

    private func rebuildGrid() {
        for view in rowsStack.arrangedSubviews {
            rowsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        tileViews.removeAll()
        let visible = filteredTiles()
        guard !visible.isEmpty else { columnCount = 1; return }
        // 列数不超过格子数：否则尾部空列会白占宽度（2 张卡时右侧留一大块空白）。
        let capacity = max(1, Int(bounds.width > 0 ? bounds.width / (Self.minTileWidth + Self.gridGap) : 3))
        let columns = max(1, min(capacity, visible.count))
        columnCount = columns
        var index = 0
        while index < visible.count {
            let slice = visible[index..<min(index + columns, visible.count)]
            let rowStack = NSStackView()
            rowStack.translatesAutoresizingMaskIntoConstraints = false
            rowStack.orientation = .horizontal
            rowStack.alignment = .top
            // 等分才是总览的语义：NSGridView 会按内在尺寸偏心，第一格吃掉剩余宽度。
            rowStack.distribution = .fillEqually
            rowStack.spacing = Self.gridGap
            for tile in slice {
                let view = FFOverviewTileView(tile: tile)
                view.onSelect = { [weak self] id in self?.onSelect?(id) }
                view.translatesAutoresizingMaskIntoConstraints = false
                view.heightAnchor.constraint(equalToConstant: Self.tileHeight).isActive = true
                tileViews.append(view)
                rowStack.addArrangedSubview(view)
            }
            rowsStack.addArrangedSubview(rowStack)
            rowStack.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
            index += columns
        }
    }
}

/// 总览网格里的一格（.expose-card）。
private final class FFOverviewTileView: NSView {

    let tile: FFCardOverviewOverlayView.Tile
    var onSelect: ((UUID) -> Void)?
    private var hovering = false { didSet { applyAppearance() } }
    private var tracking: NSTrackingArea?

    init(tile: FFCardOverviewOverlayView.Tile) {
        self.tile = tile
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var isOpaque: Bool { false }

    private func setupUI() {
        wantsLayer = true
        layer?.ff_applyContinuousCorner(13)
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: tile.title)
        title.translatesAutoresizingMaskIntoConstraints = false
        title.font = FFDesign.Font.system(12, weight: .bold)
        title.lineBreakMode = .byTruncatingTail
        addSubview(title)

        let subtitle = NSTextField(labelWithString: tile.subtitle)
        subtitle.translatesAutoresizingMaskIntoConstraints = false
        subtitle.font = FFDesign.Text.xs
        subtitle.textColor = .tertiaryLabelColor
        subtitle.lineBreakMode = .byTruncatingTail
        addSubview(subtitle)

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            title.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            subtitle.trailingAnchor.constraint(equalTo: title.trailingAnchor)
        ])
        applyAppearance()
    }

    private func applyAppearance() {
        guard let layer else { return }
        // 第一百四十九轮（真机缺陷）：这里的动态色此前直接取 `.cgColor`，
        // 拿到的是「赋值那一刻」的死值 —— 深色模式下每一格都停在浅色
        // windowBackgroundColor（纯白 #FFFFFF），而格内标题用 `.labelColor`
        // 动态变白，于是整格是「白底白字」：真机像素实测 (255,255,255) 满值，
        // 且标题带内 0 个暗像素（文字完全不可见）。
        // 修法同 P7/P9：写进 CALayer 的颜色一律经 `ffLayerColor` 按当前外观解析，
        // 并在外观切换时重刷。
        let appearance = effectiveAppearance
        if tile.isFocused {
            layer.borderColor = ffLayerColor(FFAccent.current, in: appearance)
            layer.borderWidth = 1.5
            layer.backgroundColor = ffLayerColor(FFAccent.current.withAlphaComponent(0.10), in: appearance)
        } else if hovering {
            layer.borderColor = ffLayerColor(FFAccent.current.withAlphaComponent(0.45), in: appearance)
            layer.borderWidth = 1
            layer.backgroundColor = ffLayerColor(NSColor.controlBackgroundColor, in: appearance)
        } else {
            layer.borderColor = ffLayerColor(NSColor.separatorColor, in: appearance)
            layer.borderWidth = 1
            layer.backgroundColor = ffLayerColor(NSColor.windowBackgroundColor, in: appearance)
        }
    }

    /// 外观切换重刷（浮层本身已有同名实现，格子此前漏了）。
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        wantsLayer = true
        applyAppearance()
    }

    /// 外观显式传入版本（见 `FFCardOverviewOverlayView.refreshAppearance(in:)`）。
    func refreshAppearance(in appearance: NSAppearance?) {
        guard let appearance else { return }
        self.appearance = appearance
        applyAppearance()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func mouseUp(with event: NSEvent) {
        onSelect?(tile.id)
    }
}