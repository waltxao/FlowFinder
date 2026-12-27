import SwiftUI
import AppKit

/// 原位列表与目标选择复用同一个侧栏视口，只有文件悬停预览使用独立面板。
struct FFInlineBasketList: View {
    @State private var startHeight: CGFloat?
    @State private var escapeMonitor: Any?
    let height: CGFloat
    let width: CGFloat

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
    private static let rowHeight: CGFloat = 31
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
            Capsule().fill(Color.secondary.opacity(0.42))
                .frame(width: 32, height: 3)
                .frame(maxWidth: .infinity).frame(height: 15)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { value in
                        let base = startHeight ?? height
                        startHeight = base
                        model.onBasketResize?(max(174, base - value.translation.height))
                    }
                    .onEnded { _ in startHeight = nil })
                .onTapGesture(count: 2) { model.onBasketResize?(nil) }
                .help("上下拖动调整高度，双击恢复自动高度")
                .accessibilityLabel("暂存篮高度")
                .accessibilityAdjustableAction { direction in
                    model.onBasketResize?(max(174, height + (direction == .increment ? 36 : -36)))
                }
            if let target = pickerTarget {
                targetPickerView(for: target)
            } else {
                headerBar
                list
                actionFooter
            }
        }
        .frame(width: width, height: max(0, height - 44), alignment: .top)
        .clipped()
        .onAppear {
            guard escapeMonitor == nil else { return }
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.keyCode == 53, model.isWindowActive, model.basketExpanded,
                      event.window?.isKeyWindow == true, event.window?.attachedSheet == nil,
                      !(event.window?.firstResponder is NSTextView),
                      NSEvent.pressedMouseButtons == 0 else { return event }
                if pickerTarget != nil { pickerTarget = nil }
                else { model.onToggleBasket?() }
                return nil
            }
        }
        .onDisappear {
            if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
            escapeMonitor = nil
            hoverPreview.dismissImmediately()
        }
    }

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
        .padding(.bottom, 4)
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(Array(model.dropStackItems.enumerated()), id: \.element.id) { index, item in
                    row(item: item, index: index)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
        }
        .frame(maxHeight: .infinity)
    }

    private func row(item: FFDropStackItem, index: Int) -> some View {
        let name = item.name
        let isMissing = item.isMissing
        let isHovered = hoveredRowIndex == index
        let itemPath = item.path
        let parent = (itemPath as NSString).deletingLastPathComponent
        let last = (parent as NSString).lastPathComponent
        let parentName = last.isEmpty ? parent : last
        let bgFill: Color = isHovered ? hoverFill : (index.isMultiple(of: 2) ? Color.clear : zebraFill)

        return HStack(spacing: 8) {
            HStack(spacing: 8) {
                if !isMissing {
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
                    Text("请重新暂存")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color(nsColor: FFDesign.Color.srgb(1, 59.0 / 255.0, 48.0 / 255.0)))
                } else if !isHovered, width >= 235 {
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
                if !isMissing {
                    FFNativeFileDragOverlay(
                        resolveURL: { model.dropStackDragURL?(item.id) },
                        onDragBegan: { hoverPreview.dismissImmediately() },
                        onDragCompleted: { op in
                            model.onDropStackDragCompleted?(item.id, op)
                        }
                    )
                }
            }

            if isHovered || isMissing {
                HStack(spacing: 2) {
                    if !isMissing {
                        Button {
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
                        model.onDropStackRemove?(item.id)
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
                if !isMissing {
                    hoverPreview.scheduleShow(path: itemPath, anchor: model.basketAnchor)
                } else {
                    hoverPreview.dismissImmediately()
                }
            } else {
                guard hoveredRowIndex == index else { return }
                hoveredRowIndex = nil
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
                Button {
                    hoverPreview.dismissImmediately()
                    model.onDropStackArchive?()
                } label: {
                    Text("打包 ZIP")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, minHeight: 28)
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
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(accent)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                        )
                        .shadow(color: .black.opacity(0.07), radius: 2.5, x: 0, y: 1)
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isEmpty)
                .opacity(isEmpty ? 0.45 : 1)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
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
                        case .single(_, let path):
                            model.onDropStackMoveOne?(path)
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
            .frame(maxHeight: .infinity)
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
    let resolveURL: () -> URL?
    var onDragBegan: (() -> Void)?
    var onDragCompleted: ((NSDragOperation) -> Void)?

    func makeNSView(context: Context) -> FFNativeFileDragSourceView {
        let view = FFNativeFileDragSourceView()
        view.source = self
        return view
    }

    func updateNSView(_ nsView: FFNativeFileDragSourceView, context: Context) {
        nsView.source = self
    }
}

final class FFNativeFileDragSourceView: NSView, NSDraggingSource {
    var source: FFNativeFileDragOverlay?
    // SwiftUI 可在按下到松手期间更新同一视图，整次手势只使用按下那一行的回调。
    private var pending: FFNativeFileDragOverlay?
    private var completion: ((NSDragOperation) -> Void)?
    private var mouseDownPoint: NSPoint?

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        pending = source
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pending, let start = mouseDownPoint else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard hypot(current.x - start.x, current.y - start.y) >= 3 else { return }
        self.pending = nil
        guard let url = pending.resolveURL(), url.isFileURL else {
            NSSound.beep()
            return
        }
        completion = pending.onDragCompleted
        pending.onDragBegan?()

        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let icon = FFDirectoryDrag.dragArtwork(path: url.path, side: 32)
        item.setDraggingFrame(NSRect(x: current.x - 16, y: current.y - 16, width: 32, height: 32), contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
        pending = nil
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
        let finish = completion
        completion = nil
        finish?(operation)
    }
}

// MARK: - 300ms 悬停侧边轻预览卡

@MainActor
final class FFDropStackHoverPreviewController: ObservableObject {
    private var pendingWork: DispatchWorkItem?
    private(set) var panel: NSPanel?
    private var currentPath: String?

    func scheduleShow(path: String, anchor: NSView?) {
        guard currentPath != path || panel?.isVisible != true else { return }
        dismissImmediately()
        guard let anchor else { return }
        let work = DispatchWorkItem { [weak self, weak anchor] in
            guard let anchor else { return }
            self?.present(path: path, anchor: anchor)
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

    private func present(path: String, anchor: NSView) {
        guard let window = anchor.window, window.isVisible, !window.isMiniaturized,
              !anchor.isHiddenOrHasHiddenAncestor, !anchor.visibleRect.isEmpty,
              NSEvent.pressedMouseButtons == 0 else { return }
        let frame = window.convertToScreen(anchor.convert(anchor.visibleRect, to: nil))
        let cardSize = NSSize(width: 210, height: 150)
        guard let visible = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
                             ?? window.screen)?.visibleFrame else { return }
        let right = frame.maxX + 8
        let left = frame.minX - cardSize.width - 8
        let preferred = right + cardSize.width <= visible.maxX ? right : left
        let originX = max(visible.minX + 8, min(preferred, visible.maxX - cardSize.width - 8))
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
        currentPath = path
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
