import Cocoa
import SwiftUI
import Defaults
import ImageIO
import UniformTypeIdentifiers
import AVFoundation
import PDFKit

extension ExpandableDetailsBar {
    // MARK: - Tags (药丸样式)

    func updateTags(path: String, tags: [Tag]) {
        clearTags()
        currentTagNames = tags.map(\.name)
        if tags.isEmpty {
            showNoTagsPlaceholder()
            return
        }
        for tag in tags {
            let pill = makeTagPill(tag: tag)
            // 每个药丸独立右键菜单：右键任意位置 → "移除标签"（仅移除该文件的此标签）
            let menu = NSMenu()
            menu.autoenablesItems = false
            let item = NSMenuItem(title: "移除标签", action: #selector(removeTagFromDetailsBar(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = ["tagName": tag.name, "path": path]
            menu.addItem(item)
            pill.menu = menu
            tagsContainer.addArrangedSubview(pill)
        }
    }

    func showNoTagsPlaceholder() {
        let none = NSTextField(labelWithString: "无标签")
        none.font = FFDesign.Text.xs
        none.textColor = NSColor.tertiaryLabelColor
        none.translatesAutoresizingMaskIntoConstraints = false
        tagsContainer.addArrangedSubview(none)
    }

    func clearTags() {
        currentTagNames = []
        for v in tagsContainer.arrangedSubviews {
            tagsContainer.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
    }

    func makeTagPill(tag: Tag) -> NSView {
        let pillHeight: CGFloat = 18
        let pill = FFContinuousCornerView()
        pill.wantsLayer = true
        // 标签色浅色背景，与文件列表药丸风格一致；空 hex = 无色用中性底 + 隐藏色点。
        let tagColor = FFTagColorPalette.resolvedNSColor(forHex: tag.color)
        pill.layer?.backgroundColor = tagColor?.withAlphaComponent(0.15).cgColor
            ?? ffLayerColor(NSColor.quaternaryLabelColor.withAlphaComponent(0.12), in: effectiveAppearance)
        pill.continuousCornerRadius = pillHeight / 2
        pill.translatesAutoresizingMaskIntoConstraints = false
        // 存储标签名用于单击筛选
        pill.identifier = NSUserInterfaceItemIdentifier(tag.name)

        let dot = NSView()
        dot.wantsLayer = true
        dot.isHidden = tagColor == nil
        dot.layer?.backgroundColor = tagColor?.cgColor
        dot.layer?.ff_applyContinuousCorner(4)
        dot.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(dot)

        let label = NSTextField(labelWithString: tag.name)
        label.font = FFDesign.Text.xs
        label.textColor = NSColor.labelColor
        label.lineBreakMode = .byTruncatingTail
        label.cell?.wraps = false
        label.cell?.truncatesLastVisibleLine = true
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(label)

        // 单击：发送通知，按标签筛选文件列表（与侧边栏标签点击行为一致）
        let clickGesture = NSClickGestureRecognizer(target: self, action: #selector(tagPillClicked(_:)))
        pill.addGestureRecognizer(clickGesture)

        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 6),
            dot.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 7),
            dot.heightAnchor.constraint(equalToConstant: 7),
            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 5),
            label.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -6),
            pill.heightAnchor.constraint(equalToConstant: pillHeight),
        ])
        return pill
    }

    /// 单击标签药丸：发送 sidebarDidSelectTag 通知，按标签筛选当前面板文件列表
    /// 再次点击同一标签可取消筛选（由 PaneState.setTagFilter 内部处理）
    @objc func tagPillClicked(_ gesture: NSClickGestureRecognizer) {
        guard let pill = gesture.view, let tagName = pill.identifier?.rawValue else { return }
        guard let path = entry?.path else { return }
        let tags = TagBridge.shared.getTags(path: path)
        if let tag = tags.first(where: { $0.name == tagName }) {
            NotificationCenter.default.post(name: .sidebarDidSelectTag, object: tag, userInfo: nil)
        }
    }

    /// 右键药丸移除标签（详情栏，按名称移除，兼容原生标签随机 id）
    /// 移除后刷新详情栏标签显示并通知文件列表刷新
    @objc func removeTagFromDetailsBar(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: String],
              let tagName = info["tagName"],
              let path = info["path"] else { return }
        // 移除前找到该标签（用于撤销恢复）
        let tag = TagBridge.shared.getTags(path: path).first(where: { $0.name == tagName })
        _ = TagBridge.shared.removeTagByName(tagName, path: path)
        if let tag = tag {
            onUndoableTagChange?(.remove, tag, path)
        }
        // 刷新详情栏标签药丸显示
        let tags = TagBridge.shared.getTags(path: path)
        updateTags(path: path, tags: tags)
        // 通知文件列表刷新（文件列表中的内联药丸需同步更新）
        NotificationCenter.default.post(name: NSNotification.Name("FileTagsDidChange"), object: nil, userInfo: ["tags": tags])
    }

    // MARK: - 文件说明（Finder 注释）

    /// 无说明时显示的占位文案。
    /// 标签态的 NSTextField 不绘制 placeholderString，只设占位串实测仍是空白，
    /// 所以占位要真的写进 stringValue，并用提示色区分（R4-21）。
    static let emptyDescriptionHint = "双击添加说明"

    /// 按「有无说明」渲染说明字段：空 → 提示文案 + 占位色；非空 → 正文色。
    func applyDescription(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        descriptionShowingHint = text.isEmpty
        descriptionField.stringValue = text.isEmpty ? Self.emptyDescriptionHint : text
        descriptionField.textColor = text.isEmpty
            ? NSColor.placeholderTextColor
            : NSColor.labelColor
    }

    /// 读取文件说明：Finder 注释优先，旧 UserDefaults 数据作为迁移回退。
    func getFileDescription(path: String) -> String {
        if let comment = FFFinderCommentStore.read(path: path) {
            return comment
        }
        return FFFinderCommentStore.legacyDescription(path: path) ?? ""
    }

    /// 保存文件说明到 Finder 注释；失败时保留旧本地数据并提示。
    func setFileDescription(path: String, description: String) {
        let savedToFinder = FFFinderCommentStore.write(path: path, comment: description)
        FFFinderCommentCache.shared.setComment(description, for: path)

        if savedToFinder {
            FFFinderCommentStore.removeLegacyDescription(path: path)
        } else {
            // 只读卷/网络卷失败：保住用户输入，详情栏仍能从旧字典回退读取。
            var dict = UserDefaults.standard.dictionary(forKey: FFFinderCommentStore.legacyDefaultsKey) ?? [:]
            dict[path] = description
            UserDefaults.standard.set(dict, forKey: FFFinderCommentStore.legacyDefaultsKey)
            presentDescriptionWriteError()
        }

        // 只刷新注释缓存/当前表格，不触发目录重读。
        NotificationCenter.default.post(name: .fileListContentChanged, object: nil)
    }

    func presentDescriptionWriteError() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "无法写入 Finder 说明"
        alert.informativeText = "目标可能位于只读卷、网络卷或没有写入权限。本次说明只保存在 FlowFinder 本地。"
        alert.addButton(withTitle: "好")
        alert.beginSheetModal(for: window)
    }

    /// 双击文件说明文本字段，进入编辑模式
    @objc func beginEditingDescription() {
        guard entry != nil else { return }
        if descriptionShowingHint {
            // 占位文案是显示用的假内容，编辑前必须清空
            descriptionShowingHint = false
            descriptionField.stringValue = ""
        }
        descriptionField.isEditable = true
        descriptionField.isBezeled = true
        descriptionField.drawsBackground = true
        descriptionField.backgroundColor = NSColor.textBackgroundColor
        descriptionField.textColor = NSColor.labelColor
        window?.makeFirstResponder(descriptionField)
        descriptionField.selectText(nil)
    }

    // MARK: - v0.7.4 项 3：文件名编辑（单击改名）

    /// 单击名称字段，进入编辑模式（与文件说明的交互一致，仅触发方式为单击）
    @objc func beginEditingName() {
        guard entry != nil else { return }
        nameField.isEditable = true
        nameField.isBezeled = true
        nameField.drawsBackground = true
        nameField.backgroundColor = NSColor.textBackgroundColor
        window?.makeFirstResponder(nameField)
        // 默认选中不含后缀部分（与访达重命名一致）
        if let editor = nameField.currentEditor() {
            let name = nameField.stringValue as NSString
            let extRange = name.range(of: ".", options: .backwards)
            if extRange.location == NSNotFound || extRange.location == 0 {
                editor.selectAll(nil)
            } else {
                editor.selectedRange = NSRange(location: 0, length: extRange.location)
            }
        }
    }

    /// 名称编辑结束（回车或失焦）：通过 onRename 回调执行改名
    func commitNameEditing() {
        guard let entry = entry else { return }
        let newName = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, newName != entry.name else {
            // 名字为空或未变：还原显示并退出编辑
            nameField.isEditable = false
            nameField.isBezeled = false
            nameField.drawsBackground = false
            nameField.stringValue = entry.name
            return
        }
        // 退出编辑样式（数据由回调更新，refresh 会重绘名称）
        nameField.isEditable = false
        nameField.isBezeled = false
        nameField.drawsBackground = false
        onRename?(entry.path, newName)
    }

    // MARK: - v0.7.4 项 4：标签编辑按钮

    /// 点击标签行编辑按钮：弹出下拉菜单（与右键菜单标签子菜单同款样式）。
    /// - 顶部：列出所有标签（彩色圆点 + 名称，当前文件已有的打勾 ✓）
    /// - 分隔线
    /// - "新建标签…"（统一走 FFCreateTagDialog）
    @objc func editTagsClicked() {
        guard let entry, let window else { return }
        let current = TagBridge.shared.getTags(path: entry.path)
        let dialog = TagSelectorDialog(paths: [entry.path],
                                       currentTags: current,
                                       allTags: TagCatalog.shared.tags)
        dialog.beginSheetModal(for: window)
    }

    // MARK: - E03 · AI 条上方「快速整理本地规则」药丸条

    /// 5 枚规则药丸：3 条本地规则 + 2 条 AI 语义。
    ///
    /// 为什么放在 AI 条**上方**而不是条内：条内 44pt 全宽已被输入框与 ✕ 占满，
    /// 再塞 5 枚药丸只能横向滚动，用户看不到全部选项；浮在上方一排一眼可见。
    static let quickOrganizeRules: [(title: String, action: FFQuickOrganizeAction, isAI: Bool)] = [
        ("按类型整理", .byFileType, false),
        ("按日期整理", .byYearMonth, false),
        ("批量重命名", .smartBatchRename, false),
        ("清理重复与残留", .cleanDuplicatesAndJunk, false),
        ("发票与截图归集", .invoicesAndScreenshots, true),
    ]

    /// 建/更新药丸条（只在 AI 条打开时可见）。
    func installQuickOrganizeRuleRowIfNeeded() {
        if quickOrganizeRuleRow.superview == nil {
            quickOrganizeRuleRow.translatesAutoresizingMaskIntoConstraints = false
            quickOrganizeRuleRow.orientation = .horizontal
            quickOrganizeRuleRow.spacing = 6
            quickOrganizeRuleRow.alignment = .centerY
            // 默认隐藏：只有 AI 条打开时才该出现（新建 NSView 的 isHidden 默认 false）。
            quickOrganizeRuleRow.isHidden = true
            addSubview(quickOrganizeRuleRow)
            NSLayoutConstraint.activate([
                quickOrganizeRuleRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                quickOrganizeRuleRow.bottomAnchor.constraint(equalTo: topAnchor, constant: -6),
                quickOrganizeRuleRow.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor,
                                                               constant: -10),
                quickOrganizeRuleRow.heightAnchor.constraint(equalToConstant: 24),
            ])
            for rule in Self.quickOrganizeRules {
                let button = FFPillButton(title: rule.title, icon: rule.isAI ? .sparkles : .boltFill,
                                          height: 22)
                button.onClick = { [weak self] in self?.onQuickOrganizeRule?(rule.action) }
                quickOrganizeRuleRow.addArrangedSubview(button)
            }
        }
        quickOrganizeRuleRow.isHidden = !isAICommandOpen
    }

    /// 供测试：药丸条当前显示的规则标题（顺序即设计稿顺序）。
    var quickOrganizeRuleTitlesForTesting: [String] {
        quickOrganizeRuleRow.arrangedSubviews.compactMap { ($0 as? FFPillButton)?.titleForTesting }
    }
    /// 药丸条是否真的在屏上：必须是「已建 + 未隐藏」，否则 NSView 的 isHidden 默认 false
    /// 会把「压根没建」误判成「可见」（本测试第一版就被这一点骗过一次）。
    var quickOrganizeRuleRowVisibleForTesting: Bool {
        quickOrganizeRuleRow.superview != nil && !quickOrganizeRuleRow.isHidden
    }

    /// 异步汇总目录大小，完成后回填「大小」行（R4-21）。
    /// 竞态防护：只有当前仍选中同一路径才写入，避免快速切换选中项时旧结果覆盖新行。
    func calculateFolderSizeAsync(path: String) {
        FFDebug.log("[DETAILS-DIAG] calculateFolderSizeAsync: 启动 path=\(path), entry.path=\(self.entry?.path ?? "nil")")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fm = FileManager.default
            let url = URL(fileURLWithPath: path)
            guard let enumerator = fm.enumerator(
                at: url,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                options: []
            ) else {
                FFDebug.log("[DETAILS-DIAG] calculateFolderSizeAsync: enumerator 创建失败 path=\(path)")
                return
            }

            var total: Int64 = 0
            var fileCount = 0
            for case let fileURL as URL in enumerator {
                guard let values = try? fileURL.resourceValues(
                    forKeys: [.fileSizeKey, .isRegularFileKey]
                ) else { continue }
                if values.isRegularFile == true, let size = values.fileSize {
                    total += Int64(size)
                    fileCount += 1
                }
            }

            let sizeString = FFFormat.fileSize(UInt64(total))
            FFDebug.log("[DETAILS-DIAG] calculateFolderSizeAsync: 计算完成 path=\(path), files=\(fileCount), total=\(total), formatted=\(sizeString)")
            DispatchQueue.main.async { [weak self] in
                guard let self = self else {
                    FFDebug.log("[DETAILS-DIAG] calculateFolderSizeAsync: self 已释放，丢弃结果 path=\(path)")
                    return
                }
                guard self.entry?.path == path else {
                    FFDebug.log("[DETAILS-DIAG] calculateFolderSizeAsync: 路径不匹配，丢弃结果 expected=\(path), current=\(self.entry?.path ?? "nil")")
                    return
                }
                FFDebug.log("[DETAILS-DIAG] calculateFolderSizeAsync: 回填 sizeField=\(sizeString)")
                self.sizeField.stringValue = sizeString
                // 异步回填不打断流动顺序（审查 Minor：回填后重排归位）
                self.rearrangeFlow()
            }
        }
    }

}
