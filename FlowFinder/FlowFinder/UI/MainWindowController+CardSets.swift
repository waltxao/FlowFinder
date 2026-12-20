import AppKit

/// N05（2026-12-02）：常用卡组（Saved Card Sets）在窗口侧的接线。
///
/// 存储与文件格式全在 `FFSavedCardSetStore`；这里只负责两件事：
/// ① 把「当前窗口里真实的卡片集合」翻译成可重建的最小描述（种类 + 路径 + 工具 id）；
/// ② 把一个已保存的卡组还原成真实标签（目录卡进槽位、工具卡走既有工具页落栏策略）。
///
/// 关键约束：卡组里存的是**描述**而不是标签 id。标签 id 每次启动都会变，
/// 存下来只会恢复出一堆指向不存在标签的死磁贴。
extension MainWindowController {

    // MARK: - 采集

    /// 当前卡片集合（按舞台物理顺序）→ 可重建描述。
    /// 顺序很重要：卡组恢复后用户期待的是「和保存时一样的排列」。
    func currentCardSetEntries() -> [FFSavedCardSet.Entry] {
        var entries: [FFSavedCardSet.Entry] = []
        for card in cardDeck.cards {
            guard let tab = tabSession(for: card.id) else { continue }
            entries.append(Self.cardSetEntry(for: tab))
        }
        return entries
    }

    /// 单个标签 → 描述。工具卡只记工具 id，绝不把占位目录路径写进卡组。
    static func cardSetEntry(for tab: PaneTabSession) -> FFSavedCardSet.Entry {
        if tab.isFileTab {
            return FFSavedCardSet.Entry(kind: "folder", path: tab.state.path, toolID: nil)
        }
        let raw = tab.toolID?.rawValue ?? "settings"
        return FFSavedCardSet.Entry(kind: raw, path: "", toolID: raw)
    }

    /// 总览里勾选出来的那批 id（保持磁贴顺序）→ 描述。
    func cardSetEntries(ids: [UUID]) -> [FFSavedCardSet.Entry] {
        ids.compactMap { id in
            tabSession(for: id).map(Self.cardSetEntry(for:))
        }
    }

    // MARK: - 保存 / 覆盖 / 恢复

    /// 保存新卡组（同名覆盖内容）。
    @discardableResult
    func saveCardSet(named name: String, ids: [UUID]) -> FFSavedCardSet? {
        let entries = cardSetEntries(ids: ids)
        guard !entries.isEmpty else { return nil }
        let locked = cardDeck.userPinnedCount
        return FFSavedCardSetStore.shared.add(name: name, cards: entries, lockedCount: locked)
    }

    /// 用当前卡片覆盖更新某个卡组。
    func updateCardSet(_ id: UUID) -> Bool {
        let entries = currentCardSetEntries()
        guard !entries.isEmpty else { return false }
        return FFSavedCardSetStore.shared.update(id, cards: entries, lockedCount: cardDeck.userPinnedCount)
    }

    /// 恢复卡组：目录卡按保存顺序轮流落到 0/1 槽，工具卡走既有落栏策略；
    /// 失效路径（目录已删除 / 外置盘未挂载）跳过并给一次轻提示，绝不让整组恢复失败。
    func applyCardSet(_ id: UUID) {
        guard let set = FFSavedCardSetStore.shared.set(id) else { return }
        var folderIndex = 0
        var skipped = 0
        for entry in set.cards {
            if let raw = entry.toolID, let tool = FFToolTabID(rawValue: raw) {
                _ = openToolTab(tool)
                continue
            }
            let path = entry.path
            guard !path.isEmpty else { skipped += 1; continue }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                skipped += 1
                continue
            }
            let slot = folderIndex % 2
            _ = newTab(slot: slot, path: path)
            folderIndex += 1
        }
        let clamped = FFCardLockPolicy.clampLockedCount(set.lockedCount,
                                                       visibleCount: cardDeck.metrics.visibleCount)
        if clamped != cardDeck.userPinnedCount {
            cardDeck.setPinnedCount(clamped)
        }
        relayoutCardDeck()
        refreshPillRail()
        if skipped > 0 {
            flashTransientHint("\(skipped) 个路径已失效，已跳过")
        }
    }

    // MARK: - 轻提示

    /// 一次性淡出提示（不打断操作、不弹模态）。复用总览之外的极简胶囊，2.2s 自动消失。
    func flashTransientHint(_ text: String) {
        guard let host = mainContainerView else { return }
        let label = NSTextField(labelWithString: text)
        label.font = FFDesign.Font.system(12, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        label.wantsLayer = true
        label.layer?.backgroundColor = ffLayerColor(
            NSColor.controlBackgroundColor.withAlphaComponent(0.94), in: label.effectiveAppearance)
        label.applyContinuousCorner(9)
        host.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            label.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -28),
            label.heightAnchor.constraint(equalToConstant: 28)
        ])
        label.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            label.animator().alphaValue = 1
        }
        FFMotion.settle(after: 2.2) {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.2
                label.animator().alphaValue = 0
            }, completionHandler: {
                label.removeFromSuperview()
            })
            label.removeFromSuperview()
        }
    }
}
