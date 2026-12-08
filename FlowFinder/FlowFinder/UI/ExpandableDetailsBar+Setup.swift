import Cocoa
import SwiftUI
import Defaults
import ImageIO
import UniformTypeIdentifiers
import AVFoundation
import PDFKit

extension ExpandableDetailsBar {
    // MARK: - Setup

    @objc func refreshThemeColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let palette = FFDetailsCardPalette.palette(isDark: isDark)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            cardTintView?.layer?.backgroundColor = palette.tint.cgColor
            cardTintView?.isHidden = !isDark
            glassBorderView?.layer?.borderColor = palette.border.cgColor
        }
        gripHandle?.refreshAppearance()
        iconResizeHandle?.refreshAppearance()
        needsDisplay = true
    }

    /// 安装液态玻璃背景：玻璃在最底层，内容在其上（避免拦截鼠标）。
    func installGlassBackground() {
        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        host.wantsLayer = true
        host.layer?.ff_applyContinuousCorner(collapsedHeight / 2)
        host.layer?.cornerCurve = .continuous
        // H03：底坞本体要「浮」在卡片之上（12pt 呼吸 + 双层外投影），
        // 宿主层一旦裁切就把阴影整块切掉，只留一条硬边。
        // 玻璃宿主本身 backgroundColor 是 clear、真正可见的是 unifiedHost 的
        // SwiftUI 表面，放开 masksToBounds 不会漏出任何内容。
        host.layer?.masksToBounds = false
        host.layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(host)
        glassBackgroundView = host

        // A1 v3 同批（2026-11-01）：详情栏卡片本体的液态玻璃把覆盖其上的预览图标/
        // 字段文字全部材质化（用户实测「展开后详情图标糊」的大头）。短路 glass 分支
        // 走 NSVisualEffectView 传统材质；glassSurfaceView 置 nil 由旧逻辑兜底。
        if false, #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = collapsedHeight / 2
            glass.appearance = NSApp.appearance
            glass.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(glass)
            glassSurfaceView = glass
            NSLayoutConstraint.activate([
                glass.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                glass.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                glass.topAnchor.constraint(equalTo: host.topAnchor),
                glass.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            ])
        } else {
            let effect = NSVisualEffectView()
            effect.material = ProcessInfo.processInfo.environment["FF_MAT"] == nil ? .underWindowBackground : .menu
            effect.blendingMode = .withinWindow
            effect.state = .active
            effect.appearance = NSApp.appearance
            effect.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(effect)
            NSLayoutConstraint.activate([
                effect.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                effect.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                effect.topAnchor.constraint(equalTo: host.topAnchor),
                effect.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            ])
        }

        let tint = NSView()
        tint.translatesAutoresizingMaskIntoConstraints = false
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor.clear.cgColor
        tint.isHidden = true
        host.addSubview(tint)
        cardTintView = tint
        NSLayoutConstraint.activate([
            tint.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            tint.topAnchor.constraint(equalTo: host.topAnchor),
            tint.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])

        let border = NSView()
        border.translatesAutoresizingMaskIntoConstraints = false
        border.wantsLayer = true
        border.layer?.ff_applyContinuousCorner(collapsedHeight / 2)
        border.layer?.cornerCurve = .continuous
        border.layer?.borderWidth = 0.5
        border.layer?.borderColor = ffLayerColor(NSColor.separatorColor.withAlphaComponent(0.65), in: effectiveAppearance)
        border.layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(border)
        glassBorderView = border

        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.topAnchor.constraint(equalTo: topAnchor),
            host.bottomAnchor.constraint(equalTo: bottomAnchor),
            border.leadingAnchor.constraint(equalTo: leadingAnchor),
            border.trailingAnchor.constraint(equalTo: trailingAnchor),
            border.topAnchor.constraint(equalTo: topAnchor),
            border.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        // 动态形状：药丸/胶囊半径 = 当前高度 / 2（由 updatePillShape 在布局期同步）。
        layer?.ff_applyContinuousCorner(collapsedHeight / 2)
        layer?.cornerCurve = .continuous
        // N00（2026-12-02）：底坞矩形脏影治本。
        // 这层 AppKit 外壳是**矩形**（连续圆角只作用于 layer 的背景/边框，不作用于 shadowPath），
        // 一旦挂上 0.14/12 的投影，卡底就会横贯一条灰矩形脏底框（真机右卡底部实测）。
        // 阴影与折射全部交给 SwiftUI 侧的 GlassEffectContainer + 原生 .glassEffect，
        // 这里必须保持零阴影，也不允许为了让离屏单测好写就把实底/投影加回来。
        layer?.shadowColor = NSColor.clear.cgColor
        layer?.shadowOpacity = 0
        layer?.shadowRadius = 0
        layer?.shadowPath = nil
        layer?.shadowOffset = .zero

        // 2026-10-23 D-06：液态玻璃背景（macOS 26 NSGlassEffectView(.regular)；旧系统回退）。
        // 玻璃作为**最底层兄弟视图**，内容在上方；避免玻璃直接作为容器拦截鼠标事件
        // （窗口级同款问题见 MainWindowController Bug 1 修复）。
        installGlassBackground()
        refreshThemeColors()
        noteTokens.append(ffObserveSelector(.appearanceChanged, selector: #selector(refreshThemeColors)))

        // 修复鼠标穿透：详情栏作为浮层覆盖在文件列表上方，但空白区域（无子控件的区域）
        // 的鼠标事件会穿透到下方的文件列表——用户反馈"鼠标居然可以穿透详情栏点击下方内容"。
        // 加一个全 bounds 覆盖的鼠标拦截视图，放在玻璃上方、内容下方。
        // 普通NSView不消费mouseDown、hitTest返回最深子视图，事件仍会传到下方兄弟视图——
        // 这里用 FFMouseInterceptorView（重写 mouse* 事件消费 + hitTest 返回 self 兜底），
        // 确保鼠标落到详情栏区域就被详情栏拦截，不再穿透到文件列表。
        // 不影响子控件交互：子视图的 hitTest 优先于父，有控件的区域仍返回控件。
        let mouseInterceptor = FFMouseInterceptorView()
        mouseInterceptor.wantsLayer = true
        mouseInterceptor.layer?.backgroundColor = NSColor.clear.cgColor
        mouseInterceptor.translatesAutoresizingMaskIntoConstraints = false
        mouseInterceptor.onClick = { [weak self] in self?.handleGripClick() }
        addSubview(mouseInterceptor)
        self.mouseInterceptor = mouseInterceptor

        // compact 视图（收起态）
        compactView.translatesAutoresizingMaskIntoConstraints = false
        // T08：省略号/胶囊之外的一切文字与图标都交给 SwiftUI；compactView 退化为
        // 「这些控件曾经的父视图」，仍被内容层盖住且 hitTest 恒 nil，不影响点击穿透。
        //
        // P0-2（Plan 09 · M1）：这里原本也 `masksToBounds = true`（防 SwiftUI 文本尾巴
        // 露到药丸右侧）。那是「文本没被约束」的症状，不是需要裁切整个壳的理由 ——
        // 一旦裁切，底坞内容层的三层柔影（半径 4/18/32，y 2/6/12）会被这一层沿矩形
        // 切出一条平直硬边，浅色模式下投影几乎整块消失。文本溢出已在各态用
        // `lineLimit(1)` + `truncationMode(.tail)` 收口，壳不再承担裁剪职责。
        compactView.wantsLayer = true
        compactView.layer?.masksToBounds = false
        let dockHost = FFBottomDockHostingView(model: dockModel)
        dockHost.translatesAutoresizingMaskIntoConstraints = false
        compactView.addSubview(dockHost)
        NSLayoutConstraint.activate([
            dockHost.leadingAnchor.constraint(equalTo: compactView.leadingAnchor),
            dockHost.trailingAnchor.constraint(equalTo: compactView.trailingAnchor),
            dockHost.topAnchor.constraint(equalTo: compactView.topAnchor),
            dockHost.bottomAnchor.constraint(equalTo: compactView.bottomAnchor),
        ])
        self.dockHost = dockHost
        smallIconView.imageScaling = .scaleProportionallyUpOrDown
        smallIconView.translatesAutoresizingMaskIntoConstraints = false
        smallIconView.isHidden = true
        compactView.addSubview(smallIconView)

        // 1.6 收起态名称：15pt semibold（DESIGN-SPEC D-13）。
        // 与展开态名称同档，避免选中数量切换时字号/字重跳变
        compactNameField.font = FFDesign.Text.lg
        compactNameField.textColor = NSColor.labelColor
        compactNameField.lineBreakMode = .byTruncatingTail
        compactNameField.maximumNumberOfLines = 1
        compactNameField.cell?.truncatesLastVisibleLine = true
        compactNameField.translatesAutoresizingMaskIntoConstraints = false
        compactNameField.isHidden = true
        compactView.addSubview(compactNameField)
        addSubview(compactView)

        // v0.8.1 Task 2.1：40pt 药丸右侧主操作圆钮（复制到目标栏）。
        // 挂在 self 上、后于 compactView 添加 → 位于其上层且可接收点击（compactView 的
        // hitTest 恒 nil，子控件放进去就点不到）。
        compactCopyButton.translatesAutoresizingMaskIntoConstraints = false
        compactCopyButton.setIcon(.arrowRightToLine)
        compactCopyButton.isPrimary = true
        compactCopyButton.tooltipText = "复制到另一栏 (⌘⇧C)"
        compactCopyButton.target = self
        compactCopyButton.action = #selector(compactCopyTapped)
        compactCopyButton.isHidden = true
        addSubview(compactCopyButton)

        // 1.6 收起态副字段：12pt secondary，显示 "大小 · 类型"
        let compactSubField = NSTextField(labelWithString: "")
        compactSubField.font = FFDesign.Text.caption
        compactSubField.textColor = NSColor.secondaryLabelColor
        compactSubField.lineBreakMode = .byTruncatingTail
        compactSubField.maximumNumberOfLines = 1
        compactSubField.cell?.truncatesLastVisibleLine = true
        compactSubField.translatesAutoresizingMaskIntoConstraints = false
        compactSubField.isHidden = true
        compactView.addSubview(compactSubField)
        self.compactSubField = compactSubField

        // expanded 视图（展开态）
        expandedView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(expandedView)

        // v0.8.1 Task 2.3：AI 输入条（第三形态）——44pt 全宽，与药丸同高。
        setupAICommandBar()

        // 展开态内容：垂直堆叠（多选汇总 + 内容行 + 文件类型信息）
        let expandedStack = NSStackView()
        expandedStack.orientation = .vertical
        expandedStack.spacing = 8
        expandedStack.alignment = .leading
        expandedStack.translatesAutoresizingMaskIntoConstraints = false
        expandedView.addSubview(expandedStack)

        // v0.7.4 修订 4: 多选字段（数量/总大小/类型/标签）——由 rearrangeFlow 流动摆放到两列
        // （多选数量行；Wave4 Task 5：字段统一 body(11pt) 档，与标签/值一致）
        multiCountField.font = FFDesign.Text.sm
        multiCountField.textColor = NSColor.labelColor
        multiCountField.translatesAutoresizingMaskIntoConstraints = false

        // 多选总大小行
        multiSizeField.font = FFDesign.Text.sm
        multiSizeField.textColor = NSColor.labelColor
        multiSizeField.translatesAutoresizingMaskIntoConstraints = false

        // 多选类型行（文本：图片 3 · 文档 2）
        multiTypesField.font = FFDesign.Text.sm
        multiTypesField.textColor = NSColor.labelColor
        multiTypesField.translatesAutoresizingMaskIntoConstraints = false

        // 多选标签行（药丸）
        multiTagsContainer.orientation = .horizontal
        multiTagsContainer.spacing = 4
        multiTagsContainer.alignment = .centerY
        multiTagsContainer.translatesAutoresizingMaskIntoConstraints = false

        // 内容模块区（v0.7.6 重设计）：图标区 | 分界线1 | 两列区（列1 | 分界线2 | 列2）
        // 用手动约束替代 NSStackView，为三条可拖边界与图标动态缩放提供锚点
        let modules = NSView()
        modules.translatesAutoresizingMaskIntoConstraints = false
        contentModules = modules

        bigIconView.imageScaling = .scaleProportionallyUpOrDown
        bigIconView.translatesAutoresizingMaskIntoConstraints = false

        // 图标区容器：大图标与多选堆叠图标同槽居中，二选一显示
        let iconSlot = NSView()
        iconSlot.translatesAutoresizingMaskIntoConstraints = false
        iconSlot.addSubview(bigIconView)
        // 图标区宽度 = 记忆值（分界线1 拖拽 / 远端同步时更新 constant）
        iconWidthC = iconSlot.widthAnchor.constraint(equalToConstant: iconWidth)
        // 999 优先级：窗口/面板过窄时优雅压缩（列2 由 required 边缘约束兜底），
        // 避免 required 宽度在窄窗口下无法同时满足而刷布局冲突日志（审查发现 2）
        iconWidthC.priority = NSLayoutConstraint.Priority(999)

        // 信息区容器：水平等分 N 列（D-05）。列内垂直流式布局由 rearrangeFlow 用 setColumn 管理。
        // 改成 NSStackView 的原因：列数由高度自动推导（D-06），1–4 列之间切换时
        // 需要「等分 + 自动腾位」，手动约束里列宽记忆值与动态列数互斥。
        let area = NSStackView()
        area.orientation = .horizontal
        area.spacing = FFDetailsFlowLayout.columnGap
        area.distribution = .fillEqually
        area.alignment = .top
        area.translatesAutoresizingMaskIntoConstraints = false
        columnsStack = area

        /// 新建一列（垂直 stack，行由 setColumn 全量替换）
        func makeInfoColumn() -> NSStackView {
            let column = NSStackView()
            column.orientation = .vertical
            column.spacing = FFDetailsFlowLayout.rowSpacing
            column.alignment = .leading
            column.translatesAutoresizingMaskIntoConstraints = false
            return column
        }

        // 第一列：名称 / 种类 / 大小 / 位置 / 创建日期 / 修改日期 + 文件类型专属信息
        let column1 = NSStackView()
        column1.orientation = .vertical
        column1.spacing = 4
        column1.alignment = .leading
        column1.translatesAutoresizingMaskIntoConstraints = false
        mainColumn1 = column1

        // v0.7.4 项 3：名称行（可单击改名）。2026-10-17：按 DESIGN-SPEC D-13 提到 15 semibold
        // 令牌，与收起态名称同档（此前 11pt semibold，低于标题档一档且与收起态 13pt 不一致）
        configureValue(nameField)
        nameField.font = FFDesign.Text.lg
        nameField.textColor = NSColor.labelColor
        nameField.lineBreakMode = .byWordWrapping
        // 2026-10-23 D-05 B：不限行，完整换行；宽度由 rearrangeFlow 按实际列宽回填
        nameField.maximumNumberOfLines = 0
        nameField.cell?.truncatesLastVisibleLine = false
        nameField.cell?.wraps = true
        nameField.preferredMaxLayoutWidth = 0
        nameField.delegate = self
        // 单击进入改名编辑（与 descriptionField 双击不同：名称单击即编辑）
        let nameClickGesture = NSClickGestureRecognizer(target: self, action: #selector(beginEditingName))
        nameClickGesture.numberOfClicksRequired = 1
        nameField.addGestureRecognizer(nameClickGesture)
        nameField.toolTip = "点击编辑文件名"

        configureValue(typeField)
        configureValue(sizeField)
        configureValue(locationField)
        // 2026-10-21 Phase 4：路径自动换行，点击直接复制完整路径。
        // 2026-10-23 D-05 B：不限行；宽度按实际列宽回填。
        locationField.lineBreakMode = .byCharWrapping
        locationField.maximumNumberOfLines = 0
        locationField.cell?.wraps = true
        locationField.cell?.truncatesLastVisibleLine = false
        locationField.preferredMaxLayoutWidth = 0
        locationField.textColor = NSColor.systemBlue
        locationField.font = FFDesign.Text.sm
        let clickGesture = NSClickGestureRecognizer(target: self, action: #selector(copyLocationPath))
        locationField.addGestureRecognizer(clickGesture)
        locationField.toolTip = "点击复制完整路径"
        // 右键复制路径菜单
        let locationMenu = NSMenu()
        let copyItem = NSMenuItem(title: "复制路径", action: #selector(copyLocationPath), keyEquivalent: "")
        copyItem.target = self
        locationMenu.addItem(copyItem)
        locationField.menu = locationMenu
        configureValue(createdField)
        configureValue(modifiedField)

        let nameRow = makeInfoRow(label: makeLabel("名称"), value: nameField)
        let typeRow = makeInfoRow(label: makeLabel("种类"), value: typeField)
        let sizeRow = makeInfoRow(label: makeLabel("大小"), value: sizeField)
        let locationRow = makeInfoRow(label: makeLabel("位置"), value: locationField)
        let createdRow = makeInfoRow(label: makeLabel("创建日期"), value: createdField)
        let modifiedRow = makeInfoRow(label: makeLabel("修改日期"), value: modifiedField)
        nameRowView = nameRow
        typeRowView = typeRow
        sizeRowView = sizeRow
        locationRowView = locationRow
        createdRowView = createdRow
        modifiedRowView = modifiedRow
        column1.addArrangedSubview(nameRow)
        column1.addArrangedSubview(typeRow)
        column1.addArrangedSubview(sizeRow)
        column1.addArrangedSubview(locationRow)
        column1.addArrangedSubview(createdRow)
        column1.addArrangedSubview(modifiedRow)

        // 第二列：标签 / 文件说明 / 文件来源
        let column2 = NSStackView()
        column2.orientation = .vertical
        column2.spacing = 4
        column2.alignment = .leading
        column2.translatesAutoresizingMaskIntoConstraints = false
        mainColumn2 = column2

        // 标签容器（药丸，横向排列，单击筛选 / 右键移除）+ 编辑按钮
        tagsContainer.orientation = .horizontal
        tagsContainer.spacing = 4
        tagsContainer.alignment = .centerY
        tagsContainer.translatesAutoresizingMaskIntoConstraints = false
        tagsContainer.heightAnchor.constraint(equalToConstant: 18).isActive = true

        // v0.7.4 项 4：标签行编辑按钮（铅笔图标），点击弹出标签选择弹窗
        tagsEditButton.image = FFChromeIcon.image(.pencil, size: 12)
        tagsEditButton.contentTintColor = NSColor.secondaryLabelColor
        tagsEditButton.isBordered = false
        tagsEditButton.controlSize = .small
        tagsEditButton.target = self
        tagsEditButton.action = #selector(editTagsClicked)
        tagsEditButton.toolTip = "编辑标签"
        tagsEditButton.translatesAutoresizingMaskIntoConstraints = false
        tagsEditWidthC = tagsEditButton.widthAnchor.constraint(equalToConstant: 16)
        tagsEditWidthC.isActive = true
        tagsEditButton.heightAnchor.constraint(equalToConstant: 16).isActive = true

        // 标签值视图 = 药丸容器 + 编辑按钮（水平排列）
        let tagsValueView = NSStackView(views: [tagsContainer, tagsEditButton])
        tagsValueView.orientation = .horizontal
        tagsValueView.alignment = .centerY
        tagsValueView.spacing = 6
        tagsValueView.translatesAutoresizingMaskIntoConstraints = false
        tagsValueViewRef = tagsValueView

        // 文件说明：可编辑文本字段（双击进入编辑，回车保存至 Finder 注释）
        // Wave4 Task 5：说明值统一 body(11pt)，与其它详情值同档
        descriptionField.font = FFDesign.Text.sm
        descriptionField.textColor = NSColor.labelColor
        descriptionField.isEditable = false
        descriptionField.isSelectable = true
        descriptionField.isBezeled = false
        descriptionField.drawsBackground = false
        descriptionField.lineBreakMode = .byTruncatingTail
        descriptionField.maximumNumberOfLines = 1
        descriptionField.cell?.truncatesLastVisibleLine = true
        descriptionField.cell?.wraps = false
        // 没有说明时留一个占位，否则「文件说明」标签后一片空白像渲染坏了（R4-21）
        descriptionField.placeholderString = "双击添加说明"
        descriptionField.translatesAutoresizingMaskIntoConstraints = false
        descriptionField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        descriptionField.delegate = self
        let descGesture = NSClickGestureRecognizer(target: self, action: #selector(beginEditingDescription))
        descGesture.numberOfClicksRequired = 2
        descriptionField.addGestureRecognizer(descGesture)

        // v0.7.4 项 4：标签行 value 用 tagsValueView（药丸 + 编辑按钮）
        let tagsRow = makeInfoRow(label: makeLabel("标签"), value: tagsValueView)
        let descRow = makeInfoRow(label: makeLabel("文件说明"), value: descriptionField)
        tagsRowView = tagsRow
        descRowView = descRow
        column2.addArrangedSubview(tagsRow)
        column2.addArrangedSubview(descRow)

        // v0.7.4 项 7：收集所有信息行引用（多选/未选时隐藏）
        infoRows = [nameRow, typeRow, sizeRow, locationRow, createdRow, modifiedRow, tagsRow, descRow]

        // 图标区 | 信息区 之间的分界线，带 1pt 可见线。
        // 信息区内部不再有分界线：D-05 起列宽等分、列数按高度自动推导，
        // 手动列宽记忆与动态列数互斥，故一并废除（原 div2 / column1Width）。
        let div1 = FFDetailsDragStrip(axis: .horizontal, cursor: .resizeLeftRight, showsLine: true)
        div1.translatesAutoresizingMaskIntoConstraints = false
        dividerIconToCol1 = div1

        // 第三、四列：多列自适应时启用，默认隐藏（可见性与行分配由 rearrangeFlow 决定）
        let column3 = makeInfoColumn()
        let column4 = makeInfoColumn()
        column3.isHidden = true
        column4.isHidden = true

        // 信息区容器：始终允许纵向滚动，所有行可达（2026-10-23 D-03）
        let infoScroll = NSScrollView()
        infoScroll.translatesAutoresizingMaskIntoConstraints = false
        infoScroll.drawsBackground = false
        infoScroll.borderType = .noBorder
        infoScroll.hasVerticalScroller = true
        infoScroll.autohidesScrollers = true
        infoScroll.scrollerStyle = .overlay
        infoScroll.contentView.drawsBackground = false
        infoScrollView = infoScroll

        // 手动组装：图标区与信息区挂到模块区，各列由信息区 stack 管理
        modules.addSubview(iconSlot)
        modules.addSubview(div1)
        modules.addSubview(infoScroll)
        // 信息区文档视图：翻转容器承载，短内容贴顶（2026-10-24 修复“详细信息贴底”）
        let documentView = FFFlippedDocumentView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(area)
        infoScroll.documentView = documentView
        columnViews = [column1, column2, column3, column4]
        for column in columnViews {
            area.addArrangedSubview(column)
        }

        // 多选内容行容器：Task 4 后汇总行由 rearrangeFlow 摆放到主信息两列，
        // 此容器仅保留隐藏占位（避免改动 expandedStack 结构）
        let multiRow = NSStackView()
        multiRow.orientation = .horizontal
        multiRow.spacing = 12
        multiRow.alignment = .top
        multiRow.translatesAutoresizingMaskIntoConstraints = false
        multiRow.isHidden = true

        // 多选大图标：缩略图堆叠容器（仿访达，最多堆叠 4 个选中项的缩略图）
        // Task 3：移入 iconSlot 与大图标同槽居中（互斥可见性由 Task 4 管理）
        let multiIcon = FFMiniThumbnailStackView()
        multiIcon.translatesAutoresizingMaskIntoConstraints = false
        multiIconView = multiIcon
        iconSlot.addSubview(multiIcon)

        // 图标边长由应用级设置决定（默认 64；48–96）
        bigIconWidthC = bigIconView.widthAnchor.constraint(equalToConstant: previewIconSize)
        bigIconHeightC = bigIconView.heightAnchor.constraint(equalToConstant: previewIconSize)
        multiIconWidthC = multiIcon.widthAnchor.constraint(equalToConstant: previewIconSize)
        multiIconHeightC = multiIcon.heightAnchor.constraint(equalToConstant: previewIconSize)
        // 注：本 SDK 的 NSLayoutConstraint.activate 仅有数组重载（无可变参数版），故用数组形式逐个传入
        NSLayoutConstraint.activate([
            bigIconWidthC, bigIconHeightC, multiIconWidthC, multiIconHeightC,
            bigIconView.centerXAnchor.constraint(equalTo: iconSlot.centerXAnchor),
            bigIconView.centerYAnchor.constraint(equalTo: iconSlot.centerYAnchor),
            multiIconView.centerXAnchor.constraint(equalTo: iconSlot.centerXAnchor),
            multiIconView.centerYAnchor.constraint(equalTo: iconSlot.centerYAnchor),
        ])

        // 2026-10-23 D-04 A：图标右下角缩放手柄（拖动连续缩放）
        iconSlotView = iconSlot
        let resizeHandle = FFIconResizeHandle()
        resizeHandle.translatesAutoresizingMaskIntoConstraints = false
        iconSlot.addSubview(resizeHandle)
        iconResizeHandle = resizeHandle
        NSLayoutConstraint.activate([
            resizeHandle.widthAnchor.constraint(equalToConstant: 16),
            resizeHandle.heightAnchor.constraint(equalToConstant: 16),
            resizeHandle.trailingAnchor.constraint(equalTo: bigIconView.trailingAnchor, constant: 4),
            resizeHandle.bottomAnchor.constraint(equalTo: bigIconView.bottomAnchor, constant: 4),
        ])
        resizeHandle.onDrag = { [weak self] delta in self?.adjustIconSizeBy(delta) }
        resizeHandle.onDragEnd = { [weak self] in self?.finishIconSizeAdjustment() }
        resizeHandle.isHidden = true

        // D-04 B：右键预设 + D-04 C：触控板捏合
        bigIconView.menu = makeIconSizeMenu()
        bigIconView.addGestureRecognizer(
            NSMagnificationGestureRecognizer(target: self, action: #selector(handleMagnify(_:)))
        )

        // 多选两列
        let multiColumns = NSStackView()
        multiColumns.orientation = .horizontal
        multiColumns.spacing = 16
        multiColumns.alignment = .top
        multiColumns.translatesAutoresizingMaskIntoConstraints = false
        multiColumns.setContentHuggingPriority(.defaultLow, for: .horizontal)

        // 多选汇总行：仅持有引用，不放入 multiCol1/multiCol2——
        // 行由 rearrangeFlow 统一流动摆放到 mainColumn1/mainColumn2（与单选行同列）
        let multiCountRow = makeInfoRow(label: makeLabel("数量"), value: multiCountField)
        let multiSizeRow = makeInfoRow(label: makeLabel("总大小"), value: multiSizeField)
        let multiTypesRow = makeInfoRow(label: makeLabel("包含类型"), value: multiTypesField)
        let multiTagsRow = makeInfoRow(label: makeLabel("包含标签"), value: multiTagsContainer)

        // 列容器保留为空栈（multiColumns 结构不变，行摆放全权交给 rearrangeFlow）
        let multiCol1 = NSStackView()
        multiCol1.orientation = .vertical
        multiCol1.spacing = 4
        multiCol1.alignment = .leading
        multiCol1.translatesAutoresizingMaskIntoConstraints = false

        let multiCol2 = NSStackView()
        multiCol2.orientation = .vertical
        multiCol2.spacing = 4
        multiCol2.alignment = .leading
        multiCol2.translatesAutoresizingMaskIntoConstraints = false

        multiColumns.addArrangedSubview(multiCol1)
        multiColumns.addArrangedSubview(multiCol2)
        multiRow.addArrangedSubview(multiColumns)

        expandedStack.addArrangedSubview(multiRow)

        expandedStack.addArrangedSubview(modules)
        setupDockActionRow()
        // M04：文件类型专属信息（分辨率 / 时长 / 压缩包条目…）已由 SwiftUI 详情大卡提供，
        // 旧 AppKit 侧不再有专属信息容器与追加逻辑。

        // 顶部小白条：点击切换折叠/展开，拖动调高（2026-10-23 D-02；箭头按钮已移除）
        let grip = FFDetailsGripHandle()
        grip.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grip)   // 在 mouseInterceptor 之后添加 → 位于其上层，事件不被拦截
        gripHandle = grip

        // 高度约束（由三档状态驱动）
        heightConstraint = heightAnchor.constraint(equalToConstant: collapsedHeight)
        heightConstraint.priority = .required

        compactLeadingC = compactView.leadingAnchor.constraint(
            equalTo: leadingAnchor, constant: collapsedSideInset)
        compactTrailingC = compactView.trailingAnchor.constraint(
            equalTo: trailingAnchor, constant: -collapsedSideInset)
        expandedLeadingC = expandedView.leadingAnchor.constraint(
            equalTo: leadingAnchor, constant: expandedSideInset)
        expandedTrailingC = expandedView.trailingAnchor.constraint(
            equalTo: trailingAnchor, constant: -expandedSideInset)
        expandedTopC = expandedView.topAnchor.constraint(equalTo: topAnchor, constant: topEdgeHeight)
        expandedBottomC = expandedView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -statusBarHeight)
        modulesTopC = modules.topAnchor.constraint(equalTo: expandedView.topAnchor, constant: 0)
        // v0.8.1 Task 2.3：AI 输入条与展开卡同款 8pt 左右内缩。
        aiLeadingC = aiCommandView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8)
        aiTrailingC = aiCommandView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8)

        NSLayoutConstraint.activate([
            // 鼠标拦截层撑满（修复穿透：确保详情栏区域内的点击不穿到下方文件列表）
            mouseInterceptor.leadingAnchor.constraint(equalTo: leadingAnchor),
            mouseInterceptor.trailingAnchor.constraint(equalTo: trailingAnchor),
            mouseInterceptor.topAnchor.constraint(equalTo: topAnchor),
            mouseInterceptor.bottomAnchor.constraint(equalTo: bottomAnchor),

            // 小白条：顶部居中，120×16 热区（胶囊 38×4 绘制在中间）
            grip.centerXAnchor.constraint(equalTo: centerXAnchor),
            grip.topAnchor.constraint(equalTo: topAnchor),
            grip.widthAnchor.constraint(equalToConstant: 120),
            grip.heightAnchor.constraint(equalToConstant: 16),

            // compact 填充整个 54pt 药丸，内容垂直居中（状态栏仅展开态显示）
            compactLeadingC,
            compactTrailingC,
            compactView.topAnchor.constraint(equalTo: topAnchor),
            compactView.bottomAnchor.constraint(equalTo: bottomAnchor),

            // 收起态图标 32x32，垂直居中
            smallIconView.leadingAnchor.constraint(equalTo: compactView.leadingAnchor),
            smallIconView.centerYAnchor.constraint(equalTo: compactView.centerYAnchor),
            smallIconView.widthAnchor.constraint(equalToConstant: 32),
            smallIconView.heightAnchor.constraint(equalToConstant: 32),

            // 名称：图标右侧 10px，垂直居中
            compactNameField.leadingAnchor.constraint(equalTo: smallIconView.trailingAnchor, constant: 10),
            compactNameField.centerYAnchor.constraint(equalTo: compactView.centerYAnchor),

            // 副字段：名称右侧 10px，垂直居中（单行布局，设计稿 "2.4 MB · PDF 文档"）
            compactSubField.leadingAnchor.constraint(equalTo: compactNameField.trailingAnchor, constant: 10),
            compactSubField.centerYAnchor.constraint(equalTo: compactView.centerYAnchor),
            compactSubField.trailingAnchor.constraint(lessThanOrEqualTo: compactView.trailingAnchor, constant: -8),

            // v0.8.1 Task 2.1：药丸右侧主操作圆钮（24pt，右内边距 12pt，垂直居中）。
            // 常驻占位（isHidden 不会解除约束），避免选中/取消选中时文字左右跳动。
            compactCopyButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            compactCopyButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            compactCopyButton.widthAnchor.constraint(equalToConstant: FFCircleIconButton.compactDiameter),
            compactCopyButton.heightAnchor.constraint(equalToConstant: FFCircleIconButton.compactDiameter),
            compactNameField.trailingAnchor.constraint(lessThanOrEqualTo: compactCopyButton.leadingAnchor, constant: -8),
            compactSubField.trailingAnchor.constraint(lessThanOrEqualTo: compactCopyButton.leadingAnchor, constant: -6),

            // expanded
            expandedLeadingC,
            expandedTrailingC,
            expandedTopC,
            expandedBottomC,

            // v0.8.1 Task 2.3：AI 输入条（第三形态）——上下贴边、左右 8pt，恒 44pt 高。
            aiLeadingC,
            aiTrailingC,
            aiCommandView.topAnchor.constraint(equalTo: topAnchor),
            aiCommandView.bottomAnchor.constraint(equalTo: bottomAnchor),

            // expandedStack 填满 expandedView
            expandedStack.leadingAnchor.constraint(equalTo: expandedView.leadingAnchor),
            expandedStack.trailingAnchor.constraint(equalTo: expandedView.trailingAnchor),
            expandedStack.topAnchor.constraint(equalTo: expandedView.topAnchor),
            expandedStack.bottomAnchor.constraint(lessThanOrEqualTo: expandedView.bottomAnchor),

            // 内容模块区填满 expandedView
            modules.leadingAnchor.constraint(equalTo: expandedView.leadingAnchor),
            modules.trailingAnchor.constraint(equalTo: expandedView.trailingAnchor),
            modulesTopC,
            // 内容模块区填满 expandedView（高度确定链：分界线/图标区随栏高撑满，状态栏以上）
            modules.bottomAnchor.constraint(equalTo: expandedView.bottomAnchor),

            // 图标区：宽度 = 记忆值，高度撑满（图标在其中居中）
            iconSlot.leadingAnchor.constraint(equalTo: modules.leadingAnchor),
            iconSlot.topAnchor.constraint(equalTo: modules.topAnchor),
            iconSlot.bottomAnchor.constraint(equalTo: modules.bottomAnchor),
            iconWidthC,   // iconSlot.widthAnchor.constraint(equalToConstant: iconWidth)

            // 分界线1：图标区 | 两列区
            div1.leadingAnchor.constraint(equalTo: iconSlot.trailingAnchor),
            div1.topAnchor.constraint(equalTo: modules.topAnchor),
            div1.bottomAnchor.constraint(equalTo: modules.bottomAnchor),
            div1.widthAnchor.constraint(equalToConstant: iconDividerWidth),

            // 滚动容器：分界线1 右侧到模块区右缘，与模块区同高
            infoScroll.leadingAnchor.constraint(equalTo: div1.trailingAnchor),
            infoScroll.trailingAnchor.constraint(equalTo: modules.trailingAnchor),
            infoScroll.topAnchor.constraint(equalTo: modules.topAnchor),
            infoScroll.bottomAnchor.constraint(equalTo: modules.bottomAnchor),

            // 文档视图宽度跟随可视区；高度由列内容决定并可超出可视区（纵向滚动）
            documentView.leadingAnchor.constraint(equalTo: infoScroll.contentView.leadingAnchor),
            documentView.topAnchor.constraint(equalTo: infoScroll.contentView.topAnchor),
            documentView.widthAnchor.constraint(equalTo: infoScroll.contentView.widthAnchor),
            area.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            area.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            area.topAnchor.constraint(equalTo: documentView.topAnchor),
            area.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),

            // 各列的宽度/位置由信息区 stack（fillEqually）自动管理，此处不再单独约束
            heightConstraint,

            // 240 确认稿 A：顶部动作行（多选态）+ 底部 54pt 药丸拉手
            dockActionRow.trailingAnchor.constraint(equalTo: expandedView.trailingAnchor),
            dockActionRow.topAnchor.constraint(equalTo: expandedView.topAnchor, constant: 8),
            dockActionRow.heightAnchor.constraint(equalToConstant: 38),
        ])

        grip.onClick = { [weak self] in self?.handleGripClick() }
        grip.onDrag = { [weak self] dy in self?.applyHeightDrag(deltaY: dy) }
        grip.onDragEnd = { [weak self] in self?.finishHeightDrag() }
        grip.valueProvider = { [weak self] in self?.heightConstraint?.constant ?? 54 }
        grip.onIncrement = { [weak self] in self?.stepTier(up: true) }
        grip.onDecrement = { [weak self] in self?.stepTier(up: false) }

        // 内部分界线拖拽回调（图标区宽度与图标大小联动）
        div1.onDrag = { [weak self] dx in self?.applyIconWidthDrag(deltaX: dx) }
        div1.onDragEnd = { [weak self] in
            guard let self else { return }
            // 尺寸记忆在拖拽结束时一次性落盘并广播（同上，复核 Important 1）
            UserDefaults.standard.set(self.iconWidth, forKey: Self.iconWidthKey)
            Defaults[.detailsPreviewSize] = Double(self.previewIconSize)
            NotificationCenter.default.post(name: .FFDetailsBarLayoutChanged, object: self)
            NotificationCenter.default.post(name: .detailsPreviewSizeChanged, object: self)
            self.rearrangeFlow()
        }
        // 多选汇总行注册表（顺序即流动顺序；行由 rearrangeFlow 统一摆放）
        multiRows = [multiCountRow, multiSizeRow, multiTypesRow, multiTagsRow]

        applyTier(animated: false)
        observeLayoutChanged()
        observePreviewSizeChanged()
        refresh()
        refreshThemeColors()
    }

    /// 图标边长：设定值 / 列宽上限 / 当前内容高上限三者取小（D-04a）。
    /// 自动模式下先由设定值推导目标图标区宽（图标 + 32），再按该宽度夹紧，
    /// 避免「先用旧列宽算图标、列宽就永远长不上去」的鸡生蛋问题。
    func updateIconEdge() {
        guard bigIconWidthC != nil else { return }
        let contentHeight = max(bounds.height - currentTopEdge - currentStatusBar, 1)
        let edge: CGFloat
        if let manual = iconWidthOverride {
            iconWidth = min(FFDetailsLayoutPolicy.maximumPreviewColumnWidth,
                            max(FFDetailsLayoutPolicy.minimumPreviewColumnWidth, manual))
            edge = FFDetailsLayoutPolicy.iconEdge(setting: previewIconSize,
                                                  columnWidth: iconWidth,
                                                  contentHeight: contentHeight)
        } else {
            let desiredEdge = min(
                FFDetailsLayoutPolicy.clampedIconSize(previewIconSize),
                max(FFDetailsLayoutPolicy.minimumIconSize,
                    contentHeight - FFDetailsLayoutPolicy.iconVerticalPadding)
            )
            iconWidth = FFDetailsLayoutPolicy.iconColumnWidth(forEdge: desiredEdge)
            edge = FFDetailsLayoutPolicy.iconEdge(setting: previewIconSize,
                                                  columnWidth: iconWidth,
                                                  contentHeight: contentHeight)
        }
        iconWidthC.constant = iconWidth
        bigIconWidthC.constant = edge
        bigIconHeightC.constant = edge
        multiIconWidthC.constant = edge
        multiIconHeightC.constant = edge
        iconResizeHandle?.isHidden = !isExpanded
    }

    /// 应用设置页 / 手柄 / 捏合的预览图标大小；默认持久化。
    func applyPreviewIconSize(_ size: CGFloat, persist: Bool = true) {
        previewIconSize = FFDetailsLayoutPolicy.clampedIconSize(size)
        // 图标设定值变化 → 回到自动加宽（放弃手动列宽）
        iconWidthOverride = nil
        guard iconWidthC != nil else { return }
        updateIconEdge()
        rearrangeFlow()
        if persist {
            Defaults[.detailsPreviewSize] = Double(previewIconSize)
        }
    }

    // MARK: - v0.7.4 项 4: 多选汇总

    /// 计算并填充多选汇总信息：数量 / 总大小 / 包含类型（带数量）/ 包含标签
    /// E3: 总大小（目录递归）与标签读取（xattr）在后台队列计算，避免大目录/多文件卡主线程；
    /// 数量与类型聚合是纯内存操作，留在主线程即时显示。
    func populateMultiSelectSummary() {
        let files = selectedFiles
        let count = files.count

        // 数量行
        multiCountField.stringValue = "已选中 \(count) 项"

        // 包含类型（带数量）：按 kindDescription 聚合（纯内存，主线程即时）
        var typeCounts: [String: Int] = [:]
        for f in files {
            typeCounts[f.kindDescription, default: 0] += 1
        }
        let typeText = typeCounts.sorted { $0.value > $1.value }
            .map { "\($0.key) \($0.value)" }
            .joined(separator: " · ")
        multiTypesField.stringValue = "包含类型：\(typeText.isEmpty ? "无" : typeText)"

        // E3: 总大小 + 标签读取放后台（目录递归扫描 + getxattr 是磁盘 I/O）
        multiSelectGeneration += 1
        let generation = multiSelectGeneration
        let dirPaths = files.filter { $0.isDirectory }.map { $0.path }
        let fileSizes = files.reduce(into: 0 as UInt64) { total, f in
            if !f.isDirectory { total += f.size }
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            var totalSize = fileSizes
            for dir in dirPaths {
                totalSize += self.directorySize(path: dir)
            }
            var tagSet: [String: Tag] = [:]
            for f in files {
                for tag in TagBridge.shared.getTags(path: f.path) {
                    tagSet[tag.name] = tag
                }
            }
            DispatchQueue.main.async { [self] in
                guard self.multiSelectGeneration == generation else { return }
                self.multiSizeField.stringValue = "总大小：\(self.formatBytes(totalSize))"
                // 包含标签：去重后显示药丸
                for v in self.multiTagsContainer.arrangedSubviews {
                    self.multiTagsContainer.removeArrangedSubview(v)
                    v.removeFromSuperview()
                }
                if tagSet.isEmpty {
                    let none = NSTextField(labelWithString: "包含标签：无")
                    none.font = FFDesign.Text.xs
                    none.textColor = NSColor.tertiaryLabelColor
                    none.translatesAutoresizingMaskIntoConstraints = false
                    self.multiTagsContainer.addArrangedSubview(none)
                } else {
                    let label = NSTextField(labelWithString: "包含标签：")
                    label.font = FFDesign.Text.xs
                    label.textColor = NSColor.secondaryLabelColor
                    label.translatesAutoresizingMaskIntoConstraints = false
                    self.multiTagsContainer.addArrangedSubview(label)
                    for tag in tagSet.values.sorted(by: { $0.name < $1.name }) {
                        self.multiTagsContainer.addArrangedSubview(self.makeSummaryTagPill(tag: tag))
                    }
                }
            }
        }
    }

    /// 多选汇总标签药丸（小号，仅展示）
    func makeSummaryTagPill(tag: Tag) -> NSView {
        let pillHeight: CGFloat = 16
        let pill = FFContinuousCornerView()
        pill.wantsLayer = true
        // 空 hex = 无色（B3 Task 4）：中性底、隐藏色点，不能回退成 systemBlue。
        let tagColor = FFTagColorPalette.resolvedNSColor(forHex: tag.color)
        pill.layer?.backgroundColor = tagColor?.withAlphaComponent(0.15).cgColor
            ?? ffLayerColor(NSColor.quaternaryLabelColor.withAlphaComponent(0.12), in: effectiveAppearance)
        pill.continuousCornerRadius = pillHeight / 2
        pill.translatesAutoresizingMaskIntoConstraints = false

        let dot = NSView()
        dot.wantsLayer = true
        dot.isHidden = tagColor == nil
        dot.layer?.backgroundColor = tagColor?.cgColor
        dot.layer?.ff_applyContinuousCorner(3)
        dot.translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: tag.name)
        label.font = FFDesign.Font.system(9)
        label.textColor = NSColor.labelColor
        label.translatesAutoresizingMaskIntoConstraints = false

        pill.addSubview(dot)
        pill.addSubview(label)

        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 5),
            dot.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 6),
            dot.heightAnchor.constraint(equalToConstant: 6),
            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 4),
            label.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -5),
            pill.heightAnchor.constraint(equalToConstant: pillHeight),
        ])
        return pill
    }

    /// 递归计算文件夹大小
    func directorySize(path: String) -> UInt64 {
        let fm = FileManager.default
        var total: UInt64 = 0
        if let enumerator = fm.enumerator(atPath: path) {
            while let file = enumerator.nextObject() as? String {
                let fullPath = (path as NSString).appendingPathComponent(file)
                if let attrs = try? fm.attributesOfItem(atPath: fullPath),
                   let size = attrs[.size] as? UInt64 {
                    total += size
                }
            }
        }
        return total
    }

    /// 字节数格式化（B/KB/MB/GB）
    func formatBytes(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(bytes))
    }

}
