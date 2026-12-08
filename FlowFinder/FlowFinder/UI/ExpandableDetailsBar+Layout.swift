import Cocoa
import SwiftUI
import Defaults
import ImageIO
import UniformTypeIdentifiers
import AVFoundation
import PDFKit

extension ExpandableDetailsBar {
    // MARK: - 流动填充

    /// 流动顺序的全部行：单选 = 全部 8 常规行；多选 = 4 汇总行
    /// internal：流动顺序回归测试访问
    var flowOrderedRows: [NSView] {
        if selectedCount > 1 { return multiRows }
        guard entry != nil else { return [] }
        // 所有 tier 统一使用完整 8 行，不再按 tier 裁剪字段。
        // R-35 要求展开态 9 个字段全部可见（位置 / 创建日期不得丢失）。
        // M04：类型专属行已迁到 SwiftUI 详情大卡，流动顺序恒为 8 常规行。
        return infoRows
    }


    /// 在指定宽度下测量各行高度（列容器内全量替换后 flush 取值）
    func measuredRowHeights(of rows: [NSView], width: CGFloat) -> [CGFloat] {
        let rig = flowMeasureRig
        rig.host.frame.size.width = max(width, 1)
        setColumn(rig.column, rows: rows)
        rig.host.layoutSubtreeIfNeeded()
        let heights = rows.map { max($0.frame.height, 16) }
        setColumn(rig.column, rows: [])
        return heights
    }

    /// 重新摆放一列的行（全量替换 arranged 行；被移除的行从父视图摘除，由注册表数组持有生命周期）
    func setColumn(_ column: NSStackView, rows: [NSView]) {
        for view in column.arrangedSubviews {
            column.removeArrangedSubview(view)
            view.removeFromSuperview()
            // 流动重排只摘挂载、不动 infoRows/multiRows 注册表——测量步骤会全量摘除，
            // 若在这里注销注册表，后续重排就再也摆不回来（审查 Critical 修复）。
            // 溢出被摘除的行仍留在注册表中（持有生命周期，空间恢复时重新归位）
        }
        for row in rows {
            column.addArrangedSubview(row)
        }
    }

    /// 信息区可用尺寸（F-02）：由详情栏自身 bounds 与已知缩进推导。
    /// 重排发生在本次布局遍历之内，modules / 信息区等子视图 frame 仍是上一轮
    /// （折叠态 30pt）的旧值，而栏自身 bounds 已被约束引擎更新；
    /// 读子视图会把每列压到一行，且布局结束后不会再触发自愈重排。
    /// internal：布局回归测试需要同一份口径（裸容器里 clip 不会 settle 到目标高度）
    var infoAreaSizeForFlow: CGSize {
        let icon = iconWidthC?.constant ?? iconWidth
        let height = max(bounds.height - currentTopEdge - currentStatusBar, 1)
        let width = max(bounds.width - expandedSideInset * 2 - icon - iconDividerWidth, 1)
        return CGSize(width: width, height: height)
    }

    /// 流动填充重排（2026-10-23 D-03 / D-05）：按信息区宽度选列数（1–4），
    /// 把**全部**行均衡分配到各列；文档视图随内容增高，信息区纵向滚动。
    /// 触发点：高度/分界线拖拽、展开切换、refresh 末尾、面板尺寸变化。
    func rearrangeFlow() {
        // 挂载判定：已加入视图层级（含测试用普通容器承载）即可重排；
        // 不强制 window != nil——单元测试避免使用真实 NSWindow
        //（窗口簿记延迟块与测试裸释放竞态，曾致运行器 SIGSEGV）
        guard isExpanded || heightConstraint.constant > collapsedHeight + 1,
              window != nil || superview != nil else { return }
        updateIconEdge()
        let ordered = flowOrderedRows
        guard !ordered.isEmpty else {
            for column in columnViews { setColumn(column, rows: []) }
            // 空分支同样记录尺寸，避免 layout() 因 lastArrangedSize 滞后而反复触发重排（终审 Minor 8）
            lastArrangedSize = bounds.size
            return
        }

        let availableSize = infoAreaSizeForFlow
        let policyColumns = max(1, FFDetailsLayoutPolicy.scrollColumnCount(forWidth: availableSize.width))
        // v0.8.1 Task 2.1：展开卡只有 168pt 一档，列数统一由策略按信息区宽度推导。
        let columnCount = policyColumns
        let columnWidth = max(
            80,
            (availableSize.width - CGFloat(columnCount - 1) * FFDetailsFlowLayout.columnGap)
                / CGFloat(columnCount)
        )
        // D-05 B：不限行换行，宽度按实际列宽回填（移除固定 320）
        let valueWidth = max(80, columnWidth - 56)
        nameField.preferredMaxLayoutWidth = valueWidth
        locationField.preferredMaxLayoutWidth = valueWidth

        let heights = measuredRowHeights(of: ordered, width: availableSize.width)
        // 全部行都分配进列，不再按高度截断（D-03 栏内滚动）
        let layout = FFDetailsFlowLayout.scrollLayout(itemHeights: heights,
                                                      availableWidth: availableSize.width)
        applyColumnVisibility(count: max(1, layout.count))
        placeRows(ordered, layout: layout)
        lastArrangedSize = bounds.size
    }

    /// 显示前 count 列，其余隐藏。信息区 stack 的 fillEqually 会把可用宽度均分给可见列，
    /// 因此「隐藏多余列」同时完成了列宽重算。
    func applyColumnVisibility(count: Int) {
        let visible = max(1, min(count, max(columnViews.count, 1)))
        for (index, column) in columnViews.enumerated() {
            let shouldHide = index >= visible
            if column.isHidden != shouldHide {
                column.isHidden = shouldHide
            }
        }
    }

    /// 按列布局摆放行；未被任何列接收的行从视图层级摘除
    /// （注册表仍持有，栏变高后重新归位）
    func placeRows(_ ordered: [NSView], layout: [[Int]]) {
        var placed = Set<Int>()
        for (columnIndex, indexes) in layout.enumerated() where columnIndex < columnViews.count {
            var rows: [NSView] = []
            rows.reserveCapacity(indexes.count)
            for index in indexes where index < ordered.count {
                placed.insert(index)
                rows.append(ordered[index])
            }
            setColumn(columnViews[columnIndex], rows: rows)
        }
        for index in layout.count..<columnViews.count {
            setColumn(columnViews[index], rows: [])
        }
        for (index, row) in ordered.enumerated() where !placed.contains(index) {
            row.removeFromSuperview()
        }
    }

    /// 布局期挂起的重排标记：layout() 中禁止同步重排（layoutSubtreeIfNeeded 在布局中递归
    /// 属非法调用，系统 WarnOnce「already being laid out」）

    override func layout() {
        super.layout()
        updatePillShape()
        // S01（2026-12-04，Plan 06）· 卡宽变化必须同步进槽位数学。
        // 旧实现只在 syncUnifiedModel()（选中/展开/外观变化）里灌一次 bounds.width，
        // 拖动中缝 / 单双栏切换 / 终端抽屉上移这些纯几何事件于是不会刷新 K 档：
        // 卡变窄了槽位序列还停在宽档，多出来的圆钮就把最右 ✦ 顶出边界被裁。
        // updateCardWidth 自带「值未变直接返回」的短路，不会形成 layout 递归。
        dockModel.updateCardWidth(bounds.width)
        guard isExpanded || heightConstraint.constant > collapsedHeight + 1,
              bounds.size != lastArrangedSize, !isFlowDeferred else { return }
        isFlowDeferred = true
        // 布局期的重排与高度重新 clamp 推迟到本次布局结束后执行（去抖合并）
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isFlowDeferred else { return }
            self.isFlowDeferred = false
            // 收起态下不应用展开高度（调度与执行之间可能已收起——复核 Minor 1）
            guard self.isExpanded, !self.isHeightDragging else { return }
            // 窗口/面板缩小后重新 clamp 已应用高度（终审 Important 1）
            let applied = self.appliedTierHeight()
            if self.heightConstraint.constant != applied {
                self.heightConstraint.constant = applied
            }
            self.updateIconEdge()
            self.rearrangeFlow()
        }
    }


    // MARK: - Tier / Grip / Drag（2026-10-23 重做）

    /// 小白条点击：折叠 ↔ 展开（v0.8.1 只有两档）。空态不展开（沿用旧箭头禁用语义）。
    func handleGripClick() {
        if !isExpanded, entry == nil, selectedCount == 0 { return }
        let next = tierState.click()
        isExpanded = (next != .collapsed)
    }

    /// AX / VoiceOver 调档：折叠 ↔ 展开。
    func stepTier(up: Bool) {
        if tierState.tier == .collapsed, !up { return }
        if tierState.tier == .collapsed, entry == nil, selectedCount == 0 { return }
        switch (tierState.tier, up) {
        case (.collapsed, true):
            tierState = FFDetailsBarTierState(tier: .expanded)
            isExpanded = true
        case (.expanded, false):
            tierState = FFDetailsBarTierState(tier: .collapsed)
            isExpanded = false
        default:
            break
        }
    }

    /// 拉手拖动：高度 1:1 跟随，实时 clamp 到 [54, 大档]。松手才吸附（finishHeightDrag）。
    func applyHeightDrag(deltaY: CGFloat) {
        if !isExpanded, entry == nil, selectedCount == 0 { return }
        isHeightDragging = true
        let paneHeight = superview?.bounds.height ?? 0
        let maxHeight = FFDetailsLayoutPolicy.expandedHeight(forPaneHeight: paneHeight)
        let newHeight = min(max(heightConstraint.constant + deltaY,
                                FFDetailsTier.collapsed.height),
                            maxHeight)
        guard abs(newHeight - heightConstraint.constant) > 0.01 else { return }
        heightConstraint.constant = newHeight
        let expanded = newHeight > FFDetailsTier.collapsed.height + 1
        compactView.isHidden = expanded
        expandedView.isHidden = !expanded
        iconResizeHandle?.isHidden = !expanded
        // 拖动过程实时布局，否则 bounds 仍是旧高度，图标/列数会按旧尺寸计算
        superview?.layoutSubtreeIfNeeded()
        // F05：SwiftUI 大卡形态下拖拽期间**跳过旧 AppKit 的每帧重排** ——
        // `rearrangeFlow()` 会在每次 mouseDragged 里离屏重排 4 列栈，这是「拉手拖拽掉帧」的根因。
        // SwiftUI 树自己按高度重排，这里只需把新高度交给它。
        if !inspectorUsesSwiftUI {
            updateIconEdge()
            rearrangeFlow()
        }
        onHeightChanged?(newHeight)
    }

    /// 松手：按中点吸附（D-08 A），落盘并广播左右栏同步。
    func finishHeightDrag() {
        isHeightDragging = false
        let paneHeight = superview?.bounds.height ?? 0
        let snapped = tierState.snap(to: heightConstraint.constant, paneHeight: paneHeight)
        let wasExpanded = isExpanded
        isExpanded = (snapped != .collapsed)
        if wasExpanded == isExpanded {
            applyTier(animated: true)
        }
        NotificationCenter.default.post(name: .FFDetailsBarLayoutChanged, object: self)
    }

    /// 分界线拖拽：图标区宽 96–232，并与图标设定值联动（拖宽 = 放大）。
    func applyIconWidthDrag(deltaX: CGFloat) {
        guard isExpanded else { return }
        let modulesWidth = contentModules?.bounds.width ?? 0
        let upper = min(FFDetailsLayoutPolicy.maximumPreviewColumnWidth,
                        max(FFDetailsLayoutPolicy.minimumPreviewColumnWidth, modulesWidth - 200))
        let newWidth = min(max(iconWidth + deltaX,
                               FFDetailsLayoutPolicy.minimumPreviewColumnWidth),
                           upper)
        guard newWidth != iconWidth else { return }
        iconWidthOverride = newWidth
        iconWidth = newWidth
        previewIconSize = FFDetailsLayoutPolicy.clampedIconSize(newWidth - 32)
        updateIconEdge()
        rearrangeFlow()
    }

    /// 图标手柄 / 捏合：按当前档位可用高度封顶。
    func adjustIconSizeBy(_ delta: CGFloat) {
        let contentHeight = max(bounds.height - currentTopEdge - currentStatusBar, 1)
        let maxEdge = max(FFDetailsLayoutPolicy.minimumIconSize,
                          min(FFDetailsLayoutPolicy.maximumIconSize,
                              contentHeight - FFDetailsLayoutPolicy.iconVerticalPadding))
        let next = min(max(previewIconSize + delta, FFDetailsLayoutPolicy.minimumIconSize), maxEdge)
        guard abs(next - previewIconSize) >= 0.5 else { return }
        previewIconSize = next
        updateIconEdge()
        rearrangeFlow()
    }

    func finishIconSizeAdjustment() {
        Defaults[.detailsPreviewSize] = Double(previewIconSize)
        NotificationCenter.default.post(name: .detailsPreviewSizeChanged, object: self)
    }

    @objc func handleMagnify(_ recognizer: NSMagnificationGestureRecognizer) {
        let contentHeight = max(bounds.height - currentTopEdge - currentStatusBar, 1)
        let maxEdge = max(FFDetailsLayoutPolicy.minimumIconSize,
                          min(FFDetailsLayoutPolicy.maximumIconSize,
                              contentHeight - FFDetailsLayoutPolicy.iconVerticalPadding))
        switch recognizer.state {
        case .began:
            magnifyStartSize = previewIconSize
        case .changed:
            let start = magnifyStartSize ?? previewIconSize
            let next = min(max(start * (1 + recognizer.magnification),
                               FFDetailsLayoutPolicy.minimumIconSize), maxEdge)
            previewIconSize = next
            updateIconEdge()
            rearrangeFlow()
        case .ended, .cancelled:
            magnifyStartSize = nil
            finishIconSizeAdjustment()
        default:
            break
        }
    }

    func makeIconSizeMenu() -> NSMenu {
        let menu = NSMenu()
        let options: [(String, CGFloat)] = [
            ("默认（64pt）", 64),
            ("小（48pt）", 48),
            ("中（96pt）", 96),
            ("大（200pt）", 200),
        ]
        for (title, size) in options {
            let item = NSMenuItem(title: title,
                                  action: #selector(iconSizeMenuSelected(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = Double(size)
            menu.addItem(item)
        }
        return menu
    }

    @objc func iconSizeMenuSelected(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? Double else { return }
        applyPreviewIconSize(CGFloat(value))
        NotificationCenter.default.post(name: .detailsPreviewSizeChanged, object: self)
    }

    /// 监听另一侧详情栏的布局变更（拖左栏右栏同步）
    func observeLayoutChanged() {
        noteTokens.append(ffObserveSelector(.FFDetailsBarLayoutChanged, selector: #selector(layoutChangedRemotely)))
    }

    func observePreviewSizeChanged() {
        noteTokens.append(ffObserveSelector(.detailsPreviewSizeChanged, selector: #selector(previewSizeChangedRemotely)))
    }

    @objc func previewSizeChangedRemotely(_ note: Notification) {
        if let sender = note.object as? ExpandableDetailsBar, sender === self { return }
        applyPreviewIconSize(FFDetailsLayoutPolicy.storedIconSize(), persist: false)
    }

    @objc func layoutChangedRemotely(_ note: Notification) {
        // object 为 Any? 不能直接 !==（需类约束），先转换为详情栏类型再比较
        guard (note.object as? ExpandableDetailsBar) !== self else { return }
        isApplyingRemoteLayout = true
        defer { isApplyingRemoteLayout = false }
        tierState = FFDetailsBarTierState(tier: isExpanded ? .expanded : .collapsed)
        previewIconSize = FFDetailsLayoutPolicy.storedIconSize()
        let storedWidth = FFDetailsLayoutPolicy.storedPreviewColumnWidth()
        iconWidth = storedWidth
        iconWidthOverride = abs(storedWidth - FFDetailsLayoutPolicy.defaultPreviewColumnWidth) > 0.5
            ? storedWidth : nil
        applyTier(animated: false)
        updateIconEdge()
        rearrangeFlow()
    }

    /// 当前档位对应的实际高度。
    ///
    /// G02（2026-11-29）：唯一真源改为 `FFUnifiedDockMetrics.height(for:)` ——
    /// 态 1 = 28 / 态 2-3 = 44 / 态 4 = 245 / 态 5 = 76（26 + 6 + 44）。
    /// 旧实现把态 5 当 44pt 单行，规则药丸条只能锚在宿主之外（被裁切且点不到），
    /// 且非焦点态与折叠态用两套常数，容易出现「高度 28 但内容按 44 排版」的撕裂。
    ///
    /// 面板过矮时展开卡仍按面板高收敛（`FFDetailsLayoutPolicy.expandedHeight`），
    /// 这是唯一保留的几何收敛：245pt 卡塞不进 190pt 面板是物理事实。
    func appliedTierHeight() -> CGFloat {
        let state = resolvedDockState()
        if state == .expanded {
            return FFDetailsLayoutPolicy.expandedHeight(forPaneHeight: superview?.bounds.height ?? 0)
        }
        return FFUnifiedDockMetrics.height(for: state)
    }

    /// 五态的单一判定口（AI > 展开 > 非焦点 > 有选中 > 空选）。
    /// 高度、可见性、SwiftUI 状态三处都从这里取值，杜绝「三处各判一次」的撕裂。
    func resolvedDockState() -> FFBottomDockState {
        if isAICommandOpen { return .aiCommand }
        // Q03：原地过滤条与 AI 条同级（都在底坞原位变形），且优先于展开卡 ——
        // 用户按 ⌘F 时明确要「筛当前列表」，不能被上一轮的展开态抢走视线。
        if isFiltering { return .filtering }
        if tierState.tier != .collapsed { return .expanded }
        if !isDockFocusedPane { return .unfocused }
        if selectedCount > 0 || entry != nil { return .focusedSelected }
        return .focusedIdle
    }

    func setupDockActionRow() {
        // E06 第二段（2026-11-28）：动作行的唯一装配点。原先 addSubview 在 setupLargeCardChrome 里，
        // 那个方法随 AppKit 大卡退场后，动作行就成了没有 superview 的孤儿 —— 约束会抛
        // 「no common ancestor」。装配跟着约束一起放回这里。
        expandedView.addSubview(dockActionRow)
        dockActionRow.orientation = .horizontal
        dockActionRow.spacing = 8
        dockActionRow.alignment = .centerY
        dockActionRow.translatesAutoresizingMaskIntoConstraints = false
        dockActionRow.isHidden = true

        let specs: [(String, String, Selector)] = [
            ("arrow.up.forward.app", "打开", #selector(dockOpenTapped)),
            ("doc.on.doc", "复制", #selector(dockCopyTapped)),
            ("arrow.right.to.line", "移动到另一栏", #selector(dockMoveTapped)),
            ("ellipsis", "更多", #selector(dockMoreTapped)),
        ]
        for (symbol, label, action) in specs {
            // 统一走 FFIcon（L3 图标真源），不再直接用 SF Symbol 名。
            let image = FFIcon.template(FFIconName(symbol), size: 16)
            let button = NSButton(image: image, target: self, action: action)
            button.bezelStyle = .accessoryBarAction
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.translatesAutoresizingMaskIntoConstraints = false
            let widthC = button.widthAnchor.constraint(
                equalToConstant: FFMainWindowMetrics.Dock.singleAction)
            let heightC = button.heightAnchor.constraint(
                equalToConstant: FFMainWindowMetrics.Dock.singleAction)
            widthC.priority = .defaultHigh
            heightC.priority = .defaultHigh
            widthC.isActive = true
            heightC.isActive = true
            dockActionSizeConstraints.append(contentsOf: [widthC, heightC])
            button.setAccessibilityLabel(label)
            button.toolTip = label
            dockActionButtons.append(button)
            dockActionRow.addArrangedSubview(button)
        }
    }

    /// v0.8.1 Task 2.1：40pt 药丸右侧主操作圆钮 → 复制到另一栏（HTML `.circle-btn.sm.primary`）。
    @objc func compactCopyTapped() { onDockCopyToOther?() }

    /// 旧药丸右侧「复制到另一栏」圆钮：G02 起永久隐藏。
    ///
    /// 它的语义已由统一底坞槽位里的 copy 动作承担（K 档外露序列），旧圆钮留在视图树只为
    /// 不牵动历史断言；一旦它重新可见，就会和 SwiftUI 主药丸在同一块像素上叠两层。
    func syncCompactCopyButton() {
        compactCopyButton.isHidden = true
        syncDockModel()
    }

    /// T08：把收起态要显示的东西推给 SwiftUI 内容层。
    ///
    /// 数据来源刻意复用既有字段（`compactNameField` / `compactSubField` / `smallIconView`），
    /// 这样「谁决定文案」仍然只有一处 —— AppKit 的 `refresh()` 逻辑一字未改，
    /// SwiftUI 只是同一份结果的另一个画布。文案跟不上的 bug 会先在 AppKit 侧暴露。
    func syncDockModel() {
        let image = compactShowsWorkspaceIcon ? smallIconView.image : nil
        dockModel.apply(name: compactNameField.stringValue,
                        sub: compactSubField?.stringValue ?? "",
                        icon: dockPlaceholderIconName,
                        iconImage: image,
                        reservesCopySlot: !isExpanded && selectedCount == 1 && entry != nil)
        syncDockState()
    }

    /// D07 → G02：把五态与全部显示数据交给统一底坞的唯一同步口。
    ///
    /// 判定顺序仍是「互斥优先级」：AI 条 > 展开卡 > 非焦点 > 有选中 > 空选 ——
    /// 顺序错了会出现「AI 条上还画着六个动作圆钮」这种撕裂，单测锁顺序。
    func syncDockState() {
        syncUnifiedModel()
    }


    @objc func dockOpenTapped() { onDockOpen?() }
    @objc func dockCopyTapped() { onDockCopy?() }
    @objc func dockMoveTapped() { onDockMove?() }
    @objc func dockMoreTapped() { onDockMore?() }

    /// R3-2 / 2026-11-06：旧动作行只在多选展开态出现。
    /// refresh()（含「无选中」「多选」两处提前 return）与 updateExpandedBodyState()
    /// 共用此判定，避免显隐被不同分支各写一份而漂移。
    func syncDockActionRowVisibility() {
        let multipleSelection = selectedCount > 1 && !selectedFiles.isEmpty
        dockActionRow.isHidden = !multipleSelection
    }

    /// 展开过程中栏宽先由 340 变到卡片宽度；列数必须在宽度落定后再判断。
    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - frame.width) > 0.5
        super.setFrameSize(newSize)
        guard widthChanged, isExpanded else { return }
        DispatchQueue.main.async { [weak self] in
            self?.rearrangeFlow()
        }
    }



    var tagsValueSuperviewForTesting: NSView? { tagsValueViewRef?.superview }
    var descriptionSuperviewForTesting: NSView? { descriptionField.superview }
    var tagsRowSuperviewForTesting: NSView? { tagsRowView }
    var descRowSuperviewForTesting: NSView? { descRowView }

    var topGripHiddenForTesting: Bool { gripHandle?.isHidden ?? true }
    var largePreviewSizeForTesting: CGFloat { previewIconSize }
    func setTierForTesting(_ tier: FFDetailsTier) {
        tierState = FFDetailsBarTierState(tier: tier)
        applyTier(animated: false)
    }

    var dockActionRowForTesting: NSStackView { dockActionRow }
    var dockActionButtonsForTesting: [NSButton] { dockActionButtons }
    var isDockNarrowForTesting: Bool { isDockNarrow }
    /// 供测试（H02）：这一侧底坞当前是否处于焦点态（态 2/3 满带 vs 态 1 小药丸）。
    var isDockFocusedForTesting: Bool { isDockFocusedPane }

    /// D07：由窗口告诉这一侧「我是不是焦点卡片」。非焦点降到态 1 小药丸。
    func setDockFocused(_ focused: Bool) {
        guard focused != isDockFocusedPane else { return }
        isDockFocusedPane = focused
        // 态 1 是 28pt、态 2/3 是 40pt —— 焦点切换必须重算高度，否则小药丸仍是满带。
        //
        // 真缺陷（2026-11-27 全量 55 红）：构造期（showImmediately:false / 首帧）窗口尚未上屏，
        // 此时走 applyTier 会在 performLayout 里对整窗 layoutIfNeeded()，连带触发卡片流接管，
        // 把 hero 标题压成 0、把导航按钮宽度压成 0，并让 45 条布局用例整批翻红。
        // 纪律与 refreshTitleHeaderMode 一致：未上屏只改高度常量，布局交给上屏后的自然周期。
        guard window?.isVisible ?? false else {
            let height = appliedTierHeight()
            if abs(heightConstraint.constant - height) > 0.5 {
                heightConstraint.constant = height
                onHeightChanged?(height)
            }
            syncDockModel()
            return
        }
        applyTier(animated: true)
        syncDockModel()
    }

    /// B2 §3.6：焦点栏 <380 时动作下移到底行，只保留 2 个主操作 + 更多（隐藏“移动”）。
    func setDockNarrow(_ narrow: Bool) {
        guard narrow != isDockNarrow else { return }
        isDockNarrow = narrow
        if dockActionButtons.count == 4 {
            dockActionButtons[2].isHidden = narrow
        }

    }

    /// B2 §3.6：双栏底坞 44pt，单栏 54pt；展开档位高度不变，拉手/预览/动作钮同步缩小。
    func setCompactDock(_ compact: Bool) {
        isCompactDock = compact
        let d = FFMainWindowMetrics.Dock.self
        let action = compact ? d.dualAction : d.singleAction
        for constraint in dockActionSizeConstraints {
            constraint.constant = action
        }

        // v0.8.1：底坞高度固定 44pt，单/双栏不再分档（只缩拉手与动作钮）。
        let target = FFDockLayoutContract.collapsedHeight
        if abs(collapsedHeight - target) > 0.5 {
            let wasCollapsed = tierState.tier == .collapsed
            collapsedHeight = target
            if wasCollapsed {
                heightConstraint.constant = target
                onHeightChanged?(target)
            }
        }
        updatePillShape()
        if isExpanded { rearrangeFlow() }
    }

    /// 收起态是药丸（圆角 = 高度/2 = 27）；展开态是卡片（12pt 圆角），
    /// 不能把药丸半径套到展开卡片上，否则内容会被半圆端裁掉。
    func updatePillShape() {
        // v0.8.1 Task 2.3：AI 输入条是 44pt 药丸形态（半径 22），与展开卡 12pt 互斥。
        let radius: CGFloat
        if isAICommandOpen {
            radius = collapsedHeight / 2
        } else {
            radius = isExpanded ? FFVisualTokens.Radius.details : collapsedHeight / 2
        }
        guard abs((layer?.cornerRadius ?? 0) - radius) > 0.01 else { return }
        layer?.ff_applyContinuousCorner(radius)
        glassBackgroundView?.layer?.ff_applyContinuousCorner(radius)
        glassBorderView?.layer?.ff_applyContinuousCorner(radius)
        if #available(macOS 26.0, *), let glass = glassSurfaceView as? NSGlassEffectView {
            glass.cornerRadius = radius
        }
    }

    /// 展开/收起时与展开卡无关的那些「真值」几何：顶部小白条、状态行、预览边长。
    ///
    /// E06 第二段（2026-11-28）：旧 AppKit 展开卡退场后，这些显隐/常量仍要有人写 ——
    /// 它们是拉手、状态行与预览边长的唯一真源，测试仍按它们验收。
    func applyExpandedChrome() {
        let expanded = tierState.tier != .collapsed
        let usesBody = expanded && selectedCount == 1 && entry != nil
        gripHandle?.isHidden = usesBody || !expanded
        statusLabel?.isHidden = !expanded || usesBody
        expandedTopC?.constant = usesBody ? 8 : topEdgeHeight
        expandedBottomC?.constant = usesBody ? -expandedHandleHeight : -statusBarHeight
        modulesTopC?.constant = usesBody ? 44 : 0

        let target: CGFloat? = usesBody ? FFDetailsLayoutPolicy.expandedPreviewEdge : nil
        if let target {
            if iconSizeBeforeLarge == nil { iconSizeBeforeLarge = previewIconSize }
            if abs(previewIconSize - target) > 0.5 { applyPreviewIconSize(target, persist: false) }
        } else if let previous = iconSizeBeforeLarge {
            iconSizeBeforeLarge = nil
            applyPreviewIconSize(previous, persist: false)
        }
    }

    /// 应用当前档位：高度、压缩/展开视图、拉手、动画与底部留白回调。
    func applyTier(animated: Bool) {
        let height = appliedTierHeight()
        heightConstraint.constant = height
        let expanded = tierState.tier != .collapsed
        isSyncingExpandedFlag = true
        isExpanded = expanded
        isSyncingExpandedFlag = false
        // G02（2026-11-29）：五态统一底坞是唯一可见表面。
        // 旧三件套（收起药丸 / AppKit 展开卡 / NSTextField AI 条）全部退成永久隐藏的死外壳：
        // 它们仍在视图树里（60 余条历史断言与几何钩子仍读它们的 frame），但既不画像素，
        // 也不接收点击。任何「两套表面同时可见」都是回归。
        let aiOpen = isAICommandOpen
        compactView.isHidden = true
        expandedView.isHidden = true
        aiCommandView.isHidden = true
        compactCopyButton.isHidden = true
        // 旧 40pt 外挂 AI 圆钮同样退场：✦ 圆钮现在在底坞最右，不再戳出 28pt 小药丸。
        onLegacyToolOrbShouldHide?()
        installUnifiedDockIfNeeded()
        // 旧玻璃底 / 描边 / 深色染色层 / 顶部小白条 / 旧展开卡宿主全部退场：
        // 它们会在统一底坞底下再画一层「死灰实底 + 白线」，正是 26112902 态 2 发灰的成因。
        glassBackgroundView?.isHidden = true
        glassBorderView?.isHidden = true
        cardTintView?.isHidden = true
        gripHandle?.isHidden = true
        inspectorHost?.isHidden = true
        // E02：245pt 展开卡改由 SwiftUI 详情大卡呈现 —— 旧 AppKit 展开子视图让位，
        // 但**不删除**（E06 才剥离）：出问题时把这两行反过来就能整体回退。
        // 懒建：只有真的进入展开态才创建 SwiftUI 宿主。
        // 早期版本在这里无条件建 —— 每个详情栏都挂一棵完整 SwiftUI 视图树，
        // 全量回归里整进程内存被抬到 800MB+，直接把「峰值 < 650MB」那条压红。
        // G02：245pt 展开卡现在由统一底坞里的 FFBottomDockInspectorView 绘制。
        // 旧 NSHostingView<FFBottomDockInspectorView> 不再创建 —— 两棵同样的树会叠画，
        // 且在 1345 条用例的宿主里会白抬一整片 SwiftUI 视图树的内存。
        inspectorHost?.isHidden = true
        applyExpandedChrome()
        dividerIconToCol1?.isHidden = !expanded || aiOpen
        iconResizeHandle?.isHidden = !expanded || aiOpen
        // R3 三态宽度（2026-11-01 22:55 用户裁定）：展开卡左右各 8。
        // 旧 large 档 16 是确认稿固定几何残留，已随 340/568/552 一并废止。
        let inset: CGFloat = 8
        expandedSideInset = inset
        expandedLeadingC?.constant = inset
        expandedTrailingC?.constant = -inset
        statusLeadingC?.constant = inset
        statusTrailingC?.constant = -inset
        updatePillShape()
        syncCompactCopyButton()
        refreshAICommandBarContent()

        if expanded {
            loadThumbnail()
        }

        let performLayout = { [weak self] in
            self?.window?.layoutIfNeeded()
            self?.updateIconEdge()
            self?.rearrangeFlow()
            self?.lastArrangedSize = self?.bounds.size ?? .zero
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animated, !reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                // 弹性档位切换：0.36s，末段轻微过冲，收起/展开同一节奏。
                context.duration = 0.36
                context.allowsImplicitAnimation = true
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.18, 0.36, 1.0)
                performLayout()
            }
        } else {
            performLayout()
        }

        syncDockModel()
        // 通知外部同步列表底部留白（收起/展开/吸附都会改变遮挡高度）
        onHeightChanged?(height)
        onTierChanged?()
    }

}
