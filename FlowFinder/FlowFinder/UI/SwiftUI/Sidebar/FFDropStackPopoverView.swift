import SwiftUI
import AppKit

/// **W7-7**：暂存篮浮层内容（经真实 `FFGlassPopoverPanel` 弹出，无箭角 16pt 液态玻璃）。
///
/// 三条硬约束：
/// 1. **禁用** `.popover(` / `NSPopover` —— 浮层必须走 `FFGlassPopoverPanel`；
/// 2. 失效项（原文件已移动/删除）必须**灰显 + 明确文案**，不得静默消失；
/// 3. 移除 / 清空必须可 `⌘Z` 撤销（撤销动作注册在 `FFDropStackStore`）。
struct FFDropStackPopoverView: View {

    @ObservedObject var model: FFSidebarViewModel

    /// 当前主题强调色（响应式，切色 1 帧内同步）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredRowIndex: Int?

    /// 行高度（列表项）。
    private static let rowHeight: CGFloat = 34
    /// 列表最大高度（超出滚动）。
    private static let listMaxHeight: CGFloat = 280

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            Divider().opacity(0.35)
            if model.dropStackNames.isEmpty {
                emptyState
            } else {
                list
            }
        }
        .frame(width: 320)
    }

    // MARK: - 顶部工具条

    private var toolbar: some View {
        HStack(spacing: 6) {
            capsuleButton(title: "打包 ZIP", symbol: "archivebox", primary: false) {
                model.onDropStackArchive?()
            }
            capsuleButton(title: "移动到…", symbol: "folder", primary: false) {
                model.onDropStackMoveAll?()
            }
            Spacer(minLength: 0)
            capsuleButton(title: "清空", symbol: "trash", primary: false, destructive: true) {
                model.onDropStackClear?()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    /// 紧凑胶囊按钮（26pt 高，与浮层内节奏一致）。
    private func capsuleButton(title: String,
                               symbol: String,
                               primary: Bool,
                               destructive: Bool = false,
                               action: @escaping () -> Void) -> some View {
        let isDark = colorScheme == .dark
        let tint: Color = destructive
            ? Color(nsColor: FFDesign.Color.srgb(1, 59.0 / 255.0, 48.0 / 255.0))
            : Color(nsColor: accentStore.color)
        return Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(primary ? 0.92 : (isDark ? 0.14 : 0.08)))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(primary ? Color.clear
                                  : Color.primary.opacity(isDark ? 0.22 : 0.14),
                                  lineWidth: 0.5)
            )
            .foregroundStyle(primary
                             ? Color(nsColor: FFAccent.onAccentForeground(for: accentStore.color))
                             : tint)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 空态

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.secondary)
            Text("暂存篮为空")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
            Text("把文件拖到侧栏底部的暂存篮即可")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    // MARK: - 条目列表

    private var list: some View {
        ScrollView {
            VStack(spacing: 1) {
                ForEach(Array(model.dropStackNames.enumerated()), id: \.offset) { index, name in
                    let isMissing = model.dropStackMissingNames.contains(name)
                    row(name: name, index: index, isMissing: isMissing)
                }
            }
            .padding(.vertical, 4)
        }
        .frame(maxHeight: Self.listMaxHeight)
    }

    private func row(name: String, index: Int, isMissing: Bool) -> some View {
        let itemPath = model.dropStackPaths.indices.contains(index) ? model.dropStackPaths[index] : nil
        return HStack(spacing: 8) {
            if !isMissing, let itemPath {
                FFAsyncIconView(path: itemPath, size: 18)
            } else {
                Image(systemName: isMissing ? "exclamationmark.triangle" : "doc")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isMissing
                                     ? Color(nsColor: FFDesign.Color.srgb(1, 59.0 / 255.0, 48.0 / 255.0))
                                     : Color.secondary)
                    .frame(width: 18, height: 18)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(name)
                    .font(.system(size: 11.5))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if isMissing {
                    Text("原文件已移动或删除")
                        .font(.system(size: 10))
                        .foregroundStyle(Color(nsColor: FFDesign.Color.srgb(1, 59.0 / 255.0, 48.0 / 255.0)))
                }
            }
            Spacer(minLength: 0)
            Button {
                model.onDropStackMoveOne?(name)
            } label: {
                Image(systemName: "arrow.right.doc.on.clipboard")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("移动到当前卡片")
            Button {
                model.onDropStackRemove?(name)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("从暂存篮移除（⌘Z 可撤销）")
        }
        .padding(.horizontal, 10)
        .frame(height: Self.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(hoveredRowIndex == index ? 0.06 : 0))
                .padding(.horizontal, 4)
        )
        .opacity(isMissing ? 0.4 : 1)
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredRowIndex = hovering ? index : (hoveredRowIndex == index ? nil : hoveredRowIndex)
        }
        // 单行可向外拖出到任意目录卡或外部 App。
        .onDrag {
            if let itemPath {
                return NSItemProvider(object: URL(fileURLWithPath: itemPath) as NSURL)
            }
            return NSItemProvider(object: name as NSString)
        }
    }
}