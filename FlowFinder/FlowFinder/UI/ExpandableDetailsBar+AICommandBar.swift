import Cocoa
import SwiftUI
import Defaults
import ImageIO
import UniformTypeIdentifiers
import AVFoundation
import PDFKit

extension ExpandableDetailsBar {
    // MARK: - v0.8.1 Task 2.3 AI 输入条（第三形态）

    /// 结构：左 ✦|⌕ → 输入框 → 「⚡ 快捷整理」→ ✕；高 44pt、圆角 22，与折叠药丸同高。
    func setupAICommandBar() {
        aiCommandView.translatesAutoresizingMaskIntoConstraints = false
        aiCommandView.wantsLayer = true
        aiCommandView.layer?.ff_applyContinuousCorner(collapsedHeight / 2)
        aiCommandView.layer?.cornerCurve = .continuous
        aiCommandView.layer?.borderWidth = 0.5
        aiCommandView.layer?.borderColor = FFDesign.Color.aiAccent.withAlphaComponent(0.58).cgColor
        aiCommandView.layer?.masksToBounds = true
        aiCommandView.isHidden = true
        addSubview(aiCommandView)

        // 三段渐变底：紫 12% → 透明 → 蓝 10%（设计系统 .smart-dock.ai-bar 同款）。
        let gradient = FFAICommandGradientView()
        gradient.translatesAutoresizingMaskIntoConstraints = false
        aiCommandView.addSubview(gradient)

        aiIconView.imageScaling = .scaleProportionallyUpOrDown
        aiIconView.translatesAutoresizingMaskIntoConstraints = false
        aiCommandView.addSubview(aiIconView)

        aiTextField.isEditable = true
        aiTextField.isSelectable = true
        aiTextField.isBordered = false
        aiTextField.isBezeled = false
        aiTextField.drawsBackground = false
        aiTextField.focusRingType = .none
        aiTextField.font = FFDesign.Text.caption
        aiTextField.textColor = .labelColor
        aiTextField.lineBreakMode = .byTruncatingTail
        aiTextField.maximumNumberOfLines = 1
        aiTextField.delegate = self
        aiTextField.target = self
        aiTextField.action = #selector(aiCommandSubmit)
        aiTextField.translatesAutoresizingMaskIntoConstraints = false
        aiCommandView.addSubview(aiTextField)

        aiQuickOrganizeButton.translatesAutoresizingMaskIntoConstraints = false
        aiQuickOrganizeButton.onClick = { [weak self] in self?.onAIQuickOrganize?() }
        // 真机取证（2026-11-22）：输入框 placeholder 的固有宽度远大于条宽，
        // 抗压缩优先级同为 750 时求解器会把「快捷整理」压到 8pt、文字溢出压到 ✕ 上。
        // 药丸必须保住自身宽度，让输入框去收缩。
        aiQuickOrganizeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        aiQuickOrganizeButton.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        aiTextField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        aiCommandView.addSubview(aiQuickOrganizeButton)

        aiCloseButton.setCompact(true)
        aiCloseButton.setIcon(.x)
        aiCloseButton.tooltipText = "退出输入条 (Esc)"
        aiCloseButton.target = self
        aiCloseButton.action = #selector(aiCommandCloseTapped)
        aiCloseButton.translatesAutoresizingMaskIntoConstraints = false
        aiCommandView.addSubview(aiCloseButton)

        NSLayoutConstraint.activate([
            gradient.leadingAnchor.constraint(equalTo: aiCommandView.leadingAnchor),
            gradient.trailingAnchor.constraint(equalTo: aiCommandView.trailingAnchor),
            gradient.topAnchor.constraint(equalTo: aiCommandView.topAnchor),
            gradient.bottomAnchor.constraint(equalTo: aiCommandView.bottomAnchor),

            aiIconView.leadingAnchor.constraint(equalTo: aiCommandView.leadingAnchor, constant: 12),
            aiIconView.centerYAnchor.constraint(equalTo: aiCommandView.centerYAnchor),
            aiIconView.widthAnchor.constraint(equalToConstant: 14),
            aiIconView.heightAnchor.constraint(equalToConstant: 14),

            aiTextField.leadingAnchor.constraint(equalTo: aiIconView.trailingAnchor, constant: 8),
            aiTextField.centerYAnchor.constraint(equalTo: aiCommandView.centerYAnchor),
            // Step 4：输入框右沿必须严格钉在「快捷整理」左沿 -8，不用 lessThanOrEqual ——
            // 后者在 placeholder 很长时会把输入框撑到药丸下面，文字被药丸压住。
            aiTextField.trailingAnchor.constraint(equalTo: aiQuickOrganizeButton.leadingAnchor, constant: -8),

            aiQuickOrganizeButton.centerYAnchor.constraint(equalTo: aiCommandView.centerYAnchor),
            aiQuickOrganizeButton.trailingAnchor.constraint(equalTo: aiCloseButton.leadingAnchor, constant: -6),

            aiCloseButton.centerYAnchor.constraint(equalTo: aiCommandView.centerYAnchor),
            aiCloseButton.trailingAnchor.constraint(equalTo: aiCommandView.trailingAnchor, constant: -10),
            aiCloseButton.widthAnchor.constraint(equalToConstant: FFCircleIconButton.compactDiameter),
            aiCloseButton.heightAnchor.constraint(equalToConstant: FFCircleIconButton.compactDiameter),
        ])

        refreshAICommandBarContent()
    }

    /// 打开 AI 输入条：收起展开卡、接管 firstResponder，并记录原焦点用于关闭还原。
    func openAICommandBar() {
        guard !isAICommandOpen else {
            window?.makeFirstResponder(aiTextField)
            return
        }
        if tierState.tier != .collapsed {
            // 直接改 tierState 而不只写 isExpanded：isSyncingExpandedFlag 会短路 didSet，
            // 只写 isExpanded 会让 tierState 停在 expanded，高度算成 168。
            tierState = FFDetailsBarTierState(tier: .collapsed)
            isSyncingExpandedFlag = true
            isExpanded = false
            isSyncingExpandedFlag = false
        }
        aiPreviousResponder = window?.firstResponder
        isAICommandOpen = true
        refreshAICommandBarContent()
        // E03：AI 条打开时上方浮出 5 枚快速整理规则药丸。
        installQuickOrganizeRuleRowIfNeeded()
        applyTier(animated: true)
        window?.makeFirstResponder(aiTextField)
    }

    /// 关闭 AI 输入条：清空查询、恢复原焦点。
    func closeAICommandBar() {
        guard isAICommandOpen else { return }
        isAICommandOpen = false
        // E03：收起时规则药丸一并隐藏（它们只在 AI 条上下文成立）。
        installQuickOrganizeRuleRowIfNeeded()
        let hadQuery = !aiTextField.stringValue.isEmpty
        aiTextField.stringValue = ""
        applyTier(animated: true)
        if let previous = aiPreviousResponder, previous !== aiTextField {
            window?.makeFirstResponder(previous)
        } else {
            window?.makeFirstResponder(nil)
        }
        aiPreviousResponder = nil
        if hadQuery { onAIQueryChange?("") }
        onAICommandClosed?()
    }

    func toggleAICommandBar() {
        if isAICommandOpen { closeAICommandBar() } else { openAICommandBar() }
    }

    /// Kill Switch：关闭后 AI 圆钮退成 ⌕、AI 条图标同步，并清掉进行中的查询。
    func setLocalAIEnabled(_ enabled: Bool) {
        localAIEnabled = enabled
        Defaults[.localAIEnabled] = enabled
        refreshAICommandBarContent()
        if !enabled, isAICommandOpen { closeAICommandBar() }
    }

    /// 图标与 placeholder 三态同步（AI 开 / AI 关 / 有选中）。
    func refreshAICommandBarContent() {
        let tint = localAIEnabled ? FFDesign.Color.aiAccent : NSColor.secondaryLabelColor
        aiIconView.image = FFIcon.image(localAIEnabled ? .sparkles : .search,
                                       size: 14, color: tint, style: .line)
        aiCommandView.layer?.borderColor = ffLayerColor(
            localAIEnabled ? FFDesign.Color.aiAccent.withAlphaComponent(0.58)
                           : NSColor.separatorColor,
            in: effectiveAppearance)
        if selectedCount == 0 {
            aiTextField.placeholderString = localAIEnabled
                ? "语义找文件（发票/玻璃）或输「归档」回车…"
                : "文件名极速搜索…"
        } else {
            aiTextField.placeholderString = "针对已选 \(selectedCount) 项输入指令或提问（如「归档」/「改名」）…"
        }
    }

    var isAICommandOpenForTesting: Bool { isAICommandOpen }

    /// Step 4：底坞要据此隐藏右侧 40pt ✦ 圆钮并把 AI 条铺满全宽。
    var isAICommandBarVisible: Bool { isAICommandOpen }
    var aiTextFieldForTesting: NSTextField { aiTextField }
    var aiPlaceholderForTesting: String { aiTextField.placeholderString ?? "" }
    var localAIEnabledForTesting: Bool { localAIEnabled }
    var aiQuickOrganizeWidthForTesting: CGFloat { aiQuickOrganizeButton.frame.width }
    var aiQuickOrganizeButtonFrameForTesting: NSRect { aiQuickOrganizeButton.frame }
    var aiQuickOrganizeIntrinsicWidthForTesting: CGFloat { aiQuickOrganizeButton.fittingSize.width }
    var aiCloseButtonForTesting: FFCircleIconButton { aiCloseButton }

    @objc func aiCommandCloseTapped() { closeAICommandBar() }

    @objc func aiCommandSubmit() {
        let query = aiTextField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        onAISubmit?(query)
    }


    // MARK: - Q03 · 卡内 ⌘F 原地过滤条

    /// 打开原地过滤条：收起展开卡 → 记原焦点 → 置位 → 刷模型 → 取焦。
    ///
    /// 与 `openAICommandBar()` 同构，差别只在语义：AI 条走「指令/语义检索」，
    /// 过滤条走「当前目录实时筛选」；两者都收在底坞原位，绝不弹居中浮层。
    func openFilterBar() {
        if isAICommandOpen { closeAICommandBar() }
        if tierState.tier != .collapsed {
            tierState = FFDetailsBarTierState(tier: .collapsed)
            isSyncingExpandedFlag = true
            isExpanded = false
            isSyncingExpandedFlag = false
        }
        if !isFiltering {
            filterPreviousResponder = window?.firstResponder
        }
        isFiltering = true
        syncUnifiedModel()
        applyTier(animated: true)
    }

    /// 关闭过滤条：清词、恢复原焦点、把列表还原成全量。
    func closeFilterBar() {
        guard isFiltering else { return }
        isFiltering = false
        dockModel.filterText = ""
        dockModel.filterMatchCount = 0
        syncUnifiedModel()
        applyTier(animated: true)
        if let previous = filterPreviousResponder, previous !== window?.firstResponder {
            window?.makeFirstResponder(previous)
        }
        filterPreviousResponder = nil
        onFilterQueryChange?("")
        onFilterDismissed?()
    }

    func toggleFilterBar() {
        if isFiltering { closeFilterBar() } else { openFilterBar() }
    }
}
