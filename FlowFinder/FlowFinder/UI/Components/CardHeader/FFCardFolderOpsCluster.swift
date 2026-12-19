import AppKit

/// M6（Plan 09.1）· 目录卡头的「文件夹操作簇」。
///
/// 真源：`docs/ssot/snapshots/v0.8.1-folder-card-redesign-1206.html` 的 `.pill-group`
/// —— 宽卡里它是**一枚连体玻璃胶囊装三枚 22pt 图标钮**（新建文件夹 / 详细信息 / 分享），
/// 中卡折叠成**一枚 24pt 单钮**（点开是同一组操作），窄卡整簇让位给「更多」。
///
/// 为什么单列一个组件：卡头右侧已有 `headerCluster`（终端/分组/视图/更多 四钮）与
/// `headerTrailingControls`（插件簇）。若把操作簇再写进卡片，三套 24/28/22 的尺寸口径
/// 会继续各自漂移；这里只做「一组操作 = 一枚胶囊或一枚钮」这一件事。
///
/// 依赖铁律：只 import AppKit，动作一律闭包上抛（不引用窗口 / 控制器）。
final class FFCardFolderOpsCluster: NSView {

    enum Metrics {
        /// 与卡头四钮同档：24pt 高的行。
        /// **W9-5.3**：24 → **26**，与同排三组玻璃胶囊/圆钮像素级齐平（1209 SSOT `.lg-pill` 26pt）。
        static let height: CGFloat = 26
        /// 胶囊内图标钮边长（22pt 与 `FFGlassPillCapsule.addIconButton` 同源）。
        static let itemSide: CGFloat = 22
    }

    /// 三种操作的真实出口（由卡片转交 L1，绝不在这里做任何 IO）。
    var onNewFolder: (() -> Void)?
    var onShowInfo: (() -> Void)?
    var onShare: (() -> Void)?

    /// 宽卡：完整三钮胶囊。
    private let expandedCapsule = FFGlassPillCapsule(height: Metrics.height)
    /// 中卡：单钮胶囊（点开弹同一组操作）。
    private let collapsedCapsule = FFGlassPillCapsule(height: Metrics.height)
    /// 中卡单钮（唯一可见按钮；P14-B3 升级为无底粗线性按钮，自带悬停圆底与按压缩放）。
    private(set) var collapsedButton: NSButton = FFCapsuleIconButton(frame: .zero)
    /// 宽卡三钮（按档位统一显隐；isHidden 不向下传播，抑制时必须逐个关掉）。
    private var iconButtons: [NSButton] = []
    private let row = NSStackView()

    /// 当前是否展开成三钮（宽卡）。
    private(set) var isExpanded: Bool = true

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("FFCardFolderOpsCluster 不支持 IB 初始化") }

    // MARK: - 构建

    private func build() {
        // P14-B3（新需求 #2）：移除卡片右上角按钮的液态玻璃壳，改为无底粗线性图标按钮。
        expandedCapsule.showsGlass = false
        collapsedCapsule.showsGlass = false

        // 展开态：三枚粗线性图标钮（addIconButton 已统一使用 FFCapsuleIconButton + .bold 图标）。
        let newFolder = expandedCapsule.addIconButton(icon: .folderPlus,
                                                     toolTip: "新建文件夹",
                                                     target: self,
                                                     action: #selector(handleNewFolder(_:)))
        newFolder.setAccessibilityLabel("新建文件夹")
        let info = expandedCapsule.addIconButton(icon: .info,
                                                toolTip: "详细信息",
                                                target: self,
                                                action: #selector(handleShowInfo(_:)))
        info.setAccessibilityLabel("详细信息")
        let share = expandedCapsule.addIconButton(icon: .squareAndArrowUp,
                                                 toolTip: "分享…",
                                                 target: self,
                                                 action: #selector(handleShare(_:)))
        share.setAccessibilityLabel("分享")
        iconButtons = [newFolder, info, share]
        expandedCapsule.setAccessibilityIdentifier("cardHeader.ops.expanded")

        // 折叠态：一枚 22pt 粗线性图标钮，点开弹「新建文件夹 / 详细信息 / 分享…」。
        collapsedButton.isBordered = false
        collapsedButton.bezelStyle = .inline
        collapsedButton.setButtonType(.momentaryPushIn)
        collapsedButton.imagePosition = .imageOnly
        collapsedButton.image = FFCardHeaderMetrics.Cluster.clusterIcon(.folderPlus)
        collapsedButton.contentTintColor = .secondaryLabelColor
        collapsedButton.toolTip = "文件夹操作（新建 / 详细信息 / 分享）"
        collapsedButton.target = self
        collapsedButton.action = #selector(showOpsMenu(_:))
        collapsedButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            collapsedButton.widthAnchor.constraint(equalToConstant: Metrics.itemSide),
            collapsedButton.heightAnchor.constraint(equalToConstant: Metrics.itemSide),
        ])
        collapsedCapsule.addArranged(collapsedButton)
        collapsedCapsule.setAccessibilityIdentifier("cardHeader.ops.collapsed")

        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 0
        row.translatesAutoresizingMaskIntoConstraints = false
        row.addArrangedSubview(expandedCapsule)
        row.addArrangedSubview(collapsedCapsule)
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: Metrics.height),
        ])
        applyMode(expanded: true)
    }

    // MARK: - 档位

    /// 宽卡 → 三钮；中卡 → 单钮；窄卡由卡片整体隐藏本视图（见 setSuppressed）。
    func setExpanded(_ expanded: Bool) {
        guard expanded != isExpanded else { return }
        applyMode(expanded: expanded)
    }

    /// 整簇退场（窄卡）：功能全部并进「更多」菜单，这里连图标都不再上屏。
    ///
    /// 为什么不能只设 isHidden：isHidden **不会传播到子视图**，于是「视觉上已退场」的
    /// 三枚按钮在视图树里仍是 isHidden == false —— 卡头的可见按钮计数（以及任何以
    /// !isHidden 判可见的审计）会把它们算进来，实测窄卡数到 5 枚而不是 1 枚。
    /// 退场必须显式贯穿到两枚胶囊，才不会留下「看不见但仍在计数里」的幽灵按钮。
    /// 本簇是否被整簇抑制（窄卡 / 特殊卡 / 紧凑卡头）。
    ///
    /// 必须是**状态**而不是一次性写 isHidden：卡头的调用顺序是
    ///   ① applyHeaderButtonVisibility（重设各钮显隐）
    ///   ② applyHeaderTier（按档位收）
    ///   ③ applyHeaderState（紧凑态 / 特殊卡再收一次）
    /// 三处各自都会调 setExpanded / setSuppressed，后一次必须覆盖前一次。若抑制只写一次
    /// isHidden、随后 applyMode 又把胶囊 isHidden 打开，窄卡上就会重新冒出三枚按钮
    /// （实测：窄卡可见按钮 1 → 5）。所以抑制记在状态里，由 applyMode 统一裁决。
    private var isSuppressed: Bool = false

    func setSuppressed(_ suppressed: Bool) {
        isSuppressed = suppressed
        isHidden = suppressed
        applyMode(expanded: isExpanded)
    }

    private func applyMode(expanded: Bool) {
        isExpanded = expanded
        // 抑制优先：整簇退场时两枚胶囊**连同里面的按钮**都不上屏。
        //
        // 为什么必须连按钮一起隐藏：isHidden 不向下传播，只藏胶囊时里面那 4 枚
        // NSButton 仍是 isHidden == false —— 任何按「所有子按钮 !isHidden」判可见的
        // 审计都会把幽灵按钮数进去（实测窄卡仍被数出可见按钮）。
        guard !isSuppressed && !isHidden else {
            row.setVisibilityPriority(.notVisible, for: expandedCapsule)
            row.setVisibilityPriority(.notVisible, for: collapsedCapsule)
            expandedCapsule.isHidden = true
            collapsedCapsule.isHidden = true
            for button in iconButtons { button.isHidden = true }
            collapsedButton.isHidden = true
            return
        }
        // 两件事必须同时做：visibilityPriority 决定**占位**（折叠掉的不在行里留空洞），
        // isHidden 决定**可见计数**。只改 priority 时子按钮仍算可见；只改 isHidden 时
        // 约束照算会留出一块空洞。
        row.setVisibilityPriority(expanded ? .mustHold : .notVisible, for: expandedCapsule)
        row.setVisibilityPriority(expanded ? .notVisible : .mustHold, for: collapsedCapsule)
        expandedCapsule.isHidden = !expanded
        collapsedCapsule.isHidden = expanded
        // 恢复绘制时把按钮的可见性也按档位重新对齐（同 ref：isHidden 不传播）。
        for button in iconButtons { button.isHidden = !expanded }
        collapsedButton.isHidden = expanded
    }

    // MARK: - 动作

    @objc private func handleNewFolder(_ sender: Any?) { onNewFolder?() }
    @objc private func handleShowInfo(_ sender: Any?) { onShowInfo?() }
    @objc private func handleShare(_ sender: Any?) { onShare?() }

    /// 折叠态单钮 → 同一组操作的三项菜单（顺序与设计稿一致）。
    @objc func showOpsMenu(_ sender: Any?) {
        let menu = NSMenu()
        let items: [(String, Selector)] = [
            ("新建文件夹", #selector(handleNewFolder(_:))),
            ("详细信息", #selector(handleShowInfo(_:))),
            ("分享…", #selector(handleShare(_:))),
        ]
        for (title, action) in items {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        let anchor = collapsedButton
        menu.popUp(positioning: nil,
                   at: NSPoint(x: 0, y: anchor.bounds.height + 4),
                   in: anchor)
    }

    // MARK: - 测试访问器

    var isExpandedForTesting: Bool { isExpanded }
    var expandedButtonCountForTesting: Int { expandedCapsule.itemCountForTesting }
    var expandedCapsuleForTesting: FFGlassPillCapsule { expandedCapsule }
    var collapsedCapsuleForTesting: FFGlassPillCapsule { collapsedCapsule }
}
