import SwiftUI
import AppKit

/// N06（2026-12-02）：顶栏任务环点开的任务面板。
///
/// 为什么不用 `List`：`List` 的行高与内边距由 AppKit 表格接管，
/// 这里的行是「图标 + 标题 + 副标题 + 三个小按钮」的自定义布局，
/// 用 `List` 只会被反复顶回默认样式；改用 `ScrollView + LazyVStack`。
struct FFTaskPopoverSwiftUIView: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    @Environment(\.colorScheme) private var colorScheme
    static let width: CGFloat = 340
    static let maxHeight: CGFloat = 448

    @ObservedObject private var service = FFTaskService.shared
    @ObservedObject private var scheduler = TaskSchedulerManager.shared

    /// 展开详情的内联抽屉：一次只开一条，避免面板被撑爆。
    @State private var expandedTaskID: String?
    @State private var hoveredTaskID: String?

    private var isDark: Bool { colorScheme == .dark }
    private var accent: Color { Color(nsColor: accentStore.color) }

    /// 06-4 B 轻隔行斑马底色与低反光描边
    private var zebraFill: Color {
        isDark
            ? Color.white.opacity(0.045)
            : Color(red: 0.475, green: 0.549, blue: 0.667).opacity(0.075)
    }

    private var hoverFill: Color {
        isDark
            ? Color.white.opacity(0.09)
            : Color(red: 0.475, green: 0.549, blue: 0.667).opacity(0.13)
    }

    private var subtleBorder: Color {
        isDark
            ? Color.white.opacity(0.09)
            : Color(red: 0.133, green: 0.216, blue: 0.322).opacity(0.10)
    }

    private var activeTasks: [FFTask] { service.tasks.filter(\.isActive) }
    private var finishedTasks: [FFTask] {
        service.tasks.filter { !$0.isActive }.sorted {
            ($0.finishedAt ?? $0.startedAt) > ($1.finishedAt ?? $1.startedAt)
        }
    }
    private var systemTasks: [TaskInfo] { scheduler.allTasks }
    private var totalActiveCount: Int { activeTasks.count + systemTasks.count }

    private var hasAnything: Bool {
        !service.tasks.isEmpty || !systemTasks.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle()
                .fill(subtleBorder)
                .frame(height: 0.5)
                .padding(.horizontal, 12)
            if hasAnything {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if !activeTasks.isEmpty || !systemTasks.isEmpty {
                            sectionTitle("进行中", count: totalActiveCount)
                            ForEach(activeTasks) { task in
                                activeRow(task)
                            }
                            ForEach(systemTasks) { task in
                                systemRow(task)
                            }
                        }
                        if !finishedTasks.isEmpty {
                            sectionTitle("最近任务", count: finishedTasks.count)
                                .padding(.top, (!activeTasks.isEmpty || !systemTasks.isEmpty) ? 6 : 0)
                            ForEach(Array(finishedTasks.enumerated()), id: \.element.id) { idx, task in
                                finishedRow(task, index: idx)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
                .frame(maxHeight: Self.maxHeight - 46)
            } else {
                emptyState
            }
        }
        .frame(width: Self.width)
    }

    // MARK: - 顶栏（Codex 06 轻平单层）

    private var header: some View {
        HStack(spacing: 7) {
            Text("文件任务")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(.primary)

            if totalActiveCount > 0 {
                Text("\(totalActiveCount) 进行中")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color(nsColor: accentStore.readableForeground()))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule(style: .continuous).fill(accent.opacity(isDark ? 0.20 : 0.11)))
            } else if !finishedTasks.isEmpty {
                Text("\(finishedTasks.count) 条")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            if !finishedTasks.isEmpty {
                Button {
                    service.removeFinished()
                } label: {
                    Text("清除历史")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("清除全部已结束的任务记录")
                .accessibilityLabel("清除任务历史")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    private func sectionTitle(_ text: String, count: Int) -> some View {
        HStack(spacing: 5) {
            Text(text)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("\(count)")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary.opacity(0.8))
        }
        .padding(.horizontal, 6)
        .padding(.top, 2)
        .padding(.bottom, 2)
    }

    private var emptyState: some View {
        VStack(spacing: 7) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 34, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(zebraFill)
                )
            Text("暂无文件任务")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
            Text("复制、移动、压缩与查重进度都会汇总在这里")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    // MARK: - Codex 06 低反光进度条

    private func progressBar(value: Double) -> some View {
        let clamped = max(0.02, min(1, value))
        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.10) : Color(red: 0.133, green: 0.216, blue: 0.322).opacity(0.09))
                Capsule(style: .continuous)
                    .fill(accent.opacity(isDark ? 0.92 : 0.88))
                    .frame(width: max(8, proxy.size.width * clamped))
                    .animation(.easeOut(duration: 0.18), value: clamped)
            }
        }
        .frame(height: 5)
    }

    // MARK: - 进行中任务（8pt 轻斑马底色）

    private func activeRow(_ task: FFTask) -> some View {
        let percent = Int(task.progress * 100)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: Self.icon(for: task.operationKind))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(nsColor: accentStore.readableForeground()))
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(accent.opacity(isDark ? 0.20 : 0.11))
                    )

                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 6) {
                        Text(task.title)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text("\(percent)%")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color(nsColor: accentStore.readableForeground()))
                    }
                    Text(Self.activeSubtitle(task))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                HStack(spacing: 2) {
                    if service.canPause(task.id) {
                        rowButton("pause.fill", help: "暂停") { service.pause(task.id) }
                    }
                    if service.canResume(task.id) {
                        rowButton("play.fill", help: "继续") { service.resume(task.id) }
                    }
                    if service.canCancel(task.id) {
                        rowButton("xmark", help: "取消") { service.cancel(task.id) }
                    }
                }
            }
            progressBar(value: task.progress)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(zebraFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(subtleBorder, lineWidth: 0.5)
                )
        )
    }

    private func systemRow(_ task: TaskInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "gearshape.2")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(isDark ? 0.08 : 0.05))
                    )

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(task.name)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Text(task.description.isEmpty ? task.statusDescription : task.description)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Text("\(Int(task.progress * 100))%")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            progressBar(value: task.progress)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(zebraFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(subtleBorder, lineWidth: 0.5)
                )
        )
    }

    // MARK: - 最近任务（06-4 B 轻隔行 6pt 小圆角）

    private func finishedRow(_ task: FFTask, index: Int) -> some View {
        let expanded = expandedTaskID == task.id
        let hovered = hoveredTaskID == task.id
        let statusTint = Self.stateColor(task)
        let rowBg: Color = {
            if hovered || expanded { return hoverFill }
            return index % 2 == 1 ? zebraFill : Color.clear
        }()
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: Self.stateIcon(task))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(statusTint)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(task.title)
                        .font(.system(size: 12, weight: .medium))
                        .strikethrough(task.isUndone)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(Self.finishedSubtitle(task))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if service.canUndo(task.id) {
                    rowButton("arrow.uturn.backward", help: "撤销这次\(task.operationKind.title)") {
                        service.undo(task.id)
                    }
                }
                rowButton(expanded ? "chevron.up" : "chevron.down", help: "详情") {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        expandedTaskID = expanded ? nil : task.id
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            if expanded { detail(task) }
        }
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(rowBg)
        )
        .onHover { inside in
            if inside {
                hoveredTaskID = task.id
            } else if hoveredTaskID == task.id {
                hoveredTaskID = nil
            }
        }
    }

    private func detail(_ task: FFTask) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let source = task.sourcePath {
                detailLine("源", value: source, path: source)
            }
            if let location = task.locationPath {
                detailLine("目标", value: location, path: location)
            }
            if let elapsed = task.elapsedText {
                detailLine("耗时", value: elapsed, path: nil)
            }
            if task.totalBytes > 0 {
                detailLine("规模", value: Self.byteText(task.totalBytes), path: nil)
            }
            if !task.items.isEmpty {
                Text("条目")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
                ForEach(Array(task.items.prefix(5).enumerated()), id: \.offset) { _, item in
                    Text(item)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if task.items.count > 5 {
                    Text("另有 \(task.items.count - 5) 项…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            if let error = task.errorDetail ?? Self.failureReason(task) {
                Text(error)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color(nsColor: FFTaskRingButton.failureColorNS))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isDark ? Color.black.opacity(0.24) : Color.black.opacity(0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06), lineWidth: 0.5)
                )
        )
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    private func detailLine(_ label: String, value: String, path: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .leading)
            Text(value)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(path == nil ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.head)
                .help(value)
            Spacer(minLength: 2)
            if let path {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                } label: {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("在访达中显示")
                .accessibilityLabel("在访达中显示\(label)")
            }
        }
    }

    // MARK: - 小组件

    private func rowButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.primary.opacity(isDark ? 0.08 : 0.05)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
        .accessibilityLabel(help)
    }

    // MARK: - 文案

    static func icon(for kind: FFTaskOperationKind) -> String {
        switch kind {
        case .copy: return "doc.on.doc"
        case .move: return "arrow.right.doc.on.clipboard"
        case .trash: return "trash"
        case .archive: return "archivebox"
        case .other: return "square.stack.3d.up"
        }
    }

    static func activeSubtitle(_ task: FFTask) -> String {
        let count = max(1, task.items.count)
        let percent = Int(task.progress * 100)
        if task.totalBytes > 0 {
            return "\(Self.byteText(task.completedBytes)) / \(Self.byteText(task.totalBytes)) · \(percent)%"
        }
        return "\(count) 个项目 · \(percent)%"
    }

    static func finishedSubtitle(_ task: FFTask) -> String {
        var parts: [String] = [task.operationKind.title]
        if task.isUndone { parts.append("已撤销") }
        if let elapsed = task.elapsedText { parts.append(elapsed) }
        if task.totalBytes > 0 { parts.append(Self.byteText(task.totalBytes)) }
        if parts.count == 1, let finished = task.finishedAt {
            parts.append(Self.relativeText(finished))
        }
        return parts.joined(separator: " · ")
    }

    static func stateIcon(_ task: FFTask) -> String {
        if task.isUndone { return "arrow.uturn.backward.circle" }
        switch task.state {
        case .finished: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .cancelled: return "slash.circle"
        case .paused: return "pause.circle"
        case .queued, .running: return "circle.dotted"
        }
    }

    static func stateColor(_ task: FFTask) -> Color {
        if task.isUndone { return .secondary }
        switch task.state {
        case .finished: return Color(nsColor: FFTaskRingButton.successColorNS)
        case .failed: return Color(nsColor: FFTaskRingButton.failureColorNS)
        case .cancelled, .paused, .queued, .running: return .secondary
        }
    }

    static func failureReason(_ task: FFTask) -> String? {
        if case .failed(let reason) = task.state { return reason }
        return nil
    }

    /// 复用共享 ByteCountFormatter，避免面板里再养一个实例。
    static func byteText(_ bytes: Int64) -> String {
        FFFormat.fileSize(UInt64(max(0, bytes)))
    }

    static func relativeText(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
