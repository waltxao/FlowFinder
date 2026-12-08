import SwiftUI
import AppKit

/// M8（2026-11-26）· SwiftUI 总览浮层的 AppKit 挂载壳。
///
/// 为什么还要一层壳：`MainWindowController.cardOverview` 的显隐、淡入淡出动画与
/// 既有测试（`tileCount` / `superview`）都按 NSView 语义写的。壳子只负责把
/// `FFCardOverviewSwiftUIView` 钉满自己，并转出同一组只读访问器，
/// 于是挂载点与测试断言都无需改写。
final class FFCardOverviewSwiftUIHostingView: NSView {

    private let tiles: [FFCardOverviewSwiftUIView.Tile]
    private let hosting: NSHostingView<FFCardOverviewSwiftUIView>

    var onSelect: ((UUID) -> Void)?
    var onClose: ((UUID) -> Void)?
    var onToggleLock: ((UUID) -> Void)?
    var onToggleLockSlot: ((UUID) -> Void)?
    var onReorder: ((UUID, UUID) -> Void)?
    /// 头部 ✕：收起总览（与既有 `onClose` 语义不同，后者是「关掉某张卡」）。
    var onDismiss: (() -> Void)?
    /// N05：常用卡组（保存 / 恢复 / 重命名 / 覆盖更新 / 删除）。
    var onSaveSet: ((String, [UUID]) -> Void)?
    var onApplySet: ((UUID) -> Void)?
    var onRenameSet: ((UUID, String) -> Void)?
    var onUpdateSet: ((UUID) -> Void)?
    var onDeleteSet: ((UUID) -> Void)?

    /// 与 AppKit 版同名的测试钩子：格子数。
    var tileCount: Int { tiles.count }
    /// N05：等比缩略卡的宽高比（测试用）。
    var aspectRatioForTesting: CGFloat { hosting.rootView.aspectRatio }

    init(tiles: [FFCardOverviewSwiftUIView.Tile],
         aspectRatio: CGFloat = FFCardOverviewSwiftUIView.defaultAspect,
         savedSets: [FFSavedCardSet] = [],
         onSelect: ((UUID) -> Void)? = nil,
         onClose: ((UUID) -> Void)? = nil,
         onToggleLock: ((UUID) -> Void)? = nil,
         onToggleLockSlot: ((UUID) -> Void)? = nil,
         onReorder: ((UUID, UUID) -> Void)? = nil,
         onDismiss: (() -> Void)? = nil,
         onSaveSet: ((String, [UUID]) -> Void)? = nil,
         onApplySet: ((UUID) -> Void)? = nil,
         onRenameSet: ((UUID, String) -> Void)? = nil,
         onUpdateSet: ((UUID) -> Void)? = nil,
         onDeleteSet: ((UUID) -> Void)? = nil) {
        self.tiles = tiles
        self.onSelect = onSelect
        self.onClose = onClose
        self.onToggleLock = onToggleLock
        self.onToggleLockSlot = onToggleLockSlot
        self.onReorder = onReorder
        self.onDismiss = onDismiss
        self.onSaveSet = onSaveSet
        self.onApplySet = onApplySet
        self.onRenameSet = onRenameSet
        self.onUpdateSet = onUpdateSet
        self.onDeleteSet = onDeleteSet
        var view = FFCardOverviewSwiftUIView(tiles: tiles, aspectRatio: aspectRatio, savedSets: savedSets)
        view.onSelect = onSelect
        view.onClose = onClose
        view.onToggleLock = onToggleLock
        view.onToggleLockSlot = onToggleLockSlot
        view.onReorder = onReorder
        view.onDismiss = onDismiss
        view.onSaveSet = onSaveSet
        view.onApplySet = onApplySet
        view.onRenameSet = onRenameSet
        view.onUpdateSet = onUpdateSet
        view.onDeleteSet = onDeleteSet
        self.hosting = NSHostingView(rootView: view)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        hosting.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.topAnchor.constraint(equalTo: topAnchor),
            hosting.leadingAnchor.constraint(equalTo: leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: trailingAnchor),
            hosting.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("FFCardOverviewSwiftUIHostingView 不支持 IB 初始化")
    }

    override var isOpaque: Bool { false }
}