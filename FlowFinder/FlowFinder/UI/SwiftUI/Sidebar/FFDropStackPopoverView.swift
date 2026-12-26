import SwiftUI
import AppKit

/// **W7-7 / 04-3**：暂存篮浮层内容（经真实 `FFGlassPopoverPanel` 弹出，无箭角 16pt 液态玻璃）。
///
/// 硬约束：
/// 1. **禁用** `.popover(` / `NSPopover` —— 浮层与侧边轻预览卡均走无边框 `NSPanel` + `FFGlassPopover`；
/// 2. 失效项（原文件已移动/删除）灰显 + 禁用移动与拖出，仅保留移除（`×`）；
/// 3. 拖出走原生 `NSDraggingSource`（`[.move, .copy]`）：拖出移动（`.move`/`.delete`）后自动移出暂存篮（`⌘Z` 可撤销），
///    复制拖出（按住 `⌘` 跨/同卷复制或拖入微信/邮件等外部 App）自动保留在篮中；
/// 4. 悬停有效行 300ms 在侧边弹出轻预览卡，移开自动消失。
struct FFDropStackPopoverView: View {

    private enum MovePickerTarget: Equatable {
        case all
        case single(name: String, path: String)
    }

    @ObservedObject var model: FFSidebarViewModel

    /// 当前主题强调色（响应式，切色 1 帧内同步）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredRowIndex: Int?
    @State private var pickerTarget: MovePickerTarget?
    @StateObject private var hoverPreview = FFDropStackHoverPreviewController()

    /// 行高度（对齐 06-4 列表 B 轻隔行紧凑密度）。
    private static let rowHeight: CGFloat = 34
    /// 列表最大高度（超出滚动）。
    private static let listMaxHeight: CGFloat = 256

    private var isDark: Bool { colorScheme == .dark }
    private var accent: Color { Color(nsColor: accentStore.color) }
    private var zebraFill: Color {
        isDark ? Color.white.opacity(0.045) : Color(red: 121.0 / 255.0, green: 140.0 / 255.0, blue: 170.0 / 255.0).opacity(0.075)
    }
    private var hoverFill: Color {
        isDark ? Color.white.opacity(0.09) : Color(red: 121.0 / 255.0, green: 140.0 / 255.0, blue: 170.0 / 255.0).opacity(0.13)
    }
    private var subtleBorder: Color {
        isDark ? Color.white.opacity(0.10) : Color(red: 34.0 / 255.0, green: 55.0 / 255.0, blue: 82.0 / 255.0).opacity(0.10)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let target = pickerTarget {
                targetPickerView(for: target)
            } else {
                headerBar
                if model.dropStackNames.isEmpty {
                    emptyState
                } else {
                    list
                }
                actionFooter
            }
        }
        .frame(width: 320)
        .onDisappear {
            hoverPreview.dismissImmediately()
        }
    }

    // MARK: - 顶部标题栏（对齐 06-3 浮窗：极简标题 + 轻灰计数 + 轻量控制钮）

    private var headerBar: some View {
        let count = model.dropStackNames.count
        return HStack(spacing: 8) {
            Text("暂存篮")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)

            Text("\(count) 项")
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(.secondary)

            Spacer(minLength: 4)

            if count > 0 {
                Button {
                    hoverPreview.dismissImmediately()
                    model.onDropStackClear?()
                } label: {
                    Text("清空")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color(nsColor: FFDesign.Color.srgb(1, 59.0 / 255.0, 48.0 / 255.0)))
                        .padding(.horizontal, 7)
                        .frame(height: 24)
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("清空暂存篮（⌘Z 可撤销）")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 11)
        .padding(.bottom, 8)
    }

    // MARK: - 空态（06 极简留白）

    private var emptyState: some View {
        VStack(spacing: 7) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary)
            Text("暂存篮为空")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
            Text("拖入文件以暂存、移动或打包")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    // MARK: - 条目列表（严格对齐 06-4 列表 B：轻隔行 + 6pt 小圆角，无套娃边框）

    private var list: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(Array(model.dropStackNames.enumerated()), id: \.offset) { index, name in
                    let isMissing = model.dropStackMissingNames.contains(name)
                    row(name: name, index: index, isMissing: isMissing)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
        }
        .frame(minHeight: 40, maxHeight: Self.listMaxHeight)
    }

    private func row(name: String, index: Int, isMissing: Bool) -> some View {
        let isHovered = hoveredRowIndex == index
        let itemPath = model.dropStackPaths.indices.contains(index) ? model.dropStackPaths[index] : nil
        let parentName: String? = itemPath.map { path in
            let parent = (path as NSString).deletingLastPathComponent
            let last = (parent as NSString).lastPathComponent
            return last.isEmpty ? parent : last
        }
        let bgFill: Color = isHovered ? hoverFill : (index.isMultiple(of: 2) ? Color.clear : zebraFill)

        return HStack(spacing: 8) {
            HStack(spacing: 8) {
                if !isMissing, let itemPath {
                    FFAsyncThumbnailView(path: itemPath, size: CGSize(width: 22, height: 22), cornerRadius: 4)
                } else {
                    Image(systemName: isMissing ? "exclamationmark.triangle" : "doc")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isMissing
                                         ? Color(nsColor: FFDesign.Color.srgb(1, 59.0 / 255.0, 48.0 / 255.0))
                                         : Color.secondary)
                        .frame(width: 18, height: 18)
                }

                Text(name)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(isMissing ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                if isMissing {
                    Text("已失效")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color(nsColor: FFDesign.Color.srgb(1, 59.0 / 255.0, 48.0 / 255.0)))
                } else if let parentName, !isHovered {
                    Text(parentName)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 84, alignment: .trailing)
                }
            }
            .contentShape(Rectangle())
            .overlay {
                if !isMissing, let itemPath {
                    FFNativeFileDragOverlay(
                        filePath: itemPath,
                        onDragBegan: { hoverPreview.dismissImmediately() },
                        onDragCompleted: { path, op in
                            model.onDropStackDragCompleted?(path, op)
                        }
                    )
                }
            }

            if isHovered || isMissing {
                HStack(spacing: 2) {
                    if !isMissing {
                        Button {
                            guard let itemPath else { return }
                            hoverPreview.dismissImmediately()
                            pickerTarget = .single(name: name, path: itemPath)
                        } label: {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 22, height: 22)
                                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help("移动到…")
                    }

                    Button {
                        hoverPreview.dismissImmediately()
                        model.onDropStackRemove?(name)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("从暂存篮移除（⌘Z 可撤销）")
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: Self.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(bgFill)
        )
        .opacity(isMissing ? 0.55 : 1)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                hoveredRowIndex = index
                if !isMissing, let itemPath {
                    hoverPreview.scheduleShow(path: itemPath)
                } else {
                    hoverPreview.dismissImmediately()
                }
            } else {
                if hoveredRowIndex == index {
                    hoveredRowIndex = nil
                }
                hoverPreview.cancelOrDismiss()
            }
        }
    }

    // MARK: - 底部操作区（对齐 06-3 浮窗底部：低反光实色主钮 + 轻次钮）

    private var actionFooter: some View {
        let isEmpty = model.dropStackNames.isEmpty
        return VStack(spacing: 0) {
            Rectangle()
                .fill(subtleBorder)
                .frame(height: 0.5)
                .padding(.horizontal, 10)

            HStack(spacing: 8) {
                Text("移动移出 · ⌘ 复制保留")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
                    .help("拖出移动后自动从暂存篮移出（⌘Z 可撤销）；按住 ⌘ 复制拖出或拖入外部应用时保留在篮中")

                Spacer(minLength: 4)

                Button {
                    hoverPreview.dismissImmediately()
                    model.onDropStackArchive?()
                } label: {
                    Text("打包 ZIP")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.045))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(subtleBorder, lineWidth: 0.6)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isEmpty)
                .opacity(isEmpty ? 0.45 : 1)

                Button {
                    hoverPreview.dismissImmediately()
                    pickerTarget = .all
                } label: {
                    Text("移动到…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(nsColor: FFAccent.onAccentForeground(for: accentStore.color)))
                        .padding(.horizontal, 13)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(accent)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                        )
                        .shadow(color: accent.opacity(isDark ? 0.30 : 0.22), radius: 2.5, x: 0, y: 1)
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isEmpty)
                .opacity(isEmpty ? 0.45 : 1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    // MARK: - 分节目标选择器（个人收藏 + 位置 + 焦点卡 + 浏览…）

    private func targetPickerView(for target: MovePickerTarget) -> some View {
        let headerTitle: String
        switch target {
        case .all:
            headerTitle = "移动全部到…"
        case .single(let name, _):
            headerTitle = "移动「\(name)」到…"
        }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Button {
                    pickerTarget = nil
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("返回")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 4)
                Text(headerTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider().opacity(0.35)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    pickerRow(title: "当前焦点卡片", symbol: "macwindow", tint: Color(nsColor: accentStore.color)) {
                        pickerTarget = nil
                        switch target {
                        case .all:
                            model.onDropStackMoveAll?()
                        case .single(let name, _):
                            model.onDropStackMoveOne?(name)
                        }
                    }

                    let validFavorites = model.favorites.filter { !$0.isMissing }
                    if !validFavorites.isEmpty {
                        pickerSectionHeader("个人收藏")
                        ForEach(validFavorites) { fav in
                            pickerRow(title: fav.name, symbol: "folder", tint: Color(nsColor: accentStore.readableForeground())) {
                                dispatchMove(target: target, destination: fav.path)
                            }
                        }
                    }

                    let validPlaces = model.places.filter { $0.path != FFAliasHelper.trashPath }
                    if !validPlaces.isEmpty {
                        pickerSectionHeader("位置")
                        ForEach(validPlaces) { place in
                            let symbol = FFSidebarSwiftUIView.unifiedSymbol(
                                isDirectory: true,
                                isNetwork: place.isNetwork,
                                path: place.path
                            )
                            pickerRow(title: place.name, symbol: symbol, tint: .secondary) {
                                dispatchMove(target: target, destination: place.path)
                            }
                        }
                    }

                    Divider().opacity(0.25).padding(.vertical, 4)

                    pickerRow(title: "选择其他文件夹…", symbol: "folder.badge.plus", tint: .secondary) {
                        chooseCustomFolder(for: target)
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(maxHeight: 260)
        }
    }

    private func pickerSectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 2)
    }

    private func pickerRow(title: String, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 16, height: 16)
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
    }

    private func dispatchMove(target: MovePickerTarget, destination: String) {
        pickerTarget = nil
        switch target {
        case .all:
            model.onDropStackMoveAllTo?(destination)
        case .single(_, let path):
            model.onDropStackMoveOneTo?(path, destination)
        }
    }

    private func chooseCustomFolder(for target: MovePickerTarget) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "移动到此处"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        dispatchMove(target: target, destination: url.path)
    }
}

// MARK: - 原生 NSDraggingSource 拖出层（支持微信/邮件等外部 App 复制拖出 + 完成后自动移出）

struct FFNativeFileDragOverlay: NSViewRepresentable {
    let filePath: String
    var onDragBegan: (() -> Void)?
    var onDragCompleted: ((String, NSDragOperation) -> Void)?

    func makeNSView(context: Context) -> FFNativeFileDragSourceView {
        let view = FFNativeFileDragSourceView()
        view.filePath = filePath
        view.onDragBegan = onDragBegan
        view.onDragCompleted = onDragCompleted
        return view
    }

    func updateNSView(_ nsView: FFNativeFileDragSourceView, context: Context) {
        nsView.filePath = filePath
        nsView.onDragBegan = onDragBegan
        nsView.onDragCompleted = onDragCompleted
    }
}

final class FFNativeFileDragSourceView: NSView, NSDraggingSource {
    var filePath: String = ""
    var onDragBegan: (() -> Void)?
    var onDragCompleted: ((String, NSDragOperation) -> Void)?

    private var mouseDownPoint: NSPoint?
    private var didStartDrag = false

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didStartDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, !filePath.isEmpty, let start = mouseDownPoint else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard hypot(current.x - start.x, current.y - start.y) >= 3 else { return }
        didStartDrag = true
        onDragBegan?()

        let url = URL(fileURLWithPath: filePath)
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let icon = ThumbnailManager.shared.cachedWorkspaceIcon(for: filePath, pointSize: 32)
            ?? NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
            ?? NSImage(size: NSSize(width: 32, height: 32))
        item.setDraggingFrame(NSRect(x: current.x - 16, y: current.y - 16, width: 32, height: 32), contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
        didStartDrag = false
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        switch context {
        case .outsideApplication:
            return [.copy, .move]
        case .withinApplication:
            return [.move, .copy]
        @unknown default:
            return [.copy]
        }
    }

    func draggingSession(_ session: NSDraggingSession,
                         endedAt screenPoint: NSPoint,
                         operation: NSDragOperation) {
        guard operation != [] else { return }
        onDragCompleted?(filePath, operation)
    }
}

// MARK: - 300ms 悬停侧边轻预览卡

@MainActor
private final class FFDropStackHoverPreviewController: ObservableObject {
    private var pendingWork: DispatchWorkItem?
    private var panel: NSPanel?
    private var currentPath: String?

    func scheduleShow(path: String) {
        guard currentPath != path else { return }
        pendingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.present(path: path)
        }
        pendingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    func cancelOrDismiss() {
        pendingWork?.cancel()
        pendingWork = nil
        dismissImmediately()
    }

    func dismissImmediately() {
        pendingWork?.cancel()
        pendingWork = nil
        currentPath = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private func present(path: String) {
        currentPath = path
        guard let anchorWindow = NSApp.windows.first(where: { $0 is FFGlassPopoverPanel && $0.isVisible }) else {
            return
        }
        let anchorGlassFrame = anchorWindow.frame.insetBy(dx: FFGlassPopoverPanel.shadowInset,
                                                          dy: FFGlassPopoverPanel.shadowInset)
        let cardSize = NSSize(width: 210, height: 150)
        let screen = NSScreen.screens.first { $0.frame.intersects(anchorGlassFrame) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        var originX = anchorGlassFrame.maxX + 8
        if originX + cardSize.width > visible.maxX {
            originX = anchorGlassFrame.minX - cardSize.width - 8
        }
        let mouseY = NSEvent.mouseLocation.y
        var originY = mouseY - cardSize.height / 2
        originY = min(max(originY, visible.minY + 8), max(visible.minY + 8, visible.maxY - cardSize.height - 8))

        let previewPanel = NSPanel(
            contentRect: NSRect(x: originX - 12, y: originY - 12, width: cardSize.width + 24, height: cardSize.height + 24),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        previewPanel.isOpaque = false
        previewPanel.backgroundColor = .clear
        previewPanel.hasShadow = false
        previewPanel.ignoresMouseEvents = true
        previewPanel.level = .popUpMenu
        previewPanel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]

        let view = FFGlassPopover(anchorSide: .below) {
            FFDropStackHoverPreviewCard(path: path)
                .frame(width: cardSize.width, height: cardSize.height)
        }
        .padding(12)
        previewPanel.contentView = NSHostingView(rootView: view)
        panel?.orderOut(nil)
        panel = previewPanel
        previewPanel.orderFrontRegardless()
    }
}

private struct FFDropStackHoverPreviewCard: View {
    let path: String
    @State private var sizeText: String = "—"
    @State private var modifiedText: String = "—"
    @State private var isDir: Bool = false

    private var fileName: String { (path as NSString).lastPathComponent }
    private var parentPath: String { ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                FFAsyncThumbnailView(path: path, size: CGSize(width: 48, height: 48), cornerRadius: 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(fileName)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Text(isDir ? "文件夹" : sizeText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            Divider().opacity(0.3)
            VStack(alignment: .leading, spacing: 3) {
                Text("位置：\(parentPath)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("修改：\(modifiedText)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .task(id: path) {
            let target = path
            let result: (String, String, Bool) = await Task.detached(priority: .utility) {
                let url = URL(fileURLWithPath: target)
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey])
                let dir = values?.isDirectory ?? false
                let sizeStr: String
                if dir {
                    sizeStr = "文件夹"
                } else if let size = values?.fileSize {
                    sizeStr = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
                } else {
                    sizeStr = "—"
                }
                let modStr: String
                if let date = values?.contentModificationDate {
                    let df = DateFormatter()
                    df.dateFormat = "yyyy-MM-dd HH:mm"
                    modStr = df.string(from: date)
                } else {
                    modStr = "—"
                }
                return (sizeStr, modStr, dir)
            }.value
            sizeText = result.0
            modifiedText = result.1
            isDir = result.2
        }
    }
}
